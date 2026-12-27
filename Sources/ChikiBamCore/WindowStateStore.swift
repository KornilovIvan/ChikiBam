import Foundation

/// Чтение и атомарная запись `window-state.json` в каталоге данных приложения.
public final class WindowStateStore {
    private let fileURL: URL

    public init(fileURL: URL = AppInfo.dataDirectory.appendingPathComponent(AppInfo.windowStateFileName)) {
        self.fileURL = fileURL
    }

    /// Состояние из файла; `nil`, если файла нет или он повреждён.
    public func load() -> WindowState? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(WindowState.self, from: data)
    }

    /// Атомарная запись (temp-файл + rename), каталог создаётся при необходимости.
    public func save(_ state: WindowState) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state)
        try data.write(to: fileURL, options: .atomic)
    }
}
