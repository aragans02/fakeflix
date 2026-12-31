import Foundation

/// Where Fakeflix keeps what it saves.
///
/// The Mac app isn't sandboxed, so every copy of it on a Mac would share these folders and names. A test copy, whose
/// bundle identifier ends in ``testSuffix``, keeps its own, so it never sees the owner's servers, sign-in or downloads.
public enum AppData {
    /// What a test copy's bundle identifier ends in.
    public static let testSuffix = ".testhost"

    /// Whether this copy is for testing.
    public static let isTestCopy = isTest(Bundle.main.bundleIdentifier)

    /// The folder for what must be kept.
    public static var support: URL { folder(in: .applicationSupportDirectory, isTestCopy: isTestCopy) }

    /// The folder for what can be fetched again.
    public static var caches: URL { folder(in: .cachesDirectory, isTestCopy: isTestCopy) }

    /// `name`, for something the whole Mac shares, such as a Keychain service: a name of its own in a test copy.
    public static func name(_ name: String) -> String { Self.name(name, isTestCopy: isTestCopy) }

    static func isTest(_ bundleIdentifier: String?) -> Bool {
        bundleIdentifier?.hasSuffix(testSuffix) ?? false
    }

    static func folder(in parent: URL, isTestCopy: Bool) -> URL {
        isTestCopy ? parent.appending(path: "Fakeflix Test", directoryHint: .isDirectory) : parent
    }

    static func name(_ name: String, isTestCopy: Bool) -> String {
        isTestCopy ? name + testSuffix : name
    }
}
