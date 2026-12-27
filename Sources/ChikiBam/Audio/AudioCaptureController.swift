import AppKit
import CoreAudio
import Foundation
import ChikiBamCore

/// Живучесть захвата звука: переподключение с backoff, health-check по heartbeat,
/// фолбэк на SCStream, реакция на сон/пробуждение и смену аудио-устройств.
@MainActor
final class AudioCaptureController: NSObject {
    private struct Listener {
        let object: AudioObjectID
        let address: AudioObjectPropertyAddress
        let block: AudioObjectPropertyListenerBlock
    }

    private let log: AppLog
    private let onChunk: @MainActor ([Int16]) -> Void

    private var source: AudioSource?
    private var useScreenCapture = false
    private var tapFailures = 0
    private var attempt = 0
    private var wasReconnecting = false
    private var active = false
    private var startedAt = Date()

    private var healthTimer: Timer?
    private var retryTimer: Timer?
    private var deviceTimer: Timer?
    private var listeners: [Listener] = []
    private var notifications: [NSObjectProtocol] = []

    init(log: AppLog = .shared, onChunk: @escaping @MainActor ([Int16]) -> Void) {
        self.log = log
        self.onChunk = onChunk
        super.init()
    }

    var isRunning: Bool { source?.isRunning ?? false }

    // MARK: - API

    func start() {
        guard !active else { return }
        active = true
        useScreenCapture = false
        tapFailures = 0
        attempt = 0
        wasReconnecting = false
        installHardwareListeners()
        installSleepObservers()
        startHealthTimer()
        beginAttempt()
    }

    func stop() {
        guard active else { return }
        active = false
        cancelTimers()
        removeHardwareListeners()
        removeSleepObservers()
        teardownSource()
        log.write("live: stopped")
    }

    // MARK: - Запуск и переподключение

    private func beginAttempt() {
        guard active else { return }

        let newSource: AudioSource = useScreenCapture
            ? SCStreamAudioSource(log: log)
            : TapAudioSource(log: log)
        source = newSource
        startedAt = Date()

        Task { @MainActor [weak self] in
            do {
                try await newSource.start { [weak self] chunk in
                    self?.onChunk(chunk)
                }
                guard let self, self.active, self.source === newSource else { return }
                if self.wasReconnecting {
                    self.log.write("live: reconnected")
                    self.wasReconnecting = false
                }
                self.attempt = 0
            } catch {
                guard let self, self.active, self.source === newSource else { return }
                self.handleStartFailure(error)
            }
        }
    }

    private func handleStartFailure(_ error: Error) {
        teardownSource()
        wasReconnecting = true
        attempt += 1

        let backendName = useScreenCapture ? "SCStream" : "tap"
        if !useScreenCapture {
            tapFailures += 1
            if AudioCapturePolicy.shouldFallbackToScreenCapture(tapFailures: tapFailures) {
                useScreenCapture = true
                log.write("live: tap failed \(tapFailures)× in a row → fallback to SCStream")
            }
        }

        let delay = AudioCapturePolicy.retryDelay(attempt: attempt - 1)
        log.write("live: reconnecting (\(backendName): \(error)), attempt \(attempt), delay \(delay)s")
        scheduleRetry(after: delay)
    }

    private func scheduleRetry(after delay: Double) {
        retryTimer?.invalidate()
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.beginAttempt()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        retryTimer = timer
    }

    private func rebuild(reason: String) {
        guard active else { return }
        log.write("tap: rebuild (\(reason))")
        teardownSource()
        wasReconnecting = true
        attempt = 0
        beginAttempt()
    }

    private func teardownSource() {
        source?.stop()
        source = nil
    }

    // MARK: - Health-check

    private func startHealthTimer() {
        healthTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.healthCheck()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        healthTimer = timer
    }

    private func healthCheck() {
        guard active, let source, source.isRunning else { return }
        let since = Date().timeIntervalSince(source.lastCallbackAt ?? startedAt)
        let decision = AudioCapturePolicy.health(
            secondsSinceCallback: since,
            outputActive: Self.hasActiveAudioOutput()
        )
        if decision == .rebuild {
            rebuild(reason: "heartbeat dead \(Int(since))s, output active")
        }
    }

    // MARK: - События устройств

    private func handleDeviceEvent(_ name: String) {
        deviceTimer?.invalidate()
        let timer = Timer(timeInterval: 0.3, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.evaluateDeviceEvent(name)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        deviceTimer = timer
    }

    private func evaluateDeviceEvent(_ name: String) {
        guard active, let source, source.isRunning else { return }
        let since = Date().timeIntervalSince(source.lastCallbackAt ?? startedAt)
        if Self.hasActiveAudioOutput(), since > AudioCapturePolicy.heartbeatTimeout {
            rebuild(reason: "\(name), heartbeat dead \(Int(since))s")
        } else {
            log.write("tap: \(name) — heartbeat alive, rebuild skipped")
        }
    }

    private func addListener(_ selector: AudioObjectPropertySelector, name: String) {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.handleDeviceEvent(name)
            }
        }
        let object = AudioObjectID(kAudioObjectSystemObject)
        if AudioObjectAddPropertyListenerBlock(object, &address, DispatchQueue.main, block) == noErr {
            listeners.append(Listener(object: object, address: address, block: block))
        }
    }

    private func installHardwareListeners() {
        addListener(kAudioHardwarePropertyDefaultOutputDevice, name: "default output changed")
        addListener(kAudioHardwarePropertyDevices, name: "devices changed")
        addListener(kAudioHardwarePropertyProcessObjectList, name: "process list changed")
    }

    private func removeHardwareListeners() {
        for record in listeners {
            var address = record.address
            AudioObjectRemovePropertyListenerBlock(record.object, &address, DispatchQueue.main, record.block)
        }
        listeners.removeAll()
    }

    // MARK: - Сон / пробуждение

    private func installSleepObservers() {
        let center = NSWorkspace.shared.notificationCenter
        let queue = OperationQueue.main
        notifications.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: queue) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleWillSleep()
            }
        })
        notifications.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: queue) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleDidWake()
            }
        })
    }

    private func removeSleepObservers() {
        let center = NSWorkspace.shared.notificationCenter
        for token in notifications {
            center.removeObserver(token)
        }
        notifications.removeAll()
    }

    private func handleWillSleep() {
        guard active else { return }
        log.write("tap: sleep — teardown")
        cancelTimers()
        teardownSource()
    }

    private func handleDidWake() {
        guard active else { return }
        log.write("tap: wake")
        attempt = 0
        startHealthTimer()
        beginAttempt()
    }

    private func cancelTimers() {
        healthTimer?.invalidate()
        healthTimer = nil
        retryTimer?.invalidate()
        retryTimer = nil
        deviceTimer?.invalidate()
        deviceTimer = nil
    }

    // MARK: - Системный вывод звука

    /// Есть ли сейчас процесс, который выводит звук (`kAudioProcessPropertyIsRunningOutput`).
    /// В тишине Core Audio tap не вызывает IOProc, поэтому отсутствие колбэков без активного
    /// вывода — нормальное состояние, а не поломка.
    static func hasActiveAudioOutput() -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else {
            return false
        }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else {
            return false
        }

        for id in ids {
            var runningAddress = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunningOutput,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var running: UInt32 = 0
            var runningSize = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(id, &runningAddress, 0, nil, &runningSize, &running) == noErr, running != 0 {
                return true
            }
        }
        return false
    }
}
