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
        public fileprivate(set) var box = ""
        public fileprivate(set) var firstSeen = ""
        public fileprivate(set) var framesSeen = ""
        public fileprivate(set) var confidence = ""
        public fileprivate(set) var note = ""
        /// Merged into another name, or rejected as a misread.
        public fileprivate(set) var isSetAside = false
        public fileprivate(set) var isLowConfidence = false
    }

    /// Names read with less confidence than this are pointed out.
    nonisolated public static let lowConfidence = 0.90

    public var rows: [Row] = []

    /// How many names were read, and from which video.
    public let heading: String

    /// Why the names could not be taken further. The window shows it and stays open.
    public internal(set) var problem: String?

    @ObservationIgnored private var nextID = 0

    /// - Parameters:
    ///   - report: The rows of the burn-in report, as `ScanReport.readReport` reads them.
    ///   - videoName: The name of the video the names were read from.
    public init(report: [[String: String]], videoName: String) {
        let accepted = report.filter { $0["Status"] == "accepted" }
        heading = switch accepted.count {
        case 0: "No names were read from \(videoName)"
        case 1: "1 name was read from \(videoName)"
        default: "\(accepted.count.formatted()) names were read from \(videoName)"
        }
        // Accepted names first, then the spellings set aside, each in the order they appeared
        rows = accepted.map(makeRow) + report.filter { $0["Status"] != "accepted" }.map(makeRow)
    }

    private func makeRow(_ entry: [String: String]) -> Row {
        let status = entry["Status"] ?? ""
        let isAccepted = status == "accepted"
        var row = Row(id: newID(), name: entry["Name"] ?? "", isTicked: isAccepted)
        row.box = entry["Box"] ?? ""
        row.firstSeen = entry["First Seen"] ?? ""
        row.framesSeen = entry["Frames Seen"] ?? ""
        row.confidence = entry["Confidence"] ?? ""
        row.isSetAside = !isAccepted
        row.isLowConfidence = Double(row.confidence).map { $0 < Self.lowConfidence } ?? false
        // The report's status, without its "rejected:" label
        row.note = isAccepted ? (row.isLowConfidence ? "low confidence" : "") : status.replacingOccurrences(of: "rejected: ", with: "")
        return row
    }

    private func newID() -> Int {
        nextID += 1
        return nextID
    }

    // MARK: Changing the list

    /// Adds an empty, ticked row for a name the scan missed.
    ///
    /// - Returns: The row's identifier, so the window can start editing it.
    @discardableResult
    public func addName() -> Row.ID {
        var row = Row(id: newID(), name: "", isTicked: true)
        row.note = "added by hand"
        rows.append(row)
        return row.id
    }

    public func remove(_ ids: Set<Row.ID>) {
        rows.removeAll { ids.contains($0.id) }
    }

    public func tickAll(_ ticked: Bool) {
        for index in rows.indices { rows[index].isTicked = ticked }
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
