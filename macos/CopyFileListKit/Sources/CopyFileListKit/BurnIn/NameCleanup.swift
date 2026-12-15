/// Rules for turning text read from a burn-in into a candidate file name.
public enum NameCleanup {
    /// The shortest text that is kept as a name.
    public static let minimumNameLength = 3

    /// Whether text is a timecode rather than a name.
    ///
    /// Timecodes such as `01:00:09:00`, `01;00;09;00` and `00:00:09.609` count, with or without
    /// spaces inside them.
    public static func isTimecode(_ text: String) -> Bool {
        let scalars: [Unicode.Scalar] = text.unicodeScalars.filter { $0 != " " }
        var index = 0

        func digits(_ count: ClosedRange<Int>) -> Bool {
            var found = 0
            while found < count.upperBound, index < scalars.count, BurnInPythonRules.isDecimalDigit(scalars[index]) {
                found += 1
                index += 1
            }
            return found >= count.lowerBound
        }

        func separator(_ allowed: String) -> Bool {
            guard index < scalars.count, allowed.unicodeScalars.contains(scalars[index]) else { return false }
            index += 1
            return true
        }

        guard digits(1...2), separator(":;."), digits(2...2), separator(":;."), digits(2...2),
              separator(":;.,"), digits(2...3) else { return false }
        // The Python pattern ends with "$", which also matches just before a line feed that ends the text
        return index == scalars.count || (index == scalars.count - 1 && scalars[index] == "\n")
    }

    /// Turns a line of text read from a burn-in box into a candidate file name.
    ///
    /// - Returns: The cleaned name, or an empty string if the text is not a name.
    public static func clean(_ text: String) -> String {
        // Drop timecodes sharing the line with a name, and collapse the spaces
        let words = BurnInPythonRules.words(text).filter { !isTimecode($0) }
        let name = words.joined(separator: " ")

        if isTimecode(name) || name.unicodeScalars.count < minimumNameLength { return "" }
        // A name needs at least one letter or digit
        guard name.unicodeScalars.contains(where: BurnInPythonRules.isAlphanumeric) else { return "" }
        return name
    }
}
