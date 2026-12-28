import Foundation
import ChikiBamCore

/// Служебный режим шага 21: вопрос без UI с реальными клиентами, чат и память
/// должны оказаться в `chats.json`. `ChikiBam --ask-test "What is TCP?"`
@MainActor
enum AskTestCommand {
    static func runIfRequested(_ arguments: [String]) async -> Int32? {
        guard let index = arguments.firstIndex(of: "--ask-test"), index + 1 < arguments.count else {
            return nil
        }
        let question = arguments[index + 1]

        let wiring = AppWiring.make(screenshotService: ScreenshotService())
        let controller = wiring.controller
        controller.loadChats()
        let before = controller.chats.activeChat

        controller.askTyped(question)
        var waited = 0
        while (controller.isBusy || controller.queuedCount > 0) && waited < 900 {
            try? await Task.sleep(for: .milliseconds(100))
            waited += 1
        }
        controller.flush()

        let chat = controller.chats.activeChat
        let lastBot = controller.model.items.reversed().compactMap { item -> BotAnswer? in
            if case .bot(let answer) = item { return answer }
            return nil
        }.first

        print("ask-test: busy=\(controller.isBusy) queued=\(controller.queuedCount) waited=\(waited / 10)s")
        print("ask-test: chat id=\(chat.id) title=\(chat.title) messages=\(chat.messages.count) turns=\(chat.turns.count)")
        print("ask-test: answer state=\(lastBot?.state.rawValue ?? "none") chars=\(lastBot?.raw.count ?? 0)")
        if let lastBot, !lastBot.raw.isEmpty {
            print(lastBot.raw)
        }

        let reloaded = ChatsStore().load()
        let saved = reloaded.chats.first { $0.id == chat.id }
        let savedMessages = saved?.messages.count ?? 0
        let savedOK = savedMessages == chat.messages.count && savedMessages > 0
        let moved = chat.id != before.id || chat.messages.count > before.messages.count
        print("ask-test: chats.json has chat=\(savedOK) activeId=\(reloaded.activeId == chat.id) chats=\(reloaded.chats.count)")
        print("ask-test: chat changed=\(moved)")

        return (lastBot?.state == .done && savedOK && moved) ? 0 : 1
    }
}
