import AVFoundation
import Foundation

/// Потоковый ресемплер: float32 stereo @ sampleRate → 16 kHz mono Int16.
public final class AudioResampler {
    public static let targetSampleRate: Double = 16000

    private let converter: AVAudioConverter
    private let inputFormat: AVAudioFormat
    private let outputFormat: AVAudioFormat

    public init?(sampleRate: Double, channels: Int = 2) {
        guard sampleRate > 0, channels > 0,
              let input = AVAudioFormat(
                  commonFormat: .pcmFormatFloat32,
                  sampleRate: sampleRate,
                  channels: AVAudioChannelCount(channels),
                  interleaved: true
              ),
              let output = AVAudioFormat(
                  commonFormat: .pcmFormatInt16,
                  sampleRate: Self.targetSampleRate,
                  channels: 1,
                  interleaved: false
              ),
              let converter = AVAudioConverter(from: input, to: output) else {
            return nil
        }
        self.inputFormat = input
        self.outputFormat = output
        self.converter = converter
    }

    /// Конвертирует interleaved float-сэмплы произвольной длины; конвертер хранит состояние между вызовами.
    public func convert(interleaved: [Float]) -> [Int16] {
        let channels = Int(inputFormat.channelCount)
        let frames = interleaved.count / channels
        guard frames > 0,
              let inputBuffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(frames)) else {
            return []
        }

        inputBuffer.frameLength = AVAudioFrameCount(frames)
        interleaved.withUnsafeBufferPointer { source in
            guard let base = source.baseAddress, let destination = inputBuffer.floatChannelData?[0] else { return }
            destination.update(from: base, count: frames * channels)
        }

        let ratio = outputFormat.sampleRate / inputFormat.sampleRate
        let capacity = AVAudioFrameCount(Double(frames) * ratio) + 512
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else {
            return []
        }

        var conversionError: NSError?
        var inputProvided = false
        let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
            if inputProvided {
                outStatus.pointee = .noDataNow
                return nil
            }
            inputProvided = true
            outStatus.pointee = .haveData
            return inputBuffer
        }

        guard status != .error, let channel = outputBuffer.int16ChannelData?[0] else { return [] }
        let count = Int(outputBuffer.frameLength)
        guard count > 0 else { return [] }
        return Array(UnsafeBufferPointer(start: channel, count: count))
    }
}
