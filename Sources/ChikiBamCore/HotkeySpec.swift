import Carbon.HIToolbox
import Foundation

/// Действия, на которые можно назначить глобальную горячую клавишу.
public enum HotkeyAction: String, CaseIterable, Sendable {
    case toggleOverlay
    case live
    case recordNow
    case screenshot
    case focusInput
    case clear
    case clickThrough
    case opacityDown
    case opacityUp
    case moveUp
    case moveDown
    case moveLeft
    case moveRight
    case quit
}

/// Модификаторы в терминах Carbon (`RegisterEventHotKey`) + форматирование в «⌃⌥⌘».
public struct HotkeyModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let control = HotkeyModifiers(rawValue: UInt32(controlKey))
    public static let option = HotkeyModifiers(rawValue: UInt32(optionKey))
    public static let command = HotkeyModifiers(rawValue: UInt32(cmdKey))
    public static let shift = HotkeyModifiers(rawValue: UInt32(shiftKey))
}

/// Комбинация клавиш: код клавиши Carbon (`kVK_*`) + модификаторы.
public struct HotkeySpec: Hashable, Sendable {
    public var keyCode: UInt32
    public var modifiers: HotkeyModifiers

    public init(keyCode: UInt32, modifiers: HotkeyModifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Парсер человекочитаемой строки: «⌃⌥⌘L», «⌃⌥⌘Space», «⌃⌥⌘[», «⌃⌥⌘↑».
    public init?(displayString: String) {
        var modifiers: HotkeyModifiers = []
        var rest = displayString
        while let ch = rest.first, Self.modifierSymbols[ch] != nil {
            modifiers.insert(Self.modifierSymbols[ch]!)
            rest.removeFirst()
        }
        guard let keyCode = Self.keyNames.first(where: { $0.value == rest })?.key else {
            return nil
        }
        self.init(keyCode: keyCode, modifiers: modifiers)
    }

    /// Человекочитаемая строка в порядке macOS: ⌃ ⌥ ⇧ ⌘.
    public var displayString: String {
        var result = ""
        if modifiers.contains(.control) { result += "⌃" }
        if modifiers.contains(.option) { result += "⌥" }
        if modifiers.contains(.shift) { result += "⇧" }
        if modifiers.contains(.command) { result += "⌘" }
        result += Self.keyNames[keyCode] ?? "key\(keyCode)"
        return result
    }

    // MARK: - Таблицы

    private static let modifierSymbols: [Character: HotkeyModifiers] = [
        "⌃": .control,
        "⌥": .option,
        "⇧": .shift,
        "⌘": .command
    ]

    private static let keyNames: [UInt32: String] = {
        var names: [UInt32: String] = [
            UInt32(kVK_Space): "Space",
            UInt32(kVK_ANSI_LeftBracket): "[",
            UInt32(kVK_ANSI_RightBracket): "]",
            UInt32(kVK_UpArrow): "↑",
            UInt32(kVK_DownArrow): "↓",
            UInt32(kVK_LeftArrow): "←",
            UInt32(kVK_RightArrow): "→"
        ]
        let letters: [(Int, String)] = [
            (kVK_ANSI_A, "A"), (kVK_ANSI_B, "B"), (kVK_ANSI_C, "C"), (kVK_ANSI_D, "D"),
            (kVK_ANSI_E, "E"), (kVK_ANSI_F, "F"), (kVK_ANSI_G, "G"), (kVK_ANSI_H, "H"),
            (kVK_ANSI_I, "I"), (kVK_ANSI_J, "J"), (kVK_ANSI_K, "K"), (kVK_ANSI_L, "L"),
            (kVK_ANSI_M, "M"), (kVK_ANSI_N, "N"), (kVK_ANSI_O, "O"), (kVK_ANSI_P, "P"),
            (kVK_ANSI_Q, "Q"), (kVK_ANSI_R, "R"), (kVK_ANSI_S, "S"), (kVK_ANSI_T, "T"),
            (kVK_ANSI_U, "U"), (kVK_ANSI_V, "V"), (kVK_ANSI_W, "W"), (kVK_ANSI_X, "X"),
            (kVK_ANSI_Y, "Y"), (kVK_ANSI_Z, "Z")
        ]
        for (code, name) in letters {
            names[UInt32(code)] = name
        }
        return names
    }()
}

/// Биндинги по умолчанию (новые «безопасные» комбинации ⌃⌥⌘…).
public enum HotkeyDefaults {
    public static let baseModifiers: HotkeyModifiers = [.control, .option, .command]

    private static func spec(_ keyCode: Int) -> HotkeySpec {
        HotkeySpec(keyCode: UInt32(keyCode), modifiers: baseModifiers)
    }

    public static let bindings: [HotkeyAction: HotkeySpec] = [
        .toggleOverlay: spec(kVK_Space),
        .live: spec(kVK_ANSI_L),
        .recordNow: spec(kVK_ANSI_R),
        .screenshot: spec(kVK_ANSI_S),
        .focusInput: spec(kVK_ANSI_I),
        .clear: spec(kVK_ANSI_K),
        .clickThrough: spec(kVK_ANSI_T),
        .opacityDown: spec(kVK_ANSI_LeftBracket),
        .opacityUp: spec(kVK_ANSI_RightBracket),
        .moveUp: spec(kVK_UpArrow),
        .moveDown: spec(kVK_DownArrow),
        .moveLeft: spec(kVK_LeftArrow),
        .moveRight: spec(kVK_RightArrow),
        .quit: spec(kVK_ANSI_Q)
    ]
}

/// Наложение переопределений из настроек (`"action": "⌃⌥⌘L"`) на дефолты.
public enum HotkeyConfig {
    /// - Returns: итоговые биндинги и список проблем (неизвестное действие, неразбираемая строка, дубль).
    public static func resolve(
        overrides: [String: String],
        defaults: [HotkeyAction: HotkeySpec] = HotkeyDefaults.bindings
    ) -> (bindings: [HotkeyAction: HotkeySpec], issues: [String]) {
        var bindings = defaults
        var issues: [String] = []

        for (name, value) in overrides.sorted(by: { $0.key < $1.key }) {
            guard let action = HotkeyAction(rawValue: name) else {
                issues.append("неизвестное действие: \(name)")
                continue
            }
            guard let spec = HotkeySpec(displayString: value) else {
                issues.append("\(name): не разобрана комбинация «\(value)»")
                continue
            }
            // Комбинация уже занята другим действием — переопределение отклоняем, остаётся дефолт.
            if let owner = bindings.first(where: { $0.key != action && $0.value == spec })?.key {
                issues.append("дубль \(spec.displayString): \(owner.rawValue) и \(action.rawValue)")
                continue
            }
            bindings[action] = spec
        }

        // Контрольная проверка итогового набора на дубли.
        var seen: [HotkeySpec: HotkeyAction] = [:]
        for action in HotkeyAction.allCases {
            guard let spec = bindings[action] else { continue }
            if let other = seen[spec] {
                issues.append("дубль \(spec.displayString): \(other.rawValue) и \(action.rawValue)")
            } else {
                seen[spec] = action
            }
        }

        return (bindings, issues)
    }
}
