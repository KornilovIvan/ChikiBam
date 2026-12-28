import Foundation
import ChikiBamCore

/// Сборка боевой связки `AppController` + `ChatsController` + `LiveAudioSession`
/// (используется `AppDelegate` и `--ask-test`).
@MainActor
enum AppWiring {
    struct Result {
        let controller: AppController
        let chats: ChatsController
        let audio: LiveAudioSession
    }

    static func make(screenshotService: ScreenshotService, log: AppLog = .shared) -> Result {
        let keyStore = APIKeyStoreFactory.make()
        let settingsStore = SettingsStore(keyStore: keyStore)
        let chatsStore = ChatsStore(contextLimit: { settingsStore.load().contextLimit })
        let whisper = WhisperClient(log: { log.write($0) })
        let chat = ChatClient(log: { log.write($0) })

        let deps = AppDependencies(
            loadSettings: { settingsStore.load() },
            transcribe: { wav, settings in
                try await whisper.transcribe(wav: wav, settings: settings)
            },
            complete: { messages, settings, maxTokens, timeout in
                try await chat.complete(
                    messages: messages,
                    settings: settings,
                    maxTokens: maxTokens,
                    timeout: timeout.map { .milliseconds(Int($0 * 1000)) }
                )
            },
            answerStream: { content, settings, kind, dialogue in
                chat.stream(content: content, settings: settings, kind: kind, dialogue: dialogue)
            },
            captureScreen: {
                do {
                    let shot = try await screenshotService.captureForQuestion()
                    log.write(
                        "screen: captured on request \(shot.pixelWidth)×\(shot.pixelHeight) \(shot.sourceDescription), \(shot.jpegData.count) bytes"
                    )
                    return "data:image/jpeg;base64," + shot.jpegData.base64EncodedString()
                } catch {
                    log.write("screen: capture failed: \(error)")
                    return nil
                }
            },
            now: { Date().timeIntervalSince1970 },
            log: { log.write($0) }
        )

        let chats = ChatsController(store: chatsStore)
        let controller = AppController(dependencies: deps, chats: chats)
        let audio = LiveAudioSession(engine: controller.liveEngine, log: log)
        controller.setAudioBridge(audio)
        return Result(controller: controller, chats: chats, audio: audio)
    }
}
