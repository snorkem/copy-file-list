import CopyFileListKit
import Foundation
import Testing

@Suite struct BurnInPixelRectTests {
    // Ported from tests/test_burnin_rules.py
    @Test func piecesOnARowJoinIntoLines() {
        let pieces = [
            PixelRect(left: 300, top: 10, right: 420, bottom: 50), PixelRect(left: 10, top: 12, right: 150, bottom: 50),
            PixelRect(left: 160, top: 10, right: 290, bottom: 52),   // one name, split
            PixelRect(left: 900, top: 10, right: 1100, bottom: 50),  // far along the row
            PixelRect(left: 10, top: 80, right: 200, bottom: 120),   // next row
        ]

        #expect(PixelRect.groupIntoLines(pieces) == [
            PixelRect(left: 10, top: 10, right: 420, bottom: 52), PixelRect(left: 900, top: 10, right: 1100, bottom: 50),
            PixelRect(left: 10, top: 80, right: 200, bottom: 120),
        ])
    }

    @Test func sizeIsMeasuredBetweenTheEdges() {
        let rect = PixelRect(left: 10, top: 20, right: 150, bottom: 44)

        #expect(rect.width == 140)
        #expect(rect.height == 24)
    }

    @Test func unionHoldsBothRectangles() {
        let first = PixelRect(left: 10, top: 12, right: 150, bottom: 50)
        let second = PixelRect(left: 160, top: 10, right: 290, bottom: 52)

        #expect(first.union(second) == PixelRect(left: 10, top: 10, right: 290, bottom: 52))
        #expect(second.union(first) == first.union(second))
    }

    @Test func groupsListTheirPiecesLeftToRight() {
        let pieces = [
            PixelRect(left: 300, top: 10, right: 420, bottom: 50), PixelRect(left: 10, top: 12, right: 150, bottom: 50),
            PixelRect(left: 160, top: 10, right: 290, bottom: 52), PixelRect(left: 10, top: 80, right: 200, bottom: 120),
        ]

        #expect(PixelRect.groupPieces(pieces) == [[1, 2, 0], [3]])
    }

    @Test func noPiecesMakeNoLines() {
        #expect(PixelRect.groupPieces([]) == [])
        #expect(PixelRect.groupIntoLines([]) == [])
    }

    /// Rectangles from a small generator, so the same ones can be made again for the Python tool.
    private static func scatteredPieces(count: Int, seed: UInt64) -> [PixelRect] {
        var state = seed
        func next(_ limit: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(limit))
        }
        return (0..<count).map { _ in
            let left = next(600), top = next(8) * 14 + next(6)
            return PixelRect(left: left, top: top, right: left + 4 + next(90), bottom: top + 6 + next(30))
        }
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func groupsPiecesAsThePythonToolDoes() async throws {
        let sets = (0..<40).map { Self.scatteredPieces(count: 1 + $0 % 13, seed: UInt64($0) + 1) }
        struct Answer: Decodable, Equatable {
            var groups: [[Int]]
            var lines: [[Int]]
        }
        let expected: [Answer] = try await BurnInPython.json("""
            from burnin_ocr.engine import Rect, group_pieces, group_into_lines
            answers = []
            for pieces in json.load(sys.stdin):
                rects = [Rect(*piece) for piece in pieces]
                answers.append({'groups': group_pieces(rects), 'lines': [list(line) for line in group_into_lines(rects)]})
            print(json.dumps(answers))
            """, input: sets.map { $0.map { [$0.left, $0.top, $0.right, $0.bottom] } })

        for (pieces, expected) in zip(sets, expected) {
            let answer = Answer(groups: PixelRect.groupPieces(pieces),
                                lines: PixelRect.groupIntoLines(pieces).map { [$0.left, $0.top, $0.right, $0.bottom] })
            #expect(answer == expected, "\(pieces)")
        }
    }
}
