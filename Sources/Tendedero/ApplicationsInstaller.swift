import AppKit
import Foundation

enum InstallSourceKind: Equatable, Sendable {
    case readOnlyVolume
    case writableDirectory
}

enum InstallLocationAssessment: Equatable, Sendable {
    case alreadyInstalled
    case developmentBuild
    case needsInstall(sourceKind: InstallSourceKind)
}

enum InstallOutcome: Equatable, Sendable {
    case installedAndRelaunching
    case continueUsingHere
}

enum InstallFailure: Error, Equatable, Sendable, LocalizedError {
    case invalidSource(String)
    case cancelledByUser
    case targetConflictRunning(String)
    case installFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidSource(let message),
             .targetConflictRunning(let message),
             .installFailed(let message):
            return message
        case .cancelledByUser:
            return L("Cancelled")
        }
    }
}

struct TargetConflict: Equatable, Sendable {
    let targetURL: URL
    let existingVersion: String?
    let runningPIDs: [pid_t]

    var isRunning: Bool { !runningPIDs.isEmpty }
}

/// Evaluates whether Tendedero is running outside Applications and safely moves or copies it into /Applications.
enum ApplicationsInstaller {
    static let systemApplicationsDirectory = URL(fileURLWithPath: "/Applications", isDirectory: true)
    static let suppressMovePromptDefaultsKey = "suppressMoveToApplicationsPrompt"

    static func isMovePromptSuppressed(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: suppressMovePromptDefaultsKey)
    }

    static func setMovePromptSuppressed(_ suppressed: Bool, defaults: UserDefaults = .standard) {
        defaults.set(suppressed, forKey: suppressMovePromptDefaultsKey)
    }

    static func userApplicationsDirectory(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Applications", isDirectory: true)
    }

    static func assessLocation(
        bundleURL: URL = Bundle.main.bundleURL,
        applicationsDirectory: URL = systemApplicationsDirectory,
        userApplicationsDirectory: URL = userApplicationsDirectory(),
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) },
        isWritable: (URL) -> Bool = { FileManager.default.isWritableFile(atPath: $0.path) },
        isReadOnlyVolume: (URL) -> Bool = {
            (try? $0.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true
        }
    ) -> InstallLocationAssessment {
        if environment["TENDEDERO_SKIP_MOVE_PROMPT"] == "1" {
            return .developmentBuild
        }

        let resolvedBundle = bundleURL.resolvingSymlinksInPath().standardizedFileURL
        guard resolvedBundle.pathExtension == "app" else {
            return .developmentBuild
        }

        let resolvedSystemApps = applicationsDirectory.resolvingSymlinksInPath().standardizedFileURL
        let resolvedUserApps = userApplicationsDirectory.resolvingSymlinksInPath().standardizedFileURL
        if isInside(resolvedBundle, directory: resolvedSystemApps)
            || isInside(resolvedBundle, directory: resolvedUserApps)
        {
            return .alreadyInstalled
        }

        let forcePrompt = environment["TENDEDERO_FORCE_MOVE_PROMPT"] == "1"
        if !forcePrompt && isDevelopmentBundle(bundleURL: bundleURL, resolvedBundle: resolvedBundle, fileExists: fileExists) {
            return .developmentBuild
        }

        let standardizedPath = bundleURL.standardizedFileURL.path
        let resolvedPath = resolvedBundle.path
        let onVolumes = standardizedPath.hasPrefix("/Volumes/") || resolvedPath.hasPrefix("/Volumes/")
        let translocated = standardizedPath.contains("/AppTranslocation/") || resolvedPath.contains("/AppTranslocation/")
        let parentDir = bundleURL.deletingLastPathComponent()

        if onVolumes || translocated || isReadOnlyVolume(bundleURL) || !isWritable(parentDir) || !isWritable(bundleURL) {
            return .needsInstall(sourceKind: .readOnlyVolume)
        }
        return .needsInstall(sourceKind: .writableDirectory)
    }

    static func inspectTarget(
        targetDirectory: URL = systemApplicationsDirectory,
        currentPID: pid_t = ProcessInfo.processInfo.processIdentifier,
        bundleIdentifier: String? = Bundle.main.bundleIdentifier,
        fileExists: (URL) -> Bool = pathExistsIncludingSymlink,
        runningPIDsProvider: ((URL, String?, pid_t) -> [pid_t])? = nil
    ) -> TargetConflict? {
        let targetApp = targetDirectory.appendingPathComponent("Tendedero.app", isDirectory: true)
        guard fileExists(targetApp) else { return nil }
        let existingVersion = BundleOnDisk.string("CFBundleShortVersionString", of: targetApp)
        let pids = (runningPIDsProvider ?? defaultRunningPIDs)(targetApp, bundleIdentifier, currentPID)
        return TargetConflict(targetURL: targetApp, existingVersion: existingVersion, runningPIDs: pids)
    }

    static func requiresAdminAuthorization(
        targetDirectory: URL = systemApplicationsDirectory,
        targetApp: URL? = nil,
        fileExists: (URL) -> Bool = pathExistsIncludingSymlink,
        isWritable: (URL) -> Bool = { FileManager.default.isWritableFile(atPath: $0.path) }
    ) -> Bool {
        if !isWritable(targetDirectory) {
            return true
        }
        let target = targetApp ?? targetDirectory.appendingPathComponent("Tendedero.app", isDirectory: true)
        if fileExists(target) && !isWritable(target) {
            return true
        }
        return false
    }

    static func shellSingleQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func buildAdminInstallShellCommand(
        sourceApp: URL,
        targetApp: URL,
        stageID: String,
        verifyCodeSign: Bool,
        executableRelativePath: String
    ) -> String {
        let targetParent = targetApp.deletingLastPathComponent()
        let stage = targetParent.appendingPathComponent(".tendedero-install-\(stageID)", isDirectory: true)
        let stagedApp = stage.appendingPathComponent("Tendedero.app", isDirectory: true)
        let backupApp = stage.appendingPathComponent("backup.app", isDirectory: true)
        let stagedExecutable = stagedApp.appendingPathComponent(executableRelativePath)

        var lines: [String] = [
            "set -eu",
            "SRC=\(shellSingleQuoted(sourceApp.path))",
            "DST=\(shellSingleQuoted(targetApp.path))",
            "STAGE=\(shellSingleQuoted(stage.path))",
            "STAGED_APP=\(shellSingleQuoted(stagedApp.path))",
            "BACKUP_APP=\(shellSingleQuoted(backupApp.path))",
            "STAGED_EXEC=\(shellSingleQuoted(stagedExecutable.path))",
            "cleanup() { /bin/rm -rf \"$STAGE\" >/dev/null 2>&1 || true; }",
            "trap cleanup EXIT",
            "/bin/mkdir -p \"$STAGE\"",
            "/usr/bin/ditto \"$SRC\" \"$STAGED_APP\"",
            "test -x \"$STAGED_EXEC\""
        ]
        if verifyCodeSign {
            lines.append("/usr/bin/codesign --verify --strict \"$STAGED_APP\"")
        }
        lines.append(contentsOf: [
            "/usr/bin/xattr -dr com.apple.quarantine \"$STAGED_APP\" >/dev/null 2>&1 || true",
            "MOVED_BACKUP=0",
            "if [ -e \"$DST\" ] || [ -L \"$DST\" ]; then /bin/mv \"$DST\" \"$BACKUP_APP\"; MOVED_BACKUP=1; fi",
            "if ! /bin/mv \"$STAGED_APP\" \"$DST\"; then if [ \"$MOVED_BACKUP\" -eq 1 ] && [ -e \"$BACKUP_APP\" ]; then /bin/mv \"$BACKUP_APP\" \"$DST\" >/dev/null 2>&1 || true; fi; exit 1; fi"
        ])
        return lines.joined(separator: "; ")
    }

    static func buildRelaunchScript(
        targetApp: URL,
        pid: pid_t,
        detachMountPoint: URL? = nil,
        launchCommand: String = "/usr/bin/open",
        waitTicks: Int = 50
    ) -> String {
        let mountArg = detachMountPoint?.path ?? ""
        return """
        #!/bin/sh
        target=\(shellSingleQuoted(targetApp.path))
        pid=\(shellSingleQuoted(String(pid)))
        launch=\(shellSingleQuoted(launchCommand))
        mountPoint=\(shellSingleQuoted(mountArg))
        waitTicks=\(shellSingleQuoted(String(max(1, waitTicks))))
        i=0
        while [ "$i" -lt "$waitTicks" ]; do
          /bin/kill -0 "$pid" 2>/dev/null || break
          i=$((i + 1))
          /bin/sleep 0.1
        done
        if [ -n "$mountPoint" ] && [ -d "$mountPoint" ]; then
          /usr/bin/hdiutil detach -quiet "$mountPoint" >/dev/null 2>&1 || true
        fi
        exec "$launch" "$target"
        """
    }

    @discardableResult
    static func launchDetachedRelaunchHelper(
        targetApp: URL,
        pid: pid_t,
        detachMountPoint: URL? = nil,
        launchCommand: String = "/usr/bin/open",
        waitTicks: Int = 50
    ) -> Bool {
        let scriptText = buildRelaunchScript(
            targetApp: targetApp,
            pid: pid,
            detachMountPoint: detachMountPoint,
            launchCommand: launchCommand,
            waitTicks: waitTicks
        )
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", scriptText]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            return true
        } catch {
            return false
        }
    }

    static func mountPointToDetach(
        for sourceApp: URL,
        sourceKind: InstallSourceKind,
        isReadOnlyVolume: (URL) -> Bool = {
            (try? $0.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true
        }
    ) -> URL? {
        guard sourceKind == .readOnlyVolume else { return nil }
        let standardized = sourceApp.standardizedFileURL.path
        let resolved = sourceApp.resolvingSymlinksInPath().standardizedFileURL.path
        let volumePath = resolved.hasPrefix("/Volumes/") ? resolved : (standardized.hasPrefix("/Volumes/") ? standardized : nil)
        guard let volumePath else { return nil }
        guard isReadOnlyVolume(sourceApp) else { return nil }
        let components = URL(fileURLWithPath: volumePath).pathComponents
        guard components.count >= 3, components[1] == "Volumes" else { return nil }
        return URL(fileURLWithPath: "/Volumes/\(components[2])", isDirectory: true)
    }

    static func performInstall(
        sourceApp: URL,
        sourceKind: InstallSourceKind,
        targetDirectory: URL = systemApplicationsDirectory,
        currentPID: pid_t = ProcessInfo.processInfo.processIdentifier,
        bundleIdentifier: String? = Bundle.main.bundleIdentifier,
        fileManager: FileManager = .default,
        isWritable: ((URL) -> Bool)? = nil,
        runningPIDsProvider: ((URL, String?, pid_t) -> [pid_t])? = nil,
        terminatePIDs: ([pid_t]) -> Bool = defaultTerminatePIDs,
        commandRunner: (String, [String]) -> (status: Int32, output: String) = UpdateInstaller.run,
        adminRunner: ((String) -> (status: Int32, output: String))? = nil,
        trashItem: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) },
        relaunchHelper: (URL, pid_t, URL?) -> Bool = { target, pid, mountPoint in
            launchDetachedRelaunchHelper(targetApp: target, pid: pid, detachMountPoint: mountPoint)
        }
    ) -> Result<URL, InstallFailure> {
        let sourceExecutable = BundleOnDisk.executable(of: sourceApp)
        guard sourceApp.pathExtension == "app",
              fileManager.isExecutableFile(atPath: sourceExecutable.path)
        else {
            return .failure(.invalidSource(L("The current Tendedero.app bundle is incomplete.")))
        }

        let targetApp = targetDirectory.appendingPathComponent("Tendedero.app", isDirectory: true)
        let targetExists = pathExistsIncludingSymlink(targetApp)
        let runningPIDs = targetExists
            ? (runningPIDsProvider ?? defaultRunningPIDs)(targetApp, bundleIdentifier, currentPID)
            : []
        if !runningPIDs.isEmpty && !terminatePIDs(runningPIDs) {
            return .failure(.targetConflictRunning(L("Could not quit the existing Tendedero copy in Applications. Quit it manually and try again.")))
        }

        let sourceSigned = commandRunner("/usr/bin/codesign", ["--verify", "--strict", sourceApp.path]).status == 0
        let writableCheck = isWritable ?? { fileManager.isWritableFile(atPath: $0.path) }
        let needsAdmin = requiresAdminAuthorization(
            targetDirectory: targetDirectory,
            targetApp: targetApp,
            isWritable: writableCheck
        )

        if needsAdmin {
            let executableName = BundleOnDisk.string("CFBundleExecutable", of: sourceApp) ?? "Tendedero"
            let stageID = String(UUID().uuidString.prefix(8))
            let shellCommand = buildAdminInstallShellCommand(
                sourceApp: sourceApp,
                targetApp: targetApp,
                stageID: stageID,
                verifyCodeSign: sourceSigned,
                executableRelativePath: "Contents/MacOS/\(executableName)"
            )
            let result = adminRunner?(shellCommand)
                ?? runWithAdminPrivileges(shellCommand: shellCommand, commandRunner: commandRunner)
            if result.status != 0 {
                if isAdminCancellation(output: result.output) {
                    return .failure(.cancelledByUser)
                }
                let detail = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
                return .failure(.installFailed(detail.isEmpty ? L("Administrator authorization failed.") : detail))
            }
        } else {
            let installResult = installWithoutAdmin(
                sourceApp: sourceApp,
                targetDirectory: targetDirectory,
                targetApp: targetApp,
                targetExists: targetExists,
                verifyCodeSign: sourceSigned,
                fileManager: fileManager,
                commandRunner: commandRunner
            )
            if case .failure(let error) = installResult {
                return .failure(error)
            }
        }

        if sourceKind == .writableDirectory {
            try? trashItem(sourceApp)
        }

        let mountPoint = mountPointToDetach(for: sourceApp, sourceKind: sourceKind)
        guard relaunchHelper(targetApp, currentPID, mountPoint) else {
            return .failure(.installFailed(L("Moved Tendedero to Applications, but could not relaunch it automatically.")))
        }
        return .success(targetApp)
    }

    @MainActor
    static func promptAndInstallIfNeeded(
        bundleURL: URL = Bundle.main.bundleURL,
        targetDirectory: URL = systemApplicationsDirectory,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        defaults: UserDefaults = .standard,
        movePrompt: @MainActor () -> (move: Bool, suppress: Bool) = showMovePromptAlert,
        replacePrompt: @MainActor (TargetConflict) -> Bool = showReplaceConflictAlert,
        fallbackAlert: @MainActor (String, URL, URL) -> Void = showInstallFallbackAlert
    ) -> InstallOutcome {
        guard case .needsInstall(let sourceKind) = assessLocation(
            bundleURL: bundleURL,
            applicationsDirectory: targetDirectory,
            environment: environment
        ) else {
            return .continueUsingHere
        }

        if isMovePromptSuppressed(defaults: defaults) {
            return .continueUsingHere
        }

        let choice = movePrompt()
        guard choice.move else {
            if choice.suppress {
                setMovePromptSuppressed(true, defaults: defaults)
            }
            return .continueUsingHere
        }

        let conflict = inspectTarget(targetDirectory: targetDirectory)
        if let conflict, !replacePrompt(conflict) {
            return .continueUsingHere
        }

        switch performInstall(sourceApp: bundleURL, sourceKind: sourceKind, targetDirectory: targetDirectory) {
        case .success:
            return .installedAndRelaunching
        case .failure(.cancelledByUser):
            return .continueUsingHere
        case .failure(let error):
            fallbackAlert(error.localizedDescription, bundleURL, targetDirectory)
            return .continueUsingHere
        }
    }

    // MARK: - Private helpers

    private static func isInside(_ fileURL: URL, directory: URL) -> Bool {
        let dirPath = directory.path.hasSuffix("/") ? directory.path : directory.path + "/"
        return fileURL.path.hasPrefix(dirPath)
    }

    private static func isDevelopmentBundle(
        bundleURL: URL,
        resolvedBundle: URL,
        fileExists: (URL) -> Bool
    ) -> Bool {
        for candidate in [bundleURL.standardizedFileURL, resolvedBundle] {
            let components = candidate.pathComponents
            if components.contains(".build")
                || components.contains("DerivedData")
                || components.contains("Index.noindex")
                || components.contains(where: { $0.hasSuffix(".xctest") })
            {
                return true
            }
            if isInsideSourceCheckout(candidate, fileExists: fileExists) {
                return true
            }
        }
        if let bundleID = BundleOnDisk.string("CFBundleIdentifier", of: bundleURL),
           bundleID.hasPrefix("local.tendedero.")
        {
            return true
        }
        return false
    }

    private static func isInsideSourceCheckout(_ url: URL, fileExists: (URL) -> Bool) -> Bool {
        var dir = url.deletingLastPathComponent()
        for _ in 0..<8 {
            let packageSwift = dir.appendingPathComponent("Package.swift")
            let sourcesDir = dir.appendingPathComponent("Sources/Tendedero", isDirectory: true)
            if fileExists(packageSwift) && fileExists(sourcesDir) {
                return true
            }
            let parent = dir.deletingLastPathComponent()
            if parent.path == dir.path { break }
            dir = parent
        }
        return false
    }

    private static func pathExistsIncludingSymlink(_ url: URL) -> Bool {
        if FileManager.default.fileExists(atPath: url.path) { return true }
        return (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }

    private static func defaultRunningPIDs(targetApp: URL, bundleIdentifier: String?, currentPID: pid_t) -> [pid_t] {
        let resolvedTarget = targetApp.resolvingSymlinksInPath().standardizedFileURL
        var apps: [NSRunningApplication] = []
        if let bundleIdentifier, !bundleIdentifier.isEmpty {
            apps.append(contentsOf: NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier))
        } else {
            apps.append(contentsOf: NSWorkspace.shared.runningApplications)
        }
        var pids: [pid_t] = []
        for app in apps {
            let pid = app.processIdentifier
            guard pid > 0, pid != currentPID else { continue }
            guard let appBundle = app.bundleURL?.resolvingSymlinksInPath().standardizedFileURL else { continue }
            if appBundle == resolvedTarget {
                pids.append(pid)
            }
        }
        return pids
    }

    private static func defaultTerminatePIDs(_ pids: [pid_t]) -> Bool {
        var targets: [NSRunningApplication] = []
        for pid in pids {
            if let app = NSRunningApplication(processIdentifier: pid) {
                targets.append(app)
                _ = app.terminate()
            }
        }
        let deadline = Date().addingTimeInterval(3.0)
        while Date() < deadline {
            if targets.allSatisfy({ $0.isTerminated }) {
                return true
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        for app in targets where !app.isTerminated {
            _ = app.forceTerminate()
        }
        let forceDeadline = Date().addingTimeInterval(1.0)
        while Date() < forceDeadline {
            if targets.allSatisfy({ $0.isTerminated }) {
                return true
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return targets.allSatisfy { $0.isTerminated }
    }

    private static func installWithoutAdmin(
        sourceApp: URL,
        targetDirectory: URL,
        targetApp: URL,
        targetExists: Bool,
        verifyCodeSign: Bool,
        fileManager: FileManager,
        commandRunner: (String, [String]) -> (status: Int32, output: String)
    ) -> Result<Void, InstallFailure> {
        let stage = targetDirectory.appendingPathComponent(".tendedero-install-\(UUID().uuidString.prefix(8))", isDirectory: true)
        do {
            try fileManager.createDirectory(at: stage, withIntermediateDirectories: false)
        } catch {
            return .failure(.installFailed(error.localizedDescription))
        }
        defer { try? fileManager.removeItem(at: stage) }

        let stagedApp = stage.appendingPathComponent("Tendedero.app", isDirectory: true)
        let copy = commandRunner("/usr/bin/ditto", [sourceApp.path, stagedApp.path])
        guard copy.status == 0 else {
            return .failure(.installFailed(copy.output.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        let stagedExecutable = BundleOnDisk.executable(of: stagedApp)
        guard fileManager.isExecutableFile(atPath: stagedExecutable.path) else {
            return .failure(.installFailed(L("Copied app bundle is missing its executable.")))
        }
        if verifyCodeSign {
            let verify = commandRunner("/usr/bin/codesign", ["--verify", "--strict", stagedApp.path])
            guard verify.status == 0 else {
                return .failure(.installFailed(verify.output.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        }
        _ = commandRunner("/usr/bin/xattr", ["-dr", "com.apple.quarantine", stagedApp.path])

        let backupApp = stage.appendingPathComponent("backup.app", isDirectory: true)
        var movedBackup = false
        if targetExists {
            do {
                try fileManager.moveItem(at: targetApp, to: backupApp)
                movedBackup = true
            } catch {
                return .failure(.installFailed(error.localizedDescription))
            }
        }
        do {
            try fileManager.moveItem(at: stagedApp, to: targetApp)
        } catch {
            if movedBackup {
                try? fileManager.moveItem(at: backupApp, to: targetApp)
            }
            return .failure(.installFailed(error.localizedDescription))
        }
        return .success(())
    }

    private static func runWithAdminPrivileges(
        shellCommand: String,
        commandRunner: (String, [String]) -> (status: Int32, output: String)
    ) -> (status: Int32, output: String) {
        commandRunner(
            "/usr/bin/osascript",
            [
                "-e", "on run argv",
                "-e", "do shell script (item 1 of argv) with administrator privileges",
                "-e", "end run",
                shellCommand
            ]
        )
    }

    private static func isAdminCancellation(output: String) -> Bool {
        output.contains("-128")
            || output.localizedCaseInsensitiveContains("user canceled")
            || output.localizedCaseInsensitiveContains("user cancelled")
            || output.contains("用户已取消")
    }

    @MainActor
    private static func showMovePromptAlert() -> (move: Bool, suppress: Bool) {
        let alert = NSAlert()
        alert.messageText = L("Move Tendedero to Applications?")
        alert.informativeText = L("Tendedero works best in the Applications folder so automatic updates and Open at Login stay reliable.")
        alert.addButton(withTitle: L("Move to Applications"))
        alert.addButton(withTitle: L("Not now"))
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = L("Do not ask again")
        if let icon = NSImage(named: "Tendedero") ?? NSApp.applicationIconImage {
            alert.icon = icon
        }
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        let suppressed = alert.suppressionButton?.state == .on
        return (response == .alertFirstButtonReturn, suppressed)
    }

    @MainActor
    private static func showReplaceConflictAlert(conflict: TargetConflict) -> Bool {
        let alert = NSAlert()
        alert.messageText = L("Tendedero is already in Applications")
        if let version = conflict.existingVersion, !version.isEmpty {
            if conflict.isRunning {
                alert.informativeText = String(
                    format: L("Version %@ is currently running in Applications. Quit and replace it?"),
                    version
                )
            } else {
                alert.informativeText = String(
                    format: L("Replace the existing version (%@) in Applications?"),
                    version
                )
            }
        } else if conflict.isRunning {
            alert.informativeText = L("Another copy of Tendedero is currently running in Applications. Quit and replace it?")
        } else {
            alert.informativeText = L("Replace the existing Tendedero.app in Applications?")
        }
        alert.addButton(withTitle: L("Replace"))
        alert.addButton(withTitle: L("Cancel"))
        if let icon = NSImage(named: "Tendedero") ?? NSApp.applicationIconImage {
            alert.icon = icon
        }
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    @MainActor
    private static func showInstallFallbackAlert(detail: String, sourceApp: URL, targetDirectory: URL) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("Could not move Tendedero to Applications")
        alert.informativeText = L("You can drag Tendedero.app into the Applications folder manually.") + "\n\n" + detail
        alert.addButton(withTitle: L("Show in Finder"))
        alert.addButton(withTitle: L("Continue"))
        if let icon = NSImage(named: "Tendedero") ?? NSApp.applicationIconImage {
            alert.icon = icon
        }
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.activateFileViewerSelecting([sourceApp])
            NSWorkspace.shared.open(targetDirectory)
        }
    }
}
