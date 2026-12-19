import AppKit
import Foundation
@testable import TendederoCore

struct CheckFailed: Error {
    let message: String
}

final class InstallChecks {
    let root: URL
    var passed = 0

    init(root: URL) {
        self.root = root
    }

    func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        guard try condition() else {
            throw CheckFailed(message: message)
        }
        passed += 1
        print("PASS \(passed): \(message)")
    }

    @discardableResult
    func makeBundle(
        at url: URL,
        version: String = "0.0.2",
        bundleID: String = "app.tendedero.Tendedero",
        executableName: String = "Tendedero",
        includeExecutable: Bool = true
    ) throws -> URL {
        let fm = FileManager.default
        let macOS = url.appendingPathComponent("Contents/MacOS", isDirectory: true)
        let resources = url.appendingPathComponent("Contents/Resources", isDirectory: true)
        try fm.createDirectory(at: macOS, withIntermediateDirectories: true)
        try fm.createDirectory(at: resources, withIntermediateDirectories: true)
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>CFBundleIdentifier</key><string>\(bundleID)</string>
        <key>CFBundleExecutable</key><string>\(executableName)</string>
        <key>CFBundlePackageType</key><string>APPL</string>
        <key>CFBundleShortVersionString</key><string>\(version)</string>
        <key>CFBundleVersion</key><string>1</string>
        </dict></plist>
        """
        try plist.write(to: url.appendingPathComponent("Contents/Info.plist"), atomically: true, encoding: .utf8)
        try "marker-\(version)".write(to: resources.appendingPathComponent("marker.txt"), atomically: true, encoding: .utf8)
        if includeExecutable {
            let execURL = macOS.appendingPathComponent(executableName)
            try "#!/bin/sh\nexit 0\n".write(to: execURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execURL.path)
        }
        return url
    }

    func runAll() throws {
        try testLocationAssessment()
        try MainActor.assumeIsolated {
            try testMovePromptSuppressionPreference()
        }
        try testTargetInspectionAndPermissions()
        try testCopyAndMoveInstall()
        try testOverwriteConflictAndRollback()
        try testAdminPathAndShellEscaping()
        try testDetachedRelaunchHelperEndToEnd()
    }

    private func testLocationAssessment() throws {
        let systemApps = root.appendingPathComponent("SysApps", isDirectory: true)
        let userApps = root.appendingPathComponent("UserApps", isDirectory: true)
        let extraApps = root.appendingPathComponent("SysAppsExtra", isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: systemApps, withIntermediateDirectories: true)
        try fm.createDirectory(at: userApps, withIntermediateDirectories: true)
        try fm.createDirectory(at: extraApps, withIntermediateDirectories: true)

        // Installed in /Applications or ~/Applications (including subfolder)
        try check(
            ApplicationsInstaller.assessLocation(
                bundleURL: systemApps.appendingPathComponent("Tendedero.app"),
                applicationsDirectory: systemApps,
                userApplicationsDirectory: userApps
            ) == .alreadyInstalled,
            "Bundle in /Applications is classified as alreadyInstalled"
        )
        try check(
            ApplicationsInstaller.assessLocation(
                bundleURL: userApps.appendingPathComponent("Utilities/Tendedero.app"),
                applicationsDirectory: systemApps,
                userApplicationsDirectory: userApps
            ) == .alreadyInstalled,
            "Bundle in ~/Applications subfolder is classified as alreadyInstalled"
        )
        // Prefix boundary check: SysAppsExtra must NOT match SysApps
        try check(
            ApplicationsInstaller.assessLocation(
                bundleURL: extraApps.appendingPathComponent("Tendedero.app"),
                applicationsDirectory: systemApps,
                userApplicationsDirectory: userApps,
                isWritable: { _ in true },
                isReadOnlyVolume: { _ in false }
            ) == .needsInstall(sourceKind: .writableDirectory),
            "Sibling directory sharing prefix with Applications still triggers install"
        )

        // DMG / Volumes and AppTranslocation
        try check(
            ApplicationsInstaller.assessLocation(
                bundleURL: URL(fileURLWithPath: "/Volumes/Tendedero/Tendedero.app"),
                applicationsDirectory: systemApps,
                userApplicationsDirectory: userApps,
                isWritable: { _ in true },
                isReadOnlyVolume: { _ in false }
            ) == .needsInstall(sourceKind: .readOnlyVolume),
            "Bundle under /Volumes is classified as readOnlyVolume"
        )
        try check(
            ApplicationsInstaller.assessLocation(
                bundleURL: URL(fileURLWithPath: "/private/var/folders/xx/T/AppTranslocation/ABC/d/Tendedero.app"),
                applicationsDirectory: systemApps,
                userApplicationsDirectory: userApps,
                isWritable: { _ in true },
                isReadOnlyVolume: { _ in false }
            ) == .needsInstall(sourceKind: .readOnlyVolume),
            "AppTranslocation path is classified as readOnlyVolume"
        )

        // Non-writable parent directory
        try check(
            ApplicationsInstaller.assessLocation(
                bundleURL: root.appendingPathComponent("Locked/Tendedero.app"),
                applicationsDirectory: systemApps,
                userApplicationsDirectory: userApps,
                isWritable: { _ in false },
                isReadOnlyVolume: { _ in false }
            ) == .needsInstall(sourceKind: .readOnlyVolume),
            "Non-writable directory falls back to readOnlyVolume copy mode"
        )

        // Writable Downloads/Desktop
        let downloadsApp = root.appendingPathComponent("Downloads/Tendedero.app")
        try check(
            ApplicationsInstaller.assessLocation(
                bundleURL: downloadsApp,
                applicationsDirectory: systemApps,
                userApplicationsDirectory: userApps,
                isWritable: { _ in true },
                isReadOnlyVolume: { _ in false }
            ) == .needsInstall(sourceKind: .writableDirectory),
            "Writable Downloads path is classified as writableDirectory"
        )

        // Development builds: .build, DerivedData, repo build/Tendedero.app, non-.app
        try check(
            ApplicationsInstaller.assessLocation(
                bundleURL: root.appendingPathComponent(".build/release/Tendedero.app"),
                applicationsDirectory: systemApps,
                userApplicationsDirectory: userApps
            ) == .developmentBuild,
            "SwiftPM .build path is classified as developmentBuild"
        )
        try check(
            ApplicationsInstaller.assessLocation(
                bundleURL: root.appendingPathComponent("Xcode/DerivedData/Tendedero/Build/Products/Debug/Tendedero.app"),
                applicationsDirectory: systemApps,
                userApplicationsDirectory: userApps
            ) == .developmentBuild,
            "DerivedData path is classified as developmentBuild"
        )
        try check(
            ApplicationsInstaller.assessLocation(
                bundleURL: root.appendingPathComponent("bin/Tendedero"),
                applicationsDirectory: systemApps,
                userApplicationsDirectory: userApps
            ) == .developmentBuild,
            "Non-.app executable is classified as developmentBuild"
        )

        let checkout = root.appendingPathComponent("checkout", isDirectory: true)
        try fm.createDirectory(at: checkout.appendingPathComponent("Sources/Tendedero"), withIntermediateDirectories: true)
        try "// swift-tools-version:5.9".write(to: checkout.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        let repoBuildApp = checkout.appendingPathComponent("build/Tendedero.app")
        try check(
            ApplicationsInstaller.assessLocation(
                bundleURL: repoBuildApp,
                applicationsDirectory: systemApps,
                userApplicationsDirectory: userApps,
                isWritable: { _ in true },
                isReadOnlyVolume: { _ in false }
            ) == .developmentBuild,
            "Source checkout build/Tendedero.app is classified as developmentBuild"
        )

        // Environment overrides
        try check(
            ApplicationsInstaller.assessLocation(
                bundleURL: downloadsApp,
                applicationsDirectory: systemApps,
                userApplicationsDirectory: userApps,
                environment: ["TENDEDERO_SKIP_MOVE_PROMPT": "1"],
                isWritable: { _ in true },
                isReadOnlyVolume: { _ in false }
            ) == .developmentBuild,
            "TENDEDERO_SKIP_MOVE_PROMPT=1 skips move prompt"
        )
        try check(
            ApplicationsInstaller.assessLocation(
                bundleURL: repoBuildApp,
                applicationsDirectory: systemApps,
                userApplicationsDirectory: userApps,
                environment: ["TENDEDERO_FORCE_MOVE_PROMPT": "1"],
                isWritable: { _ in true },
                isReadOnlyVolume: { _ in false }
            ) == .needsInstall(sourceKind: .writableDirectory),
            "TENDEDERO_FORCE_MOVE_PROMPT=1 forces prompt for repo build outside Applications"
        )
    }

    private func testTargetInspectionAndPermissions() throws {
        let targetDir = root.appendingPathComponent("InspectApps", isDirectory: true)
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        try check(
            ApplicationsInstaller.inspectTarget(targetDirectory: targetDir) == nil,
            "inspectTarget returns nil when Applications has no Tendedero.app"
        )

        let existingApp = targetDir.appendingPathComponent("Tendedero.app")
        try makeBundle(at: existingApp, version: "0.0.1")
        let conflict = ApplicationsInstaller.inspectTarget(
            targetDirectory: targetDir,
            currentPID: 100,
            runningPIDsProvider: { _, _, _ in [222] }
        )
        try check(
            conflict?.existingVersion == "0.0.1" && conflict?.runningPIDs == [222] && conflict?.isRunning == true,
            "inspectTarget reads existing bundle version and running PIDs"
        )

        try check(
            !ApplicationsInstaller.requiresAdminAuthorization(
                targetDirectory: targetDir,
                targetApp: existingApp,
                fileExists: { _ in true },
                isWritable: { _ in true }
            ),
            "requiresAdminAuthorization is false when target dir and app are writable"
        )
        try check(
            ApplicationsInstaller.requiresAdminAuthorization(
                targetDirectory: targetDir,
                targetApp: existingApp,
                fileExists: { _ in true },
                isWritable: { url in url != targetDir }
            ),
            "requiresAdminAuthorization is true when target dir is read-only"
        )
        try check(
            ApplicationsInstaller.requiresAdminAuthorization(
                targetDirectory: targetDir,
                targetApp: existingApp,
                fileExists: { _ in true },
                isWritable: { url in url != existingApp }
            ),
            "requiresAdminAuthorization is true when existing target app is read-only"
        )
    }

    private func testCopyAndMoveInstall() throws {
        let fm = FileManager.default

        // Copy mode (readOnlyVolume): source preserved
        let roSource = try makeBundle(at: root.appendingPathComponent("RO/Tendedero.app"), version: "0.0.2")
        let roTargetDir = root.appendingPathComponent("ROApps", isDirectory: true)
        try fm.createDirectory(at: roTargetDir, withIntermediateDirectories: true)
        var trashed: [URL] = []
        var relaunched: [(URL, pid_t, URL?)] = []

        let copyResult = ApplicationsInstaller.performInstall(
            sourceApp: roSource,
            sourceKind: .readOnlyVolume,
            targetDirectory: roTargetDir,
            currentPID: 4242,
            trashItem: { trashed.append($0) },
            relaunchHelper: { target, pid, mount in
                relaunched.append((target, pid, mount))
                return true
            }
        )
        let expectedROTarget = roTargetDir.appendingPathComponent("Tendedero.app")
        try check(copyResult == .success(expectedROTarget), "readOnlyVolume install succeeds")
        try check(fm.fileExists(atPath: roSource.path), "readOnlyVolume keeps source app intact")
        try check(trashed.isEmpty, "readOnlyVolume never trashes source app")
        try check(BundleOnDisk.string("CFBundleShortVersionString", of: expectedROTarget) == "0.0.2", "Copied bundle version matches 0.0.2")
        try check(relaunched.count == 1 && relaunched[0].0 == expectedROTarget && relaunched[0].1 == 4242, "Relaunch helper invoked with target and PID")

        // Move mode (writableDirectory): source trashed after successful copy
        let rwSource = try makeBundle(at: root.appendingPathComponent("DownloadsSrc/Tendedero.app"), version: "0.0.2")
        let rwTargetDir = root.appendingPathComponent("RWApps", isDirectory: true)
        let tempTrash = root.appendingPathComponent("MockTrash", isDirectory: true)
        try fm.createDirectory(at: rwTargetDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: tempTrash, withIntermediateDirectories: true)

        let moveResult = ApplicationsInstaller.performInstall(
            sourceApp: rwSource,
            sourceKind: .writableDirectory,
            targetDirectory: rwTargetDir,
            currentPID: 5151,
            trashItem: { url in
                try fm.moveItem(at: url, to: tempTrash.appendingPathComponent(url.lastPathComponent))
            },
            relaunchHelper: { _, _, _ in true }
        )
        let expectedRWTarget = rwTargetDir.appendingPathComponent("Tendedero.app")
        try check(moveResult == .success(expectedRWTarget), "writableDirectory install succeeds")
        try check(!fm.fileExists(atPath: rwSource.path), "writableDirectory removes original source via trashItem")
        try check(fm.fileExists(atPath: tempTrash.appendingPathComponent("Tendedero.app").path), "Source app moved to trash destination")
        try check(fm.isExecutableFile(atPath: BundleOnDisk.executable(of: expectedRWTarget).path), "Installed app executable is present")
    }

    private func testOverwriteConflictAndRollback() throws {
        let fm = FileManager.default
        let appsDir = root.appendingPathComponent("ConflictApps", isDirectory: true)
        try fm.createDirectory(at: appsDir, withIntermediateDirectories: true)
        let existingTarget = try makeBundle(at: appsDir.appendingPathComponent("Tendedero.app", isDirectory: true), version: "0.0.1")
        let newSource = try makeBundle(at: root.appendingPathComponent("NewSrc/Tendedero.app", isDirectory: true), version: "0.0.2")

        // Running target cannot be quit -> abort without touching target
        var terminatedCalls: [[pid_t]] = []
        let failQuit = ApplicationsInstaller.performInstall(
            sourceApp: newSource,
            sourceKind: .readOnlyVolume,
            targetDirectory: appsDir,
            currentPID: 99,
            runningPIDsProvider: { _, _, _ in [777] },
            terminatePIDs: { pids in
                terminatedCalls.append(pids)
                return false
            },
            relaunchHelper: { _, _, _ in true }
        )
        if case .failure(.targetConflictRunning) = failQuit {
            try check(terminatedCalls == [[777]], "Conflicting running PID was asked to quit before aborting")
        } else {
            throw CheckFailed(message: "Expected targetConflictRunning failure, got \(failQuit)")
        }
        try check(BundleOnDisk.string("CFBundleShortVersionString", of: existingTarget) == "0.0.1", "Target v0.0.1 stays untouched when quit fails")

        // Staged verification failure keeps v0.0.1 intact and leaves no staging dir
        let badCopy = ApplicationsInstaller.performInstall(
            sourceApp: newSource,
            sourceKind: .readOnlyVolume,
            targetDirectory: appsDir,
            currentPID: 99,
            runningPIDsProvider: { _, _, _ in [] },
            commandRunner: { exe, args in
                if exe == "/usr/bin/codesign" { return (0, "") }
                if exe == "/usr/bin/ditto" {
                    // Simulate truncated copy without Contents/MacOS executable
                    let dst = URL(fileURLWithPath: args[1], isDirectory: true)
                    try? fm.createDirectory(at: dst.appendingPathComponent("Contents"), withIntermediateDirectories: true)
                    return (0, "")
                }
                return (0, "")
            },
            relaunchHelper: { _, _, _ in true }
        )
        if case .failure(.installFailed) = badCopy {
            try check(BundleOnDisk.string("CFBundleShortVersionString", of: existingTarget) == "0.0.1", "Existing target stays untouched when staged bundle verification fails")
        } else {
            throw CheckFailed(message: "Expected installFailed on truncated copy, got \(badCopy)")
        }
        let leftoverStages = try fm.contentsOfDirectory(atPath: appsDir.path).filter { $0.hasPrefix(".tendedero-install-") }
        try check(leftoverStages.isEmpty, "Failed install cleans up temporary staging directory")

        // Successful replacement quits running old copy and installs 0.0.2
        terminatedCalls.removeAll()
        let replaceOK = ApplicationsInstaller.performInstall(
            sourceApp: newSource,
            sourceKind: .readOnlyVolume,
            targetDirectory: appsDir,
            currentPID: 99,
            runningPIDsProvider: { _, _, _ in [778] },
            terminatePIDs: { pids in
                terminatedCalls.append(pids)
                return true
            },
            relaunchHelper: { _, _, _ in true }
        )
        try check(replaceOK == .success(existingTarget) && terminatedCalls == [[778]], "Successful replacement quits old instance and installs new version")
        try check(BundleOnDisk.string("CFBundleShortVersionString", of: existingTarget) == "0.0.2", "Target updated cleanly to 0.0.2")
    }

    private func testAdminPathAndShellEscaping() throws {
        let fm = FileManager.default
        let source = try makeBundle(at: root.appendingPathComponent("AdminSrc/Tendedero.app"), version: "0.0.2")
        let targetDir = root.appendingPathComponent("ProtectedApps", isDirectory: true)
        try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)

        var capturedCommand: String?
        let cancelResult = ApplicationsInstaller.performInstall(
            sourceApp: source,
            sourceKind: .writableDirectory,
            targetDirectory: targetDir,
            isWritable: { url in url != targetDir },
            adminRunner: { cmd in
                capturedCommand = cmd
                return (1, "execution error: User canceled. (-128)")
            },
            trashItem: { _ in throw CheckFailed(message: "Must not trash source when admin auth cancelled") },
            relaunchHelper: { _, _, _ in true }
        )
        try check(cancelResult == .failure(.cancelledByUser), "Admin auth -128 cancellation maps to cancelledByUser")
        try check(capturedCommand?.contains("/usr/bin/ditto") == true, "Admin path constructs ditto command")
        try check(fm.fileExists(atPath: source.path), "Source app stays untouched after admin cancellation")

        // Injection-resistant shell command test with spaces, single quote, $HOME, backticks, semicolon
        let trickyBase = root.appendingPathComponent("dir with 'quote' and $HOME `id`;echo", isDirectory: true)
        let trickySource = try makeBundle(at: trickyBase.appendingPathComponent("src/Tendedero.app"), version: "0.0.9")
        let trickyTargetDir = trickyBase.appendingPathComponent("dst", isDirectory: true)
        try fm.createDirectory(at: trickyTargetDir, withIntermediateDirectories: true)
        let trickyTarget = trickyTargetDir.appendingPathComponent("Tendedero.app")
        let oldTarget = try makeBundle(at: trickyTarget, version: "0.0.1")
        _ = oldTarget

        let cmd = ApplicationsInstaller.buildAdminInstallShellCommand(
            sourceApp: trickySource,
            targetApp: trickyTarget,
            stageID: "test123",
            verifyCodeSign: false,
            executableRelativePath: "Contents/MacOS/Tendedero"
        )
        let syntax = UpdateInstaller.run("/bin/sh", ["-n", "-c", cmd])
        try check(syntax.status == 0, "Admin shell command with special characters passes /bin/sh -n syntax check")

        let execResult = UpdateInstaller.run("/bin/sh", ["-c", cmd])
        try check(execResult.status == 0, "Admin shell command executes safely with spaces, quotes, $, backticks, and semicolons")
        try check(BundleOnDisk.string("CFBundleShortVersionString", of: trickyTarget) == "0.0.9", "Admin shell command replaced target to version 0.0.9")
        let leftover = try fm.contentsOfDirectory(atPath: trickyTargetDir.path).filter { $0.hasPrefix(".tendedero-install-") }
        try check(leftover.isEmpty, "Admin shell command cleaned up staging directory")
    }

    private func testDetachedRelaunchHelperEndToEnd() throws {
        let fm = FileManager.default
        let targetApp = root.appendingPathComponent("RelaunchTarget/Tendedero.app")
        try makeBundle(at: targetApp, version: "0.0.2")

        let markerFile = root.appendingPathComponent("relaunch-marker.txt")
        let fakeOpen = root.appendingPathComponent("fake-open.sh")
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["0.5"]
        try child.run()
        let childPID = child.processIdentifier

        let openScript = """
        #!/bin/sh
        alive=0
        if /bin/kill -0 \(childPID) 2>/dev/null; then alive=1; fi
        printf '%s|%s\n' "$alive" "$1" > \(ApplicationsInstaller.shellSingleQuoted(markerFile.path))
        """
        try openScript.write(to: fakeOpen, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeOpen.path)

        let launched = ApplicationsInstaller.launchDetachedRelaunchHelper(
            targetApp: targetApp,
            pid: childPID,
            detachMountPoint: nil,
            launchCommand: fakeOpen.path,
            waitTicks: 40
        )
        try check(launched, "Detached relaunch helper started")

        let deadline = Date().addingTimeInterval(5.0)
        while Date() < deadline && !fm.fileExists(atPath: markerFile.path) {
            Thread.sleep(forTimeInterval: 0.05)
        }
        child.waitUntilExit()

        try check(fm.fileExists(atPath: markerFile.path), "Detached relaunch helper invoked launch command")
        let output = try String(contentsOf: markerFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        try check(output == "0|\(targetApp.path)", "Relaunch helper waited until old PID exited before opening target (\(output))")
    }

    @MainActor
    private func testMovePromptSuppressionPreference() throws {
        let suiteName = "local.tendedero.install-suppression.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let downloadsApp = root.appendingPathComponent("PromptSuppression/Downloads/Tendedero.app", isDirectory: true)
        let targetApps = root.appendingPathComponent("PromptSuppression/Applications", isDirectory: true)
        try makeBundle(at: downloadsApp, version: "0.0.2")
        try FileManager.default.createDirectory(at: targetApps, withIntermediateDirectories: true)

        try check(!ApplicationsInstaller.isMovePromptSuppressed(defaults: defaults),
                  "Move prompt suppression defaults to false")

        var promptCalls = 0
        let firstOutcome = ApplicationsInstaller.promptAndInstallIfNeeded(
            bundleURL: downloadsApp,
            targetDirectory: targetApps,
            environment: [:],
            defaults: defaults,
            movePrompt: {
                promptCalls += 1
                return (move: false, suppress: false)
            }
        )
        try check(firstOutcome == .continueUsingHere && promptCalls == 1 && !ApplicationsInstaller.isMovePromptSuppressed(defaults: defaults),
                  "Not now without checkbox keeps suppression disabled")

        let secondOutcome = ApplicationsInstaller.promptAndInstallIfNeeded(
            bundleURL: downloadsApp,
            targetDirectory: targetApps,
            environment: [:],
            defaults: defaults,
            movePrompt: {
                promptCalls += 1
                return (move: false, suppress: true)
            }
        )
        try check(secondOutcome == .continueUsingHere && promptCalls == 2 && ApplicationsInstaller.isMovePromptSuppressed(defaults: defaults),
                  "Not now with Do not ask again persists suppression flag")

        let thirdOutcome = ApplicationsInstaller.promptAndInstallIfNeeded(
            bundleURL: downloadsApp,
            targetDirectory: targetApps,
            environment: [:],
            defaults: defaults,
            movePrompt: {
                promptCalls += 1
                return (move: true, suppress: false)
            }
        )
        try check(thirdOutcome == .continueUsingHere && promptCalls == 2,
                  "Suppressed move prompt skips alert on subsequent launches and returns continueUsingHere")
    }
}

@main
enum InstallTestRunner {
    static func main() throws {
        setbuf(stdout, nil)
        setbuf(stderr, nil)
        guard let rootArg = CommandLine.arguments.dropFirst().first else {
            throw CheckFailed(message: "Usage: InstallChecks <temp-dir>")
        }
        let checks = InstallChecks(root: URL(fileURLWithPath: rootArg, isDirectory: true))
        try checks.runAll()
        print("All \(checks.passed) install checks passed.")
    }
}
