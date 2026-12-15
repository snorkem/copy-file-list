import CopyFileListKit
import Foundation

/// A run log that keeps what it is given, so tests can check what was reported.
final class RecordingLog: RunLogging, @unchecked Sendable {
    struct Line: Equatable {
        var message: String
        var console: Bool
    }

    private let lock = NSLock()
    private var storedLines: [Line] = []
    private var storedDebug: [String] = []
    private var storedMissing: [String] = []
    private var storedExisting: [String] = []

    func log(_ message: String, console: Bool) {
        lock.withLock { storedLines.append(Line(message: message, console: console)) }
    }

    func debug(_ message: String) {
        lock.withLock { storedDebug.append(message) }
    }

    func logMissing(_ name: String) {
        lock.withLock { storedMissing.append(name) }
    }

    func logExisting(_ fileName: String) {
        lock.withLock { storedExisting.append(fileName) }
    }

    /// Every line logged, in order.
    var lines: [Line] { lock.withLock { storedLines } }

    /// The text of every line logged, in order.
    var messages: [String] { lines.map(\.message) }

    /// The lines that went to the console as well as the log file.
    var consoleMessages: [String] { lines.filter(\.console).map(\.message) }

    /// The lines that went to the log file only.
    var fileOnlyMessages: [String] { lines.filter { !$0.console }.map(\.message) }

    var debugMessages: [String] { lock.withLock { storedDebug } }
    var missing: [String] { lock.withLock { storedMissing } }
    var existing: [String] { lock.withLock { storedExisting } }

    /// Whether any logged line contains the text.
    func contains(_ text: String) -> Bool {
        messages.contains { $0.contains(text) }
    }
}
