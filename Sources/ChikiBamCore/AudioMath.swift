import Foundation

/// Простейшая аудио-математика: RMS, пик, downmix.
public enum AudioMath {
    /// RMS амплитуда флоат-сэмплов (0…1).
    public static func rms(_ samples: UnsafeBufferPointer<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for sample in samples {
            sum += sample * sample
        }
        return (sum / Float(samples.count)).squareRoot()
    }

    public static func rms(_ samples: [Float]) -> Float {
        samples.withUnsafeBufferPointer { rms($0) }
    }

    /// RMS 16-битных сэмплов (0…1); та же шкала, что у `VadSegmenter.level`.
    public static func rms(int16 samples: [Int16]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for sample in samples {
            let value = Float(sample) / 32768
            sum += value * value
        }
        return (sum / Float(samples.count)).squareRoot()
    }

    /// Максимальная абсолютная амплитуда.
    public static func peak(_ samples: [Float]) -> Float {
        var result: Float = 0
        for sample in samples {
            let magnitude = abs(sample)
            if magnitude > result { result = magnitude }
        }
        return result
    }

    /// Стерео (interleaved) → моно: (L + R) / 2.
    public static func downmixStereo(_ interleaved: [Float]) -> [Float] {
        let frames = interleaved.count / 2
        var mono = [Float](repeating: 0, count: frames)
        for i in 0..<frames {
            mono[i] = (interleaved[2 * i] + interleaved[2 * i + 1]) / 2
        }
        return mono
    }
}
