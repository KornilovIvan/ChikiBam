import Foundation
import Testing
@testable import ChikiBamCore

@Suite("Prompts")
struct PromptsTests {

    @Test("Есть блок языка и правило SOLUTION")
    func includesLanguageBlockAndSolutionRule() {
        let prompt = Prompts.systemPrompt(language: "ru")
        #expect(prompt.contains("LANGUAGE OF THE CONVERSATION"))
        #expect(prompt.contains("<<<SOLUTION>>>"))
        #expect(prompt.contains("Cyrillic"))
        #expect(!prompt.contains("LANGUAGE_PROMPTS"))
    }

    @Test("Неизвестный язык падает в auto")
    func fallsBackToAuto() {
        let auto = Prompts.systemPrompt(language: "auto")
        #expect(Prompts.systemPrompt(language: "xx") == auto)
        #expect(Prompts.systemPrompt(language: "") == auto)
        #expect(Prompts.systemPrompt(language: nil) == auto)
        #expect(auto.contains("SAME language"))
    }

    @Test("Есть все языки интерфейса")
    func hasEveryLanguage() {
        #expect(Language.allCases.count == 5)
        for language in Language.allCases {
            #expect(Prompts.languagePrompts[language] != nil)
            #expect(Prompts.systemPrompt(language: language).contains("LANGUAGE OF THE CONVERSATION"))
        }
    }

    @Test("Базовый промпт содержит правила ответа")
    func basePromptRules() {
        #expect(Prompts.base.contains("Never mention being an AI"))
        #expect(Prompts.base.contains("<<<SOLUTION>>>"))
        #expect(Prompts.base.contains("Behavioral questions"))
        // Хвост базового блока отделён пустой строкой от блока языка.
        let prompt = Prompts.systemPrompt(language: .en)
        #expect(prompt.hasPrefix(Prompts.base + "\n\nLANGUAGE OF THE CONVERSATION: "))
        #expect(prompt.hasSuffix(Prompts.languagePrompts[.en]!))
    }

    @Test("Language(rawOrAuto:) нормализует регистр")
    func languageParsing() {
        #expect(Language(rawOrAuto: "RU") == .ru)
        #expect(Language(rawOrAuto: "hinglish") == .hinglish)
        #expect(Language(rawOrAuto: "") == .auto)
        #expect(Language(rawOrAuto: nil) == .auto)
        #expect(Language(rawOrAuto: "de") == .auto)
    }
}
