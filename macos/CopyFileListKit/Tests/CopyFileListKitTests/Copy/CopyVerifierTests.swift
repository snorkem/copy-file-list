@testable import CopyFileListKit
import Foundation
import Testing

@Suite struct CopyVerifierTests {
    let tree = try! TempTree()

    // MARK: Hash of a whole file

    @Test(.enabled(if: PythonReference.isAvailable), arguments: [0, 11, 4_095, 4_096, 4_097, 100_000])
    func fullHashIsTheSameAsPythons(size: Int) async throws {
        let file = try tree.file("clip.mov", data: XXHash64Tests.sampleBytes(size))
        let python = try await PythonCalls.shared.run(CopyTestSupport.pythonCopier + """
            print(copier._calculate_file_hash(sys.argv[1]), end='')
            """, arguments: [file.path])

        let hash = try CopyVerifier.hash(of: file)

        #expect(hash.hex == python)
        #expect(!hash.sampled)
    }

    @Test func fullHashIsTheHashOfTheFilesBytes() throws {
        let data = XXHash64Tests.sampleBytes(3_000_000)
        let file = try tree.file("clip.mov", data: data)

        #expect(try CopyVerifier.hash(of: file).hex == XXHash64Tests.hexDigest(of: data))
    }

    // MARK: Sampled hash

    @Test func theSampledHashStartsAboveOneGibibyte() {
        #expect(CopyVerifier.sampleThreshold == 1_073_741_824)
    }

    @Test func aFileAtTheThresholdIsHashedInFullAndOneByteOverIsSampled() throws {
        let atThreshold = try tree.file("at.mov", bytes: 1_000)
        let over = try tree.file("over.mov", bytes: 1_001)

        #expect(try CopyVerifier.hash(of: atThreshold, sampleAbove: 1_000).sampled == false)
        #expect(try CopyVerifier.hash(of: over, sampleAbove: 1_000).sampled == true)
    }

    /// Sizes either side of each rule in the sampling: shorter than one sample, with and without
    /// the last sample, with and without the middle one.
    @Test(.enabled(if: PythonReference.isAvailable),
          arguments: [1, 10, 16_383, 16_384, 16_385, 20_000, 32_768, 32_769, 40_000, 49_152, 49_153, 49_154, 100_000, 1_000_001])
    func sampledHashIsTheSameAsPythons(size: Int) async throws {
        let file = try tree.file("clip.mov", data: XXHash64Tests.sampleBytes(size))
        let python = try await PythonCalls.shared.run(CopyTestSupport.pythonCopier + """
            print(copier._calculate_sample_hash(sys.argv[1]), end='')
            """, arguments: [file.path])

        let hash = try CopyVerifier.hash(of: file, sampleAbove: 0)

        #expect(hash.hex == python)
        #expect(hash.sampled)
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func sampledHashCoversTheFirstMiddleAndLastSixteenKibibytes() async throws {
        let file = try tree.file("clip.mov", data: XXHash64Tests.sampleBytes(100_000))
        let python = try await PythonCalls.shared.run("""
            import xxhash
            data = open(sys.argv[1], 'rb').read()
            size, sample = len(data), 16 * 1024
            middle = size // 2 - sample // 2
            slices = data[:sample] + data[middle:middle + sample] + data[size - sample:]
            print(xxhash.xxh64(slices).hexdigest(), end='')
            """, arguments: [file.path])

        #expect(try CopyVerifier.hash(of: file, sampleAbove: 50_000).hex == python)
    }

    @Test func sampledHashDoesNotSeeAChangeBetweenTheSamples() throws {
        var data = XXHash64Tests.sampleBytes(100_000)
        let original = try tree.file("a.mov", data: data)
        data[30_000] ^= 0xFF   // after the first 16 KiB and before the middle 16 KiB
        let changed = try tree.file("b.mov", data: data)

        #expect(try CopyVerifier.hash(of: original, sampleAbove: 50_000).hex
                    == CopyVerifier.hash(of: changed, sampleAbove: 50_000).hex)
        #expect(try CopyVerifier.hash(of: original).hex != CopyVerifier.hash(of: changed).hex)
    }

    @Test(arguments: [0, 16_383, 41_808, 58_191, 83_616, 99_999])
    func sampledHashSeesAChangeInsideASample(offset: Int) throws {
        var data = XXHash64Tests.sampleBytes(100_000)
        let original = try tree.file("a.mov", data: data)
        data[offset] ^= 0xFF
        let changed = try tree.file("b.mov", data: data)

        #expect(try CopyVerifier.hash(of: original, sampleAbove: 50_000).hex
                    != CopyVerifier.hash(of: changed, sampleAbove: 50_000).hex)
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func aSparseFileJustOverOneGibibyteIsSampledAndHashesAsInPython() async throws {
        let size: UInt64 = 1_073_741_824 + 4_097
        let file = try CopyTestSupport.sparseFile(at: tree.url("big.mov"), size: size, marks: [
            (0, Data("start of the file".utf8)),
            (size / 2 - 5, Data("middle of the file".utf8)),
            (size - 15, Data("end of the file".utf8)),
        ])
        let python = try await PythonCalls.shared.run(CopyTestSupport.pythonCopier + """
            print(copier._calculate_sample_hash(sys.argv[1]), end='')
            """, arguments: [file.path])

        let hash = try CopyVerifier.hash(of: file)

        #expect(hash.sampled)
        #expect(hash.hex == python)
        // The three marks are inside the samples, so a file without them hashes differently
        let blank = try CopyTestSupport.sparseFile(at: tree.url("blank.mov"), size: size)
        #expect(try CopyVerifier.hash(of: blank).hex != hash.hex)
    }

    // MARK: Comparing two files

    @Test func filesOfDifferentSizesDoNotMatchAndAreNotRead() throws {
        let first = try tree.file("a.mov", "source data")
        let second = try tree.file("b.mov", "shorter")
        // With its permissions gone the second file can be measured but not opened, so a hash would throw
        try CopyTestSupport.setPermissions(0o000, of: second)
        defer { try? CopyTestSupport.setPermissions(0o644, of: second) }

        #expect(try CopyVerifier.filesMatch(first, second) == false)
    }

    @Test func filesOfTheSameSizeAndDifferentContentsDoNotMatch() throws {
        let first = try tree.file("a.mov", "same size A")
        let second = try tree.file("b.mov", "same size B")

        #expect(try CopyVerifier.filesMatch(first, second) == false)
    }

    @Test func equalFilesMatch() throws {
        let first = try tree.file("a.mov", "same size A")
        let second = try tree.file("b.mov", "same size A")

        #expect(try CopyVerifier.filesMatch(first, second))
    }

    @Test func largeFilesAreComparedBySampledHash() throws {
        var data = XXHash64Tests.sampleBytes(100_000)
        let first = try tree.file("a.mov", data: data)
        data[30_000] ^= 0xFF
        let second = try tree.file("b.mov", data: data)

        #expect(try CopyVerifier.filesMatch(first, second, sampleAbove: 50_000))
        #expect(try CopyVerifier.filesMatch(first, second) == false)
    }

    @Test func comparingWithAMissingFileThrows() throws {
        let first = try tree.file("a.mov", "source data")

        #expect(throws: CopyError.system(code: ENOENT, path: tree.url("gone.mov").path)) {
            try CopyVerifier.filesMatch(first, tree.url("gone.mov"))
        }
    }

    @Test func aSymbolicLinkIsHashedAsTheFileItPointsTo() throws {
        let target = try tree.file("real/clip.mov", "source data")
        let link = tree.url("link.mov")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        #expect(try CopyVerifier.hash(of: link).hex == CopyVerifier.hash(of: target).hex)
        #expect(try CopyVerifier.filesMatch(link, target))
    }

    // MARK: Errors

    @Test func hashingAMissingFileThrowsTheSystemError() throws {
        let missing = tree.url("gone.mov")

        #expect(throws: CopyError.system(code: ENOENT, path: missing.path)) {
            try CopyVerifier.hash(of: missing)
        }
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func systemErrorsReadAsPythonWritesThem() async throws {
        let missing = tree.url("it's gone.mov")
        let python = try await PythonCalls.shared.run("""
            import os
            try:
                os.path.getsize(sys.argv[1])
            except OSError as error:
                print(str(error), end='')
            try:
                os.replace(sys.argv[1], sys.argv[2])
            except OSError as error:
                print('|' + str(error), end='')
            """, arguments: [missing.path, tree.url("there.mov").path])

        let one = CopyError.system(code: ENOENT, path: missing.path)
        let two = CopyError.system(code: ENOENT, path: missing.path, secondPath: tree.url("there.mov").path)

        #expect("\(one.localizedDescription)|\(two.localizedDescription)" == python)
    }

    @Test func aFailedVerificationReadsAsInPython() {
        #expect(CopyError.verificationFailed.localizedDescription == "File verification failed")
    }
}
