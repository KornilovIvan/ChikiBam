import Foundation
import Testing
@testable import ChikiBamCore

@Suite("FileAPIKeyStore")
struct FileAPIKeyStoreTests {

    private func tempDir() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("chikibam-keys-\(UUID().uuidString)", isDirectory: true)
    }

    @Test("Запись/чтение, права 0600")
    func roundTrip() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = FileAPIKeyStore(fileURL: dir.appendingPathComponent(AppInfo.keysFileName))
        #expect(store.load().isEmpty)

        try store.save(APIKeys(speech: "sk-s", text: "sk-t", vision: "sk-v"))
        #expect(store.load() == APIKeys(speech: "sk-s", text: "sk-t", vision: "sk-v"))

        let attributes = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)
        let permissions = try #require(attributes[.posixPermissions] as? NSNumber)
        #expect(permissions.intValue == 0o600)

        try store.save(APIKeys(speech: "sk-s2", text: "sk-t", vision: "sk-v"))
        #expect(store.load().speech == "sk-s2")
    }

    @Test("Пустой набор удаляет файл")
    func emptyRemovesFile() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = FileAPIKeyStore(fileURL: dir.appendingPathComponent(AppInfo.keysFileName))
        try store.save(APIKeys(text: "sk-t"))
        #expect(FileManager.default.fileExists(atPath: store.fileURL.path))
        try store.save(APIKeys())
        #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
        #expect(store.load().isEmpty)
        // Повторное удаление не ошибка.
        try store.save(APIKeys())
    }

    @Test("Битый файл → пусто")
    func corruptFile() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(AppInfo.keysFileName)
        try Data("{oops".utf8).write(to: url)
        #expect(FileAPIKeyStore(fileURL: url).load().isEmpty)
    }
}

@Suite("APIKeyStoreFactory")
struct APIKeyStoreFactoryTests {

    @Test("ad-hoc → файл, подписанный бинарь → Keychain")
    func picksStoreBySignature() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("chikibam-factory-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let dev = APIKeyStoreFactory.make(dataDirectory: dir, adHoc: true)
        #expect(dev is FileAPIKeyStore)
        try dev.save(APIKeys(text: "sk-dev"))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent(AppInfo.keysFileName).path))

        let release = APIKeyStoreFactory.make(dataDirectory: dir, adHoc: false)
        #expect(release is KeychainAPIKeyStore)
    }

    @Test("Системный бинарь Apple не считается ad-hoc")
    func systemBinaryIsNotAdHoc() {
        #expect(AppSignature.isAdHoc(binaryAt: URL(fileURLWithPath: "/bin/ls")) == false)
    }

    @Test("Ad-hoc подписанная копия определяется как ad-hoc")
    func adHocSignedCopyIsDetected() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("chikibam-sign-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let copy = dir.appendingPathComponent("ls-copy")
        try FileManager.default.copyItem(atPath: "/bin/ls", toPath: copy.path)

        let sign = Process()
        sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        sign.arguments = ["--force", "--sign", "-", copy.path]
        sign.standardOutput = FileHandle.nullDevice
        sign.standardError = FileHandle.nullDevice
        try sign.run()
        sign.waitUntilExit()
        try #require(sign.terminationStatus == 0)

        #expect(AppSignature.isAdHoc(binaryAt: copy) == true)
    }
}
