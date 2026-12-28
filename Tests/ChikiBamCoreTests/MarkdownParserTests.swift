import Foundation
import Testing
@testable import ChikiBamCore

@Suite("MarkdownParser")
struct MarkdownParserTests {

    private func inline(_ text: String) -> [MarkdownInline] {
        MarkdownParser.renderInline(text)
    }

    private func plain(_ text: String) -> String {
        inline(text).plainText
    }

    // MARK: - Эталонные фикстуры markdown.test.js

    @Test("Сырой HTML остаётся текстом и не исполняется")
    func rawHTMLStaysText() {
        let tokens = inline("<img src=x onerror=alert(1)>")
        #expect(tokens == [.text("<img src=x onerror=alert(1)>")])
        #expect(plain("hello <b>x</b>") == "hello <b>x</b>")
        let blocks = MarkdownParser.parse("hello <b>x</b>")
        #expect(blocks == [.paragraph([[.text("hello <b>x</b>")]])])
    }

    @Test("Заголовок, список и фенс-код")
    func headingListFence() {
        let blocks = MarkdownParser.parse("# Hi\n\n- one\n- two\n\n```js\nconst x = 1\n```\n")
        #expect(blocks.count == 3)
        #expect(blocks[0] == .heading(level: 1, text: [.text("Hi")]))
        #expect(blocks[1] == .list(ordered: false, start: 1, items: [
            MarkdownListItem(lines: [[.text("one")]]),
            MarkdownListItem(lines: [[.text("two")]]),
        ]))
        #expect(blocks[2] == .code(language: "js", code: "const x = 1"))
    }

    @Test("Ссылка: текст ссылки, URL отдельно; опасные схемы не открываются")
    func links() {
        // Особенность эталонного регекса: URL обрывается на первой `)`.
        let tokens = inline("[click](javascript:alert(1))")
        #expect(tokens == [
            .link(text: [.text("click")], url: "javascript:alert(1"),
            .text(")"),
        ])
        #expect(tokens.plainText == "click)")
        #expect(MarkdownParser.safeLinkURL("javascript:alert(1)") == nil)
        #expect(MarkdownParser.safeLinkURL("https://example.com/a?b=1")?.absoluteString == "https://example.com/a?b=1")
        #expect(MarkdownParser.safeLinkURL("mailto:me@example.com") != nil)
        #expect(MarkdownParser.safeLinkURL("file:///etc/passwd") == nil)
        #expect(MarkdownParser.safeLinkURL("not a url") == nil)
    }

    @Test("Незакрытый фенс — всё равно код (стрим)")
    func unclosedFenceIsCode() {
        let blocks = MarkdownParser.parse("before\n```python\nprint(1)")
        #expect(blocks.count == 2)
        #expect(blocks[0] == .paragraph([[.text("before")]]))
        #expect(blocks[1] == .code(language: "python", code: "print(1)"))
    }

    // MARK: - Инлайн

    @Test("Инлайн-код, жирный, курсив, вложенность")
    func inlineBasics() {
        #expect(inline("поставь `a = 1` тут") == [
            .text("поставь "),
            .code("a = 1"),
            .text(" тут"),
        ])
        #expect(inline("**bold** и __тоже__") == [
            .bold([.text("bold")]),
            .text(" и "),
            .bold([.text("тоже")]),
        ])
        #expect(inline("*курсив*") == [.italic([.text("курсив")])])
        #expect(inline("_курсив_") == [.italic([.text("курсив")])])
        #expect(inline("**жирный *и курсив* внутри**") == [
            .bold([.text("жирный "), .italic([.text("и курсив")]), .text(" внутри")]),
        ])
        // Код внутри жирного (эталонные плейсхолдеры).
        #expect(inline("**a `x` b**") == [
            .bold([.text("a "), .code("x"), .text(" b")]),
        ])
        // Код не трогается разметкой внутри себя.
        #expect(inline("`**not bold**`") == [.code("**not bold**")])
    }

    @Test("Границы курсива: звёздочка/подчёркивание в словах не срабатывают")
    func italicBoundaries() {
        #expect(inline("snake_case_name") == [.text("snake_case_name")])
        #expect(inline("a*b*c") == [.text("a*b*c")])
        #expect(inline("2 * 3 * 4") == [.text("2 * 3 * 4")])
        // Русские буквы не считаются словом (как в JS-эталоне: \w — ASCII).
        #expect(inline("привет*мир*") == [.text("привет"), .italic([.text("мир")])])
        #expect(plain("*a* и _b_") == "a и b")
    }

    @Test("Ссылка с жирным текстом и инлайн-кодом в подписи")
    func linkWithFormatting() {
        #expect(inline("**[x](https://e.com)**") == [
            .bold([.link(text: [.text("x")], url: "https://e.com")]),
        ])
        #expect(inline("см. [доку `go` тут](https://go.dev)") == [
            .text("см. "),
            .link(text: [.text("доку "), .code("go"), .text(" тут")], url: "https://go.dev"),
        ])
        // Перенос строки в URL не допускается — правило не срабатывает.
        #expect(inline("[a](b c)") == [.text("[a](b c)")])
    }

    // MARK: - Блоки

    @Test("Секции и блок «say»")
    func sectionAndSay() {
        let blocks = MarkdownParser.parse("**Say it:**\nПривет.\n\n**Ситуация:**\nБыло дело.\n")
        #expect(blocks.count == 4)
        #expect(blocks[0] == .section([.text("Say it:")]))
        #expect(blocks[1] == .say([.paragraph([[.text("Привет.")]])]))
        #expect(blocks[2] == .section([.text("Ситуация:")]))
        #expect(blocks[3] == .paragraph([[.text("Было дело.")]]))

        // Содержимое после «Answer» до конца — внутри say.
        let answered = MarkdownParser.parse("**Answer**\nПервый абзац.\n\nВторой абзац.\n")
        #expect(answered.count == 2)
        #expect(answered[0] == .section([.text("Answer")]))
        #expect(answered[1] == .say([
            .paragraph([[.text("Первый абзац.")]]),
            .paragraph([[.text("Второй абзац.")]]),
        ]))

        // «Answer:» с двоеточием внутри жирного — не say (эталонное правило).
        let notSay = MarkdownParser.parse("**Answer:**\nТекст.\n")
        #expect(notSay == [
            .section([.text("Answer:")]),
            .paragraph([[.text("Текст.")]]),
        ])
    }

    @Test("Нумерованный список: start сохраняется")
    func orderedListStart() {
        let blocks = MarkdownParser.parse("3. три\n4. четыре")
        #expect(blocks == [.list(ordered: true, start: 3, items: [
            MarkdownListItem(lines: [[.text("три")]]),
            MarkdownListItem(lines: [[.text("четыре")]]),
        ])])
        let shifted = MarkdownParser.parse("1) раз\n2) два")
        #expect(shifted == [.list(ordered: true, start: 1, items: [
            MarkdownListItem(lines: [[.text("раз")]]),
            MarkdownListItem(lines: [[.text("два")]]),
        ])])
    }

    @Test("Вложенный список и перенос строки внутри пункта")
    func nestedListAndContinuation() {
        let blocks = MarkdownParser.parse("- a\n  - b\n- c")
        #expect(blocks == [.list(ordered: false, start: 1, items: [
            MarkdownListItem(
                lines: [[.text("a")]],
                children: [.list(ordered: false, start: 1, items: [MarkdownListItem(lines: [[.text("b")]])])]
            ),
            MarkdownListItem(lines: [[.text("c")]]),
        ])])

        let continued = MarkdownParser.parse("- item\n  more text")
        #expect(continued == [.list(ordered: false, start: 1, items: [
            MarkdownListItem(lines: [[.text("item")], [.text("more text")]]),
        ])])

        // Смена типа списка на том же отступе закрывает предыдущий.
        let mixed = MarkdownParser.parse("- a\n1. b")
        #expect(mixed == [
            .list(ordered: false, start: 1, items: [MarkdownListItem(lines: [[.text("a")]])]),
            .list(ordered: true, start: 1, items: [MarkdownListItem(lines: [[.text("b")]])]),
        ])
    }

    @Test("Абзац с переносами, заголовки, разделитель, цитата")
    func paragraphsHeadingsDividerQuote() {
        #expect(MarkdownParser.parse("строка 1\nстрока 2") == [
            .paragraph([[.text("строка 1")], [.text("строка 2")]]),
        ])
        #expect(MarkdownParser.parse("## Sub #") == [.heading(level: 2, text: [.text("Sub")])])
        #expect(MarkdownParser.parse("### Три") == [.heading(level: 3, text: [.text("Три")])])
        #expect(MarkdownParser.parse("---") == [.divider])
        // Эталон проверяет список раньше разделителя: «* * *» — это пункт списка.
        #expect(MarkdownParser.parse("* * *") == [.list(ordered: false, start: 1, items: [
            MarkdownListItem(lines: [[.text("* *")]]),
        ])])
        #expect(MarkdownParser.parse("___") == [.divider])
        #expect(MarkdownParser.parse("> цитата") == [.quote([.text("цитата")])])
        #expect(MarkdownParser.parse(">нет пробела") == [.quote([.text("нет пробела")])])
    }

    @Test("Жирная метка внутри абзаца разрывает абзац")
    func labelInsideParagraphFlushes() {
        let blocks = MarkdownParser.parse("Обычный текст\n**Метка**\nПродолжение")
        #expect(blocks == [
            .paragraph([[.text("Обычный текст")]]),
            .section([.text("Метка")]),
            .paragraph([[.text("Продолжение")]]),
        ])
    }

    @Test("Несколько фенсов и фенс без языка")
    func multipleFences() {
        let blocks = MarkdownParser.parse("a\n```js\nx\n```\nb\n```\nplain\n```")
        #expect(blocks.count == 4)
        #expect(blocks[0] == .paragraph([[.text("a")]]))
        #expect(blocks[1] == .code(language: "js", code: "x"))
        #expect(blocks[2] == .paragraph([[.text("b")]]))
        #expect(blocks[3] == .code(language: "", code: "plain"))
    }

    @Test("Фенс с языком c++ и пустой ввод")
    func fenceLanguageEdgeCases() {
        #expect(MarkdownParser.parse("```c++\nint x;\n```") == [.code(language: "c++", code: "int x;")])
        #expect(MarkdownParser.parse("") == [])
        #expect(MarkdownParser.parse("\n\n") == [])
        #expect(MarkdownParser.renderInline("") == [])
    }

    @Test("Стрим: частичный маркер и разрезание AnswerSplit не ломают разбор")
    func streamingFragments() {
        let partial = AnswerSplit.stripPartialMark("Вот ответ. <<<SOL")
        #expect(partial == "Вот ответ. ")
        let blocks = MarkdownParser.parse(partial)
        #expect(blocks == [.paragraph([[.text("Вот ответ.")]])])

        // Код в процессе печати (незакрытый фенс).
        let streaming = "План:\n- шаг 1\n- шаг 2\n\n```go\nfunc f() {"
        let streamed = MarkdownParser.parse(streaming)
        #expect(streamed.last == .code(language: "go", code: "func f() {"))
    }

    /// Случаи, сверенные с эталонным JS-рендером (node → HTML).
    @Test("Паритет с эталоном: смешанные примеры")
    func paritySamples() {
        #expect(MarkdownParser.parse("`code` **b** _i_ [l](u)") == [
            .paragraph([[
                .code("code"), .text(" "),
                .bold([.text("b")]), .text(" "),
                .italic([.text("i")]), .text(" "),
                .link(text: [.text("l")], url: "u"),
            ]]),
        ])
        #expect(MarkdownParser.parse("## **Bold** title") == [
            .heading(level: 2, text: [.bold([.text("Bold")]), .text(" title")]),
        ])
        #expect(MarkdownParser.parse("- **a** and `b`") == [
            .list(ordered: false, start: 1, items: [
                MarkdownListItem(lines: [[.bold([.text("a")]), .text(" and "), .code("b")]]),
            ]),
        ])
        #expect(MarkdownParser.parse("> цитата с **жирным**") == [
            .quote([.text("цитата с "), .bold([.text("жирным")])]),
        ])
        #expect(MarkdownParser.parse("a\n\n\nb") == [
            .paragraph([[.text("a")]]),
            .paragraph([[.text("b")]]),
        ])
        #expect(MarkdownParser.parse("``` js  \nx\n```") == [.code(language: "js", code: "x")])
        #expect(MarkdownParser.parse("1. first\n   continuation\n2. second") == [
            .list(ordered: true, start: 1, items: [
                MarkdownListItem(lines: [[.text("first")], [.text("continuation")]]),
                MarkdownListItem(lines: [[.text("second")]]),
            ]),
        ])
        #expect(MarkdownParser.parse("**Sample answer**\nВывод.") == [
            .section([.text("Sample answer")]),
            .say([.paragraph([[.text("Вывод.")]])]),
        ])
        #expect(MarkdownParser.parse("**Итог:** текст") == [
            .paragraph([[.bold([.text("Итог:")]), .text(" текст")]]),
        ])
        #expect(MarkdownParser.parse("text with __bold__ and _italic_ mix") == [
            .paragraph([[
                .text("text with "),
                .bold([.text("bold")]),
                .text(" and "),
                .italic([.text("italic")]),
                .text(" mix"),
            ]]),
        ])
    }
}
