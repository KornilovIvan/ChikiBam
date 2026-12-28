import Foundation
import Testing
@testable import ChikiBamCore

@Suite("Wav helpers")
struct WavHelpersTests {

    @Test("Тихий WAV: заголовок 16 кГц / 16 бит / mono")
    func silentWavHeader() {
        let data = Wav.silent(seconds: 0.4, sampleRate: 16000)
        #expect(Wav.isWav(data))
        #expect(data.subdata(in: 8..<12) == Data("WAVE".utf8))
        #expect(readLE(UInt16.self, data, 20) == 1)  // PCM
        #expect(readLE(UInt16.self, data, 22) == 1)  // mono
        #expect(readLE(UInt32.self, data, 24) == 16000)
        #expect(readLE(UInt16.self, data, 34) == 16)  // bits

        let samples = Int((16000.0 * 0.4).rounded())
        #expect(data.count == 44 + samples * 2)
        #expect(readLE(UInt32.self, data, 40) == UInt32(samples * 2))
    }

    @Test("Тихий WAV разбирается своим же decode")
    func silentWavDecodes() throws {
        let data = Wav.silent(seconds: 0.1, sampleRate: 16000)
        let decoded = try #require(Wav.decode(data))
        #expect(decoded.sampleRate == 16000)
        #expect(decoded.channels == 1)
        #expect(decoded.samples.count == 1600)
        #expect(decoded.samples.allSatisfy { $0 == 0 })
    }

    @Test("Не-WAV отвергается")
    func rejectsNonWav() {
        #expect(Wav.isWav(Data("webm".utf8)) == false)
        #expect(Wav.isWav(Data()) == false)
        #expect(Wav.isWav(Data("RIFF".utf8)) == true)
    }

    private func readLE<T: FixedWidthInteger>(_ type: T.Type, _ data: Data, _ offset: Int) -> T {
        data.withUnsafeBytes { raw in
            T(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: T.self))
        }
    }
}
