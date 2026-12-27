import CoreAudio
import Foundation
import ChikiBamCore

enum TapAudioError: Error, CustomStringConvertible {
    case tapCreationFailed(OSStatus)
    case aggregateCreationFailed(OSStatus)
    case ioProcCreationFailed(OSStatus)
    case startFailed(OSStatus)

    var description: String {
        switch self {
        case .tapCreationFailed(let status): return "AudioHardwareCreateProcessTap failed (\(status))"
        case .aggregateCreationFailed(let status): return "AudioHardwareCreateAggregateDevice failed (\(status))"
        case .ioProcCreationFailed(let status): return "AudioDeviceCreateIOProcID failed (\(status))"
        case .startFailed(let status): return "AudioDeviceStart failed (\(status))"
        }
    }
}

/// Захват системного звука через Core Audio process tap (macOS 14.2+):
/// глобальный stereo-микс всех приложений, кроме собственного.
/// В IOProc — только копирование float-сэмплов в кольцевой буфер (без аллокаций).
final class TapAudioCapture {
    private let log: AppLog
    private let ring: AudioRingBuffer

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioDeviceID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?

    /// Формат потока tap (частота устройства, каналы, interleaved или нет).
    private(set) var format = AudioStreamBasicDescription()

    /// Диагностика: число вызовов IOProc и время последнего (heartbeat для шага 13).
    private(set) var callbackCount: UInt64 = 0
    private(set) var lastCallbackAt: Date?

    private let scratch: UnsafeMutablePointer<Float>
    private let scratchCapacity = 32768

    /// - Parameter capacitySeconds: сколько секунд аудио держит кольцевой буфер.
    init(capacitySeconds: Double = 5, log: AppLog = .shared) {
        self.log = log
        let sampleRate = 48000.0
        let channels = 2
        let frames = Int(capacitySeconds * sampleRate)
        self.ring = AudioRingBuffer(capacity: frames * channels)
        self.scratch = .allocate(capacity: scratchCapacity)
    }

    deinit {
        stop()
        scratch.deallocate()
    }

    var overruns: UInt64 { ring.overruns }

    // MARK: - Жизненный цикл

    func start() throws {
        guard tapID == AudioObjectID(kAudioObjectUnknown) else { return }

        let ownProcesses = Self.audioProcessObjectIDs(forPID: getpid())
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: ownProcesses)
        description.name = "ChikiBam"
        description.isPrivate = true

        var newTapID = AudioObjectID(kAudioObjectUnknown)
        let tapStatus = AudioHardwareCreateProcessTap(description, &newTapID)
        guard tapStatus == noErr, newTapID != AudioObjectID(kAudioObjectUnknown) else {
            throw TapAudioError.tapCreationFailed(tapStatus)
        }
        tapID = newTapID

        if let tapFormat = Self.readFormat(of: tapID) {
            format = tapFormat
        }
        log.write(String(
            format: "tap: created format=%.0fHz/%uch nonInterleaved=%@ bytesPerFrame=%u",
            format.mSampleRate,
            format.mChannelsPerFrame,
            (format.mFormatFlags & UInt32(kAudioFormatFlagIsNonInterleaved)) != 0 ? "yes" : "no",
            format.mChannelsPerFrame * format.mBitsPerChannel / 8
        ))

        let aggregateDescription: [String: Any] = [
            kAudioAggregateDeviceUIDKey: "com.chikibam.tap.\(UUID().uuidString)",
            kAudioAggregateDeviceNameKey: "ChikiBam Tap",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [] as [[String: Any]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true
            ] as [String: Any]]
        ]

        var newDeviceID = AudioDeviceID(kAudioObjectUnknown)
        let aggregateStatus = AudioHardwareCreateAggregateDevice(aggregateDescription as CFDictionary, &newDeviceID)
        guard aggregateStatus == noErr, newDeviceID != AudioDeviceID(kAudioObjectUnknown) else {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
            throw TapAudioError.aggregateCreationFailed(aggregateStatus)
        }
        aggregateID = newDeviceID

        var procID: AudioDeviceIOProcID?
        let procStatus = AudioDeviceCreateIOProcID(
            aggregateID,
            Self.ioProc,
            Unmanaged.passUnretained(self).toOpaque(),
            &procID
        )
        guard procStatus == noErr, let procID else {
            cleanup()
            throw TapAudioError.ioProcCreationFailed(procStatus)
        }
        ioProcID = procID

        let startStatus = AudioDeviceStart(aggregateID, procID)
        guard startStatus == noErr else {
            cleanup()
            throw TapAudioError.startFailed(startStatus)
        }
        log.write("tap: started")
    }

    func stop() {
        guard tapID != AudioObjectID(kAudioObjectUnknown) || aggregateID != AudioDeviceID(kAudioObjectUnknown) else { return }
        cleanup()
        log.write("tap: stopped")
    }

    private func cleanup() {
        if let ioProcID {
            AudioDeviceStop(aggregateID, ioProcID)
            AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
            self.ioProcID = nil
        }
        if aggregateID != AudioDeviceID(kAudioObjectUnknown) {
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = AudioDeviceID(kAudioObjectUnknown)
        }
        if tapID != AudioObjectID(kAudioObjectUnknown) {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }

    // MARK: - Чтение из буфера

    /// Забрать накопленные сэмплы (float32, interleaved stereo) из кольцевого буфера.
    @discardableResult
    func drain(into buffer: inout [Float]) -> Int {
        ring.drain(into: &buffer)
    }

    // MARK: - IOProc (без аллокаций)

    private static let ioProc: AudioDeviceIOProc = { _, _, inInputData, _, _, _, clientData in
        guard let clientData else { return noErr }
        let capture = Unmanaged<TapAudioCapture>.fromOpaque(clientData).takeUnretainedValue()
        capture.handleInput(inInputData)
        return noErr
    }

    fileprivate func handleInput(_ input: UnsafePointer<AudioBufferList>) {
        callbackCount &+= 1
        lastCallbackAt = Date()

        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard buffers.count > 0 else { return }

        let nonInterleaved = (format.mFormatFlags & UInt32(kAudioFormatFlagIsNonInterleaved)) != 0
        if nonInterleaved, buffers.count >= 2 {
            // По буферу на канал → перемешиваем в scratch (preallocated).
            let channels = buffers.count
            let frames = Int(buffers[0].mDataByteSize) / MemoryLayout<Float>.size
            let framesToWrite = min(frames, scratchCapacity / channels)
            guard framesToWrite > 0 else { return }
            for channel in 0..<channels {
                guard let data = buffers[channel].mData else { return }
                let source = data.assumingMemoryBound(to: Float.self)
                for frame in 0..<framesToWrite {
                    scratch[frame * channels + channel] = source[frame]
                }
            }
            ring.tryWrite(scratch, count: framesToWrite * channels)
        } else {
            for buffer in buffers {
                guard let data = buffer.mData, buffer.mDataByteSize > 0 else { continue }
                let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
                ring.tryWrite(data.assumingMemoryBound(to: Float.self), count: count)
            }
        }
    }

    // MARK: - Core Audio свойства

    private static func readFormat(of objectID: AudioObjectID) -> AudioStreamBasicDescription? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var description = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &description)
        return status == noErr ? description : nil
    }

    /// AudioObjectID собственных аудио-процессов (исключаем их из tap).
    private static func audioProcessObjectIDs(forPID pid: pid_t) -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else {
            return []
        }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var ids = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else {
            return []
        }
        return ids.filter { processPID(of: $0) == pid }
    }

    private static func processPID(of objectID: AudioObjectID) -> pid_t? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyPID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var pid: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &pid)
        return status == noErr ? pid : nil
    }
}
