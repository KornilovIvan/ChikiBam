import CoreMedia
import Foundation
@preconcurrency import ScreenCaptureKit
import ChikiBamCore

enum SCStreamAudioError: Error, CustomStringConvertible {
    case noDisplay

    var description: String { "No display for SCStream audio capture" }
}

/// Аудио-поток ScreenCaptureKit: приём аудио-сэмплов, запись float в кольцевой буфер и heartbeat.
/// Не изолирован на MainActor, потому что вызывается с очереди SCK.
private final class SCStreamAudioHandler: NSObject, SCStreamOutput, @unchecked Sendable {
    let ring: AudioRingBuffer

    private let lock = NSLock()
    private var lastDate: Date?
    private var count: UInt64 = 0

    private let scratch: UnsafeMutablePointer<Float>
    private let scratchCapacity = 32768

    init(ring: AudioRingBuffer) {
        self.ring = ring
        self.scratch = .allocate(capacity: scratchCapacity)
        super.init()
    }

    deinit {
        scratch.deallocate()
    }

    var lastCallbackAt: Date? {
        lock.lock()
        defer { lock.unlock() }
        return lastDate
    }

    var callbackCount: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of outputType: SCStreamOutputType) {
        guard outputType == .audio else { return }

        lock.lock()
        lastDate = Date()
        count &+= 1
        lock.unlock()

        let bufferList = AudioBufferList.allocate(maximumBuffers: 2)
        defer { free(bufferList.unsafeMutablePointer) }

        var blockBuffer: CMBlockBuffer?
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: bufferList.unsafeMutablePointer,
            bufferListSize: MemoryLayout<AudioBufferList>.size + MemoryLayout<AudioBuffer>.size,
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard status == noErr else { return }

        let buffers = UnsafeMutableAudioBufferListPointer(bufferList.unsafeMutablePointer)
        guard buffers.count > 0 else { return }

        if buffers.count >= 2 {
            // Non-interleaved: по буферу на канал → перемешиваем в scratch.
            writeNonInterleavedBuffers(buffers, scratch: scratch, scratchCapacity: scratchCapacity, ring: ring)
        } else if let data = buffers[0].mData, buffers[0].mDataByteSize > 0 {
            let samples = Int(buffers[0].mDataByteSize) / MemoryLayout<Float>.size
            ring.tryWrite(data.assumingMemoryBound(to: Float.self), count: samples)
        }
    }
}

/// Фолбэк-источник системного звука через ScreenCaptureKit (audio-only).
/// Требует разрешения Screen Recording (оно уже есть после онбординга).
@MainActor
final class SCStreamAudioSource: TickedAudioSource, AudioSource, SCStreamDelegate {
    private let log: AppLog
    private let ring: AudioRingBuffer
    private let handler: SCStreamAudioHandler

    private var stream: SCStream?

    /// Время последнего аудио-колбэка SCK (heartbeat).
    var lastCallbackAt: Date? { handler.lastCallbackAt }

    init(log: AppLog = .shared) {
        self.log = log
        let ring = AudioRingBuffer(capacity: 48000 * 2 * 5)
        self.ring = ring
        self.handler = SCStreamAudioHandler(ring: ring)
        super.init()
    }

    func start(onChunk: @escaping @MainActor ([Int16]) -> Void) async throws {
        guard !isRunning else { return }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first else {
            throw SCStreamAudioError.noDisplay
        }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let ownWindows = content.windows.filter { $0.owningApplication?.processID == ownPID }
        let filter = SCContentFilter(display: display, excludingWindows: ownWindows)

        let configuration = SCStreamConfiguration()
        configuration.capturesAudio = true
        configuration.excludesCurrentProcessAudio = true
        configuration.sampleRate = 48000
        configuration.channelCount = 2
        configuration.width = 16
        configuration.height = 16

        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(
            handler,
            type: .audio,
            sampleHandlerQueue: DispatchQueue(label: "com.chikibam.scstream.audio")
        )
        try await stream.startCapture()

        self.stream = stream
        self.resampler = AudioResampler(sampleRate: 48000)
        self.onChunk = onChunk
        isRunning = true
        log.write("scstream: started (audio-only)")
        startTicking()
    }

    override func stopSource() {
        if let stream {
            self.stream = nil
            Task { try? await stream.stopCapture() }
        }
        log.write("scstream: stopped")
    }

    override func drainStereo(into buffer: inout [Float]) -> Int {
        ring.drain(into: &buffer)
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        // Поток остановился сам — контроллер узнает по heartbeat и пересоберёт источник.
        NSLog("ChikiBam: SCStream остановлен с ошибкой: \(error)")
    }
}
