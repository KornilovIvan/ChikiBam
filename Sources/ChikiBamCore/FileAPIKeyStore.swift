import Foundation
import Security

/// Ключи API в файле `keys.json` (права 0600) — для ad-hoc (dev) сборок.
///
/// Keychain в ad-hoc сборке неудобен: ACL привязан к подписи, CDHash меняется
/// при каждой пересборке, и чтение из новой сборки блокируется модальным
/// диалогом macOS с паролем login-keychain. В подписанном релизе используется
/// `KeychainAPIKeyStore` (см. `APIKeyStoreFactory`).
public final class FileAPIKeyStore: APIKeyStore, @unchecked Sendable {
    public let fileURL: URL

    public init(fileURL: URL = AppInfo.dataDirectory.appendingPathComponent(AppInfo.keysFileName)) {
        self.fileURL = fileURL
    }

    /// Ключи из файла; нет файла или он битый → пусто.
    public func load() -> APIKeys {
        guard let data = try? Data(contentsOf: fileURL),
              let keys = JSONTextRepair.decode(APIKeys.self, from: data) else {
            return APIKeys()
        }
        return keys
    }

    /// Атомарная запись с правами 0600; пустой набор удаляет файл.
    public func save(_ keys: APIKeys) throws {
        if keys.isEmpty {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
            }
            return
        }
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(keys)
        try data.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}

/// Признаки подписи текущего исполняемого файла.
///
/// * `isAdHoc` — чистый `CS_ADHOC` (`codesign -s -`).
/// * `isDevSigned` — «дев-подпись»: ad-hoc **или** локальный самоподписанный
///   сертификат без Apple Team ID. Для таких сборок ключи живут в `keys.json`
///   (0600): Keychain-item привязан к подписи и на такой сборке вызывает
///   модальный SecurityAgent.
///
/// Локальный сертификат «ChikiBam Dev» (scripts/make-signing-cert.sh) даёт
/// СТАБИЛЬНЫЙ designated requirement (по сертификату, а не по cdhash), поэтому
/// macOS не сбрасывает разрешения TCC (Screen Recording, микрофон) после
/// пересборок.
public enum AppSignature {
    /// `CS_ADHOC` из `csFlags` (см. `<Security/SecCode.h>`).
    private static let adHocFlag: UInt32 = 0x2

    /// Подписан ли текущий процесс ad-hoc (`codesign -s -`).
    public static var isAdHoc: Bool {
        guard let info = signingInformation(forSelf: true) else { return false }
        return hasAdHocFlag(info)
    }

    /// То же для произвольного исполняемого файла (тесты, диагностика).
    public static func isAdHoc(binaryAt url: URL) -> Bool {
        guard let info = signingInformation(forSelf: false, url: url) else { return false }
        return hasAdHocFlag(info)
    }

    /// Дев-подпись (ad-hoc или без Apple Team ID) — ключи в файле, не в Keychain.
    public static var isDevSigned: Bool {
        guard let info = signingInformation(forSelf: true) else { return false }
        return isDevSignature(info)
    }

    /// То же для произвольного исполняемого файла (тесты, диагностика).
    public static func isDevSigned(binaryAt url: URL) -> Bool {
        guard let info = signingInformation(forSelf: false, url: url) else { return false }
        return isDevSignature(info)
    }

    private static func isDevSignature(_ info: [String: Any]) -> Bool {
        if hasAdHocFlag(info) { return true }
        // Без Team ID: самоподпись (или системный бинарь Apple — для нас не важно).
        let team = (info[kSecCodeInfoTeamIdentifier as String] as? String)?.trimmed ?? ""
        return team.isEmpty
    }

    private static func hasAdHocFlag(_ info: [String: Any]) -> Bool {
        let flags = (info[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        return flags & adHocFlag != 0
    }

    private static func signingInformation(forSelf: Bool, url: URL? = nil) -> [String: Any]? {
        var staticCode: SecStaticCode?
        if forSelf {
            var code: SecCode?
            guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
                  SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess else {
                return nil
            }
        } else if let url {
            guard SecStaticCodeCreateWithPath(url as CFURL, [], &staticCode) == errSecSuccess else {
                return nil
            }
        }
        guard let staticCode else { return nil }
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(staticCode, flags, &info) == errSecSuccess else {
            return nil
        }
        return info as? [String: Any]
    }
}

/// Выбор хранилища ключей: dev (ad-hoc/самоподпись) → файл 0600, релиз → Keychain.
public enum APIKeyStoreFactory {
    public static func make(
        dataDirectory: URL = AppInfo.dataDirectory,
        adHoc: Bool = AppSignature.isDevSigned
    ) -> APIKeyStore {
        if adHoc {
            return FileAPIKeyStore(fileURL: dataDirectory.appendingPathComponent(AppInfo.keysFileName))
        }
        return KeychainAPIKeyStore()
    }
}
