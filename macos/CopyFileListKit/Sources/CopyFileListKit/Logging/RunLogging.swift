/// Where the engine reports what it does during a run.
///
/// The Python tool writes some lines to the console and the log file, and others to the log file
/// only. `console` keeps that distinction, so a log written by the app reads like one written by
/// the script.
public protocol RunLogging: Sendable {
    /// Adds a line to the run log. Pass `console: false` for a line that belongs in the log file only.
    func log(_ message: String, console: Bool)

    /// Adds a line to the debug log, when one is being kept.
    func debug(_ message: String)

    /// Records a name that was not found, as a line of `LOG.missing.txt`.
    func logMissing(_ name: String)

    /// Records a file that was already at the destination, as a line of `LOG.existing.txt`.
    func logExisting(_ fileName: String)
}

extension RunLogging {
    /// Adds a line to the run log and the console.
    public func log(_ message: String) {
        log(message, console: true)
    }
}

/// A log that discards everything.
public struct NoLog: RunLogging {
    public init() {}

    public func log(_ message: String, console: Bool) {}
    public func debug(_ message: String) {}
    public func logMissing(_ name: String) {}
    public func logExisting(_ fileName: String) {}
}
