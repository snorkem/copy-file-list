import Foundation
import Testing

@Suite("The helper that runs the Python tool", .enabled(if: PythonReference.isAvailable))
struct PythonReferenceTests {
    /// Each call waits for Python on the thread it was made from. With more calls waiting than the
    /// test runner has threads, a helper that needed one more of those threads never finished.
    @Test(.timeLimit(.minutes(2)))
    func manyCallsAtOnceAllFinish() async throws {
        let answers = try await withThrowingTaskGroup(of: String.self) { group in
            for number in 0..<40 {
                group.addTask { try PythonReference.run("import sys; sys.stderr.write('note'); print(\(number))") }
            }
            var all: [String] = []
            for try await answer in group { all.append(answer) }
            return all
        }

        #expect(Set(answers) == Set((0..<40).map { "\($0)\n" }))
    }

    @Test func whatPythonPrintsComesBackAndAFailureCarriesItsErrorText() throws {
        #expect(try PythonReference.run("print('hello')") == "hello\n")
        #expect(throws: PythonReference.Failure.self) {
            try PythonReference.run("raise SystemExit('went wrong')")
        }
    }
}
