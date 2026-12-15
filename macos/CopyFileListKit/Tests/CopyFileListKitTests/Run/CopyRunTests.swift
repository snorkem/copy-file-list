import Foundation
import os
import Testing
@testable import CopyFileListKit

/// Whole runs on a small tree of camera cards:
///
///     cards/A/clips/A001_C001.mov, A001_C002.mov, A001_C003.mov
///     cards/B/B001_C001.mov, notes.txt
@Suite("A whole run")
struct CopyRunTests {
    let tree: TempTree
    let cardA: URL
    let cardB: URL
    let pulls: URL
    let log: URL

    init() throws {
        tree = try TempTree()
        cardA = try tree.folder("cards/A")
        cardB = try tree.folder("cards/B")
        try tree.file("cards/A/clips/A001_C001.mov", "first clip")
        try tree.file("cards/A/clips/A001_C002.mov", "second clip, longer")
        try tree.file("cards/A/clips/A001_C003.mov", "third")
        try tree.file("cards/B/B001_C001.mov", "from the B camera")
        try tree.file("cards/B/notes.txt", "not footage")
        pulls = tree.url("pulls")
        log = tree.url("logs/pull.log")
    }

    private func options(_ input: RunInput, _ change: (inout RunOptions) -> Void = { _ in }) -> RunOptions {
        var options = RunOptions(sources: [cardA, cardB], destinations: [pulls], logFile: log, input: input)
        change(&options)
        return options
    }

    private func list(_ names: String...) throws -> RunInput {
        .fileList(try tree.file("lists/pull.txt", names.joined(separator: "\n") + "\n"))
    }

    // MARK: Each kind of input

    @Test func aFileListRunCopiesTheFilesItNames() async throws {
        let input = try list("# Reel 3", "A001_C001", "", "B001_C001.mov", "Z999_C001")

        let result = await finish(options(input))

        #expect(result.error == nil)
        #expect(tree.listing("pulls") == ["A001_C001.mov", "B001_C001.mov"])
        #expect(try tree.contents("pulls/A001_C001.mov") == "first clip")
        #expect(try tree.contents("pulls/B001_C001.mov") == "from the B camera")

        let summary = try #require(result.summary)
        #expect(summary.succeeded)
        #expect(!summary.dryRun && !summary.cancelled)
        #expect(summary.sourcesSpecified == 2)
        #expect(summary.namesProcessed == 3)
        #expect(summary.namesMissing == 1)
        #expect(summary.filesFound == 2)
        #expect(summary.filesCopied == 2)
        #expect(summary.filesSkipped == 0)
        #expect(summary.bytesCopied == Int64("first clip".count + "from the B camera".count))
        #expect(summary.directoriesSearched == 3)      // A, A/clips and B

        #expect(result.missing == ["Z999_C001"])
        #expect(result.found.map(\.name) == ["A001_C001", "B001_C001.mov"])
        #expect(result.found.allSatisfy { !$0.lookAlike })
        #expect(result.copied.map(\.destination.lastPathComponent).sorted() == ["A001_C001.mov", "B001_C001.mov"])
        #expect(result.copied.first?.source.path == tree.url("cards/A/clips/A001_C001.mov").path)
    }

    @Test func theLogOfAFileListRun() async throws {
        let input = try list("A001_C001", "B001_C001.mov", "Z999_C001")

        let result = await finish(options(input))

        let written = try tree.contents("logs/pull.log")
        #expect(written.hasPrefix("""
            ======================================================
            File Search and Copy Operation (the tests) - 2026-12-15 10:42:07

            ======================================================
            Source Directories: \(cardA.path), \(cardB.path)
            File List: \(tree.url("lists/pull.txt").path)
            Image sequences: Enabled
            ======================================================

            """))
        let lines = written.components(separatedBy: "\n")
        #expect(lines.contains("  No files found matching: Z999_C001 in any source directory"))
        #expect(lines.contains("Processing destination 1/1: \(pulls.path)"))
        #expect(lines.contains("Created destination directory: \(pulls.path)"))
        #expect(lines.contains("Files to process: 2"))
        #expect(lines.contains("Files to copy: 2"))
        #expect(lines.contains("Total copy size: 0 MB"))
        #expect(lines.contains("  Copied to: \(tree.url("pulls/A001_C001.mov").path)"))
        #expect(lines.contains("Summary - 2026-12-15 10:42:07"))
        #expect(lines.contains("Patterns processed: 3"))
        #expect(lines.contains("Files copied : 2"))
        #expect(lines.contains("Patterns with no matches: 1"))
        #expect(written.hasSuffix("======================================================\n"))

        // The line about a missing name is for the log file only
        #expect(!result.consoleLines.contains { $0.contains("No files found matching") })
        // What the events carried is what the file holds, after its two header lines
        #expect(Array(lines.dropFirst(2).dropLast()) == result.lines)
    }

    @Test func theMissingAndExistingListsOfARun() async throws {
        let input = try list("A001_C001", "Z999_C001", "Y888")

        _ = await finish(options(input))

        #expect(try tree.lastSession(of: "logs/pull.log.missing.txt") == ["Z999_C001", "Y888"])
        #expect(try tree.lastSession(of: "logs/pull.log.existing.txt") == [])
    }

    @Test func anEDLRunMatchesNamesWithoutCaseOrExtension() async throws {
        let edl = try tree.file("lists/reel3.edl", """
            TITLE: REEL 3
            FCM: NON-DROP FRAME
            001  A001C002 V     C        01:00:00:00 01:00:05:00 01:00:00:00 01:00:05:00
            * FROM CLIP NAME: SECOND
            * SOURCE FILE: a001_c002
            002  B001C001 V     C        01:00:00:00 01:00:05:00 01:00:05:00 01:00:10:00
            * FROM CLIP NAME: B CAM
            * SOURCE FILE: B001_C001.MOV
            003  X V     C        01:00:00:00 01:00:05:00 01:00:10:00 01:00:15:00
            * SOURCE FILE: NOT_ON_THE_CARDS

            """)

        let result = await finish(options(.edl(edl)))

        #expect(tree.listing("pulls") == ["A001_C002.mov", "B001_C001.mov"])
        #expect(result.missing == ["NOT_ON_THE_CARDS"])
        #expect(result.lines.contains("EDL File: \(edl.path)"))
        #expect(result.lines.contains("Using case-insensitive file matching"))
        #expect(result.lines.contains("EDL file parsed: \(edl.path)"))
        #expect(result.summary?.namesProcessed == 3)
    }

    @Test func anEDLWithNoNamesStopsTheRunAndSaysSoOnce() async throws {
        let edl = try tree.file("lists/empty.edl", "TITLE: NOTHING\nFCM: NON-DROP FRAME\n")

        let result = await finish(options(.edl(edl)))

        #expect(result.summary == nil)
        #expect(result.errorMessage == "EDL file does not contain any SOURCE FILE or FROM/TO CLIP NAME fields\n"
            + "This EDL appears to be invalid or incomplete. Processing aborted.")
        // The Python tool writes this three times on its way out, once as "Error: Error: ..."
        #expect(result.lines.filter { $0.contains("does not contain any") }
            == ["Error: EDL file does not contain any SOURCE FILE or FROM/TO CLIP NAME fields"])
        #expect(result.lines.last == "This EDL appears to be invalid or incomplete. Processing aborted.")
        #expect(!tree.exists("pulls"))
    }

    @Test func namesTypedInAreMatchedLikeAFileList() async throws {
        let result = await finish(options(.names(["A001_C003.mov", "  B001_C001  ", "", "# not a name"])))

        #expect(tree.listing("pulls") == ["A001_C003.mov", "B001_C001.mov"])
        #expect(result.summary?.namesProcessed == 2)
        #expect(result.lines.contains("File List: 2 names typed in"))
    }

    @Test func fileListNamesAreCaseSensitive() async throws {
        let result = await finish(options(.names(["a001_c001"])))

        #expect(result.missing == ["a001_c001"])
        #expect(result.summary?.filesCopied == 0)
    }

    @Test func burnInNamesFallBackToLookAlikeCharacters() async throws {
        // The reader took a zero for a letter O in the first name, and read the second correctly
        let names = try tree.file("logs/scan.burnin.txt", "# Names read from the burn-in of: reel3.mov\nA0O1_C002.mov\nb001_c001.mov\nA001_C009.mov\n")

        let result = await finish(options(.burnInNames(names)))

        #expect(tree.listing("pulls") == ["A001_C002.mov", "B001_C001.mov"])
        #expect(result.missing == ["A001_C009.mov"])
        let lookAlike = try #require(result.found.first { $0.name == "A0O1_C002.mov" })
        #expect(lookAlike.lookAlike)
        #expect(result.found.first { $0.name == "b001_c001.mov" }?.lookAlike == false)
        #expect(result.summary?.lookAlikeMatches == 1)
        #expect(result.lines.contains("Burn-in Names: \(names.path)"))
        #expect(result.lines.contains("Using case-insensitive file matching, then look-alike character matching"))
        #expect(result.lines.contains("  LOOK-ALIKE MATCH: burn-in name 'A0O1_C002.mov' matched file: \(tree.url("cards/A/clips/A001_C002.mov").path)"))
        #expect(result.lines.contains("Burn-in names matched by look-alike characters: 1"))
    }

    // MARK: Dry run

    @Test func aDryRunCopiesNothingAndWritesNothing() async throws {
        let input = try list("A001_C001", "B001_C001.mov", "Z999_C001")

        let result = await finish(options(input) { $0.dryRun = true })

        #expect(!tree.exists("pulls"))
        #expect(!tree.exists("logs"))
        let summary = try #require(result.summary)
        #expect(summary.dryRun)
        #expect(summary.succeeded)
        #expect(summary.filesCopied == 2)
        #expect(summary.bytesCopied == Int64("first clip".count + "from the B camera".count))
        #expect(summary.namesMissing == 1)
        // The files it would copy are reported like copied ones
        #expect(result.copied.map(\.destination.lastPathComponent).sorted() == ["A001_C001.mov", "B001_C001.mov"])
        #expect(result.consoleLines.contains("Note: Destination directory does not exist, but would be created in actual run: \(pulls.path)"))
        #expect(result.consoleLines.contains("Would check for at least 0 MB of free space in \(pulls.path)"))
        #expect(result.consoleLines.contains("Files that would be processed: 2"))
        #expect(result.consoleLines.contains("Files that would be copied: 2"))
        #expect(result.consoleLines.contains("Total copy size would be: 0 MB"))
        #expect(result.consoleLines.contains("Dry Run Summary - 2026-12-15 10:42:07"))
        #expect(result.consoleLines.contains("Files that would be copied : 2"))
    }

    // MARK: Files already there

    @Test func aSecondRunSkipsWhatIsAlreadyThere() async throws {
        let input = try list("A001_C001", "B001_C001.mov")
        _ = await finish(options(input))

        let second = await finish(options(input))

        let summary = try #require(second.summary)
        #expect(summary.filesFound == 2)
        #expect(summary.filesCopied == 0)
        #expect(summary.filesSkipped == 2)
        #expect(summary.succeeded)
        #expect(second.copied.isEmpty)
        #expect(second.skipped.map(\.reason) == [.alreadyThere, .alreadyThere])
        #expect(second.skipped.map(\.destination.lastPathComponent).sorted() == ["A001_C001.mov", "B001_C001.mov"])
        #expect(try tree.lastSession(of: "logs/pull.log.existing.txt").sorted() == ["A001_C001.mov", "B001_C001.mov"])
        // The second run is added to the same log
        #expect(try tree.contents("logs/pull.log").contains("\n\n\n======================================================\nNEW SESSION: File Search and Copy Operation"))
    }

    @Test func aFileOfADifferentSizeAtTheDestinationIsReplaced() async throws {
        try tree.file("pulls/A001_C001.mov", "cut short")

        let result = await finish(options(.names(["A001_C001"])))

        #expect(try tree.contents("pulls/A001_C001.mov") == "first clip")
        #expect(result.summary?.filesReplaced == 1)
        #expect(result.summary?.filesCopied == 1)
        #expect(result.lines.contains("  REPLACING: \(tree.url("pulls/A001_C001.mov").path) (does not match \(tree.url("cards/A/clips/A001_C001.mov").path))"))
    }

    @Test func withVerifyAFileOfTheSameSizeButOtherContentsIsReplaced() async throws {
        try tree.file("pulls/A001_C001.mov", "FIRST CLIP")     // same length as "first clip"

        let plain = await finish(options(.names(["A001_C001"])))
        #expect(plain.summary?.filesSkipped == 1)
        #expect(try tree.contents("pulls/A001_C001.mov") == "FIRST CLIP")

        let verified = await finish(options(.names(["A001_C001"])) { $0.verify = true })
        #expect(verified.summary?.filesReplaced == 1)
        #expect(try tree.contents("pulls/A001_C001.mov") == "first clip")
        #expect(verified.lines.contains("Verification: Enabled"))
    }

    @Test func withVerifyComparingWhatIsThereHasAPhaseAndProgressOfItsOwn() async throws {
        try tree.file("pulls/A001_C001.mov", "first clip")
        try tree.file("pulls/A001_C002.mov", "another size")

        let result = await finish(options(.names(["A001"])) { $0.verify = true; $0.firstMatchOnly = false })

        #expect(result.phases == [
            .readingInput, .searching,
            .copying(destination: pulls, number: 1, of: 1),
            .comparing(destination: pulls, number: 1, of: 1),
            .copying(destination: pulls, number: 1, of: 1),
        ])
        // Only a file of the right size has to be read
        let compared = result.events.compactMap { event -> String? in
            guard case .compareProgress(let file, let done, let total) = event else { return nil }
            return "\(file.lastPathComponent) \(done) of \(total)"
        }
        #expect(compared == ["A001_C001.mov 0 of 3"])
        #expect(result.summary?.filesSkipped == 1 && result.summary?.filesCopied == 2)
    }

    @Test func cancellingWhileExistingFilesAreComparedStopsThere() async throws {
        try tree.file("cards/A/clips/A001_C001.mov", bytes: 4 * 1024 * 1024)
        try tree.file("pulls/A001_C001.mov", bytes: 4 * 1024 * 1024)
        try tree.file("pulls/A001_C002.mov", "another size")

        let result = await finish(options(.names(["A001"])) { $0.verify = true; $0.firstMatchOnly = false }) { event in
            if case .compareProgress = event { true } else { false }
        }

        let summary = try #require(result.summary)
        #expect(summary.cancelled)
        #expect(summary.filesCopied == 0 && summary.filesReplaced == 0 && summary.filesSkipped == 0)
        #expect(try tree.contents("pulls/A001_C002.mov") == "another size")
        #expect(!result.lines.contains { $0.contains("REPLACING") })
    }

    @Test func onlyFilesThatWereReplacedAreCountedAsReplaced() async throws {
        // The source of one of the two cannot be read, so the old file stays
        try tree.file("pulls/A001_C001.mov", "cut short")
        try tree.file("pulls/A001_C002.mov", "cut")
        let unreadable = tree.url("cards/A/clips/A001_C002.mov")
        try CopyTestSupport.setPermissions(0, of: unreadable)
        defer { try? CopyTestSupport.setPermissions(0o644, of: unreadable) }

        let result = await finish(options(.names(["A001_C001", "A001_C002"])))

        #expect(result.summary?.copyFailures == 1)
        #expect(result.summary?.filesReplaced == 1)
        #expect(try tree.contents("pulls/A001_C002.mov") == "cut")
    }

    // MARK: Sources and destinations

    @Test func everyDestinationGetsEveryFile() async throws {
        let backup = tree.url("backup/pulls")
        let input = try list("A001_C001", "B001_C001.mov")

        let result = await finish(options(input) { $0.destinations = [pulls, backup] })

        #expect(tree.listing("pulls") == ["A001_C001.mov", "B001_C001.mov"])
        #expect(tree.listing("backup/pulls") == ["A001_C001.mov", "B001_C001.mov"])
        let summary = try #require(result.summary)
        #expect(summary.filesFound == 2)
        #expect(summary.filesCopied == 4)
        #expect(result.lines.contains("Processing destination 2/2: \(backup.path)"))
        #expect(result.phases == [
            .readingInput, .searching,
            .copying(destination: pulls, number: 1, of: 2),
            .copying(destination: backup, number: 2, of: 2),
        ])
    }

    @Test func aDestinationInsideASourceIsNotSearched() async throws {
        let inside = tree.url("cards/A/pulls")
        let run = options(.names(["A001_C001"])) { $0.destinations = [inside] }
        _ = await finish(run)

        // Second time round, the copy made by the first run must not be found as a source
        let second = await finish(run)

        let summary = try #require(second.summary)
        #expect(summary.filesFound == 1)
        #expect(summary.duplicatesSkipped == 0)
        #expect(summary.filesSkipped == 1)
    }

    @Test func copyingToTheTopOfTheDriveTheSourceIsOnFindsTheFiles() async throws {
        let result = await finish(options(.names(["A001_C001", "B001_C001"])) { $0.destinations = [tree.url("cards")] })

        let summary = try #require(result.summary)
        #expect(summary.filesCopied == 2)
        #expect(summary.namesMissing == 0)
        #expect(try tree.contents("cards/A001_C001.mov") == "first clip")
    }

    @Test func aSourceThatIsAlsoADestinationEndsTheRunWithProblems() async throws {
        let result = await finish(options(.names(["A001_C001"])) { $0.destinations = [cardB] })

        let summary = try #require(result.summary)
        #expect(summary.filesCopied == 1)
        #expect(summary.foldersNotSearched == 1)
        #expect(!summary.succeeded)
        #expect(result.consoleLines.contains("Folders that could not be searched: 1"))
    }

    @Test func aSourceThatGoesAwayOnceTheRunHasStartedIsNotPassedOffAsMissingNames() async throws {
        // As a card pulled out while a burn-in is being read
        let cardB = cardB
        let events = OSAllocatedUnfairLock(initialState: [RunEvent]())
        try await CopyRun(options: options(.names(["A001_C001", "B001_C001"])), tool: "the tests", clock: harnessClock).run { event in
            events.withLock { $0.append(event) }
            if case .phase(.readingInput) = event { try? FileManager.default.removeItem(at: cardB) }
        }
        let result = RunResult(events: events.withLock { $0 })

        let summary = try #require(result.summary)
        #expect(summary.filesCopied == 1 && summary.namesMissing == 1)
        #expect(summary.foldersNotSearched == 1)
        #expect(!summary.succeeded)
        #expect(result.consoleLines.contains("Warning: Source directory does not exist: \(cardB.path)"))
    }

    @Test func aDestinationThatCannotBeMadeIsSkippedAndTheOthersCarryOn() async throws {
        try tree.file("blocker", "a file where a folder is wanted")
        let bad = tree.url("blocker/pulls")

        let result = await finish(options(.names(["A001_C001"])) { $0.destinations = [bad, pulls] })

        #expect(tree.listing("pulls") == ["A001_C001.mov"])
        let summary = try #require(result.summary)
        #expect(summary.destinationsSkipped == 1)
        #expect(summary.filesCopied == 1)
        #expect(!summary.succeeded)
        #expect(result.consoleLines.contains { $0.hasPrefix("Error: Failed to create destination directory: \(bad.path) - ") })
        #expect(result.lines.contains("Destinations skipped: 1"))
    }

    @Test(.enabled(if: TestVolume.isAvailable))
    func aDestinationShortOfSpaceIsSkippedAndTheOthersCarryOn() async throws {
        let volume = try await TestVolume.mounted(megabytes: 8, in: tree)
        defer { volume.detach() }
        let small = volume.mountPoint.appendingPathComponent("pulls")
        try tree.file("cards/B/BIG_C001.mov", bytes: 12 * 1024 * 1024)

        let result = await finish(options(.names(["BIG_C001"])) { $0.destinations = [small, pulls] })

        #expect(tree.listing("pulls") == ["BIG_C001.mov"])
        #expect(!FileManager.default.fileExists(atPath: small.appendingPathComponent("BIG_C001.mov").path))
        let summary = try #require(result.summary)
        #expect(summary.destinationsSkipped == 1)
        #expect(summary.filesCopied == 1)
        #expect(summary.copyFailures == 0)
        #expect(!summary.succeeded)
        #expect(result.consoleLines.contains("Error: Insufficient disk space in destination: \(small.path)"))
        #expect(result.consoleLines.contains { $0.hasPrefix("Available: ") && $0.hasSuffix(" MB") })
        // 12 MB and the 5% the Python tool wants to spare, in whole megabytes
        #expect(result.consoleLines.contains("Required: 12 MB (including 5% safety margin)"))
        #expect(result.failed.isEmpty)
    }

    @Test func sameNamedFilesFromTwoSourcesGoOnceAndTheRestAreCountedAsDuplicates() async throws {
        try tree.file("cards/B/A001_C001.mov", "the B card's copy of the same name")

        let result = await finish(options(.names(["A001_C001"])))

        #expect(try tree.contents("pulls/A001_C001.mov") == "first clip")
        let summary = try #require(result.summary)
        #expect(summary.duplicatesSkipped == 1)
        #expect(summary.filesCopied == 1)
        #expect(result.skipped.map(\.reason) == [.duplicateName])
        #expect(result.skipped.first?.source.path == tree.url("cards/B/A001_C001.mov").path)
    }

    @Test func firstMatchOnlyTakesTheFirstSourceThatHasTheFile() async throws {
        try tree.file("cards/B/A001_C001.mov", "the B card's copy of the same name")

        let result = await finish(options(.names(["A001_C001"])) { $0.firstMatchOnly = true })

        let summary = try #require(result.summary)
        #expect(summary.filesFound == 1)
        #expect(summary.duplicatesSkipped == 0)
        #expect(try tree.contents("pulls/A001_C001.mov") == "first clip")
    }

    // MARK: Filters

    @Test func excludePatternsComeFromTheFileAndFromWhatWasTyped() async throws {
        try tree.file("cards/A/clips/A001_C001.tmp", "scratch")
        try tree.file("cards/A/clips/A001_C001.bak", "old")
        let exclude = try tree.file("lists/exclude.txt", "# leftovers\n*.tmp\n")

        let result = await finish(options(.names(["A001_C001"])) {
            $0.excludeFile = exclude
            $0.excludePatterns = ["*.bak"]
        })

        #expect(tree.listing("pulls") == ["A001_C001.mov"])
        #expect(result.summary?.excludedByPattern == 2)
        #expect(result.lines.contains("Loaded 2 exclude patterns"))
    }

    @Test func withRegularExpressionsTheExcludePatternsAreRegularExpressionsToo() async throws {
        let result = await finish(options(.names(["^A001_C00\\d\\.mov$"])) {
            $0.useRegex = true
            $0.excludePatterns = ["C00[12]"]
        })

        #expect(tree.listing("pulls") == ["A001_C003.mov"])
        #expect(result.summary?.excludedByPattern == 2)
    }

    @Test func anExcludeExpressionThatCannotBeReadStopsTheRun() async throws {
        // A glob left in the exclude box after regular expressions were switched on. Ignoring it,
        // as the Python tool does, would copy the files it was meant to keep out
        let result = await finish(options(.names(["A001"])) {
            $0.useRegex = true
            $0.excludePatterns = ["*.mov"]
        })

        #expect(result.summary == nil)
        #expect(result.errorMessage?.hasPrefix("Invalid exclude regex pattern: *.mov - ") == true)
        #expect(!result.phases.contains(.searching))
        #expect(!tree.exists("pulls"))
    }

    @Test func anExcludeExpressionThatCannotBeReadIsReportedBeforeAnythingIsRead() async throws {
        // Reading a burn-in can take many minutes, so the mistake must not wait until after it
        let result = await finish(options(.burnInVideo(try tree.file("ref.mov"), boxes: [], scanOnly: true)) {
            $0.useRegex = true
            $0.excludePatterns = ["*.mov"]
        })

        #expect(result.errorMessage?.hasPrefix("Invalid exclude regex pattern: *.mov - ") == true)
        #expect(result.phases.isEmpty)
    }

    @Test func aBurnInNameWhoseFileIsExcludedCountsItOnce() async throws {
        let names = try tree.file("names.txt", "A001_C001\n")
        let result = await finish(options(.burnInNames(names)) { $0.excludePatterns = ["*.mov"] })

        #expect(result.summary?.excludedByPattern == 1)
    }

    @Test func filesOverTheSizeLimitAreLeftAndCounted() async throws {
        try tree.file("cards/B/BIG_C001.mov", bytes: 2 * 1024 * 1024 + 1)

        let result = await finish(options(.names(["BIG_C001", "A001_C001"])) { $0.maxSizeMB = 2 })

        #expect(tree.listing("pulls") == ["A001_C001.mov"])
        #expect(result.summary?.excludedBySize == 1)
        // A name whose only match was too large counts as missing
        #expect(result.missing == ["BIG_C001"])
    }

    // MARK: Image sequences

    @Test func aMatchedFrameBringsItsWholeSequenceIntoASubfolder() async throws {
        for frame in 1...4 {
            try tree.file("cards/A/vfx/shot_010.\(String(format: "%04d", frame)).exr", "frame \(frame)")
        }

        let result = await finish(options(.names(["shot_010.0002.exr"])))

        #expect(tree.listing("pulls") == (1...4).map { "shot_010/shot_010.\(String(format: "%04d", $0)).exr" })
        let summary = try #require(result.summary)
        #expect(summary.imageSequences == 1)
        #expect(summary.sequenceFrames == 4)
        #expect(summary.filesCopied == 4)
        #expect(result.lines.contains("Image sequence: shot_010 (4 frames, 1-4) in \(tree.url("cards/A/vfx").path) -> shot_010/"))
        #expect(result.lines.contains("Image sequences: 1 (4 frames)"))
    }

    @Test func withImageSequencesOffOnlyTheMatchedFrameIsCopied() async throws {
        for frame in 1...4 {
            try tree.file("cards/A/vfx/shot_010.\(String(format: "%04d", frame)).exr", "frame \(frame)")
        }

        let result = await finish(options(.names(["shot_010.0002.exr"])) { $0.copyImageSequences = false })

        #expect(tree.listing("pulls") == ["shot_010.0002.exr"])
        #expect(result.summary?.imageSequences == 0)
        #expect(result.lines.contains("Image sequences: Disabled"))
    }

    // MARK: Trouble

    @Test func aRunThatFailsItsChecksStopsWithThePythonMessage() async throws {
        let gone = tree.url("cards/C")

        let result = await finish(options(.names(["A001_C001"])) { $0.sources.append(gone) })

        #expect(result.errorMessage == "Source directory does not exist: \(gone.path)")
        #expect(result.summary == nil)
        #expect(!tree.exists("pulls"))
        // The log was started before the checks, as in the Python tool, and holds the error
        #expect(try tree.contents("logs/pull.log").hasSuffix("Error: Source directory does not exist: \(gone.path)\n"))
    }

    @Test func aLogThatCannotBeKeptStopsTheRun() async throws {
        try tree.file("blocker", "a file where a folder is wanted")

        let result = await finish(options(.names(["A001_C001"])) { $0.logFile = tree.url("blocker/logs/pull.log") })

        #expect(result.errorMessage?.hasPrefix("Failed to create log directory: ") == true)
        #expect(!tree.exists("pulls"))
    }

    @Test func aFileThatCannotBeReadFailsAloneAndTheRunEndsWithProblems() async throws {
        let locked = tree.url("cards/A/clips/A001_C002.mov")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path) }

        let result = await finish(options(.names(["A001_C001", "A001_C002", "A001_C003"])))

        #expect(tree.listing("pulls") == ["A001_C001.mov", "A001_C003.mov"])
        let summary = try #require(result.summary)
        #expect(summary.copyFailures == 1)
        #expect(summary.filesCopied == 2)
        #expect(!summary.succeeded)
        #expect(result.failed.map(\.source.path) == [locked.path])
        #expect(result.failed.first?.message.contains("Permission denied") == true)
        #expect(result.consoleLines.contains("Warning: 1 file failed to copy"))
        #expect(result.lines.contains("Files that could not be copied: 1"))
    }

    @Test func aBadRegularExpressionIsReportedBeforeAnythingIsSearched() async throws {
        let result = await finish(options(.names(["A001_C00[1-", "A001_C002"])) { $0.useRegex = true })

        #expect(result.summary == nil)
        #expect(result.errorMessage?.contains("A001_C00[1-") == true)
        #expect(!result.phases.contains(.searching))
        #expect(!tree.exists("pulls"))
    }

    @Test func theDebugLogIsKeptWhenAskedFor() async throws {
        _ = await finish(options(.names(["A001_C001"])) { $0.debug = true })

        let debugLog = try tree.contents("logs/pull.log.debug.txt")
        #expect(debugLog.contains(" - DEBUG: Starting file processing operation\n"))
        #expect(debugLog.contains("Files to copy: 1\n"))
    }

    // MARK: Cancelling

    @Test func cancellingDuringTheCopyEndsCleanlyWithASummary() async throws {
        let names = try (0..<300).map { number -> String in
            let name = "LONG_C\(String(format: "%03d", number)).mov"
            try tree.file("cards/B/long/\(name)", bytes: 64 * 1024, seed: UInt8(number % 251))
            return name
        }

        let result = await finish(options(.names(names))) { event in
            if case .copied = event { return true }
            return false
        }

        #expect(result.error == nil)
        let summary = try #require(result.summary)
        #expect(summary.cancelled)
        #expect(!summary.succeeded)
        // It stopped at the file it was told to stop after
        #expect(summary.filesCopied == 1)
        // What was copied is whole, and nothing half-copied is left behind
        let left = tree.listing("pulls")
        #expect(left.count == summary.filesCopied)
        #expect(!left.contains { $0.hasSuffix(".partial") })
        #expect(result.lines.contains("Operation cancelled by user."))
        #expect(result.lines.contains("The run was cancelled before it finished."))
        if case .finished = result.events.last {} else { Issue.record("The run did not end with its summary") }
    }

    @Test func cancellingDuringTheSearchCopiesNothing() async throws {
        let names = ["NOT_THERE_1", "NOT_THERE_2", "A001_C001"]

        let result = await finish(options(.names(names))) { event in
            if case .searchProgress = event { return true }
            return false
        }

        let summary = try #require(result.summary)
        #expect(summary.cancelled)
        #expect(summary.filesCopied == 0)
        #expect(result.missing == ["NOT_THERE_1"])
        #expect(result.found.isEmpty)
        #expect(!tree.exists("pulls"))
        #expect(result.lines.contains("Operation cancelled by user."))
    }

    @Test func cancellingThroughTheHandleStopsTheRun() async throws {
        let handle = CopyRun(options: options(.names(["A001_C001"])), tool: "the tests", clock: harnessClock).start()
        handle.cancel()

        var summary: RunSummary?
        for try await event in handle.events {
            if case .finished(let last) = event { summary = last }
        }

        // Cancelled before it had begun, so it stopped at the first chance it had
        #expect(try #require(summary).cancelled)
        #expect(!tree.exists("pulls"))
    }

    @Test func aRunThatFinishedBeforeTheCancelIsNotCalledCancelled() async throws {
        let result = await finish(options(.names(["A001_C001"]))) { event in
            // The last thing a run does before its summary
            if case .copyProgress(let progress) = event { return progress.filesDone == 1 }
            return false
        }

        let summary = try #require(result.summary)
        #expect(!summary.cancelled)
        #expect(summary.succeeded)
        #expect(tree.listing("pulls") == ["A001_C001.mov"])
    }

    // MARK: Order of events

    @Test func eventsComeInTheOrderOfTheRun() async throws {
        let result = await finish(options(.names(["A001_C001", "Z999"])))

        #expect(result.phases == [.readingInput, .searching, .copying(destination: pulls, number: 1, of: 1)])
        let kinds = result.events.compactMap { event -> String? in
            switch event {
            case .phase(.searching): "searching"
            case .found: "found"
            case .missing: "missing"
            case .phase(.copying): "copying"
            case .copied: "copied"
            case .finished: "finished"
            default: nil
            }
        }
        #expect(kinds == ["searching", "found", "missing", "copying", "copied", "finished"])

        let progress = result.events.compactMap { event -> Int? in
            if case .searchProgress(let done, let total) = event, total == 2 { return done }
            return nil
        }
        #expect(progress.last == 2)
    }
}

/// The same tree through the Python tool and the Swift engine.
@Suite("A whole run, checked against the Python tool", .enabled(if: PythonReference.isAvailable))
struct CopyRunPythonParityTests {
    let tree: TempTree

    init() throws {
        tree = try TempTree()
        try tree.file("cards/A/clips/A001_C001.mov", "first clip")
        try tree.file("cards/A/clips/A001_C002.mov", "second clip, longer")
        try tree.file("cards/A/clips/A001_C002.wav", "sound for the second")
        try tree.file("cards/A/clips/A001_C003.mov.bak", "an old copy")
        try tree.file("cards/A/stills/Day 1 & 2 (wide).jpg", "a still")
        try tree.file("cards/B/B001_C001.MOV", "from the B camera")
        try tree.file("cards/B/A001_C001.mov", "same name, other card, longer")
        try tree.file("cards/B/deep/er/GX010042.MP4", "action camera")
        for frame in 98...101 {
            try tree.file("cards/B/vfx/plate.\(String(format: "%04d", frame)).dpx", "plate \(frame)")
        }
    }

    /// The names the Python tool listed as missing in its last run.
    private func pythonMissing(_ log: URL) throws -> [String] {
        try tree.lastSession(of: String(log.path.dropFirst(tree.root.path.count + 1)) + ".missing.txt")
    }

    private func compare(_ label: String, input: RunInput, pythonInput: [String], extra: [String] = [],
                         _ change: (inout RunOptions) -> Void = { _ in }) async throws {
        let sources = [tree.url("cards/A"), tree.url("cards/B")]
        let swiftPulls = tree.url("\(label)/swift/pulls")
        let pythonPulls = tree.url("\(label)/python/pulls")
        let pythonLog = tree.url("\(label)/python/log.txt")

        var options = RunOptions(sources: sources, destinations: [swiftPulls], logFile: tree.url("\(label)/swift/log.txt"), input: input)
        change(&options)
        let swift = await finish(options)

        let python = try PythonReference.runTool(
            ["-s", sources[0].path, "-s", sources[1].path, "-d", pythonPulls.path, "-l", pythonLog.path] + pythonInput + extra)

        #expect(python.status == 0, "Python said: \(python.output)")
        #expect(swift.error == nil)
        #expect(tree.listing("\(label)/swift/pulls") == tree.listing("\(label)/python/pulls"), "files copied (\(label))")
        for file in tree.listing("\(label)/swift/pulls") {
            #expect(try tree.contents("\(label)/swift/pulls/\(file)") == tree.contents("\(label)/python/pulls/\(file)"), "contents of \(file)")
        }
        #expect(swift.missing == (try pythonMissing(pythonLog)), "missing names (\(label))")
    }

    @Test func aFileListWithPlainNamesAndWildcards() async throws {
        let list = try tree.file("lists/pull.txt", """
            A001_C001
            A001_C002.mov
            B001_C001
            b001_c001
            GX01*.MP4
            *.wav
            Day 1 & 2 (wide).jpg
            A001_C003
            NOT_THERE
            plate.0100.dpx

            """)

        try await compare("list", input: .fileList(list), pythonInput: ["-f", list.path])
    }

    @Test func aFileListWithFirstMatchOnlyAndNoSequences() async throws {
        // Each name has one match in a folder. Where a folder holds several, the Python tool takes
        // whichever the disk lists first and the app the first by name, so the two can differ.
        let list = try tree.file("lists/pull.txt", "A001_C001\nA001_C002.mov\nplate.0100.dpx\nNOT_THERE\n")

        try await compare("first", input: .fileList(list), pythonInput: ["-f", list.path],
                          extra: ["--first-match-only", "--no-image-sequences"]) {
            $0.firstMatchOnly = true
            $0.copyImageSequences = false
        }
    }

    @Test func aFileListWithAnExcludeFileAndASizeLimit() async throws {
        try tree.file("cards/B/BIG_C001.mov", bytes: 1024 * 1024 + 10)
        let list = try tree.file("lists/pull.txt", "A001_C00\nBIG_C001\nB001\n")
        let exclude = try tree.file("lists/exclude.txt", "*.bak\n*.wav\n")

        try await compare("filters", input: .fileList(list), pythonInput: ["-f", list.path],
                          extra: ["-x", exclude.path, "-m", "1"]) {
            $0.excludeFile = exclude
            $0.maxSizeMB = 1
        }
    }

    @Test func aFileListOfRegularExpressions() async throws {
        let list = try tree.file("lists/regex.txt", "^A001_C00[12]\\.mov$\n\\.MP4$\n^nothing$\n")

        try await compare("regex", input: .fileList(list), pythonInput: ["-f", list.path], extra: ["-r"]) {
            $0.useRegex = true
        }
    }

    @Test func anEDL() async throws {
        let edl = try tree.file("lists/reel.edl", """
            TITLE: REEL 3
            FCM: NON-DROP FRAME
            001  AX V     C        01:00:00:00 01:00:05:00 01:00:00:00 01:00:05:00
            * FROM CLIP NAME: A001_C001
            * SOURCE FILE: a001_c001
            002  AX V     C        01:00:00:00 01:00:05:00 01:00:05:00 01:00:10:00
            * SOURCE FILE: B001_C001.mov
            003  AX V     C        01:00:00:00 01:00:05:00 01:00:10:00 01:00:15:00
            * SOURCE FILE: gx010042
            004  AX V     C        01:00:00:00 01:00:05:00 01:00:15:00 01:00:20:00
            * SOURCE FILE: NOT_ON_THE_CARDS
            005  AX V     C        01:00:00:00 01:00:05:00 01:00:20:00 01:00:25:00
            * SOURCE FILE: PLATE.0099.DPX

            """)

        try await compare("edl", input: .edl(edl), pythonInput: ["--edl", edl.path])
    }

    @Test func aListOfBurnInNames() async throws {
        let names = try tree.file("lists/scan.burnin.txt", """
            # Names read from the burn-in of: reel.mov
            A0O1_C002.mov
            b001_c001.mov
            GXO1OO42.MP4
            A001_C009.mov

            """)

        try await compare("burnin", input: .burnInNames(names), pythonInput: ["--burn-in-names", names.path])
    }

    @Test func theSummaryNumbersAgree() async throws {
        let list = try tree.file("lists/pull.txt", "A001_C001\nA001_C002\nNOT_THERE\nplate.0100.dpx\n")
        let sources = [tree.url("cards/A"), tree.url("cards/B")]
        let swift = await finish(RunOptions(sources: sources, destinations: [tree.url("n/swift/pulls")],
                                            logFile: tree.url("n/swift/log.txt"), input: .fileList(list)))
        let python = try PythonReference.runTool(["-s", sources[0].path, "-s", sources[1].path, "-d", tree.url("n/python/pulls").path,
                                                  "-l", tree.url("n/python/log.txt").path, "-f", list.path])
        #expect(python.status == 0, "Python said: \(python.output)")

        // The lines of the two summaries that count things, with the same wording in both tools
        func counts(_ lines: [String]) -> [String] {
            let wanted = ["Source directories specified", "Total directories searched", "Patterns processed", "Files found ",
                          "Files copied ", "Files skipped ", "Files replaced", "Duplicate filenames skipped",
                          "Patterns with no matches", "Files excluded by pattern", "Files excluded by size",
                          "Total data copied", "Image sequences:"]
            return lines.filter { line in wanted.contains { line.hasPrefix($0) } }
        }
        let pythonLines = try tree.contents("n/python/log.txt").components(separatedBy: "\n")
        #expect(counts(swift.lines) == counts(pythonLines))
    }
}
