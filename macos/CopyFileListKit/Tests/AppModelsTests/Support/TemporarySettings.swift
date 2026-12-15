import Foundation

/// The name of a settings store of a test's own, for `UserDefaults(suiteName:)`.
///
/// It is a path in the temporary folder. A plain name would leave a file behind in the user's
/// `~/Library/Preferences` for every test, even once the settings have been removed.
func temporarySettingsName() -> String {
    NSTemporaryDirectory() + "copyfilelist-tests-\(UUID().uuidString)"
}
