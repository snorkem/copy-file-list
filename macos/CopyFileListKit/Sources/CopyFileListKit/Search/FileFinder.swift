import Foundation

/// How the names being searched for are compared with file names.
public enum MatchMode: Sendable {
    /// A file list: case-sensitive glob patterns, each also matched as the start of a name.
    case glob

    /// A file list with regular expressions: case-sensitive, matching anywhere in a name.
    case regex

    /// EDL and burn-in names: compared without case, and wildcards are not read. A name without an
    /// extension matches any extension.
    case name

    /// The way the Python tool matches the names of an input.
    ///
    /// EDL and burn-in names are matched as names, and for them the regular expressions option is
    /// not used for matching. It still applies to exclude patterns.
    public init(input: RunInput, useRegex: Bool) {
        if input.matchesNamesWithoutCase {
            self = .name
        } else {
            self = useRegex ? .regex : .glob
        }
    }
}

/// Finds the files that match a name or pattern, from an index of the source folders.
///
/// The rules are those of the Python tool's `FileFinder`, with the differences the plan sets out:
/// a dotted name is tried again as a name without an extension, a listed name always matches the
/// file of exactly that name, and the looser second try for names with spaces cannot fail.
public struct FileFinder: Sendable {
    /// What one search found.
    public struct Outcome: Sendable, Equatable {
        /// The files to copy, in the order they were found. Empty when the name counts as missing,
        /// which includes the case where every match was filtered out.
        public var files: [URL]

        /// Files whose names matched but which an exclude pattern left out.
        public var excluded: Int

        /// Files whose names matched but which are over the size limit.
        public var tooLarge: Int

        /// An outcome with the given files and counts. With no arguments, one that found nothing.
        public init(files: [URL] = [], excluded: Int = 0, tooLarge: Int = 0) {
            self.files = files
            self.excluded = excluded
            self.tooLarge = tooLarge
        }
    }

    /// The files being searched.
    public let index: FileIndex

    /// How a name or pattern is compared with file names.
    public let mode: MatchMode

    /// The exclude patterns and size limit applied to files whose names match.
    public let filters: SearchFilters

    /// Stop each search at the first file that passes the filters.
    public let firstMatchOnly: Bool

    private let log: any RunLogging
    private let tables: Tables
    private let lookAlikes: Lazy<LookAlikeTables>

    /// Prepares the index for searching in one mode.
    ///
    /// The lookup tables the mode needs are built here, once, so that each search after it is quick.
    public init(index: FileIndex, mode: MatchMode, filters: SearchFilters = SearchFilters(),
                firstMatchOnly: Bool = false, log: any RunLogging = NoLog()) {
        self.index = index
        self.mode = mode
        self.filters = filters
        self.firstMatchOnly = firstMatchOnly
        self.log = log
        switch mode {
        case .glob: tables = .glob(GlobTables(index))
        case .regex: tables = .regex(index.entries.map { NamePattern.normalized($0.name) })
        case .name: tables = .name(NameTables(index))
        }
        // Only a burn-in run asks for look-alikes, and only for names it could not find
        lookAlikes = Lazy { LookAlikeTables(index) }
    }

    // MARK: Searching

    /// Finds the files that match a name or pattern.
    ///
    /// Without "first match only", every match in every source is returned, source by source. With
    /// it, the search stops at the first file that passes the filters, and later sources are not used.
    ///
    /// The lines the Python tool writes to its log file for a search are written to the log. A
    /// regular expression Apple's engine rejects is reported once and finds nothing.
    public func find(_ pattern: String) -> Outcome {
        var warning: String?
        let candidates: Candidates
        switch tables {
        case .glob(let names):
            candidates = globCandidates(pattern, names)
        case .regex(let names):
            switch NamePattern.compileRegex(pattern) {
            case .success(let expression):
                candidates = Candidates(entries: nil) { entry in
                    let name = names[entry]
                    let whole = NSRange(name.startIndex..., in: name)
                    return expression.firstMatch(in: name, range: whole) != nil ? "regex match" : nil
                }
            case .failure(let error):
                candidates = Candidates(entries: []) { _ in nil }
                warning = "Warning: Invalid regex pattern: \(pattern) - Error: \(error.localizedDescription)"
            }
        case .name(let names):
            candidates = nameCandidates(pattern, names)
        }
        return search(pattern, candidates, warning: warning)
    }

    /// Finds files whose names match a burn-in name once the characters text recognition confuses
    /// are treated as the same: case and spaces, `0` and `O`, and `1`, `I`, `l` and `|`.
    ///
    /// A name with a dot is compared with whole file names, and a name without one with file names
    /// less their extensions. The filters and "first match only" apply as they do to ``find(_:)``.
    /// Nothing is written to the log: the run reports look-alike matches itself.
    public func findLookAlikes(_ name: String) -> Outcome {
        let tables = lookAlikes.value
        let key = LookAlike.key(name)
        let matches = (name.unicodeScalars.contains(".") ? tables.byName : tables.byStem)[key] ?? []
        var outcome = Outcome()
        for entryIndex in matches {
            let entry = index.entries[entryIndex]
            switch filters.verdict(for: entry.url, named: entry.name) {
            case .excluded:
                outcome.excluded += 1
            case .tooLarge:
                outcome.tooLarge += 1
            case .unreadable:
                break
            case .kept:
                outcome.files.append(entry.url)
                if firstMatchOnly { return outcome }
            }
        }
        return outcome
    }

    /// The entries a search has to look at, and the test each has to pass.
    private struct Candidates {
        /// Positions in the index, in index order. `nil` means every entry.
        var entries: [Int]?

        /// How an entry matched, in the words of the Python tool's debug log, or `nil` if it did not.
        var matchKind: (Int) -> String?
    }

    /// Goes through the candidates source by source, as the Python tool goes through the folders.
    private func search(_ pattern: String, _ candidates: Candidates, warning: String?) -> Outcome {
        var outcome = Outcome()
        var warning = warning
        let entries = index.entries
        let count = candidates.entries?.count ?? entries.count
        var position = 0

        log.log("Processing pattern: \(pattern)", console: false)
        log.debug("Searching for pattern: \(pattern) in \(index.sources.count) directories")

        for (sourceIndex, source) in index.sources.enumerated() {
            log.log("  Searching in: \(source.absoluteURL.path)", console: false)
            // Python names a folder before it finds that it cannot be searched, and says no more
            guard index.sourceWasSearched[sourceIndex] else { continue }
            if let text = warning {
                log.log(text, console: true)
                warning = nil
            }

            var found: [FileIndex.Entry] = []
            while position < count {
                let entryIndex = candidates.entries?[position] ?? position
                let entry = entries[entryIndex]
                guard entry.sourceIndex == sourceIndex else { break }
                position += 1
                guard let kind = candidates.matchKind(entryIndex) else { continue }
                // The size is read only now, for a file whose name matched
                switch filters.verdict(for: entry.url, named: entry.name) {
                case .excluded:
                    outcome.excluded += 1
                case .tooLarge:
                    outcome.tooLarge += 1
                case .unreadable:
                    break
                case .kept:
                    found.append(entry)
                    log.debug("Found \(kind): \(entry.url.path)")
                }
                if firstMatchOnly, !found.isEmpty { break }
            }

            if found.isEmpty {
                log.log("    No matches found for pattern: \(pattern)", console: false)
            } else {
                log.log("    Found \(found.count) files matching pattern: \(pattern)", console: false)
                for (number, entry) in found.prefix(3).enumerated() {
                    log.log("      Match \(number + 1): \(entry.name)", console: false)
                }
                if found.count > 3 {
                    log.log("      ... and \(found.count - 3) more", console: false)
                }
                outcome.files += found.map(\.url)
                if firstMatchOnly { break }
            }
        }
        // No source could be searched, so the warning has had no place to go yet
        if let warning { log.log(warning, console: true) }
        return outcome
    }

    // MARK: File lists

    private func globCandidates(_ pattern: String, _ names: GlobTables) -> Candidates {
        let composed = NamePattern.normalized(pattern)
        let scalars = composed.unicodeScalars
        let firstWildcard = scalars.firstIndex { $0 == "*" || $0 == "?" || $0 == "[" }
        // Whatever comes before the first wildcard has to start the file's name, which narrows the
        // search to a few entries without looking at the rest
        let prefix = String(scalars[..<(firstWildcard ?? scalars.endIndex)])
        let entries = prefix.isEmpty ? nil : names.sorted.positions(startingWith: prefix)

        guard firstWildcard != nil else {
            // Without wildcards Python's rule, the pattern or the pattern followed by a star, is
            // simply "starts with"
            return Candidates(entries: entries) { _ in "glob match" }
        }
        let whole = GlobMatcher(composed)
        let asPrefix = GlobMatcher(composed + "*")
        return Candidates(entries: entries) { entry in
            let name = names.composed[entry]
            // A file of exactly the listed name matches even when the name reads as a pattern that
            // would not match it, as "clip[1].mov" does
            return name == composed || whole.matches(name) || asPrefix.matches(name) ? "glob match" : nil
        }
    }

    // MARK: EDL and burn-in names

    private func nameCandidates(_ name: String, _ names: NameTables) -> Candidates {
        let upper = NamePattern.normalized(name.uppercased())
        let loose = LooseName.applies(to: name) ? LooseName(upper) : nil

        if name.unicodeScalars.contains(".") {
            let exact = names.entries(named: upper, loose, withoutExtension: false)
            if !exact.isEmpty {
                return Candidates(entries: exact) { entry in
                    names.upperNames[entry] == upper ? "exact match" : "special character exact match"
                }
            }
            // Python stops here, so "A001.C002" never finds "A001.C002.mov". The dot may be part of
            // the name, so it gets the try a name without an extension gets.
            log.debug("No file is named \(name); trying it as a name without an extension")
        }
        let stems = names.entries(named: upper, loose, withoutExtension: true)
        return Candidates(entries: stems) { entry in
            names.upperStems[entry] == upper ? "base name match" : "special character base name match"
        }
    }

    // MARK: Lookup tables

    private enum Tables: Sendable {
        case glob(GlobTables)
        /// Every file's name in composed form, in index order.
        case regex([String])
        case name(NameTables)
    }
}

/// The names of an index as a file list is matched against them.
private struct GlobTables: Sendable {
    /// Every file's name in composed form, in index order.
    let composed: [String]

    let sorted: PrefixIndex

    init(_ index: FileIndex) {
        composed = index.entries.map { NamePattern.normalized($0.name) }
        sorted = PrefixIndex(composed)
    }
}

/// A list of strings kept in sorted order as well, for finding those that start with some text
/// without looking at the rest.
private struct PrefixIndex: Sendable {
    private let strings: [String]

    /// Positions in `strings`, sorted by the string there.
    private let order: [Int]

    init(_ strings: [String]) {
        self.strings = strings
        // Sorted by UTF-8 bytes, the same comparison the lookup uses, so that the strings starting
        // with any given text are next to each other
        order = strings.indices.sorted { strings[$0].utf8.lexicographicallyPrecedes(strings[$1].utf8) }
    }

    /// The positions of the strings that start with the text, in ascending order.
    func positions(startingWith prefix: String) -> [Int] {
        let wanted = Array(prefix.utf8)
        var low = 0
        var high = order.count
        while low < high {
            let middle = (low + high) / 2
            if strings[order[middle]].utf8.lexicographicallyPrecedes(wanted) {
                low = middle + 1
            } else {
                high = middle
            }
        }
        var found: [Int] = []
        while low < order.count, strings[order[low]].utf8.starts(with: wanted) {
            found.append(order[low])
            low += 1
        }
        return found.sorted()
    }
}

/// The names of an index in capitals, for finding a name whatever its case.
private struct NameTables: Sendable {
    /// Every file's name in capitals and composed form, in index order.
    let upperNames: [String]

    /// The same without the extension.
    let upperStems: [String]

    private let byName: [String: [Int]]
    private let byStem: [String: [Int]]

    /// What the looser second try needs. Most runs have no name that calls for it.
    private let loose: Lazy<LooseTables>

    init(_ index: FileIndex) {
        var upperNames: [String] = []
        var upperStems: [String] = []
        var byName: [String: [Int]] = [:]
        var byStem: [String: [Int]] = [:]
        upperNames.reserveCapacity(index.entries.count)
        upperStems.reserveCapacity(index.entries.count)
        for (position, entry) in index.entries.enumerated() {
            let name = NamePattern.normalized(entry.name.uppercased())
            let stem = NamePattern.nameWithoutExtension(name)
            upperNames.append(name)
            upperStems.append(stem)
            byName[name, default: []].append(position)
            byStem[stem, default: []].append(position)
        }
        self.upperNames = upperNames
        self.upperStems = upperStems
        self.byName = byName
        self.byStem = byStem
        loose = Lazy { [upperNames, upperStems] in LooseTables(names: upperNames, stems: upperStems) }
    }

    /// The entries with a name, in index order.
    ///
    /// - Parameters:
    ///   - upper: The name in capitals and composed form.
    ///   - loose: The looser form of the name, when it is to have that second try. Whatever the
    ///     exact comparison matches, the looser one matches too.
    ///   - withoutExtension: Compare with file names less their extensions.
    func entries(named upper: String, _ loose: LooseName?, withoutExtension: Bool) -> [Int] {
        guard let loose else {
            return (withoutExtension ? byStem : byName)[upper] ?? []
        }
        let tables = self.loose.value
        let candidates: [Int]
        if loose.fixedStart.isEmpty {
            candidates = (withoutExtension ? tables.byStemLength : tables.byNameLength)[loose.length] ?? []
        } else {
            candidates = (withoutExtension ? tables.sortedStems : tables.sortedNames).positions(startingWith: loose.fixedStart)
        }
        let names = withoutExtension ? upperStems : upperNames
        return candidates.filter { loose.matches(names[$0]) }
    }
}

/// Ways to narrow the looser second try to a few entries.
private struct LooseTables: Sendable {
    /// For a name that starts with ordinary characters: only names starting the same way can match.
    let sortedNames: PrefixIndex
    let sortedStems: PrefixIndex

    /// For a name that starts with a character that may be anything: the match is character for
    /// character, so only names of the same length can match.
    private(set) var byNameLength: [Int: [Int]] = [:]
    private(set) var byStemLength: [Int: [Int]] = [:]

    init(names: [String], stems: [String]) {
        sortedNames = PrefixIndex(names)
        sortedStems = PrefixIndex(stems)
        for (position, name) in names.enumerated() {
            byNameLength[name.unicodeScalars.count, default: []].append(position)
        }
        for (position, stem) in stems.enumerated() {
            byStemLength[stem.unicodeScalars.count, default: []].append(position)
        }
    }
}

/// A name in which some characters may be any one character: the Python tool's second try for a
/// name holding an ampersand, a space or a round bracket.
///
/// Python builds a regular expression for this without escaping the rest of the name, so a name
/// with a `*` or `?` in it makes the expression invalid and the search of that folder fail. Here
/// every other character stands for itself.
private struct LooseName {
    /// The name's characters. `nil` is a place where any one character will do.
    private let scalars: [Unicode.Scalar?]

    var length: Int { scalars.count }

    /// The characters before the first place where any character will do.
    var fixedStart: String {
        var start = String.UnicodeScalarView()
        for case let scalar? in scalars.prefix(while: { $0 != nil }) { start.append(scalar) }
        return String(start)
    }

    /// Whether a name gets the looser try: Python's test, on the name as written.
    static func applies(to name: String) -> Bool {
        name.unicodeScalars.contains { $0 == "&" || $0 == " " || $0 == "(" || $0 == ")" }
    }

    /// - Parameter upper: The name in capitals and composed form.
    init(_ upper: String) {
        scalars = upper.unicodeScalars.map { Self.isLoose($0) ? nil : $0 }
    }

    /// Whether a file name, in capitals and composed form, matches character for character.
    func matches(_ candidate: String) -> Bool {
        var position = 0
        for scalar in candidate.unicodeScalars {
            guard position < scalars.count else { return false }
            if let wanted = scalars[position], wanted != scalar { return false }
            position += 1
        }
        return position == scalars.count
    }

    /// The characters Python's `[&\s()\[\]+.-]` replaces with "any character".
    private static func isLoose(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "&", "(", ")", "[", "]", "+", ".", "-":
            true
        case "\u{1C}"..."\u{1F}":
            // Python counts these four separators as white space, which Unicode's own list does not
            true
        default:
            scalar.properties.isWhitespace
        }
    }
}

/// The names of an index folded so that look-alike spellings are equal.
private struct LookAlikeTables: Sendable {
    private(set) var byName: [String: [Int]] = [:]
    private(set) var byStem: [String: [Int]] = [:]

    init(_ index: FileIndex) {
        for (position, entry) in index.entries.enumerated() {
            byName[LookAlike.key(entry.name), default: []].append(position)
            byStem[LookAlike.key(NamePattern.nameWithoutExtension(entry.name)), default: []].append(position)
        }
    }
}

/// A value worked out the first time it is asked for and kept from then on.
private final class Lazy<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private let make: @Sendable () -> Value
    private var made: Value?

    init(_ make: @escaping @Sendable () -> Value) {
        self.make = make
    }

    var value: Value {
        lock.withLock {
            if let made { return made }
            let value = make()
            made = value
            return value
        }
    }
}
