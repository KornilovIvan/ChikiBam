import Foundation
import ChikiBamCore

/// Служебный режим: реплей WAV (16 кГц mono) через `VadSegmenter` → `LiveEngine`
/// с реальными Whisper/Chat (шаг 18). Без UI: `ChikiBam --live-engine-test <file.wav>`.
@MainActor
enum LiveEngineTestCommand {
    static func runIfRequested(_ arguments: [String]) async -> Int32? {
        guard let index = arguments.firstIndex(of: "--live-engine-test"), index + 1 < arguments.count else {
            return nil
        }
        let path = arguments[index + 1]
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let source = FileAudioSource(wavData: data) else {
            print("live-engine-test: WAV must be 16 kHz mono Int16")
            return 1
        }

        let log = AppLog.shared
        let settings = SettingsStore(keyStore: APIKeyStoreFactory.make()).load()
        let whisper = WhisperClient(log: { log.write($0) })
        let chat = ChatClient(log: { log.write($0) })

        let deps = LiveDependencies(
            transcribe: { wav in
                try await whisper.transcribe(wav: wav, settings: settings)
            },
            gate: { line, before in
                let reply = try await chat.complete(
                    messages: ChatRequest.gateMessages(line: line, before: before),
                    settings: settings,
                    maxTokens: 600,
                    timeout: .milliseconds(3500)
                )
                return ChatRequest.parseGateReply(reply)
            },
            summarize: { prior, turns in
                try await chat.complete(
                    messages: ChatRequest.summarizeMessages(summary: prior, turns: turns),
                    settings: settings,
                    maxTokens: 1500
                )
            },
            answerStream: { prompt in
                chat.stream(content: .text(prompt), settings: settings, dialogue: true)
            },
            context: { "" },
            contextLimit: { settings.contextLimit }
        )

        let engine = LiveEngine(dependencies: deps)
        var pendingAnswers = 0
        engine.onEvent = { event in
            switch event {
            case .diag(let text):
                print("diag: \(text)")
                log.write(text)
            case .error(let text):
                print("error: \(text)")
            case .transcribing:
                break
            case .held(let question, let waits):
                print("held (waits=\(waits)): \(question)")
            case .heldCleared:
                print("held cleared")
            case .skipped(let question, let reason):
                print("skipped: \(question) [\(reason)]")
            case .answerStarted(let id, let question, _):
                pendingAnswers += 1
                print("answer #\(id) for: \(question)")
            case .answerDelta:
                break
            case .answerStatus(let id, let text):
                print("status #\(id): \(text)")
            case .answerDone(let id, _, let text, let parts):
                pendingAnswers -= 1
                print("answer #\(id) done: \(text.count) chars (say=\(parts.say.count), solution=\(parts.solution.count))")
                print(text)
                if !parts.solution.isEmpty {
                    print("--- solution ---")
                    print(parts.solution)
                }
            case .answerFailed(let id, _, let message):
                pendingAnswers -= 1
                print("answer #\(id) failed: \(message)")
            case .memoryChanged(let memory):
                print("memory: turns=\(memory.turns.count), summary=\(memory.summary.count) chars")
            }
        }

        let segmenter = VadSegmenter()
        var segmentCount = 0
        func step(_ chunk: [Int16]) {
            if let segment = segmenter.processTick(chunk) {
                segmentCount += 1
                let wav = Wav.encode(samples: segment.pcm, sampleRate: 16000)
                print(String(
                    format: "segment #%d %.1fs speech=%dms forced=%@ → enqueue",
                    segmentCount,
                    Double(segment.durationMs) / 1000,
                    segment.speechMs,
                    segment.forced ? "yes" : "no"
                ))
                engine.enqueue(wav: wav, force: segment.forced)
            }
            engine.tick(anyVoice: segmenter.speaking)
        }

        while let chunk = source.nextChunk() {
            step(chunk)
            await Task.yield()
        }

        // Реальная тишина 8 с (100 мс × 80): закрывает сегменты и hold-окно.
        let silence = [Int16](repeating: 0, count: 800)
        for _ in 0..<80 {
            step(silence)
            try? await Task.sleep(for: .milliseconds(100))
        }

        // Ждём, пока доиграют ответы.
        var waited = 0
        while (engine.isProcessing || engine.heldQuestion != nil || pendingAnswers > 0) && waited < 600 {
            step(silence)
            try? await Task.sleep(for: .milliseconds(100))
            waited += 1
        }

        print("live-engine-test: segments=\(segmentCount), processing=\(engine.isProcessing), pendingAnswers=\(pendingAnswers), memoryTurns=\(engine.currentMemory.turns.count)")
        return 0
    }
}
