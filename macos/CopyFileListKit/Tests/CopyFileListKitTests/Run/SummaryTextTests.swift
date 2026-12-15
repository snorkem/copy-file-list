import Foundation
import Testing
@testable import CopyFileListKit

@Suite("The summary at the end of the log")
struct SummaryTextTests {
    private let rule = "======================================================"
    private let list = RunInput.fileList(URL(fileURLWithPath: "/lists/pull.txt"))

    private func summary(_ change: (inout RunSummary) -> Void = { _ in }) -> RunSummary {
        var summary = RunSummary()
        summary.sourcesSpecified = 2
        summary.directoriesSearched = 14
        summary.namesProcessed = 120
        summary.namesMissing = 4
        summary.filesFound = 116
        summary.filesCopied = 114
        summary.filesSkipped = 2
        summary.bytesCopied = 3 * 1024 * 1024 * 1024 + 900_000   // a little over 3 GB
        summary.elapsed = 75.9
        summary.copySeconds = 60
        change(&summary)
        return summary
    }

    @Test func aRunThatCopiedFiles() {
        let lines = SummaryText.lines(for: summary(), input: list, stamp: "2026-12-15 10:42:07")

        #expect(lines == [
            "",
            rule,
            "Summary - 2026-12-15 10:42:07",
            "Source directories specified: 2",
            "Total directories searched: 14",
            "Patterns processed: 120",
            "Files found : 116",
            "Files copied : 114",
            "Files skipped : 2",
            "Files replaced (did not match source): 0",
            "Duplicate filenames skipped: 0",
            "Patterns with no matches: 4",
            "Files excluded by pattern: 0",
            "Files excluded by size: 0",
            "Total data copied: 3072 MB",
            "Total elapsed time: 1m 15s",
            "Average Transfer Speed: 51.21 MB/s",
            rule,
        ])
    }

    @Test func aDryRunSaysWhatWouldHappenAndGivesNoSpeed() {
        let lines = SummaryText.lines(for: summary { $0.dryRun = true; $0.filesReplaced = 3 }, input: list, stamp: "S")

        #expect(lines[2] == "Dry Run Summary - S")
        #expect(lines.contains("Files that would be copied : 114"))
        #expect(lines.contains("Files that would be skipped : 2"))
        #expect(lines.contains("Files that would be replaced (did not match source): 3"))
        #expect(lines.contains("Total data that would be copied: 3072 MB"))
        #expect(!lines.contains { $0.hasPrefix("Average Transfer Speed") })
    }

    @Test func nothingCopiedGivesNoSpeed() {
        let lines = SummaryText.lines(for: summary { $0.bytesCopied = 0; $0.filesCopied = 0; $0.copySeconds = 0 },
                                      input: list, stamp: "S")

        #expect(lines.contains("Total data copied: 0 MB"))
        #expect(!lines.contains { $0.hasPrefix("Average Transfer Speed") })
        #expect(lines.suffix(2) == ["Total elapsed time: 1m 15s", rule])
    }

    @Test func theSpeedIsMeasuredOverTheCopyingNotTheWholeRun() {
        // 600 MB in 2 seconds of copying, in a run that took 5 minutes to search
        let lines = SummaryText.lines(for: summary {
            $0.bytesCopied = 600 * 1024 * 1024
            $0.copySeconds = 2
            $0.elapsed = 300
        }, input: list, stamp: "S")

        #expect(lines.contains("Average Transfer Speed: 300.00 MB/s"))
    }

    @Test func imageSequencesAreCountedBeforeTheElapsedTime() throws {
        let lines = SummaryText.lines(for: summary { $0.imageSequences = 2; $0.sequenceFrames = 480 }, input: list, stamp: "S")

        let index = try #require(lines.firstIndex(of: "Image sequences: 2 (480 frames)"))
        #expect(lines[index - 1] == "Total data copied: 3072 MB")
        #expect(lines[index + 1] == "Total elapsed time: 1m 15s")
    }

    @Test func anEDLRunNamesTheEDL() {
        let lines = SummaryText.lines(for: summary(), input: .edl(URL(fileURLWithPath: "/edl/Reel 3.edl")), stamp: "S")

        #expect(lines.suffix(2) == ["EDL file parsed: /edl/Reel 3.edl", rule])
        #expect(!lines.contains { $0.hasPrefix("Burn-in") })
    }

    @Test func aBurnInRunCountsLookAlikeMatchesAndNamesTheVideo() throws {
        let video = RunInput.burnInVideo(URL(fileURLWithPath: "/ref/reel3.mov"), boxes: [], scanOnly: false)
        let lines = SummaryText.lines(for: summary { $0.lookAlikeMatches = 5; $0.imageSequences = 1; $0.sequenceFrames = 24 },
                                      input: video, stamp: "S")

        let index = try #require(lines.firstIndex(of: "Burn-in names matched by look-alike characters: 5"))
        #expect(lines[index - 1] == "Image sequences: 1 (24 frames)")
        #expect(lines[index + 1] == "Total elapsed time: 1m 15s")
        #expect(lines.suffix(2) == ["Burn-in video scanned: /ref/reel3.mov", rule])
    }

    @Test func aListOfBurnInNamesCountsLookAlikeMatchesButNamesNoVideo() {
        let names = RunInput.burnInNames(URL(fileURLWithPath: "/logs/pull.log.burnin.txt"))
        let lines = SummaryText.lines(for: summary(), input: names, stamp: "S")

        #expect(lines.contains("Burn-in names matched by look-alike characters: 0"))
        #expect(!lines.contains { $0.hasPrefix("Burn-in video scanned") })
    }

    @Test func problemsAreCountedOnlyWhenThereWereSome() throws {
        let clean = SummaryText.lines(for: summary(), input: list, stamp: "S")
        #expect(!clean.contains { $0.hasPrefix("Files that could not be copied") })
        #expect(!clean.contains { $0.hasPrefix("Destinations skipped") })

        let lines = SummaryText.lines(for: summary { $0.copyFailures = 2; $0.destinationsSkipped = 1 }, input: list, stamp: "S")
        let index = try #require(lines.firstIndex(of: "Files that could not be copied: 2"))
        #expect(lines[index - 1] == "Files replaced (did not match source): 0")
        #expect(lines[index + 1] == "Destinations skipped: 1")
        #expect(lines[index + 2] == "Duplicate filenames skipped: 0")
    }

    @Test func aCancelledRunSaysSoUnderTheTitle() {
        let lines = SummaryText.lines(for: summary { $0.cancelled = true }, input: list, stamp: "S")

        #expect(lines[2] == "Summary - S")
        #expect(lines[3] == "The run was cancelled before it finished.")
        #expect(lines[4] == "Source directories specified: 2")
    }

    @Test(arguments: [
        (0.0, "0s"), (0.9, "0s"), (59.0, "59s"), (60.0, "1m 0s"), (75.9, "1m 15s"),
        (3599.0, "59m 59s"), (3600.0, "1h 0m 0s"), (3725.0, "1h 2m 5s"), (90000.0, "25h 0m 0s"),
    ])
    func durationsAreWrittenAsThePythonToolWritesThem(seconds: Double, expected: String) {
        #expect(SummaryText.duration(seconds) == expected)
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func durationsMatchThePythonTool() throws {
        let seconds = [0.0, 0.9, 59.0, 60.0, 75.9, 3599.0, 3600.0, 3725.0, 90000.0]
        let script = """
            import json, sys
            sys.argv = ['x']
            import copy_file_list
            fmt = copy_file_list.FileProcessor._format_time
            print(json.dumps([fmt(None, s) for s in json.loads(sys.stdin.read())]))
            """
        let input = String(decoding: try JSONSerialization.data(withJSONObject: seconds), as: UTF8.self)
        let python = try PythonReference.json([String].self, script, input: input)

        #expect(seconds.map(SummaryText.duration) == python)
    }
}
