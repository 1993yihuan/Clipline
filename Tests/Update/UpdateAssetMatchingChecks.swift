import Foundation
@testable import TendederoCore

extension UpdateChecks {
    static func runAssetMatchingChecks(digestA: String, digestB: String) throws {
        let digestC = "sha256:" + String(repeating: "c", count: 64)

        let universalBoth = release("v0.0.2", assets: [
            ("Clipline.dmg", digestA),
            ("Tendedero-0.0.2.dmg", digestC),
            ("Clipline-0.0.2.dmg", digestB),
            ("SHA256SUMS.txt", digestC)
        ])
        for arch in [UpdatePolicy.Architecture.arm64, .x86_64] {
            let sel = UpdatePolicy.select(current: SemanticVersion(major: 0, minor: 0, patch: 1),
                                          releases: [universalBoth],
                                          architecture: arch)
            guard case .success(.available(let cand)) = sel,
                  cand.asset.name == "Clipline-0.0.2.dmg" else {
                throw CheckFailed(message: "Universal release should prefer versioned Clipline-0.0.2.dmg for \(arch)")
            }
        }
        try require(true, "Universal DMG prefers Clipline-<version>.dmg over Tendedero-<version>.dmg and Clipline.dmg for both arm64 and x86_64")

        let legacyVersioned = release("v0.0.2", assets: [
            ("Clipline.dmg", digestA),
            ("Tendedero-0.0.2.dmg", digestB)
        ])
        for arch in [UpdatePolicy.Architecture.arm64, .x86_64] {
            let sel = UpdatePolicy.select(current: SemanticVersion(major: 0, minor: 0, patch: 1),
                                          releases: [legacyVersioned],
                                          architecture: arch)
            guard case .success(.available(let cand)) = sel,
                  cand.asset.name == "Tendedero-0.0.2.dmg" else {
                throw CheckFailed(message: "Universal release should fall back to legacy Tendedero-0.0.2.dmg for \(arch)")
            }
        }
        try require(true, "Universal DMG falls back to legacy Tendedero-<version>.dmg when Clipline-<version>.dmg is absent")

        let genericBoth = release("v0.0.2", assets: [("Tendedero.dmg", digestB), ("Clipline.dmg", digestA)])
        guard case .success(.available(let genericCliplineCand)) = UpdatePolicy.select(
            current: SemanticVersion(major: 0, minor: 0, patch: 1),
            releases: [genericBoth],
            architecture: .x86_64
        ), genericCliplineCand.asset.name == "Clipline.dmg" else {
            throw CheckFailed(message: "Generic Clipline.dmg priority over Tendedero.dmg failed")
        }
        try require(true, "Universal DMG prefers generic Clipline.dmg over Tendedero.dmg")

        let genericLegacyOnly = release("v0.0.2", assets: [("Tendedero.dmg", digestA)])
        guard case .success(.available(let genericCand)) = UpdatePolicy.select(
            current: SemanticVersion(major: 0, minor: 0, patch: 1),
            releases: [genericLegacyOnly],
            architecture: .x86_64
        ), genericCand.asset.name == "Tendedero.dmg" else {
            throw CheckFailed(message: "Generic legacy Tendedero.dmg fallback failed")
        }
        try require(true, "Universal DMG falls back to legacy Tendedero.dmg")

        let archSpecific = release("v0.0.2", assets: [
            ("Clipline-0.0.2.dmg", digestA),
            ("Clipline-0.0.2-apple-silicon.dmg", digestB),
            ("Clipline-0.0.2-intel.dmg", digestC)
        ])
        guard case .success(.available(let armCand)) = UpdatePolicy.select(
            current: SemanticVersion(major: 0, minor: 0, patch: 1), releases: [archSpecific], architecture: .arm64
        ), armCand.asset.name == "Clipline-0.0.2-apple-silicon.dmg",
              case .success(.available(let intelCand)) = UpdatePolicy.select(
                  current: SemanticVersion(major: 0, minor: 0, patch: 1), releases: [archSpecific], architecture: .x86_64
              ), intelCand.asset.name == "Clipline-0.0.2-intel.dmg" else {
            throw CheckFailed(message: "Architecture-specific DMG must take precedence over generic DMG")
        }
        try require(true, "Architecture-specific DMG wins when present")

        let wrongArchOnly = release("v0.0.2", assets: [("Clipline-0.0.2-intel.dmg", digestA)])
        try require(
            UpdatePolicy.select(current: SemanticVersion(major: 0, minor: 0, patch: 1),
                                releases: [wrongArchOnly],
                                architecture: .arm64) == .failure(.noAssetForArchitecture("v0.0.2")),
            "Opposite-architecture-only asset is rejected"
        )

        let missingDigest = release("v0.0.2", assets: [("Clipline-0.0.2.dmg", nil)])
        try require(
            UpdatePolicy.select(current: SemanticVersion(major: 0, minor: 0, patch: 1),
                                releases: [missingDigest],
                                architecture: .arm64) == .failure(.missingDigest("v0.0.2")),
            "Asset missing digest is refused"
        )
        try require(UpdatePolicy.normalizedDigest("SHA256:" + String(repeating: "AB", count: 32)) == "sha256:" + String(repeating: "ab", count: 32)
                    && UpdatePolicy.normalizedDigest("md5:1234") == nil,
                    "Digest normalizer accepts only 64-hex SHA-256")
    }
}
