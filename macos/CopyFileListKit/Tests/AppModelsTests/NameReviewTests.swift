import AppModels
import Testing

/// The list for checking the names read from a burn-in, after the review tests of `tests/test_burnin_gui.py`.
@Suite struct NameReviewTests {
    private static let report = [
        ["Name": "A001_C002.mov", "Box": "1", "First Seen": "00:00:00:00", "Frames Seen": "48", "Confidence": "1.00", "Status": "accepted"],
        ["Name": "SND_0018.BWF", "Box": "2", "First Seen": "00:00:00:06", "Frames Seen": "7", "Confidence": "0.96",
         "Status": "merged into SND_0O18.BWF"],
        ["Name": "SND_0O18.BWF", "Box": "2", "First Seen": "00:00:00:00", "Frames Seen": "41", "Confidence": "0.85", "Status": "accepted"],
        ["Name": "IMG_1100.dng", "Box": "1", "First Seen": "00:00:01:23", "Frames Seen": "2", "Confidence": "0.95",
         "Status": "rejected: not read consistently"],
    ]

    private func makeReview() -> NameReview {
        NameReview(report: Self.report, videoName: "reference.mov")
    }

    @Test func listsAcceptedNamesTickedAndMisreadsUnticked() {
        let review = makeReview()
        #expect(review.rows.map(\.name) == ["A001_C002.mov", "SND_0O18.BWF", "SND_0018.BWF", "IMG_1100.dng"])
        #expect(review.rows.map(\.isTicked) == [true, true, false, false])
        #expect(review.rows.map(\.note) == ["", "low confidence", "merged into SND_0O18.BWF", "not read consistently"])
        #expect(review.rows.map(\.isSetAside) == [false, false, true, true])
        #expect(review.rows.map(\.isLowConfidence) == [false, true, false, false])
        #expect(review.names == ["A001_C002.mov", "SND_0O18.BWF"])
        #expect(review.countText == "2 names to search for")
        #expect(review.heading == "2 names were read from reference.mov")
    }

    @Test func eachRowSaysWhereItsNameWasRead() {
        let row = makeReview().rows[1]
        #expect(row.box == "2")
        #expect(row.firstSeen == "00:00:00:00")
        #expect(row.framesSeen == "41")
        #expect(row.confidence == "0.85")
    }

    @Test func aMergedSpellingThatIsADifferentFileCanBeBroughtBack() {
        let review = makeReview()
        review.rows[2].isTicked = true
        #expect(review.names == ["A001_C002.mov", "SND_0O18.BWF", "SND_0018.BWF"])
    }

    @Test func editsChangeTheNamesSearchedFor() {
        let review = makeReview()
        review.rows[0].name = "A001_C003.mov"  // Correct a name
        review.rows[1].isTicked = false  // Leave one out
        review.rows[3].isTicked = true  // Bring a rejected spelling back
        let added = review.addName()  // Add one the scan missed
        #expect(review.rows.last?.id == added)
        #expect(review.rows.last?.note == "added by hand")
        review.rows[4].name = "  B002_C001.mov "
        review.addName()  // A row left blank is ignored

        #expect(review.names == ["A001_C003.mov", "IMG_1100.dng", "B002_C001.mov"])
        #expect(review.countText == "3 names to search for")
    }

    @Test func aNameListedTwiceIsSearchedForOnce() {
        let review = makeReview()
        review.rows[1].name = "A001_C002.mov"
        #expect(review.names == ["A001_C002.mov"])
        #expect(review.countText == "1 name to search for")
    }

    @Test func thereHasToBeANameToSearchFor() {
        let review = makeReview()
        #expect(review.canContinue)
        review.tickAll(false)
        #expect(review.names.isEmpty)
        #expect(!review.canContinue)
        review.tickAll(true)
        #expect(review.names.count == 4)
    }

    @Test func rowsCanBeRemoved() {
        let review = makeReview()
        review.remove([review.rows[0].id])
        #expect(review.rows.count == 3)
        #expect(review.names == ["SND_0O18.BWF"])
    }

    @Test func aScanThatReadNoNamesSaysSoAndLetsThemBeAdded() {
        let review = NameReview(report: [], videoName: "reference.mov")
        #expect(review.heading == "No names were read from reference.mov")
        #expect(!review.canContinue)
        review.addName()
        review.rows[0].name = "A001_C002.mov"
        #expect(review.canContinue)
    }

    @Test func oneNameIsCountedAsOne() {
        #expect(NameReview(report: [Self.report[0]], videoName: "reference.mov").heading == "1 name was read from reference.mov")
    }
}
