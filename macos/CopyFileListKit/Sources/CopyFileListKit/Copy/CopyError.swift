import Foundation

/// Why a file could not be copied, checked or measured.
public enum CopyError: LocalizedError, Equatable, Sendable {
    /// A system call failed. `path` is the file it was working on, and `secondPath` the other
    /// file when the call takes two, as a copy or a rename does.
    case system(code: Int32, path: String, secondPath: String? = nil)

    /// The copy does not match its source.
    case verificationFailed

    /// The copy ended without an error, and is not the size of its source.
    case incomplete(arrived: Int64, of: Int64)

    /// The message the Python tool gives for the same failure.
    public var errorDescription: String? {
        switch self {
        case let .system(code, path, secondPath):
            // The text Python gives an OSError, which is what the script writes to its log
            var message = "[Errno \(code)] \(String(cString: strerror(code))): \(Self.pythonQuoted(path))"
            if let secondPath { message += " -> \(Self.pythonQuoted(secondPath))" }
            return message
        case .verificationFailed:
            return "File verification failed"
        case let .incomplete(arrived, size):
            return "The copy is incomplete: \(arrived) of \(size) bytes arrived"
        }
    }

    /// The error for a system call that has just failed, read from `errno`.
    static func lastSystemError(path: String, secondPath: String? = nil) -> CopyError {
        .system(code: errno, path: path, secondPath: secondPath)
    }

    /// A path written the way Python's `repr` writes a string.
    private static func pythonQuoted(_ text: String) -> String {
        // Python prefers single quotes and changes to double quotes only when that saves escaping
        let quote: Character = text.contains("'") && !text.contains("\"") ? "\"" : "'"
        var quoted = String(quote)
        for character in text {
            switch character {
            case "\\": quoted += "\\\\"
            case "\n": quoted += "\\n"
            case "\r": quoted += "\\r"
            case "\t": quoted += "\\t"
            case quote: quoted += "\\\(quote)"
            default: quoted.append(character)
            }
        }
        quoted.append(quote)
        return quoted
    }
}
