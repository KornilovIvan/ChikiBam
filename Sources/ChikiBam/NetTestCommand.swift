import Foundation
import ChikiBamCore

/// Служебные режимы сетевых клиентов (шаг 17) — без UI и без NSApplication:
/// `--keys-check`, `--transcribe-test <wav>`, `--chat-test "<вопрос>" [--dialog]`,
/// `--gate-test "<реплика>"`.
enum NetTestCommand {
    static func runIfRequested(_ arguments: [String]) async -> Int32? {
        if arguments.contains("--keys-check") {
            return await keysCheck()
        }
        if let value = argument(after: "--transcribe-test", in: arguments) {
            return await transcribe(path: value)
        }
        if let value = argument(after: "--chat-test", in: arguments) {
            return await chat(prompt: value, dialogue: arguments.contains("--dialog"))
        }
        if let value = argument(after: "--gate-test", in: arguments) {
            return await gate(line: value)
        }
        return nil
    }

    private static func argument(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else {
            return nil
        }
        return arguments[index + 1]
    }

    private static func currentSettings() -> AppSettings {
        SettingsStore(keyStore: APIKeyStoreFactory.make()).load()
    }

    private static func keysCheck() async -> Int32 {
        let probe = KeyProbe(log: { AppLog.shared.write($0) })
        let lines = await probe.checkAll(settings: currentSettings())
        for line in lines {
            print("keys: \(line.label): \(line.ok ? "OK" : "FAIL"): \(line.message)")
        }
        return lines.allSatisfy(\.ok) ? 0 : 1
    }

    private static func transcribe(path: String) async -> Int32 {
        guard let wav = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            print("transcribe failed: cannot read \(path)")
            return 1
        }
        let client = WhisperClient(log: { AppLog.shared.write($0) })
        do {
            let text = try await client.transcribe(wav: wav, settings: currentSettings())
            print("transcribe: \(text.trimmed.count) chars: \(text)")
            return 0
        } catch let error as WhisperError {
            print("transcribe failed: \(error.message)")
            return 1
        } catch {
            print("transcribe failed: \(error)")
            return 1
        }
    }

    private static func chat(prompt: String, dialogue: Bool) async -> Int32 {
        let client = ChatClient(log: { AppLog.shared.write($0) })
        let stats = StreamStats()
        do {
            let answer = try await client.answer(
                content: .text(prompt),
                settings: currentSettings(),
                dialogue: dialogue,
                onEvent: { event in
                    switch event {
                    case .delta:
                        stats.addDelta()
                    case .status(let text):
                        stats.addStatus()
                        print("status: \(text)")
                    }
                }
            )
            let counts = stats.snapshot()
            print("chat-test: \(answer.count) chars, chunks=\(counts.chunks), statuses=\(counts.statuses)")
            print(answer)
            return 0
        } catch let error as ChatError {
            print("chat-test failed: \(error.message)")
            return 1
        } catch {
            print("chat-test failed: \(error)")
            return 1
        }
    }

    private static func gate(line: String) async -> Int32 {
        let client = ChatClient(log: { AppLog.shared.write($0) })
        do {
            let reply = try await client.complete(
                messages: ChatRequest.gateMessages(line: line),
                settings: currentSettings(),
                maxTokens: 600,
                timeout: .milliseconds(3500)
            )
            print("gate-test: \(ChatRequest.parseGateReply(reply).rawValue) (raw: \(reply))")
            return 0
        } catch let error as ChatError {
            print("gate-test failed: \(error.message)")
            return 1
        } catch {
            print("gate-test failed: \(error)")
            return 1
        }
    }
}

/// Счётчики событий стрима для CLI-вывода (колбэк может зваться из другой задачи).
private final class StreamStats: @unchecked Sendable {
    private let lock = NSLock()
    private var chunks = 0
    private var statuses = 0

    func addDelta() {
        lock.lock()
        chunks += 1
        lock.unlock()
    }

    func addStatus() {
        lock.lock()
        statuses += 1
        lock.unlock()
    }

    func snapshot() -> (chunks: Int, statuses: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (chunks, statuses)
    }
}
