@testable import CopyFileListKit
import Foundation
import Testing

/// The brightness sums the tracker does, which the Python tool does with numpy and OpenCV.
/// A tracker makes the Python tool's decisions only if these give the Python tool's numbers.
@Suite struct BurnInBrightnessTests {
    private static func histogram(_ pixels: [UInt8]) -> [Int] {
        var counts = [Int](repeating: 0, count: 256)
        for pixel in pixels { counts[Int(pixel)] += 1 }
        return counts
    }

    // MARK: The level of the text

    @Test func textLevelIsTheNinetyFifthPercentile() {
        #expect(BurnInBrightness.percentile95(of: Self.histogram([200, 200, 200])) == 200)
        #expect(BurnInBrightness.percentile95(of: Self.histogram(Array(0...100))) == 95)
        // Between two pixels the level is worked out in proportion
        #expect(BurnInBrightness.percentile95(of: Self.histogram([0, 255])) == 242.25)
        #expect(BurnInBrightness.percentile95(of: Self.histogram([7])) == 7)
    }

    @Test func noPixelsHaveNoLevel() {
        #expect(BurnInBrightness.percentile95(of: Self.histogram([])) == nil)
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func textLevelIsWhatNumpyGives() async throws {
        var state: UInt64 = 95
        func next(_ limit: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(limit))
        }
        var samples: [[UInt8]] = []
        for index in 0..<400 {
            let count = index < 60 ? index + 1 : 1 + next(700)
            // Text over a dark picture, a bright picture, or noise: the mixes a name's rectangle holds
            let kind = index % 4
            samples.append((0..<count).map { _ in
                switch kind {
                case 0: UInt8(next(256))
                case 1: next(100) < 6 ? UInt8(241 + next(15)) : UInt8(next(60))
                case 2: next(100) < 50 ? 255 : UInt8(next(240))
                default: UInt8(200 + next(56))
                }
            })
        }
        // Few pixels far apart, where the last place of the answer depends on which pixel numpy works from
        samples += [[0, 43], [0, 0, 85], [0, 0, 0, 121], [0, 0, 0, 0, 55], [0, 0, 0, 0, 0, 0, 199], [3, 250], [17, 17, 230]]
        let expected: [String] = try await BurnInPython.json("""
            import numpy
            print(json.dumps([bits(float(numpy.percentile(numpy.array(bytearray.fromhex(sample), dtype=numpy.uint8), 95)))
                              for sample in json.load(sys.stdin)]))
            """, input: samples.map { $0.map { String(format: "%02x", $0) }.joined() })

        for (sample, expected) in zip(samples, expected) {
            let level = try #require(BurnInBrightness.percentile95(of: Self.histogram(sample)))
            #expect(BurnInPython.bits(level) == expected, "\(sample.count) pixels")
        }
    }

    // MARK: Comparing pixels with a level

    @Test func cutSortsPixelsExactlyAsComparingWithTheLevelDoes() {
        let levels: [Double] = [-5, -0.5, 0, 0.25, 1, 119.99, 120, 120.01, 127.5, 180, 191.25, 229.5, 254.999, 255, 255.5,
                                300, 0.75 * 242.25, 0.5 * 242.25, 0.9 * 253.6, .infinity, -.infinity]

        for level in levels {
            let cut = BurnInBrightness.Cut(level)
            for pixel in UInt8.min...UInt8.max {
                #expect(cut.isAbove(pixel) == (Double(pixel) > level), "\(pixel) > \(level)")
                #expect(cut.isBelow(pixel) == (Double(pixel) < level), "\(pixel) < \(level)")
            }
        }
    }

    @Test func nothingIsAboveOrBelowALevelThatIsNotANumber() {
        let cut = BurnInBrightness.Cut(.nan)

        #expect(!cut.isAbove(255) && !cut.isBelow(0))
    }

    // MARK: Clearing specks

    /// The places of the set pixels in a picture of a mask, counted row by row.
    private static func pixels(_ rows: [String]) -> [Int] {
        rows.joined().enumerated().filter { $0.element == "#" }.map(\.offset)
    }

    /// A picture of a mask with the given pixels set.
    private static func rows(_ pixels: [Int], width: Int, height: Int) -> [String] {
        var mask = [Character](repeating: ".", count: width * height)
        for pixel in pixels { mask[pixel] = "#" }
        return stride(from: 0, to: mask.count, by: width).map { String(mask[$0..<($0 + width)]) }
    }

    @Test func openingClearsSpecksAndKeepsBlocks() {
        let before = [
            ".......",
            ".#.....",
            "...##..",
            "...##..",
            "......#",
            ".......",
        ]

        let after = BurnInBrightness.opened(Self.pixels(before), width: 7, height: 6)

        // OpenCV's two by two opening leaves what it keeps one pixel down and to the right
        #expect(after.count == 4)
        #expect(Self.rows(after, width: 7, height: 6) == [
            ".......",
            ".......",
            ".......",
            "....##.",
            "....##.",
            ".......",
        ])
    }

    @Test func openingTreatsTheEdgesAsOpenCVDoes() {
        let before = [
            "##...#",
            "##....",
            "......",
            "....##",
            "....##",
        ]

        let after = BurnInBrightness.opened(Self.pixels(before), width: 6, height: 5)

        // Past the top and left edges counts as set, so a block there grows; one at the bottom right is cut off
        #expect(after.count == 10)
        #expect(Self.rows(after, width: 6, height: 5) == [
            "###...",
            "###...",
            "###...",
            "......",
            ".....#",
        ])
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func openingIsWhatOpenCVGives() async throws {
        var state: UInt64 = 2026
        func next(_ limit: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(limit))
        }
        var masks: [(width: Int, height: Int, pixels: [Int])] = [(1, 1, [0]), (1, 1, []), (1, 5, [0, 1, 3, 4]), (5, 1, [0, 1, 3, 4]),
                                                                 (2, 2, [0, 1, 2, 3]), (3, 3, [8, 7, 5, 4])]
        for index in 0..<60 {
            let width = 1 + next(40), height = 1 + next(24), density = 10 + (index % 9) * 10
            // In no particular order, as the tracker may hand them over
            masks.append((width, height, (0..<(width * height)).filter { _ in next(100) < density }.reversed()))
        }
        let expected: [[String]] = try await BurnInPython.json("""
            import cv2, numpy
            kernel = numpy.ones((2, 2), numpy.uint8)
            answers = []
            for rows in json.load(sys.stdin):
                mask = numpy.array([[char == '#' for char in row] for row in rows])
                opened = cv2.morphologyEx(mask.astype(numpy.uint8), cv2.MORPH_OPEN, kernel)
                answers.append([''.join('#' if value else '.' for value in row) for row in opened])
            print(json.dumps(answers))
            """, input: masks.map { Self.rows($0.pixels, width: $0.width, height: $0.height) })

        for (entry, expected) in zip(masks, expected) {
            let opened = BurnInBrightness.opened(entry.pixels, width: entry.width, height: entry.height)
            #expect(Self.rows(opened, width: entry.width, height: entry.height) == expected,
                    "\(Self.rows(entry.pixels, width: entry.width, height: entry.height))")
            // Each pixel left is listed once, since the tracker counts them
            #expect(Set(opened).count == opened.count)
        }
    }
}
