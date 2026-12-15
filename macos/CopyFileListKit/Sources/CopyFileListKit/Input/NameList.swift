import Foundation

/// Reads a list of names, one to a line.
///
/// File lists, burn-in name lists and exclude lists all follow the same rule: each line is trimmed,
/// blank lines and lines that start with `#` are left out, and the rest are kept in order,
/// repeats included.
///
/// The headings in a run's own lists of missing and existing files are left out too, so that the
/// names one run did not find can be looked for by the next. The Python tool takes them for names.
public enum NameList {
    /// The names in the text of a list.
    ///
    /// A `#` only marks a comment at the start of a line (after any spaces), so a name such as
    /// `take#1.mov` is kept whole. Lines may end in LF, CRLF or CR.
    public static func parse(_ text: String) -> [String] {
        var names: [String] = []
        for line in TextLines.split(TextLines.withoutByteOrderMark(text)) {
            let name = TextLines.trimming(line, where: \.isPythonSpace)
            guard let first = name.first, first != "#" else { continue }
            let text = String(name)
            if !isRunHeading(text) { names.append(text) }
        }
        return names
    }

    /// Whether a line is one that `RunLog` writes above the names of a run.
    private static func isRunHeading(_ line: String) -> Bool {
        guard line.hasPrefix("=== "), line.hasSuffix(" ===") else { return false }
        return ["=== Missing Files Log ===", "=== Existing Files Log ==="].contains(line)
            || line.hasPrefix("=== Session: ") || line.hasPrefix("=== First Session: ")
    }

    /// The names in a list file, in whatever text encoding it was saved.
    ///
    /// - Throws: The underlying error when the file cannot be read.
    public static func load(_ url: URL) throws -> [String] {
        parse(try TextDecoding.read(url))
    }
}
