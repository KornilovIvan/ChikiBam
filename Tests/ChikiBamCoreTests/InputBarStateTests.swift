import Foundation
import Testing
@testable import ChikiBamCore

@Suite("InputBarState")
struct InputBarStateTests {
    @Test("Покой: пустое поле — Send выключена, Live → «Live»")
    func idle() {
        let state = InputBarState()
        #expect(InputBarState.placeholder == "Ask anything… Enter to send")
        #expect(state.trimmedText.isEmpty)
        #expect(state.canSend == false)
        #expect(state.queueFull == false)
        #expect(state.sendTitle == "Send")
        #expect(state.liveTitle == "Live")
        #expect(state.liveHighlighted == false)
    }

    @Test("Пробелы не считаются вопросом")
    func whitespaceOnly() {
        #expect(InputBarState(text: "   \n\t ").canSend == false)
        #expect(InputBarState(text: "  What?  ").canSend == true)
        #expect(InputBarState(text: "  What?  ").trimmedText == "What?")
    }

    @Test("Занятость: Send → «…», но очередь ещё принимает вопросы")
    func busyWithRoom() {
        let state = InputBarState(text: "And UDP?", isBusy: true, queued: 2)
        #expect(state.sendTitle == "…")
        #expect(state.queueFull == false)
        #expect(state.canSend == true)
    }

    @Test("Очередь заполнена (3 ждущих) — Send выключена")
    func queueFull() {
        let state = InputBarState(text: "fourth", isBusy: true, queued: 3)
        #expect(state.queueFull == true)
        #expect(state.canSend == false)
        #expect(state.sendTitle == "…")

        // Без занятости счётчик очереди не мешает (очередь пуста, когда не busy).
        let idleWithCounter = InputBarState(text: "Q", isBusy: false, queued: 3)
        #expect(idleWithCounter.queueFull == false)
        #expect(idleWithCounter.canSend == true)

        // Свой лимит уважается.
        #expect(InputBarState(text: "Q", isBusy: true, queued: 1, maxQueued: 1).canSend == false)
    }

    @Test("Live: кнопка показывает «Stop» и подсвечена")
    func live() {
        let state = InputBarState(text: "", isLive: true)
        #expect(state.liveTitle == "Stop")
        #expect(state.liveHighlighted == true)
        #expect(state.canSend == false)

        let recording = InputBarState(text: "note", isRecording: true)
        #expect(recording.liveTitle == "Live")
        #expect(recording.liveHighlighted == false)
        #expect(recording.canSend == true)
    }
}
