import Foundation

/// Reads a list of names, one to a line.
///
/// File lists, burn-in name lists and exclude lists all follow the same rule: each line is trimmed,
/// blank lines and lines that start with `#` are left out, and the rest are kept in order,
/// repeats included.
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
            names.append(String(name))
        }
        return names
    }

    /// The names in a list file, in whatever text encoding it was saved.
    ///
    /// - Throws: The underlying error when the file cannot be read.
    public static func load(_ url: URL) throws -> [String] {
        parse(try TextDecoding.read(url))
    }
}
