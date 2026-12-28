import Foundation
import Testing
@testable import ChikiBamCore

@Suite("ChatsStore")
struct ChatsStoreTests {

    private func tempDir() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("chikibam-chats-\(UUID().uuidString)", isDirectory: true)
    }

    @Test("Запись/чтение: activeId, порядок и чистка сохраняются")
    func roundTrip() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ChatsStore(fileURL: dir.appendingPathComponent(AppInfo.chatsFileName), contextLimit: { 100 })

        let chats = [
            Chat(
                id: "a", title: "First", updatedAt: 2, summary: "s",
                messages: [ChatMessage(kind: .user, text: "hi")],
                turns: [ChatTurn(text: "Q?")],
                context: String(repeating: "c", count: 500)
            ),
            Chat(id: "b", title: "Second", updatedAt: 1),
        ]
        let saved = try store.save(ChatsPayload(activeId: "b", chats: chats))
        #expect(saved.activeId == "b")
        #expect(saved.chats.count == 2)
        #expect(saved.chats[0].context.count == 100)

        let loaded = store.load()
        #expect(loaded == saved)
    }

    @Test("Не больше 60 чатов, порядок сохраняется; отрезанный activeId → первый")
    func capsSixty() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ChatsStore(fileURL: dir.appendingPathComponent(AppInfo.chatsFileName))

        let chats = (0..<75).map { Chat(id: "c\($0)", title: "T\($0)", updatedAt: Double(1000 - $0)) }
        let saved = try store.save(ChatsPayload(activeId: "c70", chats: chats))
        #expect(saved.chats.count == 60)
        #expect(saved.chats.first?.id == "c0")
        #expect(saved.chats.last?.id == "c59")
        #expect(saved.activeId == "c0")

        let kept = store.normalized(ChatsPayload(activeId: "c3", chats: chats))
        #expect(kept.activeId == "c3")
    }

    @Test("Пустые id отбрасываются, activeId вне списка → первый")
    func dropsEmptyIDs() {
        let dir = tempDir()
        let store = ChatsStore(fileURL: dir.appendingPathComponent(AppInfo.chatsFileName))
        let clean = store.normalized(ChatsPayload(activeId: "ghost", chats: [
            Chat(id: "", title: "x"),
            Chat(id: "ok", title: "y"),
        ]))
        #expect(clean.chats.map(\.id) == ["ok"])
        #expect(clean.activeId == "ok")

        let none = store.normalized(ChatsPayload(activeId: "", chats: [Chat(id: "", title: "x")]))
        #expect(none.chats.isEmpty)
        #expect(none.activeId == "")
    }

    @Test("Битый файл → пусто и копия chats.json.corrupt")
    func corruptFileQuarantine() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fileURL = dir.appendingPathComponent(AppInfo.chatsFileName)
        let broken = Data("{not json".utf8)
        try broken.write(to: fileURL)

        let store = ChatsStore(fileURL: fileURL)
        let loaded = store.load()
        #expect(loaded.chats.isEmpty)
        #expect(loaded.activeId == "")

        let backup = fileURL.appendingPathExtension("corrupt")
        #expect(FileManager.default.fileExists(atPath: backup.path))
        #expect(try Data(contentsOf: backup) == broken)
    }

    @Test("Файл с одиночным суррогатом читается после починки, а не считается битым")
    func loneSurrogateIsRepaired() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fileURL = dir.appendingPathComponent(AppInfo.chatsFileName)
        let json = #"{"activeId":"a","chats":[{"id":"a","title":"t \udfa4","updatedAt":1,"summary":"","messages":[{"kind":"user","text":"emoji \ud83d\ude00"}],"turns":[],"context":""}]}"#
        try Data(json.utf8).write(to: fileURL)

        let store = ChatsStore(fileURL: fileURL)
        let loaded = store.load()
        #expect(loaded.chats.count == 1)
        #expect(loaded.chats[0].title == "t \u{FFFD}")
        #expect(loaded.chats[0].messages[0].text == "emoji \u{1F600}")
        #expect(!FileManager.default.fileExists(atPath: fileURL.appendingPathExtension("corrupt").path))
    }

    @Test("Терпимое чтение старых данных без полей")
    func tolerantDecoding() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fileURL = dir.appendingPathComponent(AppInfo.chatsFileName)
        let json = """
        {
          "activeId": "x1",
          "chats": [
            {
              "id": "x1",
              "messages": [{"text": "no kind"}, {"kind": "bot", "text": "a"}],
              "turns": [{"text": "Q?"}],
              "context": "ctx"
            },
            {"title": "no id"}
          ]
        }
        """
        try Data(json.utf8).write(to: fileURL)

        let store = ChatsStore(fileURL: fileURL)
        let loaded = store.load()
        #expect(loaded.chats.count == 1)
        let chat = loaded.chats[0]
        #expect(chat.id == "x1")
        #expect(chat.title == "New chat")
        #expect(chat.messages[0].kind == .user)
        #expect(chat.messages[0].text == "no kind")
        #expect(chat.messages[1].kind == .bot)
        #expect(chat.turns[0].role == "interviewer")
        #expect(chat.context == "ctx")
        #expect(chat.updatedAt > 0)
    }

    @Test("Контекст режется по лимиту из настроек")
    func contextLimitProvider() {
        let dir = tempDir()
        var limit = 10
        let store = ChatsStore(fileURL: dir.appendingPathComponent(AppInfo.chatsFileName), contextLimit: { limit })
        let payload = ChatsPayload(chats: [Chat(id: "a", context: String(repeating: "n", count: 50))])
        #expect(store.normalized(payload).chats[0].context.count == 10)
        limit = 25
        #expect(store.normalized(payload).chats[0].context.count == 25)
    }

    @Test("Права chats.json — только владелец")
    func filePermissions() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ChatsStore(fileURL: dir.appendingPathComponent(AppInfo.chatsFileName))
        try store.save(ChatsPayload(chats: [Chat(id: "a", title: "t")]))
        let attributes = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)
        let permissions = try #require(attributes[.posixPermissions] as? NSNumber)
        #expect(permissions.intValue == 0o600)
    }
}
