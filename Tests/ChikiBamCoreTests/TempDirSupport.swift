import Foundation

/// Уникальная временная папка для теста (не создаётся — создают по месту).
func makeTempDirectory(_ tag: String) -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("chikibam-\(tag)-\(UUID().uuidString)", isDirectory: true)
}

/// Уникальная временная папка для теста, сразу созданная.
func makeCreatedTempDirectory(_ tag: String) throws -> URL {
    let dir = makeTempDirectory(tag)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}
