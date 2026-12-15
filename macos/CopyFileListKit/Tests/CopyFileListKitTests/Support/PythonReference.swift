import Foundation

/// Runs the Python tool, so tests can check that the Swift engine gives the same answers.
///
/// The interpreter is the one named by the `COPYFILELIST_PYTHON` environment variable, or the
/// project's `venv`. Tests that need it carry `.enabled(if: PythonReference.isAvailable)` and are
/// skipped on a machine without it.
enum PythonReference {
    struct Failure: Error, CustomStringConvertible {
        var status: Int32
        var output: String
        var description: String { "Python exited with status \(status):\n\(output)" }
    }

    /// The top folder of the repository, which holds `copy_file_list.py`.
    static let repositoryRoot: URL = {
        // .../macos/CopyFileListKit/Tests/CopyFileListKitTests/Support/PythonReference.swift
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<6 { url.deleteLastPathComponent() }
        return url
    }()

    static let interpreter: URL? = {
        let manager = FileManager.default
        if let named = ProcessInfo.processInfo.environment["COPYFILELIST_PYTHON"], !named.isEmpty {
            return manager.isExecutableFile(atPath: named) ? URL(fileURLWithPath: named) : nil
        }
        let local = repositoryRoot.appendingPathComponent("venv/bin/python")
        return manager.isExecutableFile(atPath: local.path) ? local : nil
    }()

    static var isAvailable: Bool { interpreter != nil }

    /// Runs a piece of Python with the repository and its `src` folder on the import path.
    ///
    /// - Returns: What the code printed.
    static func run(_ code: String, arguments: [String] = [], input: String? = nil) throws -> String {
        let setup = """
            import sys
            sys.path.insert(0, \(quoted(repositoryRoot.path)))
            sys.path.insert(0, \(quoted(repositoryRoot.appendingPathComponent("src").path)))

            """
        let result = try launch(["-c", setup + code] + arguments, input: input)
        guard result.status == 0 else { throw Failure(status: result.status, output: result.output + result.errors) }
        return result.output
    }

    /// Runs a piece of Python that prints JSON, and decodes what it printed.
    static func json<Value: Decodable>(_ type: Value.Type = Value.self, _ code: String,
                                       arguments: [String] = [], input: String? = nil) throws -> Value {
        let output = try run(code, arguments: arguments, input: input)
        return try JSONDecoder().decode(Value.self, from: Data(output.utf8))
    }

    /// Runs `copy_file_list.py` with the given arguments.
    ///
    /// - Returns: Its exit status and everything it printed, standard output followed by standard error.
    static func runTool(_ arguments: [String]) throws -> (status: Int32, output: String) {
        let script = repositoryRoot.appendingPathComponent("copy_file_list.py").path
        let result = try launch([script] + arguments, input: nil)
        return (result.status, result.output + result.errors)
    }

    private static func launch(_ arguments: [String], input: String?) throws -> (status: Int32, output: String, errors: String) {
        guard let interpreter else { throw Failure(status: -1, output: "No Python interpreter was found") }
        let process = Process()
        process.executableURL = interpreter
        process.arguments = arguments
        process.currentDirectoryURL = repositoryRoot
        var environment = ProcessInfo.processInfo.environment
        environment["PYTHONDONTWRITEBYTECODE"] = "1"
        process.environment = environment

        let output = Pipe(), errors = Pipe(), inputPipe = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = inputPipe
        try process.run()

        // Both pipes are drained while the process runs, so a long report cannot fill one and stall it
        let errorReader = Task.detached { errors.fileHandleForReading.readDataToEndOfFile() }
        if let input { inputPipe.fileHandleForWriting.write(Data(input.utf8)) }
        try inputPipe.fileHandleForWriting.close()
        let outputData = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let errorData = errorReader.syncValue()
        return (process.terminationStatus, String(decoding: outputData, as: UTF8.self), String(decoding: errorData, as: UTF8.self))
    }

    /// A Python string literal for the text.
    static func quoted(_ text: String) -> String {
        // JSON string syntax is also valid Python, once the surrounding brackets are removed and
        // as long as slashes are left alone ("\/" is not a Python escape)
        let data = try! JSONSerialization.data(withJSONObject: [text], options: [.withoutEscapingSlashes])
        return String(String(decoding: data, as: UTF8.self).dropFirst().dropLast())
    }
}

private extension Task where Failure == Never, Success: Sendable {
    /// Waits for the task from code that is not asynchronous.
    func syncValue() -> Success {
        let semaphore = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: Success?
        Task<Void, Never>.detached {
            result = await self.value
            semaphore.signal()
        }
        semaphore.wait()
        return result!
    }
}
