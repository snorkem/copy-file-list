import CopyFileListKit
import Foundation
import Testing

@Suite struct XXHash64Tests {
    /// Bytes that follow a fixed pattern, so every run hashes the same input.
    static func sampleBytes(_ count: Int) -> Data {
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        var data = Data(capacity: count)
        for _ in 0..<count {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            data.append(UInt8(truncatingIfNeeded: state >> 33))
        }
        return data
    }

    static func hexDigest(of data: Data, seed: UInt64 = 0, pieces: [Int] = []) -> String {
        var hasher = XXHash64(seed: seed)
        var offset = 0
        // The pieces are fed in turn, then whatever is left in one go
        for piece in pieces + [data.count] {
            let end = min(data.count, offset + piece)
            data.subdata(in: offset..<end).withUnsafeBytes { hasher.update($0) }
            offset = end
        }
        return XXHash64.hexDigest(hasher.digest())
    }

    static func pythonHexDigests(of inputs: [Data], seed: UInt64 = 0) async throws -> [String] {
        try await PythonCalls.shared.json([String].self, """
            import base64, json, xxhash
            seed = int(sys.argv[1])
            inputs = [base64.b64decode(text) for text in json.loads(sys.stdin.read())]
            print(json.dumps([xxhash.xxh64(data, seed=seed).hexdigest() for data in inputs]))
            """, arguments: [String(seed)],
            input: String(decoding: try JSONEncoder().encode(inputs.map { $0.base64EncodedString() }), as: UTF8.self))
    }

    @Test func emptyInputGivesTheReferenceDigest() {
        #expect(XXHash64.hexDigest(XXHash64().digest()) == "ef46db3751d8e999")
    }

    @Test func shortTextGivesTheReferenceDigests() {
        #expect(Self.hexDigest(of: Data("a".utf8)) == "d24ec4f1a98c6e5b")
        #expect(Self.hexDigest(of: Data("abc".utf8)) == "44bc2cf5ad770999")
    }

    @Test func hexDigestIsSixteenLowerCaseDigitsWithLeadingZeros() {
        #expect(XXHash64.hexDigest(0) == "0000000000000000")
        #expect(XXHash64.hexDigest(0xAB) == "00000000000000ab")
        #expect(XXHash64.hexDigest(.max) == "ffffffffffffffff")
    }

    @Test func digestCanBeReadPartWayAndTheHashingCarriedOn() {
        let data = Self.sampleBytes(100)
        var hasher = XXHash64()
        data.prefix(40).withUnsafeBytes { hasher.update($0) }
        #expect(XXHash64.hexDigest(hasher.digest()) == Self.hexDigest(of: data.prefix(40)))
        data.suffix(60).withUnsafeBytes { hasher.update($0) }
        #expect(XXHash64.hexDigest(hasher.digest()) == Self.hexDigest(of: data))
    }

    @Test func digestDoesNotDependOnHowTheInputIsSplit() {
        let data = Self.sampleBytes(5_000)
        let whole = Self.hexDigest(of: data)
        let splits: [[Int]] = [[1], [31], [32], [33], [1, 1, 1], [7, 13, 64, 1, 500], [3, 29, 32, 31, 1, 33, 1000],
                               [4096], Array(repeating: 1, count: 100), Array(repeating: 17, count: 200), [0, 5, 0, 27, 0]]
        for pieces in splits {
            #expect(Self.hexDigest(of: data, pieces: pieces) == whole, "split \(pieces)")
        }
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func givesTheSameDigestsAsPythonXXHash() async throws {
        let sizes = [0, 1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17, 31, 32, 33, 63, 64, 65, 95, 96, 97, 255, 1_000, 4_096, 5_000, 70_001]
        let inputs = sizes.map(Self.sampleBytes)
        let expected = try await Self.pythonHexDigests(of: inputs)
        for (input, python) in zip(inputs, expected) {
            #expect(Self.hexDigest(of: input) == python, "\(input.count) bytes")
        }
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func givesTheSameDigestsAsPythonXXHashWhenFedInUnevenPieces() async throws {
        let data = Self.sampleBytes(9_999)
        let python = try #require(try await Self.pythonHexDigests(of: [data]).first)
        #expect(Self.hexDigest(of: data, pieces: [1, 30, 2, 33, 4_096, 5]) == python)
        #expect(Self.hexDigest(of: data, pieces: Array(repeating: 31, count: 300)) == python)
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func givesTheSameDigestsAsPythonXXHashWithASeed() async throws {
        let inputs = [0, 5, 32, 1_000].map(Self.sampleBytes)
        let seed: UInt64 = 0xDEAD_BEEF_0BAD_F00D
        let expected = try await Self.pythonHexDigests(of: inputs, seed: seed)
        for (input, python) in zip(inputs, expected) {
            #expect(Self.hexDigest(of: input, seed: seed) == python, "\(input.count) bytes")
        }
    }
}
