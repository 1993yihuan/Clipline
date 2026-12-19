import Foundation

/// Reads an app bundle the way the updater needs it: what is on disk right now.
///
/// `Bundle(path:)` keeps the first Info.plist it read for a path for the rest of the process,
/// even from a new Bundle instance. A bundle that was replaced under a running copy would
/// still be described by the bytes read at launch, so the updater parses the plist itself.
enum BundleOnDisk {
    static func info(of app: URL) -> [String: Any]? {
        let plist = app.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plist),
              let parsed = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let info = parsed as? [String: Any]
        else { return nil }
        return info
    }

    static func string(_ key: String, of app: URL) -> String? {
        info(of: app)?[key] as? String
    }

    /// The executable the bundle names, with the same fallback the updater uses elsewhere.
    static func executable(of app: URL) -> URL {
        let name = string("CFBundleExecutable", of: app) ?? "Tendedero"
        return app.appendingPathComponent("Contents/MacOS/\(name)")
    }

    /// The executable and Info.plist must remain unchanged until the helper swaps
    /// the verified candidate. Both receive independent on-disk stamps.
    static func helperBaseline(of app: URL) -> String? {
        guard let executable = BundleIdentity.executableStamp(of: app),
              let plist = stamp(of: app.appendingPathComponent("Contents/Info.plist"))
        else { return nil }
        return "\(executable)|\(plist)"
    }

    /// Exactly the text `stat -f '%d:%i:%z:%m'` prints for one file.
    static func stamp(of file: URL) -> String? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              let device = int64(attributes[.systemNumber]),
              let inode = int64(attributes[.systemFileNumber]),
              let size = int64(attributes[.size]),
              let modified = attributes[.modificationDate] as? Date
        else { return nil }
        return "\(device):\(inode):\(size):\(Int64(modified.timeIntervalSince1970))"
    }

    private static func int64(_ value: Any?) -> Int64? {
        if let number = value as? NSNumber { return number.int64Value }
        if let value = value as? Int { return Int64(value) }
        return nil
    }
}

/// Snapshot of the bundle's executable and Info.plist; both must remain stable
/// throughout an update, even when the version number has not changed.
struct BundleIdentity: Equatable, Sendable {
    let executable: String
    let plist: String

    init(executable: String, plist: String) {
        self.executable = executable
        self.plist = plist
    }

    /// If either file cannot be read, identity is unknown: refuse to update.
    init?(app: URL) {
        guard let executable = Self.executableStamp(of: app),
              let plist = BundleOnDisk.stamp(of: app.appendingPathComponent("Contents/Info.plist"))
        else { return nil }
        self.executable = executable
        self.plist = plist
    }

    static func executableStamp(of app: URL) -> String? {
        BundleOnDisk.stamp(of: BundleOnDisk.executable(of: app))
    }
}

/// Captured once at process startup so test targets that exclude `main.swift` still resolve
/// the running bundle's launch identity cleanly.
enum LaunchBundle {
    static let identity: BundleIdentity? = BundleIdentity(app: Bundle.main.bundleURL)
}

/// Whether the bundle on disk is still the one this process was started from.
enum UpdateTargetVerdict: Equatable, Sendable {
    case sameBundle
    /// The path holds a different bundle: it was replaced, rebuilt, or moved while this copy ran.
    case replacedSinceLaunch
    /// The bundle could not be described, so sameness cannot be proven.
    case unreadable
}

enum UpdateTargetCheck {
    static func verdict(launched: BundleIdentity?, current: BundleIdentity?) -> UpdateTargetVerdict {
        guard let launched, let current else { return .unreadable }
        return launched == current ? .sameBundle : .replacedSinceLaunch
    }

    /// The refusal for a target that is not the bundle this process started from; nil when it is.
    static func failure(launched: BundleIdentity?, current: BundleIdentity?) -> UpdateFailure? {
        switch verdict(launched: launched, current: current) {
        case .sameBundle:
            return nil
        case .replacedSinceLaunch:
            return .targetChanged(L("Tendedero.app was replaced or rebuilt after launch. Quit and relaunch Tendedero before updating."))
        case .unreadable:
            return .targetChanged(L("Could not read Tendedero.app on disk. Quit and relaunch Tendedero before updating."))
        }
    }
}
