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

let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
