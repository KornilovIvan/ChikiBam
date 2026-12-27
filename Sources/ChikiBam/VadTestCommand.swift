import Foundation
import ChikiBamCore

/// Служебный режим: реплей WAV (16 kHz mono) через `VadSegmenter` — без UI и без железа.
/// `ChikiBam --vad-test <file.wav>`
@MainActor
enum VadTestCommand {
    static func runIfRequested(_ arguments: [String]) -> Int32? {
        guard let index = arguments.firstIndex(of: "--vad-test"), index + 1 < arguments.count else {
            return nil
        }
        let path = arguments[index + 1]
        let log = AppLog.shared

        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            print("vad-test: cannot read \(path)")
            return 1
        }
        guard let source = FileAudioSource(wavData: data) else {
            print("vad-test: WAV must be 16 kHz mono Int16")
            return 1
        }

        let segmenter = VadSegmenter()
        var segments = 0

        while let chunk = source.nextChunk() {
            guard let segment = segmenter.processTick(chunk) else { continue }
            segments += 1
            let line = String(
                format: "vad-test: segment #%d duration=%.1fs speech=%dms peak=%.3f forced=%@",
                segments,
                Double(segment.durationMs) / 1000,
                segment.speechMs,
                segment.peak,
                segment.forced ? "yes" : "no"
            )
            print(line)
            log.write(line)
        }

        let summary = "vad-test: \(path) → \(segments) segment(s)"
        print(summary)
        log.write(summary)
        return 0
    }
}
