/// The 64-bit xxHash (XXH64), fed a piece at a time.
///
/// The Python tool checks copies with `xxhash.xxh64`. This is the same hash, so the app and the
/// script report the same digest for the same bytes. It is a check on a copy, not a cryptographic hash.
public struct XXHash64: Sendable {
    private static let prime1: UInt64 = 0x9E37_79B1_85EB_CA87
    private static let prime2: UInt64 = 0xC2B2_AE3D_27D4_EB4F
    private static let prime3: UInt64 = 0x1656_67B1_9E37_79F9
    private static let prime4: UInt64 = 0x85EB_CA77_C2B2_AE63
    private static let prime5: UInt64 = 0x27D4_EB2F_1656_67C5

    /// The input is consumed in stripes of this many bytes, one 8-byte lane per accumulator.
    private static let stripeSize = 32

    private let seed: UInt64
    private var lane1: UInt64
    private var lane2: UInt64
    private var lane3: UInt64
    private var lane4: UInt64
    private var totalBytes: UInt64 = 0

    /// Bytes waiting for enough company to fill a stripe. Always shorter than a stripe.
    private var pending: [UInt8] = []

    /// Starts a hash. The Python tool always uses seed 0.
    public init(seed: UInt64 = 0) {
        self.seed = seed
        lane1 = seed &+ Self.prime1 &+ Self.prime2
        lane2 = seed &+ Self.prime2
        lane3 = seed
        lane4 = seed &- Self.prime1
        pending.reserveCapacity(Self.stripeSize)
    }

    /// Adds bytes to the hash. Feeding the input in one piece or in many gives the same digest.
    public mutating func update(_ bytes: UnsafeRawBufferPointer) {
        guard !bytes.isEmpty else { return }
        totalBytes &+= UInt64(bytes.count)
        var offset = 0

        if !pending.isEmpty {
            let wanted = min(Self.stripeSize - pending.count, bytes.count)
            pending.append(contentsOf: UnsafeRawBufferPointer(rebasing: bytes[..<wanted]))
            offset = wanted
            guard pending.count == Self.stripeSize else { return }
            pending.withUnsafeBytes { consumeStripe($0, at: 0) }
            pending.removeAll(keepingCapacity: true)
        }

        while bytes.count - offset >= Self.stripeSize {
            consumeStripe(bytes, at: offset)
            offset += Self.stripeSize
        }

        if offset < bytes.count {
            pending.append(contentsOf: UnsafeRawBufferPointer(rebasing: bytes[offset...]))
        }
    }

    /// The hash of everything added so far. More bytes can be added afterwards.
    public func digest() -> UInt64 {
        var hash: UInt64
        if totalBytes >= UInt64(Self.stripeSize) {
            hash = Self.rotateLeft(lane1, 1) &+ Self.rotateLeft(lane2, 7)
                &+ Self.rotateLeft(lane3, 12) &+ Self.rotateLeft(lane4, 18)
            for lane in [lane1, lane2, lane3, lane4] {
                hash = (hash ^ Self.round(0, lane)) &* Self.prime1 &+ Self.prime4
            }
        } else {
            // Less than one stripe was ever seen, so the lanes were never used
            hash = seed &+ Self.prime5
        }
        hash &+= totalBytes

        pending.withUnsafeBytes { tail in
            var offset = 0
            while tail.count - offset >= 8 {
                hash ^= Self.round(0, Self.word64(tail, at: offset))
                hash = Self.rotateLeft(hash, 27) &* Self.prime1 &+ Self.prime4
                offset += 8
            }
            if tail.count - offset >= 4 {
                let word = UInt32(littleEndian: tail.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
                hash ^= UInt64(word) &* Self.prime1
                hash = Self.rotateLeft(hash, 23) &* Self.prime2 &+ Self.prime3
                offset += 4
            }
            while offset < tail.count {
                hash ^= UInt64(tail[offset]) &* Self.prime5
                hash = Self.rotateLeft(hash, 11) &* Self.prime1
                offset += 1
            }
        }

        hash ^= hash >> 33
        hash &*= Self.prime2
        hash ^= hash >> 29
        hash &*= Self.prime3
        hash ^= hash >> 32
        return hash
    }

    /// A digest as 16 lower-case hexadecimal digits, the way Python's `hexdigest()` writes it.
    public static func hexDigest(_ value: UInt64) -> String {
        let digits = String(value, radix: 16)
        return String(repeating: "0", count: 16 - digits.count) + digits
    }

    private mutating func consumeStripe(_ bytes: UnsafeRawBufferPointer, at offset: Int) {
        lane1 = Self.round(lane1, Self.word64(bytes, at: offset))
        lane2 = Self.round(lane2, Self.word64(bytes, at: offset + 8))
        lane3 = Self.round(lane3, Self.word64(bytes, at: offset + 16))
        lane4 = Self.round(lane4, Self.word64(bytes, at: offset + 24))
    }

    private static func word64(_ bytes: UnsafeRawBufferPointer, at offset: Int) -> UInt64 {
        // The hash is defined over little-endian words, whatever the machine's own byte order
        UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt64.self))
    }

    private static func round(_ lane: UInt64, _ input: UInt64) -> UInt64 {
        rotateLeft(lane &+ input &* prime2, 31) &* prime1
    }

    private static func rotateLeft(_ value: UInt64, _ count: UInt64) -> UInt64 {
        (value << count) | (value >> (64 - count))
    }
}
