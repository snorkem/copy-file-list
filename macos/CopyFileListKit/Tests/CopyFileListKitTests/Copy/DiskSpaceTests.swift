@testable import CopyFileListKit
import Foundation
import Testing

@Suite struct DiskSpaceTests {
    let tree = try! TempTree()

    /// The "Available" column of `df -k` for a folder, in bytes.
    static func dfAvailableBytes(_ folder: URL) throws -> Int64 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/df")
        process.arguments = ["-k", folder.path]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        // The same reading of the output as DiskSpaceChecker.check_available_space
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
        let fields = try #require(lines.dropFirst().first).split(separator: " ", omittingEmptySubsequences: true)
        return try #require(Int64(fields[3])) * 1024
    }

    /// Whether an attempt's figure is as near to `df`'s as two readings a moment apart can be expected to be.
    static func isClose(_ bytes: Int64, to reference: Int64) -> Bool {
        abs(bytes - reference) <= 64 * 1024 * 1024
    }

    // MARK: Space needed

    @Test func requiredSpaceAddsFivePerCent() {
        #expect(DiskSpace.required(for: 0) == 0)
        #expect(DiskSpace.required(for: 1024 * 1024 * 1024) == 1_127_428_096)   // 1,048,576 KB + 52,428 KB
        #expect(DiskSpace.required(for: 100 * 1024) == 105 * 1024)
    }

    @Test func requiredSpaceIsWorkedOutInWholeKilobytesAsInPython() {
        // 1,023 bytes are no whole kilobyte, and 5% of 19 KB is less than one
        #expect(DiskSpace.required(for: 1_023) == 0)
        #expect(DiskSpace.required(for: 19 * 1024 + 1_000) == 19 * 1024)
        #expect(DiskSpace.required(for: 20 * 1024) == 21 * 1024)
    }

    /// Asks Python's own check, with a made-up `df` answer, whether each amount of free space is
    /// enough: it must refuse one kilobyte less than the Swift figure and accept the figure itself.
    @Test(.enabled(if: PythonReference.isAvailable))
    func requiredSpaceIsWherePythonsCheckChangesItsAnswer() async throws {
        let sizes: [Int64] = [0, 1, 1_023, 1_024, 20_479, 20_480, 20_481, 123_456_789, 1_073_741_824,
                              7_000_000_000, 53_687_091_200, 1_099_511_627_776, 4_611_686_018_427_387]
        let cases = sizes.map { [$0, DiskSpace.required(for: $0)] }
        let answers = try await PythonCalls.shared.json([[Bool]].self, """
            import contextlib, io, json
            import copy_file_list

            def enough(folder, required_kb, available_kb):
                report = f"Filesystem 1024-blocks Used Available Capacity Mounted on\\n/dev/disk1 0 0 {available_kb} 0% /\\n"
                copy_file_list.subprocess.check_output = lambda *args, **kwargs: report.encode()
                with contextlib.redirect_stdout(io.StringIO()):
                    return copy_file_list.DiskSpaceChecker.check_available_space(folder, required_kb)

            answers = []
            for size, swift_required in json.loads(sys.stdin.read()):
                required_kb = size // 1024    # as FileProcessor.run passes it
                swift_kb = swift_required // 1024
                answers.append([swift_required % 1024 == 0,
                                swift_kb == 0 or not enough(sys.argv[1], required_kb, swift_kb - 1),
                                enough(sys.argv[1], required_kb, swift_kb)])
            print(json.dumps(answers))
            """, arguments: [tree.root.path], input: String(decoding: try JSONEncoder().encode(cases), as: UTF8.self))

        for (size, answer) in zip(sizes, answers) {
            #expect(answer == [true, true, true], "\(size) bytes")
        }
    }

    // MARK: Space free

    @Test func availableSpaceOfAFolderIsWhatDfReports() throws {
        let folder = try tree.folder("dest")
        var attempts: [(mine: Int64, df: Int64)] = []
        // Other tests and other programs write to the disk all the time, so the two readings are
        // taken a few times and need to agree closely only once
        for _ in 0..<10 {
            let mine = try DiskSpace.availableBytes(at: folder)
            let df = try Self.dfAvailableBytes(folder)
            attempts.append((mine, df))
            if mine % 1024 == 0, Self.isClose(mine, to: df) { break }
        }

        let last = try #require(attempts.last)
        #expect(last.mine > 0)
        #expect(Self.isClose(last.mine, to: last.df), "\(attempts)")
    }

    @Test func aFolderThatDoesNotExistYetGivesItsVolumesFigure() throws {
        let missing = tree.url("not/made/yet")
        var attempts: [(missing: Int64, root: Int64)] = []
        for _ in 0..<10 {
            attempts.append((try DiskSpace.availableBytes(at: missing), try DiskSpace.availableBytes(at: tree.root)))
            if let last = attempts.last, Self.isClose(last.missing, to: last.root) { break }
        }

        let last = try #require(attempts.last)
        #expect(last.missing > 0)
        #expect(Self.isClose(last.missing, to: last.root), "\(attempts)")
        #expect(!tree.exists("not"), "Measuring must not create the folder")
    }

    @Test func aFolderWithNoParentThatExistsIsMeasuredAtTheTopOfTheDisk() throws {
        #expect(try DiskSpace.availableBytes(at: URL(fileURLWithPath: "/no-such-folder-\(UUID().uuidString)/sub")) > 0)
    }

    @Test func aFolderOnAnotherVolumeIsMeasuredOnThatVolume() throws {
        // /dev is its own small file system, with a figure unlike the startup disk's
        let dev = try DiskSpace.availableBytes(at: URL(fileURLWithPath: "/dev"))
        #expect(dev == (try Self.dfAvailableBytes(URL(fileURLWithPath: "/dev"))))
    }
}
