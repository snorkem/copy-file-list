import Foundation

/// The part of the main window that is remembered between launches.
nonisolated public struct JobSettings: Codable, Equatable, Sendable {
    public var sources: [String] = []
    public var destinations: [String] = []
    public var logFile = ""
    public var useRegex = false
    public var firstMatchOnly = true
    public var copyImageSequences = true
    public var verify = false
    public var debug = false
    public var reviewNames = true

    public init() {}

    /// Reads saved settings, keeping the starting value for anything they do not hold, so settings
    /// written by an earlier version of the app still load.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let start = JobSettings()
        sources = try values.decodeIfPresent([String].self, forKey: .sources) ?? start.sources
        destinations = try values.decodeIfPresent([String].self, forKey: .destinations) ?? start.destinations
        logFile = try values.decodeIfPresent(String.self, forKey: .logFile) ?? start.logFile
        useRegex = try values.decodeIfPresent(Bool.self, forKey: .useRegex) ?? start.useRegex
        firstMatchOnly = try values.decodeIfPresent(Bool.self, forKey: .firstMatchOnly) ?? start.firstMatchOnly
        copyImageSequences = try values.decodeIfPresent(Bool.self, forKey: .copyImageSequences) ?? start.copyImageSequences
        verify = try values.decodeIfPresent(Bool.self, forKey: .verify) ?? start.verify
        debug = try values.decodeIfPresent(Bool.self, forKey: .debug) ?? start.debug
        reviewNames = try values.decodeIfPresent(Bool.self, forKey: .reviewNames) ?? start.reviewNames
    }
}

/// Keeps the settings in the app's preferences.
nonisolated public struct SettingsStore {
    public static let key = "jobSettings"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The saved settings, or `nil` when there are none or they cannot be read.
    public func load() -> JobSettings? {
        guard let data = defaults.data(forKey: Self.key) else { return nil }
        return try? JSONDecoder().decode(JobSettings.self, from: data)
    }

    public func save(_ settings: JobSettings) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
