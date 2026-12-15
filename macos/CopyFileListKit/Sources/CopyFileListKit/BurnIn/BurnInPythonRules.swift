import Foundation

/// The Python text and number rules the burn-in code leans on.
///
/// The Python tool is the reference for which text counts as a name, a timecode or a number, and
/// its answers come from Python's own definitions of a space, a digit and a letter. They are
/// spelled out here so the Swift engine gives the same answers for any text, not only for the
/// plain ASCII that file names usually are. Everything works on Unicode code points, as Python
/// strings do, and not on the user-visible characters a Swift `String` is made of.
enum BurnInPythonRules {
    // MARK: Kinds of character

    /// What `str.isspace()` accepts, and so what `str.split()` and `str.strip()` treat as a space.
    ///
    /// That is Unicode white space plus the four ASCII separator controls, which Unicode does not
    /// count as white space but Python does.
    static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isWhitespace || (0x1C...0x1F).contains(scalar.value)
    }

    /// What `\d` matches in a Python regular expression: a decimal digit in any script.
    static func isDecimalDigit(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.generalCategory == .decimalNumber
    }

    /// What `str.isalpha()` accepts: a letter of any kind.
    static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: true
        default: false
        }
    }

    /// What `str.isalnum()` accepts: a letter, or anything with a numeric value.
    static func isAlphanumeric(_ scalar: Unicode.Scalar) -> Bool {
        isLetter(scalar) || scalar.properties.numericType != nil
    }

    /// What `\w` matches in a Python regular expression.
    static func isWordCharacter(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "_" || isAlphanumeric(scalar)
    }

    // MARK: Splitting and trimming

    /// `text.split()`: the runs of characters between spaces.
    static func words(_ text: String) -> [String] {
        text.unicodeScalars.split(whereSeparator: isSpace).map { String(String.UnicodeScalarView($0)) }
    }

    /// `text.split(separator)`: the pieces between each separator, empty pieces included.
    static func pieces(of text: String, separatedBy separator: Unicode.Scalar) -> [String] {
        text.unicodeScalars.split(separator: separator, omittingEmptySubsequences: false)
            .map { String(String.UnicodeScalarView($0)) }
    }

    /// `text.strip()`: the text without the spaces at either end.
    static func stripped(_ text: String) -> String {
        var scalars = text.unicodeScalars[...]
        while let first = scalars.first, isSpace(first) { scalars.removeFirst() }
        while let last = scalars.last, isSpace(last) { scalars.removeLast() }
        return String(String.UnicodeScalarView(scalars))
    }

    /// Whether one text comes before another the way Python sorts strings: by code point.
    ///
    /// Swift compares strings by their canonical form, which gives another order for text that is
    /// not in composed form.
    static func precedes(_ first: String, _ second: String) -> Bool {
        first.unicodeScalars.lexicographicallyPrecedes(second.unicodeScalars)
    }

    /// `sorted(items, key=...)`: sorted, with items that compare equal left in the order they came in.
    ///
    /// Swift does not promise to keep that order, and the Python rules rely on it.
    static func sorted<Element>(_ items: [Element], by precedes: (Element, Element) -> Bool) -> [Element] {
        items.enumerated().sorted { first, second in
            if precedes(first.element, second.element) { return true }
            if precedes(second.element, first.element) { return false }
            return first.offset < second.offset
        }.map(\.element)
    }

    // MARK: Numbers

    /// `float(text)`: the number a text spells, or `nil` where Python raises `ValueError`.
    ///
    /// Python is stricter than Swift in some ways (no hexadecimal) and looser in others (spaces
    /// at the ends, underscores between digits, digits of any script), so the text is checked
    /// against Python's grammar first and only a plain decimal is handed to Swift to convert.
    static func float(_ text: String) -> Double? {
        var ascii: [UInt8] = []
        for scalar in stripped(text).unicodeScalars {
            if scalar.isASCII {
                ascii.append(UInt8(scalar.value))
            } else if isDecimalDigit(scalar), let digit = scalar.properties.numericValue, (0...9).contains(digit) {
                ascii.append(UInt8(ascii: "0") + UInt8(digit))
            } else {
                return nil
            }
        }

        var index = 0
        var sign = ""
        if let first = ascii.first, first == UInt8(ascii: "+") || first == UInt8(ascii: "-") {
            sign = first == UInt8(ascii: "-") ? "-" : ""
            index = 1
        }

        let word = String(decoding: ascii[index...], as: UTF8.self).lowercased()
        if word == "inf" || word == "infinity" { return sign.isEmpty ? .infinity : -.infinity }
        if word == "nan" { return .nan }

        /// Reads digits, each pair of which may have one underscore between them.
        func digits() -> String {
            var found = ""
            while index < ascii.count {
                var next = index
                if !found.isEmpty, ascii[next] == UInt8(ascii: "_") { next += 1 }
                guard next < ascii.count, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(ascii[next]) else { break }
                found.append(Character(Unicode.Scalar(ascii[next])))
                index = next + 1
            }
            return found
        }

        let whole = digits()
        var fraction = ""
        if index < ascii.count, ascii[index] == UInt8(ascii: ".") {
            index += 1
            fraction = digits()
        }
        guard !whole.isEmpty || !fraction.isEmpty else { return nil }

        var exponent = ""
        if index < ascii.count, ascii[index] == UInt8(ascii: "e") || ascii[index] == UInt8(ascii: "E") {
            index += 1
            var exponentSign = ""
            if index < ascii.count, ascii[index] == UInt8(ascii: "+") || ascii[index] == UInt8(ascii: "-") {
                exponentSign = String(Character(Unicode.Scalar(ascii[index])))
                index += 1
            }
            let power = digits()
            guard !power.isEmpty else { return nil }
            exponent = "e" + exponentSign + power
        }
        guard index == ascii.count else { return nil }

        return Double(sign + (whole.isEmpty ? "0" : whole) + "." + (fraction.isEmpty ? "0" : fraction) + exponent)
    }

    /// `round(value)`: the nearest whole number, with an exact half going to the even one.
    ///
    /// Python refuses a value that is not a number; here it becomes zero, and a value too large
    /// to hold becomes the largest that can be held, so no frame size can crash the engine.
    static func round(_ value: Double) -> Int {
        let rounded = value.rounded(.toNearestOrEven)
        if rounded.isNaN { return 0 }
        return Int(exactly: rounded) ?? (rounded > 0 ? .max : .min)
    }

    /// `first // second`: division rounded down, where Swift rounds towards zero.
    static func floorDivide(_ first: Int, _ second: Int) -> Int {
        let quotient = first / second
        return (first % second != 0 && (first < 0) != (second < 0)) ? quotient - 1 : quotient
    }

    /// `first % second`: the remainder that goes with `floorDivide`, which takes the sign of `second`.
    static func floorRemainder(_ first: Int, _ second: Int) -> Int {
        let remainder = first % second
        return (remainder != 0 && (remainder < 0) != (second < 0)) ? remainder + second : remainder
    }

    /// `round(value, 2)`: the value to two decimal places.
    ///
    /// Python rounds the exact binary value, which is also what formatting to two places does.
    static func roundedToHundredths(_ value: Double) -> Double {
        Double(String(format: "%.2f", value)) ?? value
    }
}
