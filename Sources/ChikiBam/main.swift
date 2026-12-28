import AppKit
import ChikiBamCore

// Служебный режим: прототип захвата звука (шаг 11) — без UI и без NSApplication.
if TapTestCommand.isRequested(CommandLine.arguments) {
    exit(TapTestCommand.run(CommandLine.arguments))
}

// Служебный режим: реплей WAV через VAD (шаг 12) — без UI и без железа.
if let exitCode = VadTestCommand.runIfRequested(CommandLine.arguments) {
    exit(exitCode)
}

// Служебный режим: Live-пайплайн (audio capture → VAD) на N секунд (шаг 13).
if let exitCode = LiveTestCommand.runIfRequested(CommandLine.arguments) {
    exit(exitCode)
}

/// Состояние асинхронной CLI-команды для синхронного ожидания на главном потоке.
@MainActor
private final class AsyncCLIState {
    var exitCode: Int32?
    var finished = false
}

/// Запустить асинхронный служебный режим и дождаться его, прокачивая главный
/// run loop (он разгружает главную очередь, без которой не выполняются
/// `@MainActor`-задачи и `DispatchQueue.main.async`).
@MainActor
private func runAsyncCLI(_ commands: [@MainActor () async -> Int32?]) -> Int32? {
    for command in commands {
        let state = AsyncCLIState()
        Task { @MainActor in
            state.exitCode = await command()
            state.finished = true
            CFRunLoopStop(CFRunLoopGetMain())
        }
        while !state.finished {
            _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
        }
        if let code = state.exitCode {
            return code
        }
    }
    return nil
}

// Асинхронные служебные режимы: сеть (шаг 17), LiveEngine (18), вопрос (21),
// каркас оверлея (22), лента (23), вкладки (24), чаты (25), настройки (26),
// подсказка/шторки/тост (27).
//
// ВАЖНО: вызывать их через `await` в top-level нельзя. Тогда main становится
// async-main, и `NSApplication.run()` перестаёт разгружать главную очередь:
// молча перестают работать все `Task { @MainActor … }` и `DispatchQueue.main.async`
// (глобальные хоткеи, стрим ответов, автоскрытие уведомлений).
let asyncCLICommands: [@MainActor () async -> Int32?] = [
    { await NetTestCommand.runIfRequested(CommandLine.arguments) },
    { await LiveEngineTestCommand.runIfRequested(CommandLine.arguments) },
    { await AskTestCommand.runIfRequested(CommandLine.arguments) },
    { await PanelTestCommand.runIfRequested(CommandLine.arguments) },
    { await ConversationTestCommand.runIfRequested(CommandLine.arguments) },
    { await StageTestCommand.runIfRequested(CommandLine.arguments) },
    { await SidebarTestCommand.runIfRequested(CommandLine.arguments) },
    { await SettingsTestCommand.runIfRequested(CommandLine.arguments) },
    { await SheetTestCommand.runIfRequested(CommandLine.arguments) }
]

if let exitCode = runAsyncCLI(asyncCLICommands) {
    exit(exitCode)
}

let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
