import AppModels
import CopyFileListKit
import Foundation
import Testing

@Suite struct JobSettingsTests {
    /// A settings store of its own, removed when the test is over.
    private func temporaryDefaults() -> (UserDefaults, String) {
        let name = temporarySettingsName()
        return (UserDefaults(suiteName: name)!, name)
    }

    @Test func foldersLogFileAndSwitchesAreRemembered() {
        let (defaults, name) = temporaryDefaults()
        defer { defaults.removePersistentDomain(forName: name) }

        let form = JobForm()
        form.sources = [URL(fileURLWithPath: "/Volumes/Cards/A")]
        form.destinations = [URL(fileURLWithPath: "/Volumes/Edit/Pulls"), URL(fileURLWithPath: "/Volumes/Backup/Pulls")]
        form.logFile = "~/Documents/pull.log"
        form.useRegex = true
        form.firstMatchOnly = false
        form.copyImageSequences = false
        form.verify = true
        form.debug = true
        form.reviewNames = false
        SettingsStore(defaults: defaults).save(form.settings)

        let restored = JobForm(settings: SettingsStore(defaults: defaults).load())
        #expect(restored.sources.map(\.path) == form.sources.map(\.path))
        #expect(restored.destinations.map(\.path) == form.destinations.map(\.path))
        #expect(restored.logFile == "~/Documents/pull.log")
        #expect(restored.useRegex)
        #expect(!restored.firstMatchOnly)
        #expect(!restored.copyImageSequences)
        #expect(restored.verify)
        #expect(restored.debug)
        #expect(!restored.reviewNames)
    }

    @Test func whatIsBeingLookedForIsNotRemembered() {
        let (defaults, name) = temporaryDefaults()
        defer { defaults.removePersistentDomain(forName: name) }

        let form = JobForm()
        form.findMode = .edl
        form.edlPath = "/Users/someone/cut.edl"
        form.fileListPath = "/Users/someone/list.txt"
        form.videoPath = "/Users/someone/reference.mov"
        form.typedNames = "A001"
        form.usesTypedNames = true
        form.maxSizeText = "250"
        form.excludePath = "/Users/someone/exclude.txt"
        SettingsStore(defaults: defaults).save(form.settings)

        // A size limit or an exclude list left over from the last job would silently drop files from the next
        let restored = JobForm(settings: SettingsStore(defaults: defaults).load())
        #expect(restored.findMode == .fileList)
        #expect(restored.edlPath.isEmpty)
        #expect(restored.fileListPath.isEmpty)
        #expect(restored.videoPath.isEmpty)
        #expect(!restored.usesTypedNames)
        #expect(restored.maxSizeText.isEmpty)
        #expect(restored.excludePath.isEmpty)
    }

    @Test func nothingSavedGivesTheStartingForm() {
        let (defaults, name) = temporaryDefaults()
        defer { defaults.removePersistentDomain(forName: name) }

        #expect(SettingsStore(defaults: defaults).load() == nil)
        let form = JobForm(settings: nil)
        #expect(form.sources.isEmpty)
        #expect(form.firstMatchOnly)
    }

    @Test func settingsThatCannotBeReadAreIgnored() {
        let (defaults, name) = temporaryDefaults()
        defer { defaults.removePersistentDomain(forName: name) }

        defaults.set(Data("not settings".utf8), forKey: SettingsStore.key)
        #expect(SettingsStore(defaults: defaults).load() == nil)
    }

    @Test func settingsFromAnEarlierVersionKeepTheStartingValueForWhatTheyLack() throws {
        let (defaults, name) = temporaryDefaults()
        defer { defaults.removePersistentDomain(forName: name) }

        defaults.set(Data(#"{"sources": ["/Volumes/Cards/A"], "verify": true}"#.utf8), forKey: SettingsStore.key)
        let settings = try #require(SettingsStore(defaults: defaults).load())
        #expect(settings.sources == ["/Volumes/Cards/A"])
        #expect(settings.verify)
        #expect(settings.firstMatchOnly)
        #expect(settings.copyImageSequences)
        #expect(settings.reviewNames)
        #expect(settings.destinations.isEmpty)
    }
}
