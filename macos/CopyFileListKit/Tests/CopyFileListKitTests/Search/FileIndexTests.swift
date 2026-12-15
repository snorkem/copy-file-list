import CopyFileListKit
import Foundation
import Testing

@Suite struct FileIndexTests {
    /// The files of an index as paths inside the tree, in index order.
    static func paths(_ index: FileIndex, in tree: TempTree) -> [String] {
        index.entries.map { String($0.url.path.dropFirst(tree.root.path.count + 1)) }
    }

    // MARK: Order

    @Test func aFoldersFilesComeInNameOrderAndThenItsSubfoldersEachInFull() throws {
        let tree = try TempTree()
        for path in ["src/m.mov", "src/b.mov", "src/a.mov", "src/z_last/x.mov", "src/a_first/2.mov",
                     "src/a_first/1.mov", "src/a_first/deep/0.mov", "src/a_first/zz.mov", "src/k_mid/y.mov"] {
            try tree.file(path)
        }
        let index = FileIndex(sources: [tree.url("src")])
        #expect(Self.paths(index, in: tree) == [
            "src/a.mov", "src/b.mov", "src/m.mov",
            "src/a_first/1.mov", "src/a_first/2.mov", "src/a_first/zz.mov",
            "src/a_first/deep/0.mov",
            "src/k_mid/y.mov",
            "src/z_last/x.mov",
        ])
    }

    @Test func nameOrderIsByCharacterCodeSoCapitalsAndDigitsComeFirst() throws {
        let tree = try TempTree()
        for name in ["apple.mov", "Zebra.mov", "9.mov", "10.mov", "_x.mov", "banana.mov"] {
            try tree.file("src/" + name)
        }
        let index = FileIndex(sources: [tree.url("src")])
        #expect(index.entries.map(\.name) == ["10.mov", "9.mov", "Zebra.mov", "_x.mov", "apple.mov", "banana.mov"])
    }

    @Test func sourcesAreWalkedInTheOrderGiven() throws {
        let tree = try TempTree()
        try tree.file("second/a.mov")
        try tree.file("first/z.mov")
        try tree.file("first/sub/b.mov")
        let index = FileIndex(sources: [tree.url("second"), tree.url("first")])
        #expect(Self.paths(index, in: tree) == ["second/a.mov", "first/z.mov", "first/sub/b.mov"])
        #expect(index.entries.map(\.sourceIndex) == [0, 1, 1])
        #expect(index.sources == [tree.url("second"), tree.url("first")])
    }

    @Test func anEntryHasTheFilesNameAndWhereItIs() throws {
        let tree = try TempTree()
        let file = try tree.file("src/sub/A001_C002.mov")
        let index = FileIndex(sources: [tree.url("src")])
        let entry = try #require(index.entries.first)
        #expect(entry.name == "A001_C002.mov")
        #expect(entry.url.path == file.path)
        #expect(entry.url.isFileURL)
        #expect(entry.sourceIndex == 0)
    }

    @Test func namesWithAwkwardCharactersKeepWorkingPaths() throws {
        let tree = try TempTree()
        let names = ["100% #1?.mov", "a b  c.mov", "caf\u{E9} \u{65E5}\u{672C}.mov", "semi;colon&amp.mov", "[brackets] (1).mov"]
        for name in names { try tree.file("src/" + name, "contents of " + name) }
        let index = FileIndex(sources: [tree.url("src")])
        #expect(Set(index.entries.map(\.name)) == Set(names))
        for entry in index.entries {
            #expect(try String(contentsOf: entry.url, encoding: .utf8) == "contents of " + entry.name)
        }
    }

    @Test func anEntrysURLHoldsTheNameExactlyAsTheDiskStoresIt() throws {
        let tree = try TempTree()
        let folder = try tree.folder("src").path
        // Made with the system call, so the accent reaches the disk as one character. Foundation's
        // own calls would write it as a letter followed by a combining accent, as the second file is.
        let composed = "caf\u{E9};1.mov"
        let descriptor = open(folder + "/" + composed, O_CREAT | O_WRONLY, 0o644)
        try #require(descriptor >= 0)
        close(descriptor)
        try tree.file("src/cafe\u{301} two.mov")

        let index = FileIndex(sources: [tree.url("src")])
        // Name order treats the two spellings alike, so the space sorts before the semicolon
        #expect(index.entries.map { Array($0.name.unicodeScalars) } == [
            Array("cafe\u{301} two.mov".unicodeScalars), Array("caf\u{E9};1.mov".unicodeScalars),
        ])
        for entry in index.entries {
            // Character for character, not merely an equivalent spelling: a volume that tells the
            // two spellings apart would not find the file under the other one
            #expect(Array(entry.url.lastPathComponent.unicodeScalars) == Array(entry.name.unicodeScalars))
            #expect(Array(entry.url.path.utf8) == Array((folder + "/" + entry.name).utf8))
            let onDisk = entry.url.withUnsafeFileSystemRepresentation { String(cString: $0!) }
            #expect(Array(onDisk.utf8) == Array((folder + "/" + entry.name).utf8))
            #expect((try? entry.url.checkResourceIsReachable()) == true)
        }
    }

    // MARK: What is listed

    @Test func hiddenFilesAndFoldersAreIncluded() throws {
        let tree = try TempTree()
        try tree.file("src/.hidden.mov")
        try tree.file("src/.cache/inside.mov")
        try tree.file("src/seen.mov")
        let index = FileIndex(sources: [tree.url("src")])
        #expect(Self.paths(index, in: tree) == ["src/.hidden.mov", "src/seen.mov", "src/.cache/inside.mov"])
    }

    @Test func aLinkToAFolderIsNotFollowedAndIsNotListed() throws {
        let tree = try TempTree()
        try tree.file("src/real/x.mov")
        try tree.file("elsewhere/y.mov")
        try FileManager.default.createSymbolicLink(at: tree.url("src/link"), withDestinationURL: tree.url("elsewhere"))
        let index = FileIndex(sources: [tree.url("src")])
        #expect(Self.paths(index, in: tree) == ["src/real/x.mov"])
        #expect(index.directoriesSearched == 2)
    }

    @Test func aLinkToAFileIsListedAsAFile() throws {
        let tree = try TempTree()
        try tree.file("elsewhere/y.mov")
        try tree.folder("src")
        try FileManager.default.createSymbolicLink(at: tree.url("src/alias.mov"), withDestinationURL: tree.url("elsewhere/y.mov"))
        let index = FileIndex(sources: [tree.url("src")])
        #expect(Self.paths(index, in: tree) == ["src/alias.mov"])
    }

    @Test func aLinkToNothingIsListedAsAFileAsPythonListsIt() throws {
        let tree = try TempTree()
        try tree.folder("src")
        try FileManager.default.createSymbolicLink(at: tree.url("src/broken.mov"), withDestinationURL: tree.url("gone.mov"))
        let index = FileIndex(sources: [tree.url("src")])
        #expect(index.entries.map(\.name) == ["broken.mov"])
    }

    @Test func aSourceThatIsItselfALinkToAFolderIsWalked() throws {
        let tree = try TempTree()
        try tree.file("real/sub/x.mov")
        try FileManager.default.createSymbolicLink(at: tree.url("link"), withDestinationURL: tree.url("real"))
        let index = FileIndex(sources: [tree.url("link")])
        // The file is reported under the source as it was given
        #expect(Self.paths(index, in: tree) == ["link/sub/x.mov"])
        #expect(index.directoriesSearched == 2)
    }

    // MARK: Sources and folders that cannot be read

    @Test func aMissingSourceIsSkippedAndReported() throws {
        let tree = try TempTree()
        try tree.file("src/a.mov")
        let log = RecordingLog()
        let index = FileIndex(sources: [tree.url("missing"), tree.url("src")], log: log)
        #expect(Self.paths(index, in: tree) == ["src/a.mov"])
        #expect(index.entries.map(\.sourceIndex) == [1])
        #expect(index.directoriesSearched == 1)
        #expect(index.foldersNotSearched == 1)
        #expect(log.consoleMessages == ["Warning: Source directory does not exist: \(tree.url("missing").path)"])
    }

    @Test func aSourceThatIsAFileIsSkippedTheSameWay() throws {
        let tree = try TempTree()
        let file = try tree.file("not-a-folder.mov")
        let log = RecordingLog()
        let index = FileIndex(sources: [file], log: log)
        #expect(index.entries.isEmpty)
        #expect(index.directoriesSearched == 0)
        #expect(log.consoleMessages == ["Warning: Source directory does not exist: \(file.path)"])
    }

    @Test func aSourceThatCannotBeReadIsSkippedAndReported() throws {
        let tree = try TempTree()
        try tree.file("locked/a.mov")
        let locked = tree.url("locked")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        let log = RecordingLog()
        let index = FileIndex(sources: [locked], log: log)
        #expect(index.entries.isEmpty)
        #expect(index.directoriesSearched == 0)
        #expect(index.foldersNotSearched == 1)
        #expect(log.consoleMessages == ["Warning: Source directory is not readable: \(locked.path)"])
    }

    @Test func aFolderThatCannotBeReadIsPassedOverAndReported() throws {
        let tree = try TempTree()
        try tree.file("src/a.mov")
        try tree.file("src/locked/secret.mov")
        try tree.file("src/open/b.mov")
        let locked = tree.url("src/locked")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        let log = RecordingLog()
        let index = FileIndex(sources: [tree.url("src")], log: log)
        #expect(Self.paths(index, in: tree) == ["src/a.mov", "src/open/b.mov"])
        // As in Python, a folder that could not be listed is not counted as searched
        #expect(index.directoriesSearched == 2)
        #expect(index.foldersNotSearched == 1)
        #expect(log.consoleMessages == ["Warning: Folder could not be read and was not searched: \(locked.path)"])
    }

    @Test(arguments: [".Trashes", ".Spotlight-V100", "System Volume Information", "lost+found"])
    func aFolderTheSystemKeepsToItselfIsNotWorthAWarning(name: String) throws {
        // Every drive has some of these, closed to everyone but the system
        let tree = try TempTree()
        try tree.file("card/a.mov")
        let kept = try tree.folder("card/" + name)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: kept.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: kept.path) }
        let log = RecordingLog()
        let index = FileIndex(sources: [tree.url("card")], log: log)
        #expect(Self.paths(index, in: tree) == ["card/a.mov"])
        #expect(index.foldersNotSearched == 0)
        #expect(log.messages.isEmpty)
        #expect(log.debugMessages == ["Folder could not be read and was not searched: \(kept.path)"])
    }

    @Test func theMetadataFileOfAClipComesAfterTheClip() throws {
        // A card or shuttle drive that cannot hold extended attributes keeps them in a second file,
        // which must never be taken as the first match in place of the clip
        let tree = try TempTree()
        for name in ["._A001_C002.mov", "A001_C002.mov", ".hidden.mov", "._Z.mov"] {
            try CopyTestSupport.exactFile(tree.url("card").path + "/" + name)
        }
        let index = FileIndex(sources: [tree.url("card")])
        #expect(index.entries.map(\.name) == [".hidden.mov", "A001_C002.mov", "._A001_C002.mov", "._Z.mov"])
        for (mode, pattern) in [(MatchMode.glob, "*C002*"), (.regex, "C002")] {
            let found = FileFinder(index: index, mode: mode, firstMatchOnly: true).find(pattern)
            #expect(found.files.map(\.lastPathComponent) == ["A001_C002.mov"])
        }
    }

    // MARK: Destinations

    @Test func aDestinationInsideASourceIsLeftOut() throws {
        let tree = try TempTree()
        try tree.file("src/a.mov")
        try tree.file("src/pulls/a.mov")
        try tree.file("src/pulls/sequence/frame.0001.dpx")
        try tree.file("src/zz/b.mov")
        let index = FileIndex(sources: [tree.url("src")], excluding: [tree.url("src/pulls")])
        #expect(Self.paths(index, in: tree) == ["src/a.mov", "src/zz/b.mov"])
        #expect(index.directoriesSearched == 2)
    }

    @Test func aDestinationThatDoesNotExistYetChangesNothing() throws {
        let tree = try TempTree()
        try tree.file("src/a.mov")
        try tree.file("src/sub/b.mov")
        let index = FileIndex(sources: [tree.url("src")],
                              excluding: [tree.url("src/not-made-yet"), tree.url("nowhere/at/all")])
        #expect(Self.paths(index, in: tree) == ["src/a.mov", "src/sub/b.mov"])
        #expect(index.directoriesSearched == 2)
    }

    @Test func aDestinationIsLeftOutHoweverItsPathIsWritten() throws {
        let tree = try TempTree()
        try tree.file("src/a.mov")
        try tree.file("src/pulls/a.mov")
        // The same folder reached through a link, and with a redundant step in the path
        try FileManager.default.createSymbolicLink(at: tree.url("shortcut"), withDestinationURL: tree.url("src"))
        for destination in [tree.url("shortcut/pulls"), tree.url("src/../src/pulls"),
                            URL(fileURLWithPath: tree.url("src/pulls").path + "/", isDirectory: true)] {
            let index = FileIndex(sources: [tree.url("src")], excluding: [destination])
            #expect(Self.paths(index, in: tree) == ["src/a.mov"], "destination written as \(destination.path)")
        }
    }

    @Test func aSourceInsideADestinationIsSearched() throws {
        // Copying to the top of a drive from a folder on it. Earlier copies are above the source,
        // so they cannot be found again
        let tree = try TempTree()
        try tree.file("edit/earlier copy.mov")
        try tree.file("edit/cards/day1/b.mov")
        let log = RecordingLog()
        let index = FileIndex(sources: [tree.url("edit/cards")], excluding: [tree.url("edit")], log: log)
        #expect(Self.paths(index, in: tree) == ["edit/cards/day1/b.mov"])
        #expect(index.foldersNotSearched == 0)
        #expect(log.messages.isEmpty)
    }

    @Test func aSourceThatIsAlsoADestinationIsNotSearchedAndReported() throws {
        let tree = try TempTree()
        try tree.file("pulls/a.mov")
        try tree.file("other/c.mov")
        let log = RecordingLog()
        let index = FileIndex(sources: [tree.url("pulls"), tree.url("other")], excluding: [tree.url("pulls")], log: log)
        #expect(Self.paths(index, in: tree) == ["other/c.mov"])
        #expect(index.directoriesSearched == 1)
        #expect(index.foldersNotSearched == 1)
        #expect(log.consoleMessages == ["Warning: Source directory is also a destination and is not searched: \(tree.url("pulls").path)"])
    }

    // MARK: Counting folders

    @Test func directoriesSearchedCountsEveryFolderWalkedTheSourcesIncluded() throws {
        let tree = try TempTree()
        try tree.file("one/a.mov")
        try tree.file("one/sub/b.mov")
        try tree.file("one/sub/deeper/c.mov")
        try tree.folder("one/empty")
        try tree.file("two/d.mov")
        let index = FileIndex(sources: [tree.url("one"), tree.url("two")])
        #expect(index.directoriesSearched == 5)
    }

    @Test func aFolderReachedTwiceIsCountedOnce() throws {
        let tree = try TempTree()
        try tree.file("one/a.mov")
        try tree.file("one/sub/b.mov")
        // The Python tool finds a file once for each source it is under, and counts the folder once
        let index = FileIndex(sources: [tree.url("one"), tree.url("one/sub")])
        #expect(Self.paths(index, in: tree) == ["one/a.mov", "one/sub/b.mov", "one/sub/b.mov"])
        #expect(index.entries.map(\.sourceIndex) == [0, 0, 1])
        #expect(index.directoriesSearched == 2)
    }

    @Test func theWalkStopsWhenItsTaskIsCancelled() async throws {
        let tree = try TempTree()
        try tree.file("src/a.mov")
        try tree.file("src/sub/b.mov")
        let source = tree.url("src")
        let log = RecordingLog()
        let walked = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return FileIndex(sources: [source], log: log).entries.count
        }
        #expect(await walked.value == 0)
        // Stopping is not a fault of the source, so nothing is said against it
        #expect(log.debugMessages.isEmpty)
        // The same walk, left alone, finds both files
        #expect(FileIndex(sources: [source]).entries.count == 2)
    }

    @Test func anEmptyListOfSourcesGivesAnEmptyIndex() {
        let index = FileIndex(sources: [])
        #expect(index.entries.isEmpty)
        #expect(index.directoriesSearched == 0)
    }
}

extension SearchPythonTests {
    @Suite struct Index {
        @Test func theIndexHoldsTheFilesAndFoldersPythonsWalkFinds() throws {
            let tree = try TempTree()
            for path in ["a/clip.mov", "a/.hidden", "a/sub/deep/frame.0001.dpx", "a/sub/deep/frame.0002.dpx", "a/sub/x y.wav",
                         "a/.dot/inside.txt", "b/clip.mov", "b/CLIP2.MOV", "b/n/o/p/q.r3d", "outside/far.mov"] {
                try tree.file(path)
            }
            try tree.folder("a/empty")
            try FileManager.default.createSymbolicLink(at: tree.url("a/folder-link"), withDestinationURL: tree.url("outside"))
            try FileManager.default.createSymbolicLink(at: tree.url("a/file-link.mov"), withDestinationURL: tree.url("outside/far.mov"))
            try FileManager.default.createSymbolicLink(at: tree.url("b/broken-link.mov"), withDestinationURL: tree.url("outside/none.mov"))
            // A source that is itself a link to a folder is walked, by Python and by the app
            try tree.file("linked-to/sub/through-link.mov")
            try FileManager.default.createSymbolicLink(at: tree.url("source-link"), withDestinationURL: tree.url("linked-to"))
            let sources = [tree.url("a"), tree.url("missing"), tree.url("b"), tree.url("source-link")]

            struct Walk: Decodable {
                var files: [String]
                var folders: Int
            }
            let python = try PythonReference.json(Walk.self, """
                import json, os
                files, folders = [], set()
                for source in sys.argv[1:]:
                    for root, _, names in os.walk(source):
                        folders.add(os.path.abspath(root))
                        files += [os.path.join(root, name) for name in names]
                print(json.dumps({"files": sorted(files), "folders": len(folders)}))
                """, arguments: sources.map(\.path))

            let index = FileIndex(sources: sources)
            #expect(index.entries.map(\.url.path).sorted() == python.files)
            #expect(python.files.contains { $0.hasSuffix("source-link/sub/through-link.mov") })
            #expect(index.directoriesSearched == python.folders)
        }
    }
}
