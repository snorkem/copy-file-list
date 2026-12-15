import AppModels
import Foundation
import Testing

@Suite("Whether a folder in the window's lists can be reached")
struct FolderReachTests {
    /// A folder made for one test and removed after it.
    private func withFolder(_ body: (URL) throws -> Void) throws {
        let top = FileManager.default.temporaryDirectory.appendingPathComponent("folderreach-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: top, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: top) }
        try body(top)
    }

    @Test func aFolderThatIsThereIsThere() throws {
        try withFolder { top in
            #expect(FolderReach.of(top) == .there)
        }
    }

    @Test func aFolderOnADriveThatIsNotPluggedInIsNotConnected() {
        // Drives other than the startup disk appear in /Volumes under their names
        #expect(FolderReach.of(URL(fileURLWithPath: "/Volumes/No Such Drive 8231/Pulls/Reel 3")) == .driveNotConnected)
        #expect(FolderReach.of(URL(fileURLWithPath: "/Volumes/No Such Drive 8231")) == .driveNotConnected)
    }

    @Test func aFolderMissingFromADriveThatIsThereIsMissing() throws {
        try withFolder { top in
            #expect(FolderReach.of(top.appendingPathComponent("Pulls")) == .missing)
            #expect(FolderReach.of(top.appendingPathComponent("Edit/Pulls/Reel 3")) == .missing)
        }
    }

    @Test func aFolderOnADriveThatIsPluggedInIsJudgedByTheFolder() throws {
        // The startup disk is listed in /Volumes too, under its own name
        let drives = try FileManager.default.contentsOfDirectory(atPath: "/Volumes")
        let drive = try #require(drives.first { !$0.hasPrefix(".") })

        #expect(FolderReach.of(URL(fileURLWithPath: "/Volumes/\(drive)")) == .there)
        #expect(FolderReach.of(URL(fileURLWithPath: "/Volumes/\(drive)/No Such Folder 8231/Pulls")) == .missing)
    }

    @Test func aFileWhereAFolderShouldBeIsMissing() throws {
        try withFolder { top in
            let file = top.appendingPathComponent("Pulls")
            try Data("not a folder".utf8).write(to: file)

            #expect(FolderReach.of(file) == .missing)
        }
    }
}
