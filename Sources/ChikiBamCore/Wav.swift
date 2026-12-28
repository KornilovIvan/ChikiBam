import Foundation

/// WAV 16-бит PCM: кодирование и разбор (сегменты Live, прототип захвата звука).
public enum Wav {
    public struct Decoded: Equatable, Sendable {
        public var samples: [Int16]
        public var sampleRate: UInt32
        public var channels: UInt16

        public init(samples: [Int16], sampleRate: UInt32, channels: UInt16) {
            self.samples = samples
            self.sampleRate = sampleRate
            self.channels = channels
        }
    }

    /// RIFF/WAVE + 16-битные сэмплы (interleaved).
    public static func encode(samples: [Int16], sampleRate: UInt32, channels: UInt16 = 1) -> Data {
        let dataSize = UInt32(samples.count * MemoryLayout<Int16>.size)
        let byteRate = sampleRate * UInt32(channels) * 2
        let blockAlign = UInt16(channels * 2)

        var data = Data(capacity: 44 + Int(dataSize))
        data.append(contentsOf: Array("RIFF".utf8))
        data.appendLE(UInt32(36 + dataSize))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        data.appendLE(UInt32(16)) // размер fmt-чанка
        data.appendLE(UInt16(1)) // PCM
        data.appendLE(channels)
        data.appendLE(sampleRate)
        data.appendLE(byteRate)
        data.appendLE(blockAlign)
        data.appendLE(UInt16(16)) // bits per sample
        data.append(contentsOf: Array("data".utf8))
        data.appendLE(dataSize)
        data.append(samples.withUnsafeBufferPointer { Data(buffer: $0) })
        return data
    }

    /// Тишина заданной длительности (16 кГц / 16 бит / mono по умолчанию) —
    /// заготовка для проверки ключей (`KeyProbe`, шаг 17).
    public static func silent(seconds: Double = 0.4, sampleRate: UInt32 = 16000) -> Data {
        let count = max(1, Int((Double(sampleRate) * seconds).rounded()))
        return encode(samples: [Int16](repeating: 0, count: count), sampleRate: sampleRate, channels: 1)
    }

    /// Начинается ли data с WAV-заголовка (`RIFF`).
    public static func isWav(_ data: Data) -> Bool {
        data.count >= 4 && data.subdata(in: 0..<4) == Data("RIFF".utf8)
    }

    /// Разбор WAV (PCM 16 бит, 1+ каналов). `nil` для прочих форматов и битых файлов.
    public static func decode(_ data: Data) -> Decoded? {
        guard data.count >= 44,
              data.subdata(in: 0..<4) == Data("RIFF".utf8),
              data.subdata(in: 8..<12) == Data("WAVE".utf8) else {
            return nil
        }

        var offset = 12
        var audioFormat: UInt16 = 0
        var channels: UInt16 = 0
        var sampleRate: UInt32 = 0
        var bits: UInt16 = 0
        var audioData: Data?

        while offset + 8 <= data.count {
            let id = data.subdata(in: offset..<offset + 4)
            let size = Int(data.readLE(UInt32.self, at: offset + 4))
            let bodyStart = offset + 8
            let bodyEnd = min(bodyStart + size, data.count)

            if id == Data("fmt ".utf8), bodyEnd - bodyStart >= 16 {
                audioFormat = data.readLE(UInt16.self, at: bodyStart)
                channels = data.readLE(UInt16.self, at: bodyStart + 2)
                sampleRate = data.readLE(UInt32.self, at: bodyStart + 4)
                bits = data.readLE(UInt16.self, at: bodyStart + 14)
            } else if id == Data("data".utf8) {
                audioData = data.subdata(in: bodyStart..<bodyEnd)
                break
            }
            offset = bodyStart + size + (size % 2)
        }

        guard audioFormat == 1, bits == 16, channels >= 1, sampleRate > 0, let audioData else {
            return nil
        }

        let count = audioData.count / 2
        var samples = [Int16](repeating: 0, count: count)
        audioData.withUnsafeBytes { raw in
            for i in 0..<count {
                let low = UInt16(raw[i * 2])
                let high = UInt16(raw[i * 2 + 1])
                samples[i] = Int16(bitPattern: low | (high << 8))
            }
        }
        return Decoded(samples: samples, sampleRate: sampleRate, channels: channels)
    }
}

private extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        let little = value.littleEndian
        Swift.withUnsafeBytes(of: little) { append(contentsOf: $0) }
    }

    func readLE<T: FixedWidthInteger>(_ type: T.Type, at offset: Int) -> T {
        withUnsafeBytes { raw in
            T(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: T.self))
        }
    }
}
