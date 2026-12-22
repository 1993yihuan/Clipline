import Foundation

/// A release version as the project tags them: three numbers, optionally written with a leading
/// "v". Anything else is not a version this updater will compare, so a stray tag can never be
/// treated as an update.
struct SemanticVersion: Comparable, Hashable, Codable, Sendable, CustomStringConvertible {
    let major: Int
    let minor: Int
    let patch: Int

    init?(string: String) {
        var text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count),
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
              let major = Int(parts[0]), let minor = Int(parts[1]),
              let patch = parts.count == 3 ? Int(parts[2]) : 0 else { return nil }
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    init(major: Int, minor: Int, patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    var description: String { "\(major).\(minor).\(patch)" }

    static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let parsed = SemanticVersion(string: raw) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid semantic version: \(raw)")
        }
        self = parsed
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// One download attached to a release, in the shape the GitHub API returns it.
struct ReleaseAssetInfo: Codable, Hashable, Sendable {
    var name: String
    var size: Int
    /// GitHub's own SHA-256 of the uploaded bytes ("sha256:…"). Absent means the update cannot
    /// be verified, and an unverified update is not offered.
    var digest: String?
    var browserDownloadURL: String

    init(name: String, size: Int, digest: String?, browserDownloadURL: String) {
        self.name = name
        self.size = size
        self.digest = digest
        self.browserDownloadURL = browserDownloadURL
    }

    private enum CodingKeys: String, CodingKey {
        case name, size, digest
        case browserDownloadURL = "browser_download_url"
    }

    var downloadURL: URL? { URL(string: browserDownloadURL) }
}

/// One release as the API returns it, including the fields that decide whether it is offered.
struct ReleaseInfo: Codable, Hashable, Sendable {
    var tagName: String
    var name: String?
    var body: String?
    var draft: Bool
    var prerelease: Bool
    var assets: [ReleaseAssetInfo]

    init(tagName: String, name: String?, body: String?, draft: Bool, prerelease: Bool, assets: [ReleaseAssetInfo]) {
        self.tagName = tagName
        self.name = name
        self.body = body
        self.draft = draft
        self.prerelease = prerelease
        self.assets = assets
    }

    private enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name, body, draft, prerelease, assets
    }
}

/// The update the user may install: one version, its notes and the one asset for this Mac.
struct UpdateCandidate: Codable, Hashable, Sendable {
    var version: SemanticVersion
    var notes: String
    var asset: ReleaseAssetInfo
    /// Normalized "sha256:<64 hex>" of the asset GitHub serves.
    var digest: String

    init(version: SemanticVersion, notes: String, asset: ReleaseAssetInfo, digest: String) {
        self.version = version
        self.notes = notes
        self.asset = asset
        self.digest = digest
    }
}

enum UpdateCheckOutcome: Sendable, Equatable {
    case upToDate(current: SemanticVersion)
    case available(UpdateCandidate)
}

enum UpdateFailure: Error, Sendable, Equatable, CustomStringConvertible {
    case noPublishedRelease
    case missingDigest(String)
    case noAssetForArchitecture(String)
    case downloadFailed(String)
    case digestMismatch(expected: String, actual: String)
    case invalidPackage(String)
    case targetNotWritable(String)
    case installFailed(String)
    /// The bundle to be replaced is not the one this process started from: it was replaced or
    /// rebuilt under the running copy, so nothing is signed and nothing is swapped.
    case targetChanged(String)

    var description: String {
        switch self {
        case .noPublishedRelease:
            return L("No stable release available")
        case .missingDigest(let tag):
            return String(format: L("Download for %@ has no official checksum; verification stopped"), tag)
        case .noAssetForArchitecture(let tag):
            return String(format: L("No package in %@ matches this Mac"), tag)
        case .downloadFailed(let reason):
            return String(format: L("Download failed: %@"), reason)
        case .digestMismatch(let expected, let actual):
            return String(format: L("Download checksum mismatch (expected %@, got %@)"), expected, actual)
        case .invalidPackage(let reason):
            return String(format: L("Invalid package: %@"), reason)
        case .targetNotWritable(let path):
            return String(format: L("No write permission for %@; install manually from the DMG"), path)
        case .installFailed(let reason):
            return String(format: L("Installation failed: %@"), reason)
        case .targetChanged(let reason):
            return String(format: L("Clipline.app on disk differs from the running copy: %@"), reason)
        }
    }
}

enum UpdatePolicy {
    static let repositoryURL = URL(string: "https://github.com/1993yihuan/Clipline")!
    static let releasesURL = URL(string: "https://api.github.com/repos/1993yihuan/Clipline/releases?per_page=30")!
    static let expectedBundleIdentifier = "app.tendedero.Tendedero"

    enum Architecture: String, Sendable {
        case arm64
        case x86_64

        /// The architecture this process is running as, which is the one the update must match
        /// even when the binary is universal.
        static var current: Architecture {
            #if arch(arm64)
            return .arm64
            #else
            return .x86_64
            #endif
        }

        var assetHints: [String] {
            switch self {
            case .arm64: return ["apple-silicon", "arm64"]
            case .x86_64: return ["intel", "x86_64"]
            }
        }

        var opposite: Architecture {
            switch self {
            case .arm64: return .x86_64
            case .x86_64: return .arm64
            }
        }
    }

    /// Picks the update from the release list. Only published releases count, only a strictly
    /// newer version is offered, and the asset has to match this Mac (preferring architecture-
    /// specific DMGs if present, otherwise selecting the universal Clipline DMG) and carry a
    /// GitHub SHA-256 digest.
    static func select(current: SemanticVersion,
                       releases: [ReleaseInfo],
                       architecture: Architecture = .current) -> Result<UpdateCheckOutcome, UpdateFailure> {
        let published = releases.filter { !$0.draft && !$0.prerelease }
        guard !published.isEmpty else { return .failure(.noPublishedRelease) }

        let candidates: [(ReleaseInfo, SemanticVersion)] = published.compactMap { release in
            guard let version = SemanticVersion(string: release.tagName), version > current else { return nil }
            return (release, version)
        }
        guard let (release, version) = candidates.max(by: { $0.1 < $1.1 }) else {
            return .success(.upToDate(current: current))
        }

        guard let asset = asset(for: release, version: version, architecture: architecture) else {
            return .failure(.noAssetForArchitecture(release.tagName))
        }
        guard let digest = normalizedDigest(asset.digest) else {
            return .failure(.missingDigest(release.tagName))
        }
        return .success(.available(UpdateCandidate(version: version,
                                                   notes: (release.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                                                   asset: asset,
                                                   digest: digest)))
    }

    static func asset(for release: ReleaseInfo,
                      version: SemanticVersion? = nil,
                      architecture: Architecture = .current) -> ReleaseAssetInfo? {
        let diskImages = release.assets.filter { $0.name.lowercased().hasSuffix(".dmg") }
        for hint in architecture.assetHints {
            if let match = diskImages.first(where: { $0.name.lowercased().contains(hint) }) {
                return match
            }
        }

        let oppositeHints = architecture.opposite.assetHints
        let universalImages = diskImages.filter { asset in
            let lower = asset.name.lowercased()
            return !oppositeHints.contains { lower.contains($0) }
        }
        guard !universalImages.isEmpty else { return nil }

        let resolvedVersion = version ?? SemanticVersion(string: release.tagName)
        if let versionText = resolvedVersion?.description.lowercased() {
            for prefix in ["clipline", "tendedero"] {
                let versionedName = "\(prefix)-\(versionText).dmg"
                if let exact = universalImages.first(where: { $0.name.lowercased() == versionedName }) {
                    return exact
                }
            }
            if let containingVersion = universalImages.first(where: { $0.name.lowercased().contains(versionText) }) {
                return containingVersion
            }
        }
        for genericName in ["clipline.dmg", "tendedero.dmg"] {
            if let generic = universalImages.first(where: { $0.name.lowercased() == genericName }) {
                return generic
            }
        }
        return universalImages.first
    }

    /// "sha256:ABC…" → "sha256:abc…"; anything that is not a SHA-256 digest is treated as absent
    /// rather than guessed at.
    static func normalizedDigest(_ digest: String?) -> String? {
        guard let digest else { return nil }
        let parts = digest.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, parts[0].lowercased() == "sha256" else { return nil }
        let hex = parts[1].lowercased()
        guard hex.count == 64, hex.allSatisfy({ $0.isHexDigit && $0.isASCII }) else { return nil }
        return "sha256:\(hex)"
    }

    static func expectedDigestHex(_ digest: String) -> String? {
        guard let normalized = normalizedDigest(digest) else { return nil }
        return String(normalized.dropFirst("sha256:".count))
    }
}

/// What the downloaded app bundle says about itself, read from the extracted copy.
struct PackageFacts: Sendable, Equatable {
    var bundleIdentifier: String?
    var shortVersion: String?
    var minimumSystemVersion: String?
    var architectures: [String]
    var hasMainExecutable: Bool
    var signatureValid: Bool

    init(bundleIdentifier: String?,
         shortVersion: String?,
         minimumSystemVersion: String?,
         architectures: [String],
         hasMainExecutable: Bool,
         signatureValid: Bool) {
        self.bundleIdentifier = bundleIdentifier
        self.shortVersion = shortVersion
        self.minimumSystemVersion = minimumSystemVersion
        self.architectures = architectures
        self.hasMainExecutable = hasMainExecutable
        self.signatureValid = signatureValid
    }
}

enum PackageValidation {
    /// Everything the updater can honestly check about a downloaded bundle. Clipline's app
    /// bundle does not ship a LICENSE resource file, so LICENSE presence is not required.
    static func problems(in facts: PackageFacts,
                         expectedVersion: SemanticVersion,
                         architecture: UpdatePolicy.Architecture,
                         macOS: (major: Int, minor: Int)) -> [String] {
        var problems: [String] = []
        if facts.bundleIdentifier != UpdatePolicy.expectedBundleIdentifier {
            problems.append(
                String(
                    format: L("Bundle identifier is %@, expected %@"),
                    facts.bundleIdentifier ?? L("none"),
                    UpdatePolicy.expectedBundleIdentifier
                )
            )
        }
        if let version = facts.shortVersion.flatMap(SemanticVersion.init(string:)) {
            if version != expectedVersion {
                problems.append(
                    String(
                        format: L("Bundle version %@ does not match release %@"),
                        version.description,
                        expectedVersion.description
                    )
                )
            }
        } else {
            problems.append(L("Unrecognized bundle version"))
        }
        if !facts.architectures.contains(architecture.rawValue) {
            problems.append(
                String(
                    format: L("Package architectures %@ do not include %@"),
                    facts.architectures.joined(separator: "/"),
                    architecture.rawValue
                )
            )
        }
        if !facts.hasMainExecutable {
            problems.append(L("Bundle has no main executable"))
        }
        if !facts.signatureValid {
            problems.append(L("Bundle failed signature verification"))
        }
        if let minimum = facts.minimumSystemVersion.flatMap(minimumSystemVersion(from:)) {
            if minimum.major > macOS.major || (minimum.major == macOS.major && minimum.minor > macOS.minor) {
                problems.append(
                    String(
                        format: L("Requires macOS %@ (running %@)"),
                        "\(minimum.major).\(minimum.minor)",
                        "\(macOS.major).\(macOS.minor)"
                    )
                )
            }
        }
        return problems
    }

    /// "14.0" → (14, 0). A missing or malformed value is treated as "no requirement".
    static func minimumSystemVersion(from text: String) -> (major: Int, minor: Int)? {
        let parts = text.split(separator: ".").map(String.init)
        guard let first = parts.first, let major = Int(first) else { return nil }
        let minor = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        return (major, minor)
    }
}
