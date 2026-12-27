import Foundation

/// Источник PCM 16 kHz mono Int16 для VAD / Live.
/// Реализации: `TapAudioSource` (Core Audio tap), `SCStreamAudioSource` (фолбэк), `FileAudioSource` (реплей WAV).
@MainActor
public protocol AudioSource: AnyObject {
    var sampleRate: Int { get }
    var isRunning: Bool { get }

    /// Время последнего аппаратного колбэка (heartbeat для health-check); `nil` — ещё не было.
    var lastCallbackAt: Date? { get }

    /// Запустить поток. Чанки (обычно 50 мс; пустой массив — тишина / нет данных,
    /// как у tap, который не вызывает IOProc при отсутствии звука) отдаются через `onChunk` на главном потоке.
    func start(onChunk: @escaping @MainActor ([Int16]) -> Void) async throws
    func stop()
}
