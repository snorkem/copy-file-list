/// A run that has been started: what it reports, and a way to stop it.
public struct RunHandle: Sendable {
    /// Everything the run reports, ending with `RunEvent.finished`. It throws if the run could not start.
    public let events: AsyncThrowingStream<RunEvent, any Error>

    private let onCancel: @Sendable () -> Void

    public init(events: AsyncThrowingStream<RunEvent, any Error>, cancel: @escaping @Sendable () -> Void) {
        self.events = events
        self.onCancel = cancel
    }

    /// Asks the run to stop. It cleans up and still ends with `RunEvent.finished`, marked as cancelled.
    public func cancel() {
        onCancel()
    }
}
