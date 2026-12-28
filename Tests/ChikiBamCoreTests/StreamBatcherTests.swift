import Foundation
import Testing
@testable import ChikiBamCore

@Suite("StreamBatcher")
struct StreamBatcherTests {

    @Test("Первая дельта флашится сразу")
    func firstDeltaFlushesImmediately() {
        var batcher = StreamBatcher()
        #expect(batcher.interval == 0.08)
        #expect(batcher.push("Hel", now: 1000) == "Hel")
        #expect(batcher.hasPending == false)
    }

    @Test("Дельты внутри 80 мс накапливаются и флашатся пачкой")
    func batchesWithinInterval() {
        var batcher = StreamBatcher()
        #expect(batcher.push("A", now: 0) == "A")
        #expect(batcher.push("B", now: 0.03) == nil)
        #expect(batcher.push("C", now: 0.06) == nil)
        #expect(batcher.hasPending == true)
        #expect(batcher.flushIfDue(now: 0.079) == nil)
        #expect(batcher.flushIfDue(now: 0.08) == "BC")
        #expect(batcher.hasPending == false)
        #expect(batcher.flushIfDue(now: 0.1) == nil)
    }

    @Test("push сам флашит, когда окно прошло")
    func pushFlushesWhenDue() {
        var batcher = StreamBatcher()
        #expect(batcher.push("A", now: 5) == "A")
        #expect(batcher.push("B", now: 5.05) == nil)
        #expect(batcher.push("C", now: 5.08) == "BC")
        #expect(batcher.push("D", now: 5.2) == "D")
    }

    @Test("Принудительный flush отдаёт остаток и обнуляет буфер")
    func forcedFlush() {
        var batcher = StreamBatcher()
        #expect(batcher.flush() == nil)
        #expect(batcher.push("A", now: 0) == "A")
        #expect(batcher.push("B", now: 0.01) == nil)
        #expect(batcher.flush() == "B")
        #expect(batcher.flush() == nil)
        #expect(batcher.hasPending == false)
    }

    @Test("delayUntilNextFlush подсказывает таймеру, сколько ждать")
    func delayHint() {
        var batcher = StreamBatcher()
        #expect(batcher.delayUntilNextFlush(now: 0) == 0.08)   // нечего флашить

        #expect(batcher.push("A", now: 10) == "A")
        #expect(batcher.delayUntilNextFlush(now: 10) == 0.08)
        #expect(batcher.push("B", now: 10.02) == nil)
        let wait = batcher.delayUntilNextFlush(now: 10.02)
        #expect(abs(wait - 0.06) < 0.0001)
        #expect(batcher.delayUntilNextFlush(now: 10.2) == 0)
    }

    @Test("reset забывает накопленное и время прошлого флаша")
    func reset() {
        var batcher = StreamBatcher()
        #expect(batcher.push("A", now: 0) == "A")
        #expect(batcher.push("B", now: 0.01) == nil)
        batcher.reset()
        #expect(batcher.hasPending == false)
        #expect(batcher.flush() == nil)
        // После сброса первый флаш снова мгновенный.
        #expect(batcher.push("C", now: 0.02) == "C")
    }

    @Test("Порядок и содержимое дельт сохраняются")
    func accumulatedOrder() {
        var batcher = StreamBatcher()
        let deltas = ["1", "2", "3", "4", "5", "6"]
        var output = ""
        for (index, delta) in deltas.enumerated() {
            if let chunk = batcher.push(delta, now: Double(index) * 0.01) {
                output += chunk
            }
        }
        output += batcher.flush() ?? ""
        #expect(output == "123456")
    }

    @Test("Кастомный интервал")
    func customInterval() {
        var batcher = StreamBatcher(interval: 0.25)
        #expect(batcher.push("A", now: 0) == "A")
        #expect(batcher.push("B", now: 0.2) == nil)
        #expect(batcher.push("C", now: 0.25) == "BC")
    }
}

@Suite("AutoscrollPolicy")
struct AutoscrollPolicyTests {

    @Test("По умолчанию прилипает и прокручивает, когда контент выше окна")
    func sticksByDefault() {
        var policy = AutoscrollPolicy()
        #expect(policy.stickIfWithin == 24)
        #expect(policy.isStuck == true)
        // Контент 1000, окно 300, скролл внизу (700) — ничего не надо.
        #expect(policy.shouldPin(contentHeight: 1000, viewportHeight: 300, offsetY: 700) == false)
        // Контент вырос — надо прокрутить.
        #expect(policy.shouldPin(contentHeight: 1200, viewportHeight: 300, offsetY: 700) == true)
        // Контент меньше окна — прокручивать нечего.
        #expect(policy.shouldPin(contentHeight: 200, viewportHeight: 300, offsetY: 0) == false)
    }

    @Test("Отмотка вверх больше 24 pt отлипает")
    func unsticksOnScrollUp() {
        var policy = AutoscrollPolicy()
        policy.userScrolled(contentHeight: 1000, viewportHeight: 300, offsetY: 600)   // до низа 100
        #expect(policy.isStuck == false)
        #expect(policy.shouldPin(contentHeight: 1400, viewportHeight: 300, offsetY: 600) == false)
    }

    @Test("Граница 24 pt: ровно 24 — ещё прилип, 25 — уже нет")
    func boundary() {
        var policy = AutoscrollPolicy()
        policy.userScrolled(contentHeight: 1000, viewportHeight: 300, offsetY: 676)   // 24
        #expect(policy.isStuck == true)
        policy.userScrolled(contentHeight: 1000, viewportHeight: 300, offsetY: 675)   // 25
        #expect(policy.isStuck == false)
    }

    @Test("Возврат к низу — снова прилипает")
    func resticksWhenBackAtBottom() {
        var policy = AutoscrollPolicy()
        policy.userScrolled(contentHeight: 1000, viewportHeight: 300, offsetY: 100)
        #expect(policy.isStuck == false)
        policy.userScrolled(contentHeight: 1000, viewportHeight: 300, offsetY: 690)
        #expect(policy.isStuck == true)
        #expect(policy.shouldPin(contentHeight: 1100, viewportHeight: 300, offsetY: 690) == true)
    }

    @Test("reset возвращает прилипание, unstick снимает")
    func resetAndUnstick() {
        var policy = AutoscrollPolicy()
        policy.userScrolled(contentHeight: 1000, viewportHeight: 300, offsetY: 0)
        #expect(policy.isStuck == false)
        policy.reset()
        #expect(policy.isStuck == true)
        policy.unstick()
        #expect(policy.isStuck == false)
        #expect(policy.shouldPin(contentHeight: 2000, viewportHeight: 300, offsetY: 0) == false)
    }

    @Test("distanceFromBottom не уходит в минус при перескролле")
    func distanceClampsAtZero() {
        let policy = AutoscrollPolicy()
        #expect(policy.distanceFromBottom(contentHeight: 500, viewportHeight: 300, offsetY: 200) == 0)
        #expect(policy.distanceFromBottom(contentHeight: 500, viewportHeight: 300, offsetY: 400) == 0)
        #expect(policy.distanceFromBottom(contentHeight: 700, viewportHeight: 300, offsetY: 100) == 300)
        #expect(policy.distanceFromBottom(contentHeight: 200, viewportHeight: 300, offsetY: 0) == 0)
    }

    @Test("Свой порог прилипания")
    func customThreshold() {
        var policy = AutoscrollPolicy(stickIfWithin: 100)
        policy.userScrolled(contentHeight: 1000, viewportHeight: 300, offsetY: 620)   // 80 от низа
        #expect(policy.isStuck == true)
        policy.userScrolled(contentHeight: 1000, viewportHeight: 300, offsetY: 500)   // 200
        #expect(policy.isStuck == false)
    }
}
