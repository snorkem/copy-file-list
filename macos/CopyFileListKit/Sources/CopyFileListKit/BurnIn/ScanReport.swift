import Foundation

/// The files a burn-in scan writes, in the Python tool's formats.
public enum ScanReport {
    /// The columns of the report, in order.
    public static let columns = ["Name", "Box", "First Seen", "First Frame", "Frames Seen", "Reads", "Confidence", "Status"]

    /// Writes the names found to a text file, one a line, in the form of a file list.
    ///
    /// The first line is a comment naming the video. A file already there is replaced.
    public static func writeNames(_ result: ScanResult, to file: URL) throws {
        var text = "# Names read from the burn-in of: \(result.videoPath)\n"
        for name in result.names { text += "\(name)\n" }
        try Data(text.utf8).write(to: file)
    }

    /// Writes the names kept after they were checked, in the same form. A file already there is replaced.
    public static func writeReviewedNames(_ names: [String], videoPath: String, to file: URL) throws {
        let text = "# Names read from the burn-in of: \(videoPath) (reviewed)\n" + names.joined(separator: "\n") + "\n"
        try Data(text.utf8).write(to: file)
    }

    /// Writes a comma-separated report of every name read, including those merged or rejected.
    ///
    /// The rows are in the order the names were first read, then by box. A file already there is replaced.
    public static func writeReport(_ result: ScanResult, to file: URL) throws {
        var rows = result.accepted.map { (sighting: $0, status: "accepted") }
        rows += result.merged.map { ($0.sighting, "merged into \($0.into)") }
        rows += result.rejected.map { ($0, "rejected: not read consistently") }
        rows = BurnInPythonRules.sorted(rows) { first, second in
            first.sighting.firstFrame != second.sighting.firstFrame
                ? first.sighting.firstFrame < second.sighting.firstFrame
                : first.sighting.boxIndex < second.sighting.boxIndex
        }

        var text = line(columns)
        for (sighting, status) in rows {
            text += line([sighting.name, String(sighting.boxIndex),
                          Timecode.string(frame: sighting.firstFrame, frameRate: result.frameRate), String(sighting.firstFrame),
                          String(sighting.framesSeen), String(sighting.reads), String(format: "%.2f", sighting.confidence), status])
        }
        try Data(text.utf8).write(to: file)
    }

    /// Reads a report written by `writeReport`.
    ///
    /// - Returns: A dictionary for each row, from column name to value. A row with fewer values
    ///   than there are columns has no entry for the columns it lacks, and values beyond the
    ///   columns are dropped. (The Python tool gives the first `None` and keeps the second under
    ///   the key `None`.)
    public static func readReport(_ file: URL) throws -> [[String: String]] {
        let data = try Data(contentsOf: file)
        let text = String(decoding: data, as: UTF8.self)
        // Decoding replaces bytes that are not UTF-8, so such a file does not come back as it went in
        guard text.utf8.elementsEqual(data) else {
            throw CocoaError(.fileReadInapplicableStringEncoding, userInfo: [NSFilePathErrorKey: file.path])
        }

        var rows = parse(text)[...]
        // The first row names the columns, even when it is empty
        guard let names = rows.popFirst() else { return [] }
        return rows.filter { !$0.isEmpty }.map { row in
            Dictionary(zip(names, row), uniquingKeysWith: { _, later in later })
        }
    }

    /// Describes the boxes a scan used, one line for each box, for the log.
    public static func describeBoxes(_ result: ScanResult) -> [String] {
        result.boxes.enumerated().map { index, box in
            var line = "Box \(index + 1): \(box.formatted)"
            if result.autoDetected.indices.contains(index) {
                line += " (auto-detected, e.g. \(result.autoDetected[index].example))"
            }
            return line
        }
    }

    /// One line of a comma-separated file, as Python's `csv` module writes it.
    ///
    /// A value is put in quotes only when it holds a comma, a quote or a line break, and a quote
    /// inside it is doubled. Lines end with a carriage return and a line feed.
    private static func line(_ values: [String]) -> String {
        values.map { value in
            let needsQuotes = value.unicodeScalars.contains { $0 == "," || $0 == "\"" || $0 == "\r" || $0 == "\n" }
            return needsQuotes ? "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : value
        }.joined(separator: ",") + "\r\n"
    }

    /// Splits comma-separated text into rows of values, as Python's `csv` module reads it.
    ///
    /// A line with nothing on it gives a row with no values.
    private static func parse(_ text: String) -> [[String]] {
        enum State {
            case startOfRecord, startOfField, inField, inQuotedField, quoteInQuotedField
        }

        var rows: [[String]] = []
        var row: [String] = []
        var field = String.UnicodeScalarView()
        var state = State.startOfRecord

        func endField() {
            row.append(String(field))
            field = String.UnicodeScalarView()
        }

        /// What happens at the end of a line of the file, whichever characters ended it.
        func endLine(lineBreak: [Unicode.Scalar]) {
            switch state {
            case .inQuotedField:
                // A line break inside quotes is part of the value
                field.append(contentsOf: lineBreak)
                return
            case .startOfRecord:
                break
            case .startOfField, .inField, .quoteInQuotedField:
                endField()
            }
            rows.append(row)
            row = []
            state = .startOfRecord
        }

        let scalars = Array(text.unicodeScalars)
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            index += 1

            if scalar == "\r" || scalar == "\n" {
                var lineBreak = [scalar]
                if scalar == "\r", index < scalars.count, scalars[index] == "\n" {
                    lineBreak.append("\n")
                    index += 1
                }
                endLine(lineBreak: lineBreak)
                continue
            }

            switch state {
            case .startOfRecord, .startOfField:
                if scalar == "\"" {
                    state = .inQuotedField
                } else if scalar == "," {
                    endField()
                    state = .startOfField
                } else {
                    field.append(scalar)
                    state = .inField
                }
            case .inField:
                if scalar == "," {
                    endField()
                    state = .startOfField
                } else {
                    field.append(scalar)
                }
            case .inQuotedField:
                if scalar == "\"" {
                    state = .quoteInQuotedField
                } else {
                    field.append(scalar)
                }
            case .quoteInQuotedField:
                if scalar == "\"" {
                    // Two quotes inside quotes stand for one
                    field.append(scalar)
                    state = .inQuotedField
                } else if scalar == "," {
                    endField()
                    state = .startOfField
                } else {
                    // Text straight after the closing quote carries on the value
                    field.append(scalar)
                    state = .inField
                }
            }
        }

        // The file may end without a line break, even inside quotes
        switch state {
        case .startOfRecord:
            break
        case .startOfField, .inField, .inQuotedField, .quoteInQuotedField:
            endField()
            rows.append(row)
        }
        return rows
    }
}
