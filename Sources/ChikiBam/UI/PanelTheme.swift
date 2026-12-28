import AppKit
import ChikiBamCore

/// Палитра, шрифты и метрики оверлея (эталон: `src/styles.css`).
///
/// Две темы: `dark` («Black», значения `:root`) и `light` («White»,
/// `html[data-theme="light"]`). Сигнальные цвета (live/speech/recording/…)
/// в светлой теме не меняются — как в CSS эталона.
///
/// Шрифт эталона — Source Sans 3 (woff2, только для WebView), поэтому здесь
/// системный шрифт.
@MainActor
enum PanelTheme {
    // MARK: - Палитра

    struct Palette {
        // поверхности
        var background: NSColor
        var surface: NSColor
        var surface2: NSColor
        var surface3: NSColor
        var sunken: NSColor
        var line: NSColor
        var line2: NSColor
        // текст и акцент
        var text: NSColor
        var text2: NSColor
        var muted: NSColor
        var onFill: NSColor
        var accent: NSColor
        var accentHi: NSColor
        var accentSoft: NSColor
        // сигналы
        var listen: NSColor
        var speech: NSColor
        var transcribe: NSColor
        var amber: NSColor
        var recording: NSColor
        var meter: NSColor
        // код и семантика
        var codeBg: NSColor
        var codeFg: NSColor
        var synKeyword: NSColor
        var synString: NSColor
        var synComment: NSColor
        var synNumber: NSColor
        var synFunction: NSColor
        var danger: NSColor
        var dangerText: NSColor
        var dangerBackground: NSColor
        var selection: NSColor
    }

    private static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xff) / 255.0,
            green: CGFloat((hex >> 8) & 0xff) / 255.0,
            blue: CGFloat(hex & 0xff) / 255.0,
            alpha: alpha
        )
    }

    static let darkPalette = Palette(
        background: rgb(0x080808, 0.94),
        surface: NSColor(white: 1, alpha: 0.04),
        surface2: NSColor(white: 1, alpha: 0.07),
        surface3: NSColor(white: 1, alpha: 0.12),
        sunken: NSColor(white: 0, alpha: 0.45),
        line: NSColor(white: 1, alpha: 0.10),
        line2: NSColor(white: 1, alpha: 0.18),
        text: rgb(0xf4f4f4),
        text2: rgb(0xc6c6c6),
        muted: rgb(0x8d8d8d),
        onFill: rgb(0x111111),
        accent: rgb(0xf4f4f4),
        accentHi: rgb(0xe6e6e6),
        accentSoft: NSColor(white: 1, alpha: 0.08),
        listen: rgb(0x2dd4bf),
        speech: rgb(0x4ade80),
        transcribe: rgb(0xc4a7ff),
        amber: rgb(0xf5c451),
        recording: rgb(0xff7a70),
        meter: NSColor(white: 1, alpha: 0.16),
        codeBg: NSColor(white: 0, alpha: 0.45),
        codeFg: rgb(0xf0f0f0),
        synKeyword: rgb(0x8eb6ff),
        synString: rgb(0xe3c07b),
        synComment: rgb(0x8d8d8d),
        synNumber: rgb(0xd19a66),
        synFunction: rgb(0xdcdcaa),
        danger: rgb(0xff8b85),
        dangerText: rgb(0xffd6d2),
        dangerBackground: rgb(0xff7a70, 0.10),
        selection: NSColor(white: 1, alpha: 0.22)
    )

    /// Светлая тема (эталон: `html[data-theme="light"]`).
    static let lightPalette = Palette(
        background: NSColor(white: 1, alpha: 0.96),
        surface: NSColor(white: 0, alpha: 0.03),
        surface2: NSColor(white: 0, alpha: 0.05),
        surface3: NSColor(white: 0, alpha: 0.08),
        sunken: NSColor(white: 0, alpha: 0.04),
        line: NSColor(white: 0, alpha: 0.10),
        line2: NSColor(white: 0, alpha: 0.16),
        text: rgb(0x111111),
        text2: rgb(0x3a3a3a),
        muted: rgb(0x6b6b6b),
        onFill: rgb(0xffffff),
        accent: rgb(0x111111),
        accentHi: rgb(0x2a2a2a),
        accentSoft: NSColor(white: 0, alpha: 0.05),
        // сигнальные цвета в светлой теме те же
        listen: rgb(0x2dd4bf),
        speech: rgb(0x4ade80),
        transcribe: rgb(0xc4a7ff),
        amber: rgb(0xf5c451),
        recording: rgb(0xff7a70),
        meter: NSColor(white: 0, alpha: 0.16),
        codeBg: NSColor(white: 0, alpha: 0.04),
        codeFg: rgb(0x161616),
        synKeyword: rgb(0x1d4f91),
        synString: rgb(0x8a4b08),
        synComment: rgb(0x6b6b6b),
        synNumber: rgb(0x9a4d00),
        synFunction: rgb(0x0b6e4f),
        danger: rgb(0xff8b85),
        dangerText: rgb(0x9d221c),
        dangerBackground: rgb(0xff7a70, 0.10),
        selection: NSColor(white: 0, alpha: 0.16)
    )

    // MARK: - Текущее состояние

    private(set) static var theme: AppearanceTheme = .dark
    private(set) static var palette: Palette = darkPalette
    /// Размер текста ленты и панели решения (`--fs`), 10…26.
    private(set) static var fontSize: CGFloat = CGFloat(SettingsForm.defaultFontSize)

    /// Применить тему и размер шрифта (из настроек). Виды перекрашиваются
    /// через `applyTheme()` у корневого вида.
    static func apply(theme: AppearanceTheme, fontSize: CGFloat) {
        self.theme = theme
        palette = theme == .light ? lightPalette : darkPalette
        self.fontSize = fontSize
    }

    // MARK: - Поверхности

    static var background: NSColor { palette.background }
    static var surface: NSColor { palette.surface }
    static var surface2: NSColor { palette.surface2 }
    static var surface3: NSColor { palette.surface3 }
    static var sunken: NSColor { palette.sunken }
    static var line: NSColor { palette.line }
    static var line2: NSColor { palette.line2 }

    // MARK: - Текст и акцент

    static var text: NSColor { palette.text }
    static var text2: NSColor { palette.text2 }
    static var muted: NSColor { palette.muted }
    static var onFill: NSColor { palette.onFill }
    static var accent: NSColor { palette.accent }
    static var accentHi: NSColor { palette.accentHi }
    static var accentSoft: NSColor { palette.accentSoft }

    // MARK: - Сигнальные цвета

    static var listen: NSColor { palette.listen }
    static var speech: NSColor { palette.speech }
    static var transcribe: NSColor { palette.transcribe }
    static var amber: NSColor { palette.amber }
    static var recording: NSColor { palette.recording }
    static var meter: NSColor { palette.meter }

    // MARK: - Код и семантика

    static var codeBg: NSColor { palette.codeBg }
    static var codeFg: NSColor { palette.codeFg }
    static var synKeyword: NSColor { palette.synKeyword }
    static var synString: NSColor { palette.synString }
    static var synComment: NSColor { palette.synComment }
    static var synNumber: NSColor { palette.synNumber }
    static var synFunction: NSColor { palette.synFunction }
    static var danger: NSColor { palette.danger }
    static var dangerText: NSColor { palette.dangerText }
    static var dangerBackground: NSColor { palette.dangerBackground }
    static var selection: NSColor { palette.selection }

    // MARK: - Метрики

    static let cornerRadius: CGFloat = 10
    static let headerHeight: CGFloat = 46
    static let footerHeight: CGFloat = 51
    static let sidebarWidth: CGFloat = 196
    static let controlHeight: CGFloat = 32
    /// Ниже этой ширины нижняя панель переходит в компактный вид (прячет две
    /// кнопки и сокращает «Send screen» до иконки): эталон просто обрезает ряд.
    static let inputCompactThreshold: CGFloat = 560
    static let iconButtonSize = NSSize(width: 28, height: 26)
    static let dotSize: CGFloat = 10
    static let meterSize = NSSize(width: 33, height: 18)
    static let timeMinWidth: CGFloat = 30

    // MARK: - Шрифты

    static func sans(_ size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        .systemFont(ofSize: size, weight: weight)
    }

    static func mono(_ size: CGFloat, weight: NSFont.Weight = .semibold) -> NSFont {
        .monospacedSystemFont(ofSize: size, weight: weight)
    }

    /// Цвет сигнала шапки/метра (эталон: CSS-переменная `--c`).
    static func color(for signal: MicSignal) -> NSColor {
        switch signal {
        case .muted: return muted
        case .amber: return amber
        case .recording: return recording
        case .listening: return listen
        case .speech: return speech
        case .transcribing: return transcribe
        }
    }
}
