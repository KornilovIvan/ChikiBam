import Foundation
import Testing
@testable import ChikiBamCore

@Suite("Chats")
struct ChatsTests {

    @Test("Заметка профиля пропускает пустые поля")
    func profileNote() {
        #expect(Chats.profileNote(nil) == "")
        let note = Chats.profileNote(CandidateProfile(name: "Ivan", role: "Go", notes: ""))
        #expect(note == "Name: Ivan\nInterviewing for: Go")
        let full = Chats.profileNote(CandidateProfile(
            name: " Ivan ", role: "Go developer", experience: "6 years",
            skills: "Go, SQL", notes: "   "
        ))
        #expect(full == "Name: Ivan\nInterviewing for: Go developer\nExperience: 6 years\nKey skills: Go, SQL")
        #expect(Chats.profileNote(CandidateProfile()) == "")
    }

    @Test("Чистит чат: id, виды, без me-реплик, лимит контекста")
    func sanitizesChat() {
        let raw = Chat(
            id: String(repeating: "x", count: 80),
            title: "",
            updatedAt: 1000,
            summary: "",
            messages: [
                ChatMessage(kind: .bot, text: "a"),
                ChatMessage(kind: .user, text: "b"),
            ],
            turns: [
                ChatTurn(role: "me", text: "mine"),
                ChatTurn(role: "interviewer", text: "Q?"),
            ],
            context: String(repeating: "n", count: 50)
        )
        let chat = Chats.cleanChat(raw, contextLimit: 10)
        #expect(chat.id.count == 40)
        #expect(chat.title == "New chat")
        #expect(chat.messages[1].kind == .user)
        #expect(chat.turns.count == 1)
        #expect(chat.turns[0].role == "interviewer")
        #expect(chat.context.count == 10)
        #expect(chat.updatedAt == 1000)
    }

    @Test("Неизвестный вид сообщения из файла становится user")
    func unknownKindBecomesUser() throws {
        let json = Data(#"{"kind":"evil","text":"b"}"#.utf8)
        let message = try JSONDecoder().decode(ChatMessage.self, from: json)
        #expect(message.kind == .user)
        #expect(message.text == "b")

        let botJSON = Data(#"{"kind":"bot","text":"a"}"#.utf8)
        #expect(try JSONDecoder().decode(ChatMessage.self, from: botJSON).kind == .bot)
    }

    @Test("Чат без id остаётся без id")
    func chatWithoutID() {
        #expect(Chats.cleanChat(Chat(), contextLimit: 16000).id == "")
        #expect(Chats.cleanChat(nil, contextLimit: 16000, now: 5).updatedAt == 5)
    }

    @Test("Лимиты: сообщения, реплики, summary, title")
    func enforcesLimits() {
        let manyMessages = (0..<300).map { ChatMessage(kind: .user, text: "m\($0)") }
        let manyTurns = (0..<60).map { ChatTurn(role: "interviewer", text: "t\($0)") }
        let raw = Chat(
            id: String(repeating: "i", count: 40),
            title: String(repeating: "T", count: 200),
            updatedAt: 1,
            summary: String(repeating: "s", count: 5000),
            messages: manyMessages,
            turns: manyTurns,
            context: "ctx"
        )
        let chat = Chats.cleanChat(raw, contextLimit: 16000)
        #expect(chat.messages.count == Chats.maxMessages)
        #expect(chat.messages.first?.text == "m50")
        #expect(chat.messages.last?.text == "m299")
        #expect(chat.turns.count == Chats.maxTurns)
        #expect(chat.turns.first?.text == "t20")
        #expect(chat.summary.count == Chats.maxSummaryLength)
        #expect(chat.title.count == Chats.maxTitleLength)
        #expect(chat.context == "ctx")
    }

    @Test("Текст сообщений и реплик обрезается по лимитам")
    func truncatesTexts() {
        let raw = Chat(
            id: "id",
            title: "t",
            updatedAt: 1,
            summary: "",
            messages: [ChatMessage(kind: .user, text: String(repeating: "a", count: 20000))],
            turns: [ChatTurn(role: "interviewer", text: String(repeating: "b", count: 3000))],
            context: ""
        )
        let chat = Chats.cleanChat(raw, contextLimit: 16000)
        #expect(chat.messages[0].text.count == Chats.maxMessageText)
        #expect(chat.turns[0].text.count == Chats.maxTurnText)
    }
}
