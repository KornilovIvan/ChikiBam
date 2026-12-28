import Foundation

/// Сборка тела `multipart/form-data` (распознавание речи, проверка ключей).
public struct MultipartForm: Sendable {
    private struct Part: Sendable {
        var name: String
        var filename: String?
        var contentType: String?
        var data: Data
    }

    public let boundary: String
    private var parts: [Part] = []

    public init(boundary: String = "ChikiBam-\(UUID().uuidString)") {
        self.boundary = boundary
    }

    public var contentType: String {
        "multipart/form-data; boundary=\(boundary)"
    }

    public mutating func addField(name: String, value: String) {
        parts.append(Part(name: name, filename: nil, contentType: nil, data: Data(value.utf8)))
    }

    public mutating func addFile(name: String, filename: String, contentType: String, data: Data) {
        parts.append(Part(name: name, filename: filename, contentType: contentType, data: data))
    }

    public func body() -> Data {
        var body = Data()
        for part in parts {
            body.append(contentsOf: Array("--\(boundary)\r\n".utf8))
            var disposition = "Content-Disposition: form-data; name=\"\(part.name)\""
            if let filename = part.filename {
                disposition += "; filename=\"\(filename)\""
            }
            body.append(contentsOf: Array((disposition + "\r\n").utf8))
            if let contentType = part.contentType {
                body.append(contentsOf: Array("Content-Type: \(contentType)\r\n".utf8))
            }
            body.append(contentsOf: Array("\r\n".utf8))
            body.append(part.data)
            body.append(contentsOf: Array("\r\n".utf8))
        }
        body.append(contentsOf: Array("--\(boundary)--\r\n".utf8))
        return body
    }
}
