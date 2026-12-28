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

// Служебный режим: сетевые клиенты — ключи, распознавание, чат, гейт (шаг 17).
if let exitCode = await NetTestCommand.runIfRequested(CommandLine.arguments) {
    exit(exitCode)
}

// Служебный режим: реплей WAV через LiveEngine (шаг 18).
if let exitCode = await LiveEngineTestCommand.runIfRequested(CommandLine.arguments) {
    exit(exitCode)
}

// Служебный режим: вопрос без UI — чат и память должны попасть в chats.json (шаг 21).
if let exitCode = await AskTestCommand.runIfRequested(CommandLine.arguments) {
    exit(exitCode)
}

// Служебный режим: каркас оверлея (шапка + InputBar) без запуска приложения (шаг 22).
if let exitCode = await PanelTestCommand.runIfRequested(CommandLine.arguments) {
    exit(exitCode)
}

// Служебный режим: лента транскрипта на TextKit 2 (шаг 23).
if let exitCode = await ConversationTestCommand.runIfRequested(CommandLine.arguments) {
    exit(exitCode)
}

// Служебный режим: вкладки Talk/Solution и панель решения (шаг 24).
if let exitCode = await StageTestCommand.runIfRequested(CommandLine.arguments) {
    exit(exitCode)
}

// Служебный режим: список чатов (шаг 25).
if let exitCode = await SidebarTestCommand.runIfRequested(CommandLine.arguments) {
    exit(exitCode)
}

// Служебный режим: окно настроек, тема и размер шрифта (шаг 26).
if let exitCode = await SettingsTestCommand.runIfRequested(CommandLine.arguments) {
    exit(exitCode)
}

// Служебный режим: подсказка, окна контекста/вопросов и тост (шаг 27).
if let exitCode = await SheetTestCommand.runIfRequested(CommandLine.arguments) {
    exit(exitCode)
}

let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
