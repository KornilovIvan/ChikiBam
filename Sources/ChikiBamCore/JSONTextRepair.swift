import Foundation

/// Починка JSON с одиночными surrogate-escape.
///
/// `String.slice(0, 16000)` в Electron-версии может разрезать emoji пополам:
/// в `chats.json` остаётся `\udfa4` без пары. JavaScript/Python такой файл
/// читают, а Foundation считает его невалидным. Здесь одиночные суррогаты
/// заменяются на `\ufffd`, валидные пары не трогаются.
public enum JSONTextRepair {
    /// Заменить одиночные `\uD800…\uDFFF` на `\uFFFD`.
    public static func repairSurrogates(_ data: Data) -> Data {
        let bytes = [UInt8](data)
        let count = bytes.count
        var out = [UInt8]()
        out.reserveCapacity(count + 16)

        let backslash: UInt8 = 0x5C
        let uChar: UInt8 = 0x75
        let replacement = Array("\\ufffd".utf8)

        func hex(_ byte: UInt8) -> UInt16? {
            switch byte {
            case 0x30...0x39: return UInt16(byte - 0x30)
            case 0x41...0x46: return UInt16(byte - 0x41 + 10)
            case 0x61...0x66: return UInt16(byte - 0x61 + 10)
            default: return nil
            }
        }

        func code(at start: Int) -> UInt16? {
            guard start + 6 <= count,
                  bytes[start] == backslash,
                  bytes[start + 1] == uChar,
                  let h0 = hex(bytes[start + 2]),
                  let h1 = hex(bytes[start + 3]),
                  let h2 = hex(bytes[start + 4]),
                  let h3 = hex(bytes[start + 5]) else {
                return nil
            }
            return (h0 << 12) | (h1 << 8) | (h2 << 4) | h3
        }

        var index = 0
        while index < count {
            let byte = bytes[index]
            guard byte == backslash, index + 1 < count else {
                out.append(byte)
                index += 1
                continue
            }
            // Экранированный бэкслэш (`\\`) — копируем парой, дальше не смотрим.
            if bytes[index + 1] == backslash {
                out.append(byte)
                out.append(backslash)
                index += 2
                continue
            }
            guard let value = code(at: index) else {
                out.append(byte)
                index += 1
                continue
            }
            let isHigh = value >= 0xD800 && value <= 0xDBFF
            let isLow = value >= 0xDC00 && value <= 0xDFFF

            if isHigh {
                if let next = code(at: index + 6), next >= 0xDC00, next <= 0xDFFF {
                    out.append(contentsOf: bytes[index..<(index + 12)])
                    index += 12
                    continue
                }
                out.append(contentsOf: replacement)
                index += 6
                continue
            }
            if isLow {
                out.append(contentsOf: replacement)
                index += 6
                continue
            }
            out.append(contentsOf: bytes[index..<(index + 6)])
            index += 6
        }
        return Data(out)
    }

    /// Декодирование с починкой: сначала как есть, потом после замены одиночных суррогатов.
    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        if let value = try? JSONDecoder().decode(type, from: data) {
            return value
        }
        let repaired = repairSurrogates(data)
        guard repaired != data else { return nil }
        return try? JSONDecoder().decode(type, from: repaired)
    }

    /// `JSONSerialization` с той же починкой.
    public static func object(from data: Data) -> Any? {
        if let value = try? JSONSerialization.jsonObject(with: data) {
            return value
        }
        let repaired = repairSurrogates(data)
        guard repaired != data else { return nil }
        return try? JSONSerialization.jsonObject(with: repaired)
    }
}
