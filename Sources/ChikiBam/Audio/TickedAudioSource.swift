import CoreAudio
import Foundation
import ChikiBamCore

/// Общая часть «тиковых» аудио-источников (`TapAudioSource`, `SCStreamAudioSource`):
/// 50-мс тик выдачи моно-чанков из накопленного стерео-PCM и сброс состояния.
/// Наследники дают `start(onChunk:)`, `lastCallbackAt` и переопределяют
/// `stopSource()` / `drainStereo(into:)`.
@MainActor
class TickedAudioSource: NSObject {
    let sampleRate = 16000
    var isRunning = false

    var resampler: AudioResampler?
    var onChunk: (@MainActor ([Int16]) -> Void)?
    var stereo: [Float] = []
    private var timer: Timer?

    /// Запустить тик выдачи (50 мс).
    func startTicking() {
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.drainTick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Остановить источник: общий сброс состояния + `stopSource()` наследника.
    func stop() {
        timer?.invalidate()
        timer = nil
        isRunning = false
        onChunk = nil
        resampler = nil
        stereo.removeAll()
        stopSource()
    }

    /// Остановить низкоуровневый источник / освободить ресурсы.
    func stopSource() {}

    /// Забрать накопленный PCM из источника (стерео, interleaved float).
    func drainStereo(into buffer: inout [Float]) -> Int { 0 }

    private func drainTick() {
        let drained = drainStereo(into: &stereo)
        let mono: [Int16]
        if drained > 0, let resampler {
            mono = resampler.convert(interleaved: stereo)
        } else {
            mono = []
        }
        onChunk?(mono)
    }
}

/// Записать non-interleaved буферы (по каналу на буфер) в кольцо через
/// preallocated `scratch`. Возвращает число записанных сэмплов (0 — нечего писать).
@discardableResult
func writeNonInterleavedBuffers(
    _ buffers: UnsafeMutableAudioBufferListPointer,
    scratch: UnsafeMutablePointer<Float>,
    scratchCapacity: Int,
    ring: AudioRingBuffer
) -> Int {
    let channels = buffers.count
    guard channels > 0 else { return 0 }
    let frames = Int(buffers[0].mDataByteSize) / MemoryLayout<Float>.size
    let framesToWrite = min(frames, scratchCapacity / channels)
    guard framesToWrite > 0 else { return 0 }
    for channel in 0..<channels {
        guard let data = buffers[channel].mData else { return 0 }
        let source = data.assumingMemoryBound(to: Float.self)
        for frame in 0..<framesToWrite {
            scratch[frame * channels + channel] = source[frame]
        }
    }
    ring.tryWrite(scratch, count: framesToWrite * channels)
    return framesToWrite * channels
}
