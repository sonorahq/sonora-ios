import Foundation

/// The app's folders, and how the system treats what is in them.
enum Storage {
    static let caches = folder(.cachesDirectory)
    /// What has to last. The sign-ins are in its `accounts` folder, where the core puts them.
    static let support = folder(.applicationSupportDirectory)

    private static func folder(_ kind: FileManager.SearchPathDirectory) -> URL {
        FileManager.default.urls(for: kind, in: .userDomainMask)[0]
            .appendingPathComponent("sonora", isDirectory: true)
    }

    /// Makes the folders and keeps the sign-ins and the downloads out of backups. Runs before the
    /// core starts, so nothing is ever written into a folder that is not set up.
    static func prepare() {
        var accounts = support.appendingPathComponent("accounts", isDirectory: true)
        var offline = support.appendingPathComponent("offline", isDirectory: true)
        let files = FileManager.default
        for folder in [caches, support, accounts, offline] {
            try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        do {
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try accounts.setResourceValues(values)
            try protect(accounts)
        } catch {
            NSLog("the accounts folder is not protected: %@", String(describing: error))
        }
        do {
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try offline.setResourceValues(values)
        } catch {
            NSLog("the downloads are not kept out of backups: %@", String(describing: error))
        }
    }

    /// Encrypts the sign-ins until the phone is unlocked for the first time after it starts. A
    /// stricter class would lock them while the screen is off, when a song still needs them. New
    /// files take the class of their folder, so only those from before need it set.
    private static func protect(_ accounts: URL) throws {
        let files = FileManager.default
        let kept = files.enumerator(at: accounts, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        for file in [accounts] + kept {
            try files.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: file.path)
        }
    }
}
