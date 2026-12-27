import AppKit
import Carbon.HIToolbox
import ChikiBamCore

/// Глобальные горячие клавиши через Carbon `RegisterEventHotKey`
/// (работают при любом активном приложении и не требуют разрешений Accessibility).
@MainActor
final class HotkeyCenter {
    /// Четырёхбуквенный код подсистемы: 'CHKB'.
    private static let signature: OSType = 0x4348_4B42

    private let log: AppLog
    private let onAction: (HotkeyAction) -> Void

    private var handlerRef: EventHandlerRef?
    private var hotKeyRefs: [EventHotKeyRef] = []
    private var actionsByID: [UInt32: HotkeyAction] = [:]
    private var nextID: UInt32 = 1

    init(log: AppLog = .shared, onAction: @escaping (HotkeyAction) -> Void) {
        self.log = log
        self.onAction = onAction
    }

    /// Регистрирует биндинги. Возвращает действия, которые зарегистрировать не удалось
    /// (о каждом пишется `SHORTCUT NOT AVAILABLE` в `chikibam.log`).
    @discardableResult
    func register(_ bindings: [HotkeyAction: HotkeySpec]) -> [HotkeyAction] {
        installHandlerIfNeeded()

        var failed: [HotkeyAction] = []
        for action in HotkeyAction.allCases {
            guard let spec = bindings[action] else { continue }
            let id = nextID
            nextID += 1

            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
            let status = RegisterEventHotKey(
                spec.keyCode,
                spec.modifiers.rawValue,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )

            if status == noErr, let ref {
                hotKeyRefs.append(ref)
                actionsByID[id] = action
            } else {
                failed.append(action)
                log.write("SHORTCUT NOT AVAILABLE: \(action.rawValue) \(spec.displayString) (status \(status))")
            }
        }
        return failed
    }

    /// Снять все зарегистрированные хоткеи.
    func unregisterAll() {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        actionsByID.removeAll()
    }

    // MARK: - Carbon

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let userData = Unmanaged.passUnretained(self).toOpaque()

        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard err == noErr else { return OSStatus(eventNotHandledErr) }
                let center = Unmanaged<HotkeyCenter>.fromOpaque(userData).takeUnretainedValue()
                center.dispatch(id: hotKeyID.id)
                return noErr
            },
            1,
            &eventType,
            userData,
            &handlerRef
        )

        if status != noErr {
            log.write("SHORTCUT NOT AVAILABLE: не удалось установить обработчик (status \(status))")
        }
    }

    /// Вызывается из C-колбэка Carbon (не обязательно на главном потоке) — переходим на MainActor.
    nonisolated func dispatch(id: UInt32) {
        Task { @MainActor [weak self] in
            self?.handle(id: id)
        }
    }

    private func handle(id: UInt32) {
        guard let action = actionsByID[id] else { return }
        onAction(action)
    }
}
