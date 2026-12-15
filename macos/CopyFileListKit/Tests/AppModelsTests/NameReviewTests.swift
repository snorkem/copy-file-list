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

    // MARK: Changes

    private static let read = [
        ["Name": "A001_C002.mov", "Status": "accepted"], ["Name": "230915_TO1.WAV", "Status": "accepted"],
        ["Name": "slate.mov", "Status": "accepted"], ["Name": "MIX_v3.wav", "Status": "merged into MIX_V3.wav"],
    ]

    @Test func knowsWhetherAnythingWasChanged() {
        func changed(_ change: (NameReview) -> Void) -> Bool {
            let review = NameReview(report: Self.read, videoName: "ref.mov")
            change(review)
            return review.hasChanges
        }
        #expect(!changed { _ in })
        #expect(changed { $0.rows[1].name = "230915_T01.WAV" })
        #expect(changed { $0.rows[3].isTicked = true })
        #expect(changed { $0.remove([$0.rows[2].id]) })
        #expect(changed { $0.addName(); $0.rows[4].name = "B001.mov" })
        // An added row that was left empty is nothing to lose
        #expect(!changed { $0.addName() })
        #expect(!changed { $0.rows[0].isTicked = false; $0.rows[0].isTicked = true })
    }

    @Test func changesMadeInTheLastReviewAreCarriedOver() {
        // A dry run and then the copy read the video twice, and the names are corrected only once
        let first = NameReview(report: Self.read, videoName: "ref.mov")
        first.rows[1].name = "230915_T01.WAV"
        first.rows[3].isTicked = true
        first.remove([first.rows[2].id])
        first.addName()
        first.rows[first.rows.count - 1].name = "B001_C001.mov"
        first.addName()

        // The second reading has one name more, and gives them in another order
        let again = [["Name": "new.mov", "Status": "accepted"]] + Self.read.reversed()
        let second = NameReview(report: again, videoName: "ref.mov", continuing: first)

        #expect(second.names.sorted() == ["230915_T01.WAV", "A001_C002.mov", "B001_C001.mov", "MIX_v3.wav", "new.mov"])
        #expect(second.carriesChangesOver)
        // What was taken off the list is shown, unticked, and not left out without a word
        let removed = second.rows.first { $0.name == "slate.mov" }
        #expect(removed?.isTicked == false)
        #expect(removed?.note == "removed last time")
        #expect(second.rows.count == 6)
        // Nothing is lost by cancelling this one
        #expect(!second.hasChanges)

        // And once more, for the copy after a second dry run
        let third = NameReview(report: again, videoName: "ref.mov", continuing: second)
        #expect(third.names == second.names)
    }

    @Test func aReviewThatChangedNothingHasNothingToCarryOver() {
        let first = NameReview(report: Self.read, videoName: "ref.mov")
        let second = NameReview(report: Self.read, videoName: "ref.mov", continuing: first)
        #expect(!second.carriesChangesOver)
        #expect(second.names == first.names)
    }

    // MARK: Correcting a name

    @Test func anEditCanBeTakenBack() {
        let review = NameReview(report: Self.read, videoName: "ref.mov")
        review.beginEdit(of: review.rows[1].id)
        review.rows[1].name = "23"
        review.cancelEdit()
        #expect(review.rows[1].name == "230915_TO1.WAV")

        // One that was finished stays, and there is nothing left to take back
        review.beginEdit(of: review.rows[1].id)
        review.rows[1].name = "230915_T01.WAV"
        review.endEdit()
        review.cancelEdit()
        #expect(review.rows[1].name == "230915_T01.WAV")

        // Going straight from one name to the next finishes the first
        review.beginEdit(of: review.rows[0].id)
        review.rows[0].name = "A001_C003.mov"
        review.beginEdit(of: review.rows[2].id)
        review.rows[2].name = "x"
        review.cancelEdit()
        #expect(review.rows[0].name == "A001_C003.mov")
        #expect(review.rows[2].name == "slate.mov")

        // A name that was taken off the list in the middle of it is not brought back
        review.beginEdit(of: review.rows[0].id)
        review.remove([review.rows[0].id])
        review.cancelEdit()
        #expect(review.rows.count == 3)
    }
}
