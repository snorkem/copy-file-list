import Foundation
import Observation

/// The names read from a burn-in, to be checked and corrected before they are searched for.
///
/// Names that were accepted start ticked. Spellings that were merged into another name or rejected
/// as misreads are listed unticked below them, so that one can be ticked if it turns out to be right.
@Observable
public final class NameReview: Identifiable {
    nonisolated public struct Row: Identifiable, Equatable, Sendable {
        public let id: Int
        public var name: String
        public var isTicked: Bool
        /// The name as it was read. `nil` for one that was added by hand.
        public fileprivate(set) var readName: String?
        public fileprivate(set) var box = ""
        public fileprivate(set) var firstSeen = ""
        public fileprivate(set) var framesSeen = ""
        public fileprivate(set) var confidence = ""
        public fileprivate(set) var note = ""
        /// Merged into another name, or rejected as a misread.
        public fileprivate(set) var isSetAside = false
        public fileprivate(set) var isLowConfidence = false

        fileprivate var isBlank: Bool { name.allSatisfy(\.isWhitespace) }
    }

    /// Names read with less confidence than this are pointed out.
    nonisolated public static let lowConfidence = 0.90

    public var rows: [Row] = []

    /// How many names were read, and from which video.
    public let heading: String

    /// Why the names could not be taken further. The window shows it and stays open.
    public internal(set) var problem: String?

    /// The names start out as they were left in an earlier review of the same video.
    public let carriesChangesOver: Bool

    /// The rows as the review opened with them.
    @ObservationIgnored private let opened: [Row]
    /// The names that were read and have been taken off the list, now or in an earlier review.
    @ObservationIgnored private var removedNames: Set<String> = []
    /// The name being edited, as it was before.
    @ObservationIgnored private var beforeEdit: (id: Row.ID, name: String)?
    @ObservationIgnored private var nextID = 0

    /// - Parameters:
    ///   - report: The rows of the burn-in report, as `ScanReport.readReport` reads them.
    ///   - videoName: The name of the video the names were read from.
    ///   - earlier: The last review of the same video, whose changes are made here too. A dry run and
    ///     the copy after it each read the video, and the names should be corrected only once.
    public init(report: [[String: String]], videoName: String, continuing earlier: NameReview? = nil) {
        let accepted = report.filter { $0["Status"] == "accepted" }
        heading = switch accepted.count {
        case 0: "No names were read from \(videoName)"
        case 1: "1 name was read from \(videoName)"
        default: "\(accepted.count.formatted()) names were read from \(videoName)"
        }
        // Accepted names first, then the spellings set aside, each in the order they appeared
        var number = 0
        var asRead: [Row] = []
        for entry in accepted + report.filter({ $0["Status"] != "accepted" }) {
            number += 1
            asRead.append(Self.makeRow(entry, id: number))
        }
        var changed = asRead
        if let earlier { Self.carryChanges(from: earlier, to: &changed, nextID: &number) }
        rows = changed
        opened = changed
        carriesChangesOver = changed != asRead
        removedNames = earlier?.removedNames ?? []
        nextID = number
    }

    /// Makes the changes of an earlier review to names that have been read again.
    private static func carryChanges(from earlier: NameReview, to rows: inout [Row], nextID: inout Int) {
        var before = Dictionary(grouping: earlier.rows.filter { $0.readName != nil }, by: { $0.readName ?? "" })
        for index in rows.indices {
            let read = rows[index].name
            if let row = before[read]?.first {
                before[read]?.removeFirst()
                rows[index].name = row.name
                rows[index].isTicked = row.isTicked
                if earlier.removedNames.contains(read) { rows[index].note = row.note }
            } else if earlier.removedNames.contains(read) {
                // Listed all the same, so that it is never left out without a word
                rows[index].isTicked = false
                rows[index].note = "removed last time"
            }
        }
        for row in earlier.rows where row.readName == nil && !row.isBlank {
            nextID += 1
            rows.append(addedRow(row.name, id: nextID, isTicked: row.isTicked))
        }
    }

    private static func makeRow(_ entry: [String: String], id: Int) -> Row {
        let status = entry["Status"] ?? ""
        let isAccepted = status == "accepted"
        var row = Row(id: id, name: entry["Name"] ?? "", isTicked: isAccepted)
        row.readName = row.name
        row.box = entry["Box"] ?? ""
        row.firstSeen = entry["First Seen"] ?? ""
        row.framesSeen = entry["Frames Seen"] ?? ""
        row.confidence = entry["Confidence"] ?? ""
        row.isSetAside = !isAccepted
        row.isLowConfidence = Double(row.confidence).map { $0 < lowConfidence } ?? false
        // The report's status, without its "rejected:" label
        row.note = isAccepted ? (row.isLowConfidence ? "low confidence" : "") : status.replacingOccurrences(of: "rejected: ", with: "")
        return row
    }

    private static func addedRow(_ name: String, id: Int, isTicked: Bool = true) -> Row {
        var row = Row(id: id, name: name, isTicked: isTicked)
        row.note = "added by hand"
        return row
    }

    // MARK: Changing the list

    /// Adds an empty, ticked row for a name the scan missed.
    ///
    /// - Returns: The row's identifier, so the window can start editing it.
    @discardableResult
    public func addName() -> Row.ID {
        nextID += 1
        rows.append(Self.addedRow("", id: nextID))
        return nextID
    }

    public func remove(_ ids: Set<Row.ID>) {
        removedNames.formUnion(rows.filter { ids.contains($0.id) }.compactMap(\.readName))
        rows.removeAll { ids.contains($0.id) }
    }

    public func tickAll(_ ticked: Bool) {
        for index in rows.indices { rows[index].isTicked = ticked }
    }

    /// Whether closing the review now would lose something: a name corrected, ticked, added or removed.
    public var hasChanges: Bool {
        rows.filter { $0.readName != nil || !$0.isBlank } != opened
    }

    // MARK: Correcting a name

    /// Remembers a name as it is, before it is typed over.
    public func beginEdit(of id: Row.ID) {
        beforeEdit = rows.first { $0.id == id }.map { (id, $0.name) }
    }

    /// Keeps what was typed.
    public func endEdit() { beforeEdit = nil }

    /// Puts the name back to what it was before the edit.
    public func cancelEdit() {
        guard let (id, name) = beforeEdit else { return }
        beforeEdit = nil
        if let index = rows.firstIndex(where: { $0.id == id }) { rows[index].name = name }
    }

    // MARK: The outcome

    /// The ticked names, in the order listed, without blanks or repeats.
    public var names: [String] {
        var listed = Set<String>()
        return rows.filter(\.isTicked)
            .map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && listed.insert($0).inserted }
    }

    public var countText: String { "\(RunFormat.count(names.count, "name")) to search for" }

    public var canContinue: Bool { !names.isEmpty }
}
