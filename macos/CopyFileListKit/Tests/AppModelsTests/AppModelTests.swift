import AppModels
import CopyFileListKit
import Foundation
import os
import Testing

@Suite struct AppModelTests {
    private let pulls = URL(fileURLWithPath: "/Volumes/Edit/Pulls")

    /// An app whose runs report the given events, with settings kept apart from the real ones.
    private func makeModel(_ events: [RunEvent] = [.finished(RunSummary())],
                           started: OSAllocatedUnfairLock<[RunOptions]>? = nil) -> (AppModel, UserDefaults, String) {
        let name = "copyfilelist-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        let model = AppModel(store: SettingsStore(defaults: defaults)) { options in
            started?.withLock { $0.append(options) }
            let (stream, continuation) = AsyncThrowingStream<RunEvent, any Error>.makeStream()
            for event in events { continuation.yield(event) }
            continuation.finish()
            return RunHandle(events: stream, cancel: {})
        }
        return (model, defaults, name)
    }

    private func fill(_ form: JobForm) {
        form.sources = [URL(fileURLWithPath: "/Volumes/Cards/A")]
        form.destinations = [pulls]
        form.logFile = "/Users/someone/pull.log"
        form.fileListPath = "/Users/someone/list.txt"
    }

    private func copiedEvent(_ name: String) -> RunEvent {
        .copied(source: URL(fileURLWithPath: "/Volumes/Cards/A/\(name)"), destination: pulls.appendingPathComponent(name))
    }

    @Test func startingWithSomethingMissingSaysWhatAndStartsNothing() {
        let started = OSAllocatedUnfairLock(initialState: [RunOptions]())
        let (model, defaults, name) = makeModel(started: started)
        defer { defaults.removePersistentDomain(forName: name) }

        #expect(model.start(.copy) == nil)
        #expect(model.problem == "Add at least one folder to search in.")
        #expect(started.withLock { $0.isEmpty })
        #expect(model.monitor.state == .idle)
    }

    @Test func startingHandsTheFormToTheRun() async {
        let started = OSAllocatedUnfairLock(initialState: [RunOptions]())
        let (model, defaults, name) = makeModel(started: started)
        defer { defaults.removePersistentDomain(forName: name) }
        fill(model.form)
        model.form.verify = true

        await model.start(.dryRun)?.value
        let options = started.withLock { $0 }
        #expect(options.count == 1)
        #expect(options.first?.dryRun == true)
        #expect(options.first?.verify == true)
        #expect(options.first?.destinations == [pulls])
        #expect(model.problem == nil)
    }

    @Test func startingARunSavesTheSettings() async {
        let (model, defaults, name) = makeModel()
        defer { defaults.removePersistentDomain(forName: name) }
        fill(model.form)
        model.form.verify = true

        await model.start(.copy)?.value
        let saved = SettingsStore(defaults: defaults).load()
        #expect(saved?.sources == ["/Volumes/Cards/A"])
        #expect(saved?.logFile == "/Users/someone/pull.log")
        #expect(saved?.verify == true)
    }

    @Test func theFormStartsFromTheSavedSettings() {
        let name = "copyfilelist-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        var settings = JobSettings()
        settings.destinations = ["/Volumes/Edit/Pulls"]
        settings.firstMatchOnly = false
        SettingsStore(defaults: defaults).save(settings)

        let model = AppModel(store: SettingsStore(defaults: defaults)) { _ in
            RunHandle(events: AsyncThrowingStream { $0.finish() }, cancel: {})
        }
        #expect(model.form.destinations == [pulls])
        #expect(!model.form.firstMatchOnly)
    }

    // MARK: Which list is shown

    @Test func theLogIsShownWhileARunIsGoingOn() {
        let name = "copyfilelist-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let (stream, continuation) = AsyncThrowingStream<RunEvent, any Error>.makeStream()
        let model = AppModel(store: SettingsStore(defaults: defaults)) { _ in RunHandle(events: stream, cancel: {}) }
        fill(model.form)
        model.resultsTab = .missing

        let task = model.start(.copy)
        #expect(task != nil)
        #expect(model.resultsTab == .log)
        continuation.finish()
    }

    @Test func aRunThatFoundEverythingEndsOnTheCopiedList() async {
        let (model, defaults, name) = makeModel([copiedEvent("A001.mov"), .finished(RunSummary())])
        defer { defaults.removePersistentDomain(forName: name) }
        fill(model.form)
        await model.start(.copy)?.value
        #expect(model.resultsTab == .copied)
    }

    @Test func aRunWithNamesNotFoundEndsOnTheMissingList() async {
        let (model, defaults, name) = makeModel([copiedEvent("A001.mov"), .missing(name: "Z999"), .finished(RunSummary())])
        defer { defaults.removePersistentDomain(forName: name) }
        fill(model.form)
        await model.start(.copy)?.value
        #expect(model.resultsTab == .missing)
    }

    @Test func aRunWithFailuresEndsOnTheFailedList() async {
        var summary = RunSummary()
        summary.copyFailures = 1
        let failure = RunEvent.failed(source: URL(fileURLWithPath: "/Volumes/Cards/A/B.mov"),
                                      destination: pulls.appendingPathComponent("B.mov"), message: "Permission denied")
        let (model, defaults, name) = makeModel([.missing(name: "Z999"), failure, .finished(summary)])
        defer { defaults.removePersistentDomain(forName: name) }
        fill(model.form)
        await model.start(.copy)?.value
        #expect(model.resultsTab == .failed)
    }

    @Test func aRunThatCouldNotStartStaysOnTheLog() async {
        let (model, defaults, name) = makeModel([.log("File list does not exist", console: true)])
        defer { defaults.removePersistentDomain(forName: name) }
        fill(model.form)
        await model.start(.copy)?.value
        #expect(model.resultsTab == .log)
    }

    @Test func aListChosenDuringTheRunIsLeftAlone() async {
        let name = "copyfilelist-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let (stream, continuation) = AsyncThrowingStream<RunEvent, any Error>.makeStream()
        let model = AppModel(store: SettingsStore(defaults: defaults)) { _ in RunHandle(events: stream, cancel: {}) }
        fill(model.form)

        let task = model.start(.copy)
        model.resultsTab = .skipped
        continuation.yield(.missing(name: "Z999"))
        continuation.yield(.finished(RunSummary()))
        continuation.finish()
        await task?.value
        #expect(model.resultsTab == .skipped)
    }

    // MARK: Counts and text for the lists

    @Test func eachListHasItsCount() async {
        let (model, defaults, name) = makeModel([copiedEvent("A.mov"), copiedEvent("B.mov"), .missing(name: "Z999"),
                                                 .log("one", console: true), .finished(RunSummary())])
        defer { defaults.removePersistentDomain(forName: name) }
        fill(model.form)
        await model.start(.copy)?.value
        #expect(model.count(in: .copied) == 2)
        #expect(model.count(in: .missing) == 1)
        #expect(model.count(in: .skipped) == 0)
        #expect(model.count(in: .failed) == 0)
        #expect(model.count(in: .log) == nil)
    }

    @Test func theMissingNamesCanBeTakenAsText() async {
        let (model, defaults, name) = makeModel([.missing(name: "A001_C002"), .missing(name: "B002_C010"), .finished(RunSummary())])
        defer { defaults.removePersistentDomain(forName: name) }
        fill(model.form)
        await model.start(.copy)?.value
        #expect(model.missingNamesText == "A001_C002\nB002_C010")
    }

    @Test func scanOnlyIsOfferedOnlyForABurnIn() {
        let (model, defaults, name) = makeModel()
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(!model.canScanOnly)
        model.form.findMode = .burnIn
        #expect(model.canScanOnly)
    }

    // MARK: Sheets

    @Test func nothingCanBeStartedWhileASheetIsOpen() {
        let started = OSAllocatedUnfairLock(initialState: [RunOptions]())
        let (model, defaults, name) = makeModel(started: started)
        defer { defaults.removePersistentDomain(forName: name) }
        fill(model.form)
        #expect(model.canStart)

        // The Run menu and its shortcuts still work behind a sheet
        model.sheet = .typedNames
        #expect(!model.canStart)
        #expect(model.start(.copy) == nil)
        #expect(started.withLock { $0.isEmpty })
    }

    @Test func settingBoxesNeedsAVideo() {
        let (model, defaults, name) = makeModel()
        defer { defaults.removePersistentDomain(forName: name) }
        model.form.findMode = .burnIn
        model.setBoxes()
        #expect(model.sheet == nil)
        #expect(model.problem == "Choose a video file.")
    }

    @Test func theBoxesSetAreKeptOnlyWhenTheWindowIsClosedWithOK() throws {
        let name = "copyfilelist-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let model = AppModel(store: SettingsStore(defaults: defaults), openVideo: { _ in FakeBoxesVideo() }) { _ in
            RunHandle(events: AsyncThrowingStream { $0.finish() }, cancel: {})
        }
        model.form.findMode = .burnIn
        model.form.videoPath = "/Volumes/Edit/reference.mov"
        let first = Box(x: 0.1, y: 0.1, width: 0.4, height: 0.1)
        model.form.boxes = [first]
        func boxesWindow() throws -> BurnInBoxes {
            var window: BurnInBoxes?
            if case .boxes(let open) = model.sheet { window = open }
            return try #require(window, "The boxes window is not open")
        }

        model.setBoxes()
        #expect(try boxesWindow().boxes == [first])
        #expect(try boxesWindow().video.path == "/Volumes/Edit/reference.mov")
        try boxesWindow().clear()
        model.closeBoxes(keeping: false)
        #expect(model.sheet == nil)
        #expect(model.form.boxes == [first])

        model.setBoxes()
        try boxesWindow().clear()
        model.closeBoxes(keeping: true)
        #expect(model.sheet == nil)
        #expect(model.form.boxes.isEmpty)
        #expect(model.form.boxesSummary == "Burn-in boxes: found automatically")
    }
}
