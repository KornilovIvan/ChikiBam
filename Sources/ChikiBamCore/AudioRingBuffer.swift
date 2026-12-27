import Foundation
import os

/// Кольцевой буфер Float-сэмплов: один писатель (аудио-колбэк), один читатель (таймер 50 мс).
/// Запись неблокирующая: при контеншене или переполнении кадр отбрасывается (счётчик `overruns`).
public final class AudioRingBuffer: @unchecked Sendable {
    private let capacity: Int
    private let storage: UnsafeMutablePointer<Float>
    private var writeIndex = 0
    private var readIndex = 0
    private var lock = os_unfair_lock()
    private var overrunCount: UInt64 = 0

    public init(capacity: Int) {
        let cap = max(1, capacity)
        self.capacity = cap
        self.storage = .allocate(capacity: cap)
        self.storage.initialize(repeating: 0, count: cap)
    }

    deinit {
        storage.deallocate()
    }

    /// Сколько кадров отброшено (приблизительно: читается без блокировки писателя).
    public var overruns: UInt64 {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return overrunCount
    }

    /// Запись из аудио-колбэка: без аллокаций и без блокирующего лока.
    /// Возвращает число записанных сэмплов (0 — кадр отброшен).
    @discardableResult
    public func tryWrite(_ samples: UnsafePointer<Float>, count: Int) -> Int {
        guard count > 0 else { return 0 }
        guard os_unfair_lock_trylock(&lock) else {
            overrunCount &+= 1
            return 0
        }
        defer { os_unfair_lock_unlock(&lock) }

        let free = capacity - (writeIndex - readIndex)
        guard count <= free else {
            overrunCount &+= 1
            return 0
        }

        let start = writeIndex % capacity
        let first = min(count, capacity - start)
        storage.advanced(by: start).update(from: samples, count: first)
        if count > first {
            storage.update(from: samples.advanced(by: first), count: count - first)
        }
        writeIndex += count
        return count
    }

    @discardableResult
    public func tryWrite(_ samples: [Float]) -> Int {
        samples.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return 0 }
            return tryWrite(base, count: buffer.count)
        }
    }

    /// Забрать все накопленные сэмплы (порядок сохраняется).
    @discardableResult
    public func drain(into buffer: inout [Float]) -> Int {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }

        buffer.removeAll(keepingCapacity: true)
        let available = writeIndex - readIndex
        guard available > 0 else { return 0 }

        let start = readIndex % capacity
        let first = min(available, capacity - start)
        buffer.append(contentsOf: UnsafeBufferPointer(start: storage.advanced(by: start), count: first))
        if available > first {
            buffer.append(contentsOf: UnsafeBufferPointer(start: storage, count: available - first))
        }
        readIndex = writeIndex
        return available
    }
}
