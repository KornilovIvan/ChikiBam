import Foundation
import Testing
@testable import ChikiBamCore

@Suite("Wav")
struct WavTests {

    @Test func encodeThenDecodeRoundTrip() {
        let samples: [Int16] = [0, 1, -1, 32767, -32768, 1234, -4321]
        let data = Wav.encode(samples: samples, sampleRate: 16000, channels: 1)

        let decoded = Wav.decode(data)
        #expect(decoded?.samples == samples)
        #expect(decoded?.sampleRate == 16000)
        #expect(decoded?.channels == 1)
    }

    @Test func headerFields() {
        let data = Wav.encode(samples: [Int16](repeating: 0, count: 16000), sampleRate: 16000, channels: 1)

        #expect(data.subdata(in: 0..<4) == Data("RIFF".utf8))
        #expect(data.subdata(in: 8..<12) == Data("WAVE".utf8))
        #expect(data.count == 44 + 32000)
        // sampleRate — little-endian UInt32 на смещении 24.
        let rate = data.subdata(in: 24..<28).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        #expect(UInt32(littleEndian: rate) == 16000)
        // data-чанк: 16000 сэмплов * 2 байта = 32000.
        let size = data.subdata(in: 40..<44).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        #expect(UInt32(littleEndian: size) == 32000)
    }

    @Test func decodeRejectsGarbage() {
        #expect(Wav.decode(Data()) == nil)
        #expect(Wav.decode(Data("not a wav file at all, definitely".utf8)) == nil)
        #expect(Wav.isWav(Data("webm".utf8)) == false)
    }

    @Test func silentWavIs16kMonoPcm() throws {
        let data = Wav.silent(seconds: 0.1, sampleRate: 16000)
        #expect(Wav.isWav(data))
        #expect(data.subdata(in: 20..<22) == Data([1, 0]))   // PCM
        #expect(data.subdata(in: 22..<24) == Data([1, 0]))   // mono

        let decoded = try #require(Wav.decode(data))
        #expect(decoded.sampleRate == 16000)
        #expect(decoded.channels == 1)
        #expect(decoded.samples.count == 1600)
        #expect(decoded.samples.allSatisfy { $0 == 0 })
    }
}

@Suite("AudioMath")
struct AudioMathTests {

    @Test func rmsOfSilenceAndConstant() {
        #expect(AudioMath.rms([Float](repeating: 0, count: 100)) == 0)
        #expect(abs(AudioMath.rms([Float](repeating: 0.5, count: 100)) - 0.5) < 1e-6)
    }

    @Test func rmsOfSine() {
        let samples = (0..<4800).map { Float(0.5 * sin(2 * Double.pi * 440 * Double($0) / 48000)) }
        // RMS синуса амплитуды 0.5 ≈ 0.3536.
        #expect(abs(AudioMath.rms(samples) - 0.3536) < 0.01)
    }

    @Test func peakFindsMaximumMagnitude() {
        #expect(AudioMath.peak([0.1, -0.7, 0.3]) == 0.7)
        #expect(AudioMath.peak([]) == 0)
    }
}

@Suite("AudioRingBuffer")
struct AudioRingBufferTests {

    @Test func writeThenDrain() {
        let ring = AudioRingBuffer(capacity: 16)
        #expect(ring.tryWrite([1, 2, 3, 4]) == 4)

        var out: [Float] = []
        #expect(ring.drain(into: &out) == 4)
        #expect(out == [1, 2, 3, 4])
        #expect(ring.drain(into: &out) == 0)
        #expect(out.isEmpty)
    }

    @Test func wrapsAroundCapacity() {
        let ring = AudioRingBuffer(capacity: 8)
        #expect(ring.tryWrite([1, 2, 3, 4, 5, 6]) == 6)

        var out: [Float] = []
        #expect(ring.drain(into: &out) == 6)
        #expect(out == [1, 2, 3, 4, 5, 6])

        // Запись через границу кольца.
        #expect(ring.tryWrite([7, 8, 9, 10, 11, 12]) == 6)
        #expect(ring.drain(into: &out) == 6)
        #expect(out == [7, 8, 9, 10, 11, 12])
    }

    @Test func overrunsWhenFull() {
        let ring = AudioRingBuffer(capacity: 4)
        #expect(ring.tryWrite([1, 2, 3]) == 3)
        // Не влезает — кадр отбрасывается, счётчик растёт.
        #expect(ring.tryWrite([4, 5, 6]) == 0)
        #expect(ring.overruns == 1)

        var out: [Float] = []
        #expect(ring.drain(into: &out) == 3)
        #expect(out == [1, 2, 3])
    }

    @Test func partialRingReadAfterWrap() {
        let ring = AudioRingBuffer(capacity: 5)
        #expect(ring.tryWrite([1, 2, 3, 4]) == 4)
        var out: [Float] = []
        #expect(ring.drain(into: &out) == 4)

        // После опустошения индекс записи = 4; пишем 3 — часть через границу.
        #expect(ring.tryWrite([5, 6, 7]) == 3)
        #expect(ring.drain(into: &out) == 3)
        #expect(out == [5, 6, 7])
    }
}

@Suite("AudioResampler")
struct AudioResamplerTests {

    @Test func converts48kStereoTo16kMono() throws {
        let sampleRate = 48000.0
        let frames = Int(sampleRate) // 1 секунда
        var interleaved = [Float](repeating: 0, count: frames * 2)
        for i in 0..<frames {
            let value = Float(0.5 * sin(2 * Double.pi * 440 * Double(i) / sampleRate))
            interleaved[2 * i] = value
            interleaved[2 * i + 1] = value
        }

        let resampler = try #require(AudioResampler(sampleRate: sampleRate))

        // Подаём кусками по 50 мс, как в реальном drain.
        let chunk = Int(sampleRate * 0.05) * 2
        var output: [Int16] = []
        var index = 0
        while index < interleaved.count {
            let end = min(index + chunk, interleaved.count)
            output += resampler.convert(interleaved: Array(interleaved[index..<end]))
            index = end
        }

        // ~16000 сэмплов на выходе.
        #expect(output.count >= 15500 && output.count <= 16500)

        // RMS ≈ 0.5 / √2 ≈ 0.354.
        let floats = output.map { Float($0) / 32768 }
        #expect(abs(AudioMath.rms(floats) - 0.3536) < 0.05)
    }

    @Test func invalidSampleRateReturnsNil() {
        #expect(AudioResampler(sampleRate: 0) == nil)
    }
}
