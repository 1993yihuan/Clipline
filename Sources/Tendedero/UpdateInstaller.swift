import Foundation

/// Extracts the downloaded disk image and installs the app it contains.
enum UpdateInstaller {
    struct Prepared: Sendable {
        var app: URL
        var facts: PackageFacts
        var staging: URL
    }

    struct Reporting {
        var resultFile: URL
        var notifyScript: URL?

        static func live(in directory: URL) -> Reporting {
            Reporting(resultFile: directory.appendingPathComponent("last-result.txt"),
                      notifyScript: makeNotifyScript(in: directory))
        }
    }

    @discardableResult
    static func makeNotifyScript(in directory: URL) -> URL? {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let script = directory.appendingPathComponent("notify.sh")
        let alertTitle = L("Tendedero Update Incomplete")
        let escapedAlertTitle = alertTitle
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "'", with: "'\\''")
        let defaultMessage = alertTitle
            .replacingOccurrences(of: "'", with: "'\\''")
        let body = """
        #!/bin/sh
        message="${1:-\(defaultMessage)}"
        /usr/bin/osascript -e 'on run argv' \\
          -e 'display alert "\(escapedAlertTitle)" message (item 1 of argv) as warning' \\
          -e 'end run' "$message" >/dev/null 2>&1
        """
        do {
            try body.write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            return script
        } catch {
            return nil
        }
    }

    @discardableResult
    static func run(_ executable: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return (-1, error.localizedDescription)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    /// Mounts the image read-only, copies the app out into our own staging directory, and unmounts.
    static func extract(dmg: URL, into staging: URL) -> Result<Prepared, UpdateFailure> {
        let fileManager = FileManager.default
        let mount = staging.appendingPathComponent("mnt", isDirectory: true)
        try? fileManager.createDirectory(at: mount, withIntermediateDirectories: true)
        let attach = run("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-noautoopen",
                                              "-mountpoint", mount.path, dmg.path])
        guard attach.status == 0 else {
            return .failure(.invalidPackage(String(format: L("Could not mount disk image: %@"), attach.output.trimmingCharacters(in: .whitespacesAndNewlines))))
        }
        defer {
            let detach = run("/usr/bin/hdiutil", ["detach", mount.path])
            if detach.status != 0 { _ = run("/usr/bin/hdiutil", ["detach", "-force", mount.path]) }
        }
        guard let entries = try? fileManager.contentsOfDirectory(at: mount, includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey], options: [.skipsHiddenFiles]) else {
            return .failure(.invalidPackage(L("Could not read disk image contents")))
        }
        let apps = entries.filter { $0.pathExtension == "app" }
        guard apps.count == 1, let source = apps.first else {
            return .failure(.invalidPackage(String(format: L("Expected 1 Tendedero.app in image, found %d"), apps.count)))
        }
        let values = try? source.resourceValues(forKeys: [.isSymbolicLinkKey])
        guard values?.isSymbolicLink != true else {
            return .failure(.invalidPackage(L("The app inside the image is a symlink")))
        }
        let destination = staging.appendingPathComponent(source.lastPathComponent, isDirectory: true)
        try? fileManager.removeItem(at: destination)
        let copy = run("/usr/bin/ditto", [source.path, destination.path])
        guard copy.status == 0 else {
            return .failure(.installFailed(String(format: L("Could not copy app from image: %@"), copy.output)))
        }
        return .success(Prepared(app: destination, facts: facts(ofApp: destination), staging: staging))
    }

    static func facts(ofApp app: URL) -> PackageFacts {
        let info = BundleOnDisk.info(of: app)
        let executableName = (info?["CFBundleExecutable"] as? String) ?? "Tendedero"
        let executable = app.appendingPathComponent("Contents/MacOS/\(executableName)")
        let hasExecutable = FileManager.default.isExecutableFile(atPath: executable.path)
        var architectures: [String] = []
        if hasExecutable {
            let lipo = run("/usr/bin/lipo", ["-archs", executable.path])
            architectures = lipo.output.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
        }
        let signature = run("/usr/bin/codesign", ["--verify", "--strict", app.path])
        return PackageFacts(bundleIdentifier: info?["CFBundleIdentifier"] as? String,
                            shortVersion: info?["CFBundleShortVersionString"] as? String,
                            minimumSystemVersion: info?["LSMinimumSystemVersion"] as? String,
                            architectures: architectures,
                            hasMainExecutable: hasExecutable,
                            signatureValid: signature.status == 0)
    }

    static func helperScript() -> String {
        UpdateHelperScript.script()
    }

    /// Starts the helper. With `waitForExit` false the caller quits right away and the helper owns
    /// the rest; its outcome is written to `last-result.txt` and, on failure, shown via `notify.sh`.
    static func install(prepared: Prepared,
                        target: URL,
                        launchedFrom: BundleIdentity?,
                        runningPID: pid_t,
                        launchCommand: String = "/usr/bin/open",
                        reporting: Reporting? = nil,
                        waitForExit: Bool = false,
                        waitTicks: Int = 600,
                        confirmTicks: Int = 20,
                        helperScriptProvider: () -> String = UpdateInstaller.helperScript) -> Result<Void, UpdateFailure> {
        if let failure = UpdateTargetCheck.failure(launched: launchedFrom,
                                                   current: BundleIdentity(app: target)) {
            return .failure(failure)
        }
        let fileManager = FileManager.default
        let parent = target.deletingLastPathComponent()
        guard target.pathExtension == "app" else {
            return .failure(.invalidPackage(String(format: L("Target is not a .app bundle: %@"), target.path)))
        }
        let targetValues = try? target.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
        guard targetValues?.isSymbolicLink != true else {
            return .failure(.targetNotWritable(String(format: L("Target is a symlink: %@"), target.path)))
        }
        guard fileManager.isWritableFile(atPath: parent.path) else {
            return .failure(.targetNotWritable(parent.path))
        }

        let stage = parent.appendingPathComponent(".tendedero-update-\(UUID().uuidString.prefix(8))", isDirectory: true)
        do {
            try fileManager.createDirectory(at: stage, withIntermediateDirectories: false)
        } catch {
            return .failure(.installFailed(String(format: L("Could not create staging directory: %@"), error.localizedDescription)))
        }
        func discardStage() { try? fileManager.removeItem(at: stage) }

        let stagedApp = stage.appendingPathComponent("Tendedero.app", isDirectory: true)
        let copy = run("/usr/bin/ditto", [prepared.app.path, stagedApp.path])
        guard copy.status == 0 else {
            discardStage()
            return .failure(.installFailed(String(format: L("Could not stage new version: %@"), copy.output)))
        }
        let verify = run("/usr/bin/codesign", ["--verify", "--strict", stagedApp.path])
        guard verify.status == 0 else {
            discardStage()
            return .failure(.installFailed(String(format: L("Staged bundle failed signature verification: %@"), verify.output)))
        }

        if let failure = UpdateTargetCheck.failure(launched: launchedFrom,
                                                   current: BundleIdentity(app: target)) {
            discardStage()
            return .failure(failure)
        }
        guard let targetBaseline = BundleOnDisk.helperBaseline(of: target),
              let stagedBaseline = BundleOnDisk.helperBaseline(of: stagedApp) else {
            discardStage()
            return .failure(.installFailed(L("Could not verify target app identity; update stopped")))
        }

        let previousVersion = BundleOnDisk.string("CFBundleShortVersionString", of: target) ?? "old"
        let backupName = "\(target.lastPathComponent).pre-\(previousVersion)"
        var backup = parent.appendingPathComponent(backupName, isDirectory: true)
        if fileManager.fileExists(atPath: backup.path) {
            backup = parent.appendingPathComponent("\(backupName)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        }
        guard !fileManager.fileExists(atPath: backup.path) else {
            discardStage()
            return .failure(.installFailed(String(format: L("Could not allocate backup path: %@"), backup.path)))
        }

        let script = stage.appendingPathComponent("install.sh")
        do {
            try helperScriptProvider().write(to: script, atomically: true, encoding: .utf8)
            try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        } catch {
            discardStage()
            return .failure(.installFailed(String(format: L("Could not prepare installer script: %@"), error.localizedDescription)))
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [script.path, target.path, stagedApp.path, backup.path,
                             String(runningPID), launchCommand,
                             String(waitTicks), String(confirmTicks), stage.path,
                             reporting?.resultFile.path ?? "",
                             reporting?.notifyScript?.path ?? "",
                             BundleOnDisk.executable(of: target).path, targetBaseline,
                             BundleOnDisk.executable(of: stagedApp).path, stagedBaseline]
        let pipe = Pipe()
        if waitForExit {
            process.standardOutput = pipe
            process.standardError = pipe
        } else {
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
        }
        do {
            try process.run()
        } catch {
            discardStage()
            return .failure(.installFailed(String(format: L("Could not launch installer script: %@"), error.localizedDescription)))
        }

        guard waitForExit else { return .success(()) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let status = process.terminationStatus
        let output = String(data: data, encoding: .utf8) ?? ""
        if fileManager.fileExists(atPath: stage.path) { discardStage() }
        switch status {
        case 0:
            return .success(())
        case 4:
            return .failure(.installFailed(L("Tendedero is still running; existing version kept intact")))
        case 7:
            return .failure(.targetChanged(L("Tendedero.app was replaced or rebuilt after launch. Quit and relaunch Tendedero before updating.")))
        default:
            return .failure(.installFailed(String(format: L("Installation did not complete: %@"), lastLine(of: output))))
        }
    }

    static func lastLine(of output: String) -> String {
        let lines = output.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
        return lines.last ?? L("(no output)")
    }
}
