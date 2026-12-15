import CopyFileListKit
import Foundation
import Testing

@Suite struct BurnInBoxTests {
    // MARK: Ported from tests/test_burnin_rules.py

    @Test func boxTextRoundTrips() throws {
        let box = try Box(parsing: "0.02, 0.03,0.4,0.08")

        #expect(box == Box(x: 0.02, y: 0.03, width: 0.4, height: 0.08))
        #expect(try Box(parsing: box.formatted) == box)
    }

    @Test func boxInPixelsStaysInsideTheFrame() {
        #expect(Box(x: 0.5, y: 0.5, width: 0.5, height: 0.5).pixelRect(frameWidth: 1920, frameHeight: 1080)
                == PixelRect(left: 960, top: 540, right: 1920, bottom: 1080))
        #expect(Box.fromPixels(left: -20, top: 100, right: 480, bottom: 2000, frameWidth: 1920, frameHeight: 1080)
                == Box(x: 0, y: 100.0 / 1080, width: 0.25, height: 980.0 / 1080))
    }

    @Test(arguments: ["0.1,0.1,0.5", "a,b,c,d", "0.1,0.1,0,0.2", "1.2,0.1,0.2,0.2", "0.6,0.1,0.5,0.2", "100,50,400,80"])
    func invalidBoxIsRejected(text: String) {
        #expect(throws: BoxError.self) { try Box(parsing: text) }
    }

    @Test func upToTwelveBoxesCanBeScanned() throws {
        let box = Box(x: 0, y: 0, width: 0.1, height: 0.1)

        try Box.validate(Array(repeating: box, count: 12))
        #expect(Box.maxCount == 12)
        let error = #expect(throws: BoxError.self) { try Box.validate(Array(repeating: box, count: 13)) }
        #expect(error?.errorDescription == "At most 12 burn-in boxes can be scanned, but 13 were given")
    }

    // MARK: More of the same rules

    @Test func eachKindOfBadBoxHasThePythonMessage() {
        func message(_ text: String) -> String? {
            do {
                _ = try Box(parsing: text)
                return nil
            } catch {
                return error.localizedDescription
            }
        }

        #expect(message("0.1,0.1,0.5") == "Burn-in box must be four numbers X,Y,W,H: 0.1,0.1,0.5")
        #expect(message("a,b,c,d") == "Burn-in box must be four numbers X,Y,W,H: a,b,c,d")
        #expect(message("100,50,400,80") == "Burn-in box values must be fractions of the frame between 0 and 1: 100,50,400,80")
        #expect(message("0.6,0.1,0.5,0.2") == "Burn-in box extends outside the frame: 0.6,0.1,0.5,0.2")
    }

    @Test func boxReachingJustPastTheEdgeIsTrimmedToTheFrame() throws {
        // Rounding when a box is written out can leave it a hair over the edge
        let box = try Box(parsing: "0.5,0.25,0.5004,0.7504")

        #expect(box == Box(x: 0.5, y: 0.25, width: 0.5, height: 0.75))
    }

    @Test func boxIsWrittenWithFourDecimals() {
        #expect(Box(x: 0.02, y: 0.03, width: 0.4, height: 0.08).formatted == "0.0200,0.0300,0.4000,0.0800")
        #expect(Box(x: 0, y: 1.0 / 3, width: 2.0 / 3, height: 1).formatted == "0.0000,0.3333,0.6667,1.0000")
    }

    @Test func boxInPixelsIsNeverEmpty() {
        // A sliver of a box still covers one pixel, as the Python tool makes it
        let rect = Box(x: 0.9999, y: 0.9999, width: 0.00001, height: 0.00001).pixelRect(frameWidth: 640, frameHeight: 360)

        #expect(rect == PixelRect(left: 639, top: 359, right: 640, bottom: 360))
        #expect(rect.width == 1 && rect.height == 1)
    }

    @Test func boxFromPixelsPutsItsEdgesInOrder() {
        let box = Box.fromPixels(left: 480, top: 270, right: 160, bottom: 90, frameWidth: 640, frameHeight: 360)

        #expect(box == Box(x: 0.25, y: 0.25, width: 0.5, height: 0.5))
    }

    // MARK: Compared with the Python tool

    private struct Parsed: Decodable, Equatable {
        var box: [String]?
        var error: String?
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func parsesBoxTextAsThePythonToolDoes() async throws {
        let texts = [
            "0.02,0.03,0.40,0.08", "0.02, 0.03,0.4,0.08", " 0.1 , 0.2 , 0.3 , 0.4 ", "0,0,1,1", "0,0,1.001,1.001",
            "0,0,1.0011,1", "0.5,0.5,0.5005,0.5", ".5,.5,.25,.25", "5e-1,0.5,2.5E-1,0.25", "+0.1,+0.1,+0.1,+0.1",
            "-0.0,0,0.5,0.5", "-0.1,0,0.5,0.5", "0.1,0.1,-0.5,0.5", "0.1,0.1,0,0.2", "1,0,0.1,0.1", "1.2,0.1,0.2,0.2",
            "0.6,0.1,0.5,0.2", "100,50,400,80", "0.1,0.1,0.5", "0.1,0.1,0.5,0.5,0.5", "a,b,c,d", "", ",,,", " , , , ",
            "0.1;0.1;0.5;0.5", "nan,0,0.5,0.5", "0,0,nan,0.5", "0,0,inf,0.5", "0,0,Infinity,0.5", "0,0,-inf,0.5",
            "0.1_0,0.1,0.5,0.5", "0._1,0.1,0.5,0.5", "0.1__0,0.1,0.5,0.5", "_0.1,0.1,0.5,0.5", "0.1_,0.1,0.5,0.5",
            "1_0e-2,0.1,0.5,0.5", "1e-0_2,0.1,0.5,0.5", "0x0.8p0,0.1,0.5,0.5", "0.1,0.1,0.5,0.5f", "0.1.2,0.1,0.5,0.5",
            "1e,0.1,0.5,0.5", "e1,0.1,0.5,0.5", ".,0.1,0.5,0.5", "5.,0,0.5,0.5", "0.,0.,.5,.5", "--0.1,0.1,0.5,0.5",
            "+-0.1,0.1,0.5,0.5", "0.1 0.2,0.1,0.5,0.5", "\t0.1\n,0.1,0.5,0.5", "\u{00A0}0.1\u{2003},0.1,0.5,0.5",
            "\u{001F}0.1,0.1,0.5,0.5", "\u{0660}.\u{0665},0.1,0.5,0.5", "\u{FF10}.\u{FF15},0.1,0.5,0.5",
            "0.1,0.1,0.5,0.5\n", "1e-400,0,0.5,0.5", "0,0,1e400,0.5", "0.30000000000000004,0.1,0.7,0.2",
            "0.9999999999999999,0,0.5,0.5", "NaN,0,1,1", "nan(1),0,1,1", "infinit,0,1,1", "0,0,+INF,1",
            "1e5_0,0,1,1", "0,0,0.5,0.5,", "0,,0.5,0.5", "0.123456789012345678901234567890,0,0.25,0.25",
        ]
        let expected: [Parsed] = try await BurnInPython.json("""
            from burnin_ocr.regions import parse_box
            answers = []
            for text in json.load(sys.stdin):
                try:
                    answers.append({'box': [bits(value) for value in parse_box(text)]})
                except ValueError as error:
                    answers.append({'error': str(error)})
            print(json.dumps(answers))
            """, input: texts)

        for (text, expected) in zip(texts, expected) {
            var parsed = Parsed()
            do {
                let box = try Box(parsing: text)
                parsed.box = [box.x, box.y, box.width, box.height].map(BurnInPython.bits)
            } catch {
                parsed.error = error.localizedDescription
            }
            #expect(parsed == expected, "parsing \(String(reflecting: text))")
        }
    }

    /// Boxes and frame sizes that land on the awkward cases: exact halves, edges, and slivers.
    private static let awkwardNumbers: [Double] = [
        0, -0.0, 1, 0.5, 0.25, 0.75, 0.1, 0.2, 0.3, 1.0 / 3, 2.0 / 3, 0.00005, 0.00015, 0.00025, 0.12345, 0.99995,
        0.999949999, 0.0001, 0.02, 0.03, 0.4, 0.08, 0.0005, 0.0015, 0.0025, 0.5 / 641, 1.5 / 641, 2.5 / 641,
        100.0 / 1080, 980.0 / 1080, 0.9999, 1e-9, 0.0625, 0.4375, 1.25, -0.25,
    ]

    @Test(.enabled(if: PythonReference.isAvailable))
    func writesBoxesAsThePythonToolDoes() async throws {
        let numbers = Self.awkwardNumbers
        var boxes: [Box] = []
        for index in numbers.indices {
            boxes.append(Box(x: numbers[index], y: numbers[(index + 7) % numbers.count],
                             width: numbers[(index + 13) % numbers.count], height: numbers[(index + 22) % numbers.count]))
        }
        let expected: [String] = try await BurnInPython.json("""
            from burnin_ocr.regions import Box, format_box
            print(json.dumps([format_box(Box(*map(unbits, box))) for box in json.load(sys.stdin)]))
            """, input: boxes.map { [$0.x, $0.y, $0.width, $0.height].map(BurnInPython.bits) })

        #expect(boxes.map(\.formatted) == expected)
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func turnsBoxesIntoPixelsAsThePythonToolDoes() async throws {
        let numbers = Self.awkwardNumbers
        let sizes = [(1920, 1080), (640, 360), (641, 359), (1, 1), (2, 3), (3840, 2160), (720, 486)]
        var cases: [(box: Box, width: Int, height: Int)] = []
        for index in 0..<(numbers.count * 3) {
            let box = Box(x: numbers[index % numbers.count], y: numbers[(index * 5 + 3) % numbers.count],
                          width: numbers[(index * 7 + 11) % numbers.count], height: numbers[(index * 11 + 17) % numbers.count])
            let size = sizes[index % sizes.count]
            cases.append((box, size.0, size.1))
        }
        let expected: [[Int]] = try await BurnInPython.json("""
            from burnin_ocr.regions import Box
            print(json.dumps([list(Box(*map(unbits, box)).to_pixels(width, height))
                              for box, width, height in json.load(sys.stdin)]))
            """, input: cases.map { PixelCase(box: [$0.box.x, $0.box.y, $0.box.width, $0.box.height].map(BurnInPython.bits),
                                              width: $0.width, height: $0.height) })

        for (entry, expected) in zip(cases, expected) {
            let rect = entry.box.pixelRect(frameWidth: entry.width, frameHeight: entry.height)
            #expect([rect.left, rect.top, rect.right, rect.bottom] == expected, "\(entry.box) in \(entry.width)x\(entry.height)")
        }
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func makesBoxesFromPixelsAsThePythonToolDoes() async throws {
        let edges: [Double] = [-20, 0, -0.0, 0.5, 100, 480, 639.5, 640, 641, 2000, 1e9, 12.25, 359, 360, 17.75, 1079.999]
        let sizes = [(1920, 1080), (640, 360), (641, 359), (1, 1)]
        var cases: [(edges: [Double], width: Int, height: Int)] = []
        for index in 0..<(edges.count * 4) {
            let size = sizes[index % sizes.count]
            cases.append(([edges[index % edges.count], edges[(index * 3 + 1) % edges.count],
                           edges[(index * 5 + 2) % edges.count], edges[(index * 7 + 3) % edges.count]], size.0, size.1))
        }
        let expected: [[String]] = try await BurnInPython.json("""
            from burnin_ocr.regions import Box
            print(json.dumps([[bits(value) for value in Box.from_pixels(*map(unbits, edges), width, height)]
                              for edges, width, height in json.load(sys.stdin)]))
            """, input: cases.map { PixelCase(box: $0.edges.map(BurnInPython.bits), width: $0.width, height: $0.height) })

        for (entry, expected) in zip(cases, expected) {
            let box = Box.fromPixels(left: entry.edges[0], top: entry.edges[1], right: entry.edges[2], bottom: entry.edges[3],
                                     frameWidth: entry.width, frameHeight: entry.height)
            #expect([box.x, box.y, box.width, box.height].map(BurnInPython.bits) == expected,
                    "\(entry.edges) in \(entry.width)x\(entry.height)")
        }
    }

    /// One case sent to Python: four numbers as bits, and a frame size. Python reads it as a list of three.
    private struct PixelCase: Encodable {
        var box: [String]
        var width: Int
        var height: Int

        func encode(to encoder: any Encoder) throws {
            var list = encoder.unkeyedContainer()
            try list.encode(box)
            try list.encode(width)
            try list.encode(height)
        }
    }
}
