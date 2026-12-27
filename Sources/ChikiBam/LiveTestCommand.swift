import Foundation
import ChikiBamCore

/// Служебный режим: Live-пайплайн (AudioCaptureController → VAD) на N секунд, без UI.
/// `ChikiBam --live-test <секунд>` — пишет сегменты и события переподключения в `chikibam.log`.
@MainActor
enum LiveTestCommand {
    static func runIfRequested(_ arguments: [String]) -> Int32? {
        guard let index = arguments.firstIndex(of: "--live-test"),
              index + 1 < arguments.count,
              let seconds = Double(arguments[index + 1]) else {
            return nil
        }

        let log = AppLog.shared
        let segmenter = VadSegmenter()
        var segments = 0
        var chunkCount = 0
        var nonEmpty = 0
        var maxLevel: Float = 0

        let controller = AudioCaptureController { chunk in
            chunkCount += 1
            if !chunk.isEmpty {
                nonEmpty += 1
                let level = AudioMath.rms(chunk.map { Float($0) / 32768 })
                if level > maxLevel { maxLevel = level }
            }
            if let segment = segmenter.processTick(chunk) {
                segments += 1
                log.write(String(
                    format: "live: segment %.1fs speech=%dms peak=%.3f → sent",
                    Double(segment.durationMs) / 1000,
                    segment.speechMs,
                    segment.peak
                ))
            }
        }
        controller.start()

        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        controller.stop()

        print("live-test: \(Int(seconds))s done, segments=\(segments), chunks=\(chunkCount), nonEmpty=\(nonEmpty), maxLevel=\(String(format: "%.4f", maxLevel))")
        return 0
    }
}
