import Foundation

/// Однократный перенос настроек, ключей и чатов из Electron-версии EasySobes.
public struct EasySobesImporter {
    /// Каталог данных Electron-версии: `~/Library/Application Support/EasySobes/`.
    public static var legacyDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("EasySobes", isDirectory: true)
    }

    public struct Summary: Equatable, Sendable {
        public var didImport: Bool
        public var chats: Int
        public var keys: Int
        public var reason: String
    }

    /// Импортирует данные, только если у нас ещё нет ни `settings.json`, ни
    /// `chats.json`, а старый каталог существует. `window-state.json` не переносится
    /// (другой формат координат — окно встанет по умолчанию).
    public static func importIfNeeded(
        dataDirectory: URL = AppInfo.dataDirectory,
        legacyDirectory: URL = EasySobesImporter.legacyDirectory,
        keyStore: APIKeyStore,
        now: Double = Date().timeIntervalSince1970 * 1000
    ) -> Summary {
        let fm = FileManager.default
        let ourSettings = dataDirectory.appendingPathComponent(AppInfo.settingsFileName)
        let ourChats = dataDirectory.appendingPathComponent(AppInfo.chatsFileName)

        if fm.fileExists(atPath: ourSettings.path) || fm.fileExists(atPath: ourChats.path) {
            return Summary(didImport: false, chats: 0, keys: 0, reason: "already has data")
        }

        let legacySettings = legacyDirectory.appendingPathComponent(AppInfo.settingsFileName)
        let legacyChats = legacyDirectory.appendingPathComponent(AppInfo.chatsFileName)
        guard fm.fileExists(atPath: legacySettings.path) || fm.fileExists(atPath: legacyChats.path) else {
            return Summary(didImport: false, chats: 0, keys: 0, reason: "no EasySobes data")
        }

        // 1. Настройки + ключи (легаси `baseUrl`/`apiKey` раскладываются по каналам).
        var raw: [String: Any] = [:]
        if let data = try? Data(contentsOf: legacySettings),
           let object = JSONTextRepair.object(from: data),
           let dictionary = object as? [String: Any] {
            raw = dictionary
        }
        let normalized = SettingsMigration.normalize(raw: raw)
        var settings = normalized.settings
        settings.importedFromEasySobes = true
        let keys = normalized.fileKeys

        // 2. Старый `profile` из настроек → заметка в контексты пустых чатов.
        let profileNote = legacyProfileNote(raw["profile"])

        // 3. Чаты.
        var payload = ChatsPayload()
        if let data = try? Data(contentsOf: legacyChats),
           let decoded = JSONTextRepair.decode(ChatsPayload.self, from: data) {
            payload = decoded
        }

        var chats = payload.chats
            .map { Chats.cleanChat($0, contextLimit: settings.contextLimit, now: now) }
            .filter { !$0.id.isEmpty }
        if !profileNote.isEmpty {
            for index in chats.indices where chats[index].context.trimmed.isEmpty {
                chats[index].context = String(profileNote.prefix(settings.contextLimit))
            }
        }
        chats = Array(chats.prefix(ChatsStore.maxChats))
        var activeId = payload.activeId
        if activeId.isEmpty || !chats.contains(where: { $0.id == activeId }) {
            activeId = chats.first?.id ?? ""
        }

        // 4. Запись: чаты → настроек (вместе с ключами в Keychain).
        var savedChats = 0
        if !chats.isEmpty {
            let chatsStore = ChatsStore(fileURL: ourChats, contextLimit: { settings.contextLimit })
            do {
                savedChats = try chatsStore.save(ChatsPayload(activeId: activeId, chats: chats)).chats.count
            } catch {
                return Summary(didImport: false, chats: 0, keys: 0, reason: "chats write failed")
            }
        }

        let settingsStore = SettingsStore(fileURL: ourSettings, keyStore: keyStore)
        do {
            try settingsStore.save(settings)
        } catch {
            return Summary(didImport: false, chats: savedChats, keys: 0, reason: "settings write failed")
        }

        return Summary(didImport: true, chats: savedChats, keys: keys.count, reason: "imported from EasySobes")
    }

    /// `settings.profile` старых сборок → заметка профиля.
    static func legacyProfileNote(_ any: Any?) -> String {
        guard let any, JSONSerialization.isValidJSONObject(any),
              let data = try? JSONSerialization.data(withJSONObject: any),
              let profile = try? JSONDecoder().decode(CandidateProfile.self, from: data) else {
            return ""
        }
        return Chats.profileNote(profile)
    }
}
