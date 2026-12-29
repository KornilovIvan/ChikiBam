import Foundation

/// Текст ошибки для пользователя и лога (`LocalizedError`, как `err.message` эталона).
public enum ErrorText {
    public static func describe(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        return String(describing: error)
    }
}
