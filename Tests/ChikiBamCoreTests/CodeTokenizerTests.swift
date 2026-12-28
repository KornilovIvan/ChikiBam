import Foundation
import Testing
@testable import ChikiBamCore

@Suite("CodeTokenizer")
struct CodeTokenizerTests {

    private func kinds(_ code: String, _ language: String) -> [CodeToken] {
        CodeTokenizer.tokenize(code, language: language)
    }

    private func k(_ kind: CodeToken.Kind, _ text: String) -> CodeToken {
        CodeToken(kind: kind, text: text)
    }

    private func text(_ code: String, _ language: String) -> String {
        CodeTokenizer.tokenize(code, language: language).map(\.text).joined()
    }

    // MARK: - Фикстуры эталонного highlight.test.js

    @Test("Псевдонимы и ключевые слова")
    func aliasesAndKeywords() {
        #expect(CodeTokenizer.spec(for: "py").triples == true)
        #expect(CodeTokenizer.spec(for: "js").template == true)
        #expect(CodeTokenizer.spec(for: "go").keywords.contains("func"))
        #expect(CodeTokenizer.spec(for: "python3").triples == true)
        #expect(CodeTokenizer.spec(for: ".ts").template == true)
        #expect(CodeTokenizer.spec(for: "rust").keywords.contains("fn"))
        #expect(CodeTokenizer.spec(for: "unknown").keywords.isEmpty)

        let tokens = CodeTokenizer.tokenize("func main()", language: "go")
        #expect(tokens.contains(CodeToken(kind: .keyword, text: "func")))
        #expect(tokens.contains(CodeToken(kind: .function, text: "main")))
    }

    @Test("Текст кода и комментариев не теряется и не экранируется")
    func preservesRawText() {
        let code = #"x = "<script>" # a<b"#
        let tokens = CodeTokenizer.tokenize(code, language: "python")
        #expect(tokens.contains(CodeToken(kind: .string, text: #""<script>""#)))
        #expect(tokens.contains(CodeToken(kind: .comment, text: "# a<b")))
        #expect(tokens.map(\.text).joined() == code)
    }

    @Test("Редактор контекста: фенсы, заголовок, ключевые слова")
    func paintsSourceFences() {
        let blocks = CodeTokenizer.paintSource("# Title\n```go\nfunc Hi() {}\n```\n")
        #expect(blocks.count == 5)
        #expect(blocks[0] == .prose([CodeToken(kind: .keyword, text: "# Title")]))
        #expect(blocks[1] == .fence("```go"))
        if case .code(let language, let tokens) = blocks[2] {
            #expect(language == "go")
            #expect(tokens.contains(CodeToken(kind: .keyword, text: "func")))
            #expect(tokens.contains(CodeToken(kind: .function, text: "Hi")))
        } else {
            Issue.record("expected code block, got \(blocks[2])")
        }
        #expect(blocks[3] == .fence("```"))
        #expect(blocks[4] == .prose([]))
    }

    // MARK: - Комментарии, строки, числа

    @Test("Комментарии: строка, блок, незакрытый блок, HTML")
    func comments() {
        #expect(kinds("// note\nx", "javascript") == [
            k(.comment, "// note"),
            k(.plain, "\nx"),
        ])
        #expect(kinds("/* a */ x", "javascript") == [
            k(.comment, "/* a */"),
            k(.plain, " x"),
        ])
        #expect(kinds("/* never ends", "javascript") == [k(.comment, "/* never ends")])
        #expect(kinds("-- sql", "sql") == [k(.comment, "-- sql")])
        #expect(kinds("<!-- c --><b>", "markup") == [
            k(.comment, "<!-- c -->"),
            k(.function, "<b>"),
        ])
    }

    @Test("Строки: escapes, шаблоны, тройные кавычки, префиксы Python")
    func strings() {
        #expect(kinds(#"'a\'b'"#, "javascript") == [k(.string, #"'a\'b'"#)])
        #expect(kinds("`t ${x}`", "javascript") == [k(.string, "`t ${x}`")])
        // Одинарные кавычки у Go — руны, но тоже строки; шаблоны — бэктики.
        #expect(kinds("x = \"unterminated", "javascript") == [
            k(.plain, "x = "),
            k(.string, "\"unterminated"),
        ])
        #expect(kinds(#""""doc""" + x"#, "python") == [
            k(.string, #""""doc""""#),
            k(.plain, " + x"),
        ])
        #expect(kinds(#"f"hi {x}""#, "python") == [k(.string, #"f"hi {x}""#)])
        #expect(kinds(#"r'raw'"#, "python") == [k(.string, #"r'raw'"#)])
        // Без префиксов (JS) `f"x"` — слово + строка.
        #expect(kinds(#"f"x""#, "javascript") == [k(.plain, "f"), k(.string, #""x""#)])
        // Одинарная кавычка не закрыта в той же строке → не строка.
        #expect(kinds("'a\nb", "javascript") == [k(.plain, "'a\nb")])
    }

    @Test("Числа: int, hex, float, экспонента; часть слова — не число")
    func numbers() {
        #expect(kinds("x = 42 + 0x1F", "javascript") == [
            k(.plain, "x = "),
            k(.number, "42"),
            k(.plain, " + "),
            k(.number, "0x1F"),
        ])
        let floatTokens = CodeTokenizer.tokenize("pi = 3.14e-2", language: "javascript")
        #expect(floatTokens.contains(CodeToken(kind: .number, text: "3.14e-2")))
        #expect(CodeTokenizer.tokenize("item1 = 2", language: "javascript").contains(CodeToken(kind: .number, text: "2")))
        // Знак после идентификатора — не часть числа.
        #expect(kinds("a-1", "javascript") == [
            k(.plain, "a-"),
            k(.number, "1"),
        ])
    }

    @Test("Ключевые слова, функции, регистр SQL")
    func keywordsAndFunctions() {
        let goTokens = CodeTokenizer.tokenize("if (x) { return y }", language: "go")
        #expect(goTokens.contains(CodeToken(kind: .keyword, text: "if")))
        #expect(goTokens.contains(CodeToken(kind: .keyword, text: "return")))
        #expect(goTokens.map(\.text).joined() == "if (x) { return y }")
        #expect(CodeTokenizer.tokenize("SELECT x FROM t", language: "sql").contains(CodeToken(kind: .keyword, text: "SELECT")))
        #expect(CodeTokenizer.tokenize("select x", language: "sql").contains(CodeToken(kind: .keyword, text: "select")))
        #expect(CodeTokenizer.tokenize("foo (x)", language: "javascript").contains(CodeToken(kind: .function, text: "foo")))
        #expect(CodeTokenizer.tokenize("interface X {}", language: "typescript").contains(CodeToken(kind: .keyword, text: "interface")))
        #expect(CodeTokenizer.tokenize("# c\ny = 1", language: "bash").first == CodeToken(kind: .comment, text: "# c"))
    }

    @Test("markup: теги — функции, ключевых слов нет")
    func markupLanguage() {
        #expect(kinds("<div>hi</div>", "html") == [
            k(.function, "<div>"),
            k(.plain, "hi"),
            k(.function, "</div>"),
        ])
        #expect(CodeTokenizer.tokenize("true", language: "json") == [CodeToken(kind: .keyword, text: "true")])
        #expect(CodeTokenizer.tokenize("# yaml comment", language: "yml") == [CodeToken(kind: .comment, text: "# yaml comment")])
    }

    // MARK: - Редактор контекста

    @Test("paintProseLine: заголовок, инлайн-код, незакрытый бэктик")
    func proseLines() {
        #expect(CodeTokenizer.paintProseLine("# Title") == [CodeToken(kind: .keyword, text: "# Title")])
        #expect(CodeTokenizer.paintProseLine("### Sub") == [CodeToken(kind: .keyword, text: "### Sub")])
        #expect(CodeTokenizer.paintProseLine("text `code` more") == [
            CodeToken(kind: .plain, text: "text "),
            CodeToken(kind: .string, text: "`code`"),
            CodeToken(kind: .plain, text: " more"),
        ])
        #expect(CodeTokenizer.paintProseLine("plain") == [CodeToken(kind: .plain, text: "plain")])
        #expect(CodeTokenizer.paintProseLine("") == [])
        // Незакрытый бэктик — это текст (в эталоне цикл зависал — исправлено).
        #expect(CodeTokenizer.paintProseLine("a ` b") == [CodeToken(kind: .plain, text: "a ` b")])
        // «#» без пробела — не заголовок.
        #expect(CodeTokenizer.paintProseLine("#tag") == [CodeToken(kind: .plain, text: "#tag")])
    }

    @Test("paintSource: незакрытый фенс, закрытие с пробелами, пустой язык")
    func sourceFences() {
        let unclosed = CodeTokenizer.paintSource("```go\nfunc x()")
        #expect(unclosed.count == 2)
        #expect(unclosed[0] == .fence("```go"))
        if case .code(let language, let tokens) = unclosed[1] {
            #expect(language == "go")
            #expect(tokens.contains(CodeToken(kind: .keyword, text: "func")))
        } else {
            Issue.record("expected code block")
        }

        let input = "a\n```py\nprint(1)\n  ```  \nb"
        let blocks = CodeTokenizer.paintSource(input)
        #expect(blocks.count == 5)
        #expect(blocks[0] == .prose([CodeToken(kind: .plain, text: "a")]))
        #expect(blocks[1] == .fence("```py"))
        if case .code(let language, _) = blocks[2] {
            #expect(language == "py")
        } else {
            Issue.record("expected code block")
        }
        #expect(blocks[3] == .fence("  ```  "))
        #expect(blocks[4] == .prose([CodeToken(kind: .plain, text: "b")]))

        // Ограда без языка.
        let plainFence = CodeTokenizer.paintSource("```\nplain\n```")
        #expect(plainFence.first == .fence("```"))
        if case .code(let language, _) = plainFence[1] {
            #expect(language == "")
        } else {
            Issue.record("expected code block")
        }
    }

    @Test("Склейка токенов всегда равна исходнику")
    func tokensConcatenateToSource() {
        let samples = [
            "func main() { fmt.Println(\"hi\") }",
            "SELECT * FROM t WHERE x = 'a' -- c",
            "if x: return \"\"\"q\"\"\" # c",
            "<!-- c --><p class=\"a\">x</p>",
            "a = 1 + 2 * 3.5e2",
        ]
        let languages = ["go", "sql", "python", "markup", "javascript"]
        for (code, language) in zip(samples, languages) {
            #expect(text(code, language) == code)
        }
    }
}
