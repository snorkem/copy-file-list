import Foundation

/// What a run's log says about a burn-in scan once it is done, in the wording of the Python
/// tool's `_read_burn_in`.
enum BurnInLogText {
    /// The lines, in order. `console` is false for the lines the Python tool keeps to the log file:
    /// the list of every misread.
    static func lines(for result: ScanResult) -> [(text: String, console: Bool)] {
        var lines: [(text: String, console: Bool)] = ScanReport.describeBoxes(result).map { ("  \($0)", true) }

        let leftOut = FieldDetector.leftOutMessage(result.fieldsLeftOut)
        if !leftOut.isEmpty {
            lines.append(("Warning: \(leftOut)", true))
        }
        lines.append(("Burn-in scan: \(result.frameCount) frames checked, \(result.readCount) OCR reads, "
                + SummaryText.duration(result.elapsed), true))
        lines.append(("Burn-in names found: \(result.names.count)", true))

        for merged in result.merged {
            lines.append(("  MERGED misread: '\(merged.sighting.name)' into '\(merged.into)'", false))
        }
        for sighting in result.rejected {
            lines.append(("  REJECTED (not read consistently): '\(sighting.name)'", false))
        }
        if !result.merged.isEmpty || !result.rejected.isEmpty {
            lines.append(("Burn-in misreads merged: \(result.merged.count), rejected: \(result.rejected.count)", true))
        }
        return lines
    }
}
