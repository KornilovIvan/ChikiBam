import Foundation
import ChikiBamCore

/// Служебный режим «прототип захвата звука» (шаг 11) — без UI:
/// `ChikiBam --tap-test <секунд> [--out <файл>]`
/// Захватывает системный звук через Core Audio tap и пишет WAV 16 kHz / 16 бит / mono.
enum TapTestCommand {
    static func isRequested(_ arguments: [String]) -> Bool {
        arguments.contains("--tap-test")
    }

    static func run(_ arguments: [String]) -> Int32 {
        let log = AppLog.shared

        var seconds: Double = 30
        if let index = arguments.firstIndex(of: "--tap-test"),
           index + 1 < arguments.count,
           let value = Double(arguments[index + 1]) {
            seconds = max(1, min(600, value))
        }
        var outputPath: String?
        if let index = arguments.firstIndex(of: "--out"), index + 1 < arguments.count {
            outputPath = arguments[index + 1]
        }

        let capture = TapAudioCapture(log: log)
        do {
            try capture.start()
        } catch {
            log.write("tap-test: start failed: \(error)")
            print("tap-test: start failed: \(error)")
            return 1
        }
        defer { capture.stop() }

        let sampleRate = capture.format.mSampleRate > 0 ? capture.format.mSampleRate : 48000
        guard let resampler = AudioResampler(sampleRate: sampleRate) else {
            log.write("tap-test: resampler init failed (sampleRate=\(sampleRate))")
            print("tap-test: resampler init failed")
            return 1
        }

        var stereo: [Float] = []
        var mono: [Int16] = []
        var peakOverall: Float = 0
        var rmsSquares = 0.0
        var rmsChunks = 0

        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
            let drained = capture.drain(into: &stereo)
            guard drained > 0 else { continue }

            let level = AudioMath.rms(stereo)
            peakOverall = max(peakOverall, AudioMath.peak(stereo))
            rmsSquares += Double(level * level)
            rmsChunks += 1
            mono += resampler.convert(interleaved: stereo)
        }

        let duration = Double(mono.count) / AudioResampler.targetSampleRate
        let averageRMS = rmsChunks > 0 ? (rmsSquares / Double(rmsChunks)).squareRoot() : 0

        if let outputPath {
            let data = Wav.encode(samples: mono, sampleRate: UInt32(AudioResampler.targetSampleRate), channels: 1)
            do {
                try data.write(to: URL(fileURLWithPath: outputPath))
            } catch {
                log.write("tap-test: write failed: \(error)")
                print("tap-test: write failed: \(error)")
                return 1
            }
            print(String(
                format: "tap-test: wrote %@ duration=%.1fs samples=%d bytes=%d",
                outputPath, duration, mono.count, data.count
            ))
            log.write(String(
                format: "tap-test: wrote %@ (%.1fs, %d samples, %d bytes)",
                outputPath, duration, mono.count, data.count
            ))
        }

        let summary = String(
            format: "tap-test: stats duration=%.1fs rms=%.4f peak=%.3f overruns=%llu callbacks=%llu",
            duration, averageRMS, peakOverall, capture.overruns, capture.callbackCount
        )
        print(summary)
        log.write(summary)
        return 0
    }
}
