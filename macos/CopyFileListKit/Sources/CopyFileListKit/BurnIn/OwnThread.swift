import Foundation
import os

/// Runs work that waits on the system on a thread of its own, and hands back what it returns.
///
/// Swift's tasks share a small set of threads, one for each processor core. Decoding video and
/// recognising text wait on the system for each frame, and macOS needs one of those shared
/// threads free to deliver it: when every one of them is waiting for a frame, none ever arrives.
/// So work that decodes video goes through here, where it holds none of the shared threads.
///
/// - Parameter work: The work. It is given a question to ask now and then: has the task that is
///   waiting for it been cancelled?
func onOwnThread<Value: Sendable>(
    _ work: @escaping @Sendable (_ isCancelled: @escaping @Sendable () -> Bool) throws -> Value
) async throws -> Value {
    let cancelled = OSAllocatedUnfairLock(initialState: false)
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
            let thread = Thread {
                continuation.resume(with: Result { try work { cancelled.withLock { $0 } } })
            }
            thread.name = "Copy File List video work"
            thread.qualityOfService = .userInitiated
            // Text recognition goes deep; a thread made by hand gets a small stack unless asked
            thread.stackSize = 4 << 20
            thread.start()
        }
    } onCancel: {
        cancelled.withLock { $0 = true }
    }
}
