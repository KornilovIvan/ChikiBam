import AppKit
import ChikiBamCore

/// Онбординг разрешения на запись экрана: проверка → системные настройки → проверка → перезапуск.
@MainActor
final class ScreenPermissionController {
    private let log: AppLog
    private let onGranted: () -> Void

    private var window: OnboardingWindow?
    private var didOpenSettings = false

    init(log: AppLog = .shared, onGranted: @escaping () -> Void) {
        self.log = log
        self.onGranted = onGranted
    }

    /// Если разрешение есть — сразу `onGranted`; иначе показывает окно онбординга.
    func start() {
        if ScreenPermission.isGranted {
            log.write("screen permission: granted")
            onGranted()
            return
        }
        log.write("screen permission: not granted (preflight=false)")
        showOnboarding()
    }

    // MARK: - Обработчики окна

    private func showOnboarding() {
        if window == nil {
            let w = OnboardingWindow()
            w.onOpenSettings = { [weak self] in self?.handleOpenSettings() }
            w.onCheckAgain = { [weak self] in self?.handleCheckAgain() }
            w.onResetPermission = { [weak self] in self?.handleResetPermission() }
            w.onRelaunch = { [weak self] in self?.handleRelaunch() }
            w.onQuit = { NSApp.terminate(nil) }
            window = w
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    private func handleOpenSettings() {
        didOpenSettings = true
        log.write("screen permission: requesting access / opening settings")
        ScreenPermission.request()
        ScreenPermission.openSettings()
        window?.setStatus("Turn on ChikiBam in the list, then click Check Again.")
    }

    private func handleCheckAgain() {
        window?.setStatus("Checking…")
        Task { @MainActor in
            let preflight = ScreenPermission.isGranted
            let probe = preflight ? true : await ScreenPermission.probeScreenCapture()
            let state = ScreenPermissionLogic.resolve(
                preflight: preflight,
                functionalProbe: probe,
                userReportedGrant: didOpenSettings
            )
            log.write("screen permission: check preflight=\(preflight) probe=\(probe) state=\(state)")

            switch state {
            case .granted:
                window?.orderOut(nil)
                onGranted()
            case .needsRestart:
                window?.setStatus(
                    "macOS reports the permission as not active for this build. "
                        + "If ChikiBam is already switched on in the list, click Reset Permission, "
                        + "then Open System Settings and turn ChikiBam on again. Otherwise click Quit & Reopen."
                )
            case .notGranted:
                window?.setStatus("Screen Recording is still off. Open System Settings and enable ChikiBam.")
            }
        }
    }

    /// Сброс записи TCC: помогает, когда галочка в System Settings стоит, а система
    /// отказывает (`Failed to match existing code requirement` в логе tccd — старая
    /// запись от другой подписи).
    private func handleResetPermission() {
        let ok = ScreenPermission.resetPermission()
        log.write("screen permission: tccutil reset (\(ok ? "ok" : "failed"))")
        didOpenSettings = false
        window?.setStatus(ok
            ? "Old permission record removed. Click Open System Settings, turn ChikiBam on, then Quit & Reopen."
            : "Could not reset the permission record. Remove ChikiBam from the list in System Settings and add it again.")
    }

    private func handleRelaunch() {
        log.write("screen permission: relaunch")
        ScreenPermission.relaunch()
        NSApp.terminate(nil)
    }
}
