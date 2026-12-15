import AppModels
import CopyFileListKit
import Foundation
import Testing

@Suite struct JobFormTests {
    /// A form with everything a copy from a file list needs.
    private func filledForm() -> JobForm {
        let form = JobForm()
        form.sources = [URL(fileURLWithPath: "/Volumes/Cards/A"), URL(fileURLWithPath: "/Volumes/Cards/B")]
        form.destinations = [URL(fileURLWithPath: "/Volumes/Edit/Pulls")]
        form.logFile = "/Users/someone/pull.log"
        form.fileListPath = "/Users/someone/list.txt"
        return form
    }

    private func problem(_ form: JobForm, _ kind: RunKind = .copy) -> String? {
        do {
            _ = try form.runOptions(for: kind)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: Starting values

    @Test func startsWithTheSameSwitchesAsThePythonWindow() {
        let form = JobForm()
        #expect(form.firstMatchOnly)
        #expect(form.copyImageSequences)
        #expect(form.reviewNames)
        #expect(!form.useRegex)
        #expect(!form.verify)
        #expect(!form.debug)
        #expect(form.findMode == .fileList)
    }

    // MARK: What is missing

    @Test func aCopyNeedsAFolderToSearch() {
        let form = filledForm()
        form.sources = []
        #expect(problem(form) == "Add at least one folder to search in.")
    }

    @Test func aCopyNeedsAFolderToCopyTo() {
        let form = filledForm()
        form.destinations = []
        #expect(problem(form) == "Add at least one folder to copy to.")
    }

    @Test func aRunNeedsALogFile() {
        let form = filledForm()
        form.logFile = "   "
        #expect(problem(form) == "Choose where to save the log file.")
    }

    @Test func aFileListRunNeedsAListOrTypedNames() {
        let form = filledForm()
        form.fileListPath = ""
        #expect(problem(form) == "Choose a file list, or type the names in.")
    }

    @Test func typedNamesMustHoldAtLeastOneName() {
        let form = filledForm()
        form.usesTypedNames = true
        form.typedNames = "\n   \n# only a comment\n"
        #expect(problem(form) == "Type at least one name, or choose a file list.")
    }

    @Test func anEDLRunNeedsAnEDL() {
        let form = filledForm()
        form.findMode = .edl
        #expect(problem(form) == "Choose an EDL file.")
    }

    @Test func aBurnInRunNeedsAVideo() {
        let form = filledForm()
        form.findMode = .burnIn
        #expect(problem(form) == "Choose a video file.")
    }

    @Test func theFirstThingMissingIsTheOneReported() {
        #expect(problem(JobForm()) == "Add at least one folder to search in.")
    }

    @Test func aScanOnlyRunNeedsNoFolders() throws {
        let form = JobForm()
        form.findMode = .burnIn
        form.videoPath = "/Users/someone/reference.mov"
        form.logFile = "/Users/someone/pull.log"
        let options = try form.runOptions(for: .scanOnly)
        #expect(options.input == .burnInVideo(URL(fileURLWithPath: "/Users/someone/reference.mov"), boxes: [], scanOnly: true))
        #expect(options.sources.isEmpty)
        #expect(options.destinations.isEmpty)
    }

    @Test func aFilledFormHasNoProblem() {
        #expect(problem(filledForm()) == nil)
        #expect(problem(filledForm(), .dryRun) == nil)
    }

    // MARK: What the run is given

    @Test func foldersLogAndListAreHandedToTheRun() throws {
        let form = filledForm()
        let options = try form.runOptions(for: .copy)
        #expect(options.sources == form.sources)
        #expect(options.destinations == form.destinations)
        #expect(options.logFile == URL(fileURLWithPath: "/Users/someone/pull.log"))
        #expect(options.input == .fileList(URL(fileURLWithPath: "/Users/someone/list.txt")))
        #expect(!options.dryRun)
    }

    @Test func everySwitchIsHandedToTheRun() throws {
        let form = filledForm()
        form.useRegex = true
        form.firstMatchOnly = false
        form.copyImageSequences = false
        form.verify = true
        form.debug = true
        let options = try form.runOptions(for: .copy)
        #expect(options.useRegex)
        #expect(!options.firstMatchOnly)
        #expect(!options.copyImageSequences)
        #expect(options.verify)
        #expect(options.debug)

        let defaults = try filledForm().runOptions(for: .copy)
        #expect(!defaults.useRegex)
        #expect(defaults.firstMatchOnly)
        #expect(defaults.copyImageSequences)
        #expect(!defaults.verify)
        #expect(!defaults.debug)
    }

    @Test func aDryRunIsMarkedAsOne() throws {
        #expect(try filledForm().runOptions(for: .dryRun).dryRun)
    }

    @Test func typedNamesReplaceTheFileList() throws {
        let form = filledForm()
        form.usesTypedNames = true
        form.typedNames = "  A001_C002.mov \n\n# a comment\nB002*\r\nC003.wav"
        let options = try form.runOptions(for: .copy)
        #expect(options.input == .names(["A001_C002.mov", "B002*", "C003.wav"]))
        #expect(form.typedNameCount == 3)
    }

    @Test func anEDLIsHandedToTheRun() throws {
        let form = filledForm()
        form.findMode = .edl
        form.edlPath = "/Users/someone/cut.edl"
        #expect(try form.runOptions(for: .copy).input == .edl(URL(fileURLWithPath: "/Users/someone/cut.edl")))
    }

    @Test func aBurnInVideoIsHandedToTheRunWithItsBoxes() throws {
        let form = filledForm()
        form.findMode = .burnIn
        form.videoPath = "/Users/someone/reference.mov"
        form.boxes = [Box(x: 0.1, y: 0.1, width: 0.4, height: 0.08)]
        let video = URL(fileURLWithPath: "/Users/someone/reference.mov")
        #expect(try form.runOptions(for: .copy).input == .burnInVideo(video, boxes: form.boxes, scanOnly: false))
        #expect(try form.runOptions(for: .scanOnly).input == .burnInVideo(video, boxes: form.boxes, scanOnly: true))
    }

    @Test func aTildeInAPathMeansTheHomeFolder() throws {
        let form = filledForm()
        form.logFile = "~/Documents/pull.log"
        form.fileListPath = " ~/Desktop/list.txt "
        let options = try form.runOptions(for: .copy)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        #expect(options.logFile.path == home + "/Documents/pull.log")
        #expect(options.input == .fileList(URL(fileURLWithPath: home + "/Desktop/list.txt")))
    }

    // MARK: Size limit

    @Test(arguments: [("", nil), ("   ", nil), ("0", nil), ("250", 250), (" 4096 ", 4096)] as [(String, Int?)])
    func theSizeLimitIsAWholeNumberOfMegabytes(text: String, expected: Int?) throws {
        let form = filledForm()
        form.maxSizeText = text
        #expect(try form.runOptions(for: .copy).maxSizeMB == expected)
    }

    @Test(arguments: ["abc", "-5", "1.5", "10 MB"])
    func aSizeLimitThatIsNotAWholeNumberIsRefused(text: String) {
        let form = filledForm()
        form.maxSizeText = text
        #expect(problem(form) == "The size limit must be a whole number of megabytes.")
    }

    // MARK: Excludes

    @Test func noExcludesByDefault() throws {
        let options = try filledForm().runOptions(for: .copy)
        #expect(options.excludeFile == nil)
        #expect(options.excludePatterns.isEmpty)
    }

    @Test func anExcludeFileIsHandedToTheRun() throws {
        let form = filledForm()
        form.excludePath = "/Users/someone/exclude.txt"
        let options = try form.runOptions(for: .copy)
        #expect(options.excludeFile == URL(fileURLWithPath: "/Users/someone/exclude.txt"))
        #expect(options.excludePatterns.isEmpty)
    }

    @Test func typedExcludePatternsReplaceTheExcludeFile() throws {
        let form = filledForm()
        form.excludePath = "/Users/someone/exclude.txt"
        form.usesTypedExcludes = true
        form.typedExcludes = "*.tmp\n\n  *.bak  \n# comment"
        let options = try form.runOptions(for: .copy)
        #expect(options.excludeFile == nil)
        #expect(options.excludePatterns == ["*.tmp", "*.bak"])
        #expect(form.typedExcludeCount == 2)
    }

    // MARK: Folder lists

    @Test func addingFoldersKeepsEachOnce() throws {
        let top = FileManager.default.temporaryDirectory.appendingPathComponent("jobform-\(UUID().uuidString)")
        let first = top.appendingPathComponent("first"), second = top.appendingPathComponent("second")
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: top) }

        let form = JobForm()
        form.addSources([first, second])
        form.addSources([URL(fileURLWithPath: first.path + "/"), second])
        #expect(form.sources.map(\.path) == [first.path, second.path])
    }

    @Test func aFileDroppedOnAFolderListIsLeftOut() throws {
        let top = FileManager.default.temporaryDirectory.appendingPathComponent("jobform-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: top, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: top) }
        let file = top.appendingPathComponent("list.txt")
        try Data("x".utf8).write(to: file)

        let form = JobForm()
        form.addDestinations([file, top])
        #expect(form.destinations.map(\.path) == [top.path])
    }

    @Test func foldersCanBeRemoved() {
        let form = filledForm()
        form.removeSources([URL(fileURLWithPath: "/Volumes/Cards/A")])
        #expect(form.sources == [URL(fileURLWithPath: "/Volumes/Cards/B")])
    }

    @Test func burnInBoxesAreDescribedAsThePythonWindowDoes() {
        let form = JobForm()
        #expect(form.boxesSummary == "Burn-in boxes: found automatically")
        form.boxes = [Box(x: 0, y: 0, width: 0.5, height: 0.1), Box(x: 0, y: 0.5, width: 0.5, height: 0.1)]
        #expect(form.boxesSummary == "Burn-in boxes: 2 set")
    }
}
