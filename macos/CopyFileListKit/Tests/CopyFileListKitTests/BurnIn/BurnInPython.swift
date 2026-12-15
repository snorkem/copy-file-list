import Foundation

/// Shared pieces for the burn-in tests that ask the Python tool for the expected answer.
enum BurnInPython {
    /// The Python tests folder, which holds `burnin_helpers.py` (pretend text, the fake engine and reader).
    static var testsFolder: String {
        PythonReference.repositoryRoot.appendingPathComponent("tests").path
    }

    /// Python that every burn-in comparison starts with.
    ///
    /// Numbers cross between the two languages as the sixteen hex digits of their bits, so a
    /// comparison is exact and cannot be blurred by how either side prints a decimal.
    static var prelude: String {
        """
        import json, struct
        sys.path.insert(0, \(PythonReference.quoted(testsFolder)))

        def bits(value):
            return '%016x' % struct.unpack('>Q', struct.pack('>d', float(value)))[0]

        def unbits(text):
            return struct.unpack('>d', struct.pack('>Q', int(text, 16)))[0]

        """
    }

    /// The bits of a number, as Python's `bits` writes them.
    static func bits(_ value: Double) -> String {
        let digits = String(value.bitPattern, radix: 16)
        return String(repeating: "0", count: 16 - digits.count) + digits
    }

    /// The number whose bits Python's `bits` wrote.
    static func number(_ bits: String) -> Double {
        Double(bitPattern: UInt64(bits, radix: 16) ?? 0)
    }

    /// Runs Python after the prelude and returns what it printed.
    ///
    /// `PythonReference` waits for Python on the thread that calls it. Swift Testing runs tests on
    /// a small pool of threads, and when every one of them is waiting like that, the work
    /// `PythonReference` itself hands to the pool can never start and the whole test run hangs.
    /// The burn-in suites have more Python comparisons than the pool has threads, so each call is
    /// made from a thread of its own and the test only awaits the answer.
    static func run(_ code: String, arguments: [String] = [], input: String? = nil) async throws -> String {
        let script = prelude + code
        return try await withCheckedThrowingContinuation { continuation in
            Thread {
                continuation.resume(with: Result { try PythonReference.run(script, arguments: arguments, input: input) })
            }.start()
        }
    }

    /// Runs Python after the prelude, giving it `input` as JSON on standard input, and decodes the JSON it prints.
    static func json<Input: Encodable, Output: Decodable>(_ code: String, input: Input) async throws -> Output {
        let encoded = String(decoding: try JSONEncoder().encode(input), as: UTF8.self)
        let output = try await run(code, input: encoded)
        return try JSONDecoder().decode(Output.self, from: Data(output.utf8))
    }

    /// Runs Python after the prelude and decodes the JSON it prints.
    static func json<Output: Decodable>(_ code: String, arguments: [String] = []) async throws -> Output {
        let output = try await run(code, arguments: arguments)
        return try JSONDecoder().decode(Output.self, from: Data(output.utf8))
    }
}
