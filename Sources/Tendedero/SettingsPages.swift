import AppKit
import SwiftUI

// MARK: - General

struct GeneralSettingsPage: View {
    @ObservedObject var store: TendederoSettingsStore

    private func sizeLabel(_ size: Layout.Size) -> String {
        switch size {
        case .small: return L("Small")
        case .medium: return L("Medium")
        case .large: return L("Large")
        }
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                SettingsPageHeading(
                    title: L("General"),
                    subtitle: L("Line appearance, sound, and startup behavior.")
                )

                SettingsCard {
                    VStack(alignment: .leading, spacing: 16) {
                        SettingsToggleRow(
                            title: L("Keep the line down"),
                            subtitle: L("Stay visible while something hangs on it"),
                            isOn: Binding(
                                get: { store.snapshot.keepsDown },
                                set: { store.setKeepsDown($0) }
                            )
                        )

                        SettingsDivider()

                        SettingsRowContainer(
                            title: L("Size"),
                            subtitle: L("Choose how large items appear on the line")
                        ) {
                            SettingsSegmentedControl(
                                options: Layout.Size.allCases,
                                selection: store.snapshot.thumbnailSize,
                                itemWidth: 66,
                                trackWidth: 202,
                                label: sizeLabel,
                                onSelect: { store.setThumbnailSize($0) }
                            )
                        }

                        SettingsDivider()

                        SettingsToggleRow(
                            title: L("Zoom on hover"),
                            subtitle: L("Show a larger preview when pointing at a card"),
                            isOn: Binding(
                                get: { store.snapshot.zoomOnHover },
                                set: { store.setZoomOnHover($0) }
                            )
                        )
                    }
                }

                SettingsCard {
                    VStack(alignment: .leading, spacing: 16) {
                        SettingsToggleRow(
                            title: L("Sounds"),
                            subtitle: L("Play sound effects when hanging or taking items down"),
                            isOn: Binding(
                                get: { store.snapshot.soundOn },
                                set: { store.setSoundOn($0) }
                            )
                        )

                        SettingsDivider()

                        VStack(alignment: .leading, spacing: 8) {
                            SettingsToggleRow(
                                title: L("Open at login"),
                                subtitle: L("Start Tendedero automatically when you log in"),
                                isOn: Binding(
                                    get: { store.snapshot.openAtLogin },
                                    set: { store.setOpenAtLogin($0) }
                                )
                            )

                            if store.snapshot.loginRequiresApproval {
                                HStack(alignment: .center, spacing: 12) {
                                    Text(L("Open at login needs approval in System Settings."))
                                        .font(.system(size: 11.5))
                                        .foregroundColor(TendederoSpecs.warningText)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 8)
                                    Button(L("Open System Settings")) {
                                        store.openLoginItemsSettings()
                                    }
                                    .controlSize(.small)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(Color(red: 245 / 255, green: 158 / 255, blue: 11 / 255).opacity(0.10))
                                )
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(TendederoSpecs.windowBackground)
    }
}

// MARK: - Sources

struct SourcesSettingsPage: View {
    @ObservedObject var store: TendederoSettingsStore

    private enum LocationTag: Hashable {
        case defaultFolder
        case hiddenFolder
        case customFolder
    }

    private var currentLocationTag: LocationTag {
        let current = store.snapshot.screenshotFolder.standardizedFileURL
        if current == store.snapshot.screenshotDefaultFolder.standardizedFileURL {
            return .defaultFolder
        }
        if current == store.snapshot.screenshotPrivateFolder.standardizedFileURL {
            return .hiddenFolder
        }
        return .customFolder
    }

    private var defaultFolderDisplayTitle: String {
        let pictures = FileManager.default.displayName(
            atPath: store.snapshot.screenshotDefaultFolder.deletingLastPathComponent().path
        )
        return "\(pictures) › Tendedero"
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                SettingsPageHeading(
                    title: L("Sources"),
                    subtitle: L("Choose where screenshots, watched folders, and copied items come from.")
                )

                // Screenshots Card
                SettingsCard {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(L("Screenshots"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(TendederoSpecs.textColor)

                        SettingsToggleRow(
                            title: L("Handle screenshots"),
                            subtitle: L("Screenshots hang instantly and skip the Desktop"),
                            isOn: Binding(
                                get: { store.snapshot.handleScreenshots },
                                set: { store.setHandleScreenshots($0) }
                            )
                        )

                        SettingsDivider()

                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .center) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(L("Screenshot location"))
                                        .font(.system(size: 13.5, weight: .medium))
                                        .foregroundColor(TendederoSpecs.textColor)
                                    Text(store.snapshot.screenshotFolder.path)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundColor(TendederoSpecs.textSecondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                        .help(store.snapshot.screenshotFolder.path)
                                }
                                Spacer(minLength: 16)
                                Picker(
                                    "",
                                    selection: Binding(
                                        get: { currentLocationTag },
                                        set: { tag in
                                            switch tag {
                                            case .defaultFolder:
                                                store.selectDefaultScreenshotFolder()
                                            case .hiddenFolder:
                                                store.selectPrivateScreenshotFolder()
                                            case .customFolder:
                                                break
                                            }
                                        }
                                    )
                                ) {
                                    Text(defaultFolderDisplayTitle).tag(LocationTag.defaultFolder)
                                    if currentLocationTag == .hiddenFolder {
                                        Text(L("Tendedero’s hidden folder")).tag(LocationTag.hiddenFolder)
                                    }
                                    if let custom = store.snapshot.screenshotCustomFolder {
                                        Text(FileManager.default.displayName(atPath: custom.path))
                                            .tag(LocationTag.customFolder)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                                .frame(maxWidth: 210)
                            }

                            HStack(spacing: 8) {
                                Button(L("Choose Folder…")) {
                                    store.chooseScreenshotFolder()
                                }
                                .controlSize(.small)

                                Button(L("Open screenshots folder")) {
                                    store.openScreenshotsFolder()
                                }
                                .controlSize(.small)
                            }
                        }

                        SettingsDivider()

                        SettingsToggleRow(
                            title: L("Copy each screenshot"),
                            subtitle: L("Each new screenshot goes to the clipboard as it hangs"),
                            isOn: Binding(
                                get: { store.snapshot.copyEachScreenshot },
                                set: { store.setCopyEachScreenshot($0) }
                            )
                        )
                    }
                }

                // Also Watch Folders Card
                SettingsCard {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .center) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(L("Also watch folders"))
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(TendederoSpecs.textColor)
                                Text(L("New images saved to this folder will hang on the line."))
                                    .font(.system(size: 12))
                                    .foregroundColor(TendederoSpecs.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 16)
                            Button(L("Add Folder…")) {
                                store.addExtraFolder()
                            }
                            .controlSize(.small)
                            .disabled(!store.canAddExtraFolder)
                        }

                        if store.snapshot.extraFolders.isEmpty {
                            Text(L("No extra folders watched."))
                                .font(.system(size: 12))
                                .foregroundColor(TendederoSpecs.textTertiary)
                                .padding(.vertical, 4)
                        } else {
                            VStack(spacing: 8) {
                                ForEach(store.snapshot.extraFolders, id: \.self) { folder in
                                    let name = FileManager.default.displayName(atPath: folder.path)
                                    HStack(spacing: 10) {
                                        Image(systemName: "folder")
                                            .font(.system(size: 14))
                                            .foregroundColor(TendederoSpecs.accentBlue)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(name)
                                                .font(.system(size: 13, weight: .medium))
                                                .foregroundColor(TendederoSpecs.textColor)
                                            Text(folder.path)
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundColor(TendederoSpecs.textSecondary)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                        }
                                        Spacer(minLength: 8)
                                        Button {
                                            store.revealExtraFolder(folder)
                                        } label: {
                                            Text(L("Show in Finder"))
                                        }
                                        .controlSize(.small)
                                        Button {
                                            store.removeExtraFolder(folder)
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .foregroundColor(TendederoSpecs.textSecondary)
                                        }
                                        .buttonStyle(.plain)
                                        .help(L("Remove"))
                                        .accessibilityLabel(L("Remove"))
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(TendederoSpecs.nestedSurface)
                                    )
                                }
                            }
                        }

                        if !store.canAddExtraFolder {
                            Text(String(format: L("Up to %d folders can be watched."), AppDelegate.maxExtraFolders))
                                .font(.system(size: 11.5))
                                .foregroundColor(TendederoSpecs.textSecondary)
                        }
                    }
                }

                // Clipboard Watcher Card
                SettingsCard {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(L("Hang what you copy"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(TendederoSpecs.textColor)

                        SettingsToggleRow(
                            title: L("Images"),
                            subtitle: L("Images you copy hang on the line too"),
                            isOn: Binding(
                                get: { store.snapshot.clipboardImages },
                                set: { store.setClipboardImages($0) }
                            )
                        )

                        SettingsDivider()

                        SettingsToggleRow(
                            title: L("Text"),
                            subtitle: L("Text you copy hangs on the line too"),
                            isOn: Binding(
                                get: { store.snapshot.clipboardText },
                                set: { store.setClipboardText($0) }
                            )
                        )

                        SettingsDivider()

                        SettingsToggleRow(
                            title: L("Links"),
                            subtitle: L("Links you copy hang on the line too"),
                            isOn: Binding(
                                get: { store.snapshot.clipboardLinks },
                                set: { store.setClipboardLinks($0) }
                            )
                        )

                        SettingsDivider()

                        SettingsRowContainer(
                            title: L("Passwords"),
                            subtitle: L("Passwords you copy from a password manager hang hidden, and only for a moment")
                        ) {
                            Picker(
                                "",
                                selection: Binding(
                                    get: { store.snapshot.passwordSeconds },
                                    set: { store.setPasswordSeconds($0) }
                                )
                            ) {
                                Text(L("Off")).tag(0)
                                ForEach(ClipboardWatcher.passwordChoices, id: \.self) { seconds in
                                    Text(Line.duration(seconds: seconds)).tag(seconds)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .frame(width: 150)
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(TendederoSpecs.windowBackground)
    }
}

// MARK: - Behavior

struct BehaviorSettingsPage: View {
    @ObservedObject var store: TendederoSettingsStore

    private var delayLabels: [TimeInterval: String] {
        [
            RevealArea.delays[0]: L("Short wait"),
            RevealArea.delays[1]: L("Medium wait"),
            RevealArea.delays[2]: L("Long wait"),
            RevealArea.delays[3]: L("Very long wait"),
        ]
    }

    private var availableAreaOptions: [RevealAreaOption] {
        var options: [RevealAreaOption] = [.middle, .smallMiddle, .whole, .topLeft, .topRight, .icon]
        if store.snapshot.hasDrawnRevealArea || store.selectedRevealAreaOption == .custom {
            options.append(.custom)
        }
        return options
    }

    private var customCountBinding: Binding<Int> {
        Binding(
            get: { store.snapshot.keepOnLine ?? store.lastCustomKeepCount },
            set: { store.setCustomKeepCount($0) }
        )
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                SettingsPageHeading(
                    title: L("Behavior"),
                    subtitle: L("Control when the line comes down and how long items stay.")
                )

                // Bring the line down Card
                SettingsCard {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(L("Bring the line down"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(TendederoSpecs.textColor)

                        SettingsToggleRow(
                            title: L("When something new hangs"),
                            subtitle: L("Peek the line briefly when a new item arrives"),
                            isOn: Binding(
                                get: { store.snapshot.peeksAtNew },
                                set: { store.setPeeksAtNew($0) }
                            )
                        )

                        SettingsDivider()

                        VStack(alignment: .leading, spacing: 12) {
                            SettingsToggleRow(
                                title: L("When the pointer rests in the menu bar"),
                                subtitle: L("Rest the pointer in the trigger area, or turn off to use shortcuts only"),
                                isOn: Binding(
                                    get: { store.snapshot.opensFromMenuBar },
                                    set: { store.setOpensFromMenuBar($0) }
                                )
                            )

                            VStack(alignment: .leading, spacing: 12) {
                                HStack(alignment: .center) {
                                    Text(L("Area"))
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundColor(TendederoSpecs.textColor)
                                    if !store.snapshot.opensFromMenuBar {
                                        Text(L("Nowhere (shortcut only)"))
                                            .font(.system(size: 11.5))
                                            .foregroundColor(TendederoSpecs.textSecondary)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(TendederoSpecs.badgeBackground))
                                    }
                                    Spacer(minLength: 12)
                                    Picker(
                                        "",
                                        selection: Binding(
                                            get: { store.selectedRevealAreaOption },
                                            set: { store.selectRevealArea($0) }
                                        )
                                    ) {
                                        ForEach(availableAreaOptions) { option in
                                            Text(option == .custom ? L("Custom area") : option.title)
                                                .tag(option)
                                        }
                                    }
                                    .labelsHidden()
                                    .pickerStyle(.menu)
                                    .frame(width: 190)
                                    .disabled(!store.snapshot.opensFromMenuBar)

                                    Button(L("Custom…")) {
                                        store.drawCustomRevealArea()
                                    }
                                    .controlSize(.small)
                                }

                                if store.snapshot.hasNotchScreen {
                                    HStack(alignment: .center) {
                                        Text(L("Leave out the notch"))
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundColor(TendederoSpecs.textColor)
                                        Spacer(minLength: 12)
                                        Toggle(
                                            L("Leave out the notch"),
                                            isOn: Binding(
                                                get: { store.snapshot.leavesOutNotch },
                                                set: { store.setLeavesOutNotch($0) }
                                            )
                                        )
                                        .labelsHidden()
                                        .toggleStyle(.switch)
                                        .tint(TendederoSpecs.accentBlue)
                                        .disabled(!store.snapshot.opensFromMenuBar)
                                    }
                                }

                                HStack(alignment: .center) {
                                    Text(L("Delay"))
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundColor(TendederoSpecs.textColor)
                                    Spacer(minLength: 12)
                                    SettingsSegmentedControl(
                                        options: RevealArea.delays,
                                        selection: store.snapshot.revealDelay,
                                        itemWidth: 74,
                                        trackWidth: 300,
                                        isDisabled: !store.snapshot.opensFromMenuBar,
                                        label: { delayLabels[$0] ?? "" },
                                        onSelect: { store.setRevealDelay($0) }
                                    )
                                }
                            }
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(TendederoSpecs.nestedSurface)
                            )
                        }

                        SettingsDivider()

                        SettingsToggleRow(
                            title: L("Over full screen apps"),
                            subtitle: L("Allow the line to come down over full screen spaces"),
                            isOn: Binding(
                                get: { store.snapshot.showOverFullScreen },
                                set: { store.setShowOverFullScreen($0) }
                            )
                        )

                        SettingsDivider()

                        SettingsToggleRow(
                            title: L("Only on this desktop"),
                            subtitle: L("Restrict automatic reveal to the current desktop space"),
                            isOn: Binding(
                                get: { store.snapshot.onlyOnThisDesktop },
                                set: { store.setOnlyOnThisDesktop($0) }
                            )
                        )
                    }
                }

                // Keep on line Card
                SettingsCard {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(L("Keep on line"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(TendederoSpecs.textColor)

                        VStack(alignment: .leading, spacing: 10) {
                            SettingsRowContainer(
                                title: L("Maximum items"),
                                subtitle: L("How many photos the line keeps, from 1 to 100.")
                            ) {
                                SettingsSegmentedControl(
                                    options: [false, true],
                                    selection: store.isCustomKeepCount,
                                    itemWidth: 112,
                                    trackWidth: 228,
                                    label: { $0 ? L("Custom") : L("As many as fit") },
                                    onSelect: { store.setCustomKeepCountEnabled($0) }
                                )
                            }

                            if store.isCustomKeepCount {
                                HStack(spacing: 10) {
                                    Text(
                                        String(
                                            format: L("%d photos"),
                                            store.snapshot.keepOnLine ?? store.lastCustomKeepCount
                                        )
                                    )
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundColor(TendederoSpecs.textBodyMuted)

                                    Spacer()

                                    TextField(
                                        "",
                                        value: customCountBinding,
                                        format: .number
                                    )
                                    .textFieldStyle(.roundedBorder)
                                    .multilineTextAlignment(.trailing)
                                    .frame(width: 64)

                                    Stepper(
                                        "",
                                        value: customCountBinding,
                                        in: Line.keepRange
                                    )
                                    .labelsHidden()
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(TendederoSpecs.nestedSurface)
                                )
                            }
                        }

                        SettingsDivider()

                        VStack(alignment: .leading, spacing: 10) {
                            SettingsRowContainer(
                                title: L("For how long"),
                                subtitle: L("How long a photo stays on the line, up to 30 days.")
                            ) {
                                SettingsSegmentedControl(
                                    options: [false, true],
                                    selection: store.isCustomKeepDuration,
                                    itemWidth: 96,
                                    trackWidth: 196,
                                    label: { $0 ? L("Custom") : L("Always") },
                                    onSelect: { store.setCustomKeepDurationEnabled($0) }
                                )
                            }

                            if store.isCustomKeepDuration {
                                let breakdown = store.currentDurationBreakdown
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack(spacing: 14) {
                                        DurationUnitControl(
                                            label: L("days"),
                                            value: breakdown.days,
                                            range: 0...30,
                                            onChange: { store.setCustomKeepDuration(days: $0, hours: breakdown.hours, minutes: breakdown.minutes) }
                                        )
                                        DurationUnitControl(
                                            label: L("hours"),
                                            value: breakdown.hours,
                                            range: -1...24,
                                            onChange: { store.setCustomKeepDuration(days: breakdown.days, hours: $0, minutes: breakdown.minutes) }
                                        )
                                        DurationUnitControl(
                                            label: L("minutes"),
                                            value: breakdown.minutes,
                                            range: -1...60,
                                            onChange: { store.setCustomKeepDuration(days: breakdown.days, hours: breakdown.hours, minutes: $0) }
                                        )
                                        Spacer(minLength: 8)
                                    }
                                    Text(Line.duration(minutes: breakdown.totalMinutes))
                                        .font(.system(size: 12))
                                        .foregroundColor(TendederoSpecs.textSecondary)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(TendederoSpecs.nestedSurface)
                                )
                            }
                        }

                        SettingsDivider()

                        SettingsRowContainer(
                            title: L("When the line is full"),
                            subtitle: L("Choose what happens to the oldest item on overflow")
                        ) {
                            Picker(
                                "",
                                selection: Binding(
                                    get: { store.snapshot.trashesOverflow },
                                    set: { store.setTrashesOverflow($0) }
                                )
                            ) {
                                Text(L("Leave the oldest in its folder")).tag(false)
                                Text(L("Move the oldest to the Trash")).tag(true)
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .frame(width: 230)
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(TendederoSpecs.windowBackground)
    }
}

private struct DurationUnitControl: View {
    let label: String
    let value: Int
    let range: ClosedRange<Int>
    let onChange: (Int) -> Void

    var body: some View {
        HStack(spacing: 4) {
            TextField(
                "",
                value: Binding(
                    get: { value },
                    set: { onChange($0) }
                ),
                format: .number
            )
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .frame(width: 48)

            Stepper(
                "",
                value: Binding(
                    get: { value },
                    set: { onChange($0) }
                ),
                in: range
            )
            .labelsHidden()

            Text(label)
                .font(.system(size: 12.5))
                .foregroundColor(TendederoSpecs.textBodyMuted)
        }
    }
}

// MARK: - Shortcuts

struct ShortcutsSettingsPage: View {
    @ObservedObject var store: TendederoSettingsStore
    @State private var keyMonitor: Any?

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                SettingsPageHeading(
                    title: L("Shortcut"),
                    subtitle: L("Global keyboard shortcuts work from any app without Accessibility permission.")
                )

                SettingsCard {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(Array(ShortcutSlot.allCases.enumerated()), id: \.element.id) { index, slot in
                            if index > 0 {
                                SettingsDivider()
                            }
                            ShortcutSlotRow(
                                slot: slot,
                                shortcut: store.snapshot.shortcut(for: slot),
                                isRecording: store.recordingSlot == slot,
                                errorMessage: store.shortcutError?.slot == slot ? store.shortcutError?.message : nil,
                                onToggleRecord: {
                                    if store.recordingSlot == slot {
                                        store.cancelRecording()
                                    } else {
                                        store.beginRecording(for: slot)
                                    }
                                },
                                onSelectDoubleTap: { tap in
                                    store.selectDoubleTap(tap, for: slot)
                                },
                                onClear: {
                                    store.clearShortcut(for: slot)
                                }
                            )
                        }
                    }
                }

                Text(L("Escape cancels. Delete removes the shortcut."))
                    .font(.system(size: 12))
                    .foregroundColor(TendederoSpecs.textSecondary)
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(TendederoSpecs.windowBackground)
        .onChange(of: store.recordingSlot) { _, newValue in
            syncKeyMonitor(activeSlot: newValue)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            stopRecordingAndMonitor()
        }
        .onDisappear {
            stopRecordingAndMonitor()
            store.clearShortcutError()
        }
    }

    private func syncKeyMonitor(activeSlot: ShortcutSlot?) {
        removeKeyMonitor()
        guard activeSlot != nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let slot = store.recordingSlot else { return event }
            guard let action = Shortcut.classifyRecordedKey(event: event) else { return nil }
            switch action {
            case .cancel:
                store.cancelRecording()
            case .clear:
                store.clearShortcut(for: slot)
            case .combination(let combo):
                store.applyRecordedCombination(combo, for: slot)
            case .invalid:
                NSSound.beep()
                store.reportInvalidRecordingKey(for: slot)
            }
            return nil
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func stopRecordingAndMonitor() {
        removeKeyMonitor()
        store.cancelRecording()
    }
}

private struct ShortcutSlotRow: View {
    let slot: ShortcutSlot
    let shortcut: Shortcut?
    let isRecording: Bool
    let errorMessage: String?
    let onToggleRecord: () -> Void
    let onSelectDoubleTap: (TapModifier) -> Void
    let onClear: () -> Void

    private var isCombinationActive: Bool {
        if case .combination = shortcut { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(slot.title)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundColor(TendederoSpecs.textColor)
                    Text(slot.subtitle)
                        .font(.system(size: 12))
                        .foregroundColor(TendederoSpecs.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                ShortcutBadge(shortcut: shortcut, isRecording: isRecording)
            }

            HStack(spacing: 8) {
                ShortcutChoiceButton(
                    title: isRecording ? L("Cancel") : L("Record Combination"),
                    isSelected: isCombinationActive,
                    isEmphasized: isRecording,
                    action: onToggleRecord
                )
                ShortcutChoiceButton(
                    title: TapModifier.option.display,
                    isSelected: shortcut == .doubleTap(.option),
                    isEmphasized: false,
                    action: { onSelectDoubleTap(.option) }
                )
                ShortcutChoiceButton(
                    title: TapModifier.command.display,
                    isSelected: shortcut == .doubleTap(.command),
                    isEmphasized: false,
                    action: { onSelectDoubleTap(.command) }
                )
                Spacer(minLength: 4)
                Button(L("Remove")) {
                    onClear()
                }
                .controlSize(.small)
                .disabled(shortcut == nil && !isRecording)
            }

            if let errorMessage, !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.system(size: 11.5))
                    .foregroundColor(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct ShortcutBadge: View {
    let shortcut: Shortcut?
    let isRecording: Bool

    var body: some View {
        if isRecording {
            Text(L("Press shortcut…"))
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(TendederoSpecs.accentBlue)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(TendederoSpecs.accentBlue.opacity(0.10))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(TendederoSpecs.accentBlue.opacity(0.45), lineWidth: 1)
                )
        } else {
            let isMonospaced: Bool = {
                if case .combination = shortcut { return true }
                return false
            }()
            Text(shortcut?.display ?? L("None"))
                .font(.system(size: 12.5, weight: .medium, design: isMonospaced ? .monospaced : .default))
                .foregroundColor(shortcut == nil ? TendederoSpecs.textSecondary : TendederoSpecs.textColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(TendederoSpecs.inputBackground)
                )
        }
    }
}

private struct ShortcutChoiceButton: View {
    let title: String
    let isSelected: Bool
    let isEmphasized: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: isSelected || isEmphasized ? .semibold : .medium))
                .foregroundColor(isEmphasized ? .white : (isSelected ? TendederoSpecs.accentBlue : TendederoSpecs.textBodyMuted))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            isEmphasized
                                ? TendederoSpecs.accentBlue
                                : (isSelected ? TendederoSpecs.accentBlue.opacity(0.10) : TendederoSpecs.nestedSurface)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(
                            isEmphasized
                                ? TendederoSpecs.accentBlue
                                : (isSelected ? TendederoSpecs.accentBlue.opacity(0.40) : TendederoSpecs.cardBorder),
                            lineWidth: 1
                        )
                )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - About

struct AboutSettingsPage: View {
    @ObservedObject var store: TendederoSettingsStore
    @ObservedObject var update: UpdateModel
    let version: String?
    var updateCoordinator: UpdateCoordinator?
    private let openURL: @MainActor (URL) -> Void

    init(store: TendederoSettingsStore,
         update: UpdateModel,
         version: String? = nil,
         updateCoordinator: UpdateCoordinator? = nil,
         openURL: @escaping @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        self.store = store
        self.update = update
        self.version = version
        self.updateCoordinator = updateCoordinator
        self.openURL = openURL
    }

    @MainActor
    func openGitHubRepository() {
        openURL(UpdatePolicy.repositoryURL)
    }

    private var currentVersionText: String {
        (version?.isEmpty == false ? version : nil) ?? update.currentVersionText
    }

    private var versionSubtitleText: String {
        let base = String(format: L("Version %@"), currentVersionText)
        if let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String, !build.isEmpty {
            return "\(base) (\(build))"
        }
        return base
    }

    private var updateIsIdle: Bool {
        if case .idle = update.phase { return true }
        return false
    }

    var body: some View {
        GeometryReader { viewport in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    identity

                    HStack(spacing: 10) {
                        actionButton
                        Button(L("Show in Finder")) {
                            store.revealAppInFinder()
                        }
                        .buttonStyle(SettingsActionButtonStyle())
                        Button(action: openGitHubRepository) {
                            GitHubMarkShape()
                                .frame(width: 16, height: 16)
                        }
                        .buttonStyle(SettingsActionButtonStyle(iconOnly: true))
                        .help(L("Open GitHub Repository"))
                        .accessibilityLabel(L("Open GitHub Repository"))
                    }
                    .padding(.top, 24)

                    if !updateIsIdle {
                        content.padding(.top, 12)
                    }

                    if let updateCoordinator {
                        AboutReminderControlsView(coordinator: updateCoordinator)
                            .frame(maxWidth: 420)
                            .padding(.top, 24)
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, minHeight: viewport.size.height)
            }
        }
        .background(TendederoSpecs.windowBackground)
    }

    private var identity: some View {
        VStack(spacing: 0) {
            Image(nsImage: AppIconLoader.currentAppIcon())
                .resizable()
                .frame(width: 80, height: 80)
                .accessibilityHidden(true)
                .padding(.bottom, 16)

            Text("Tendedero")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(TendederoSpecs.textColor)
                .frame(height: 30)

            Text(versionSubtitleText)
                .font(.system(size: 13))
                .foregroundStyle(TendederoSpecs.textSecondary)
                .frame(minHeight: 19.5)
                .padding(.top, 4)

            Text(L("Screenshots, copied images, text, and links hung neatly at the top of your screen."))
                .font(.system(size: 12.5))
                .foregroundStyle(TendederoSpecs.textBodyMuted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
                .padding(.top, 12)
        }
    }

    @ViewBuilder
    private var actionButton: some View {
        switch update.phase {
        case .idle:
            Button(L("Check for Updates…")) { update.check() }
                .buttonStyle(SettingsActionButtonStyle(prominent: true))
        case .upToDate:
            Button(L("Check Again")) { update.check() }
                .buttonStyle(SettingsActionButtonStyle())
        case .available:
            Button(L("Update Now")) { update.downloadAndInstall() }
                .buttonStyle(SettingsActionButtonStyle(prominent: true))
        case .downloading:
            Button(L("Cancel Download")) { update.cancelDownload() }
                .buttonStyle(SettingsActionButtonStyle())
        case .failed:
            Button(L("Check Again")) { update.check() }
                .buttonStyle(SettingsActionButtonStyle())
        case .checking, .installing:
            EmptyView()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch update.phase {
        case .idle:
            EmptyView()
        case .checking:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L("Checking…")).font(.system(size: 12.5))
            }
        case .upToDate(let version):
            Text(String(format: L("You're up to date (%@)"), version.description))
                .font(.system(size: 12.5))
                .foregroundColor(TendederoSpecs.textSecondary)
        case .available(let candidate):
            Text(String(format: L("Version %@ available"), candidate.version.description))
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(TendederoSpecs.textColor)
            let summary = UpdateReminderPolicy.extractReleaseSummary(from: candidate.notes)
            if !summary.isEmpty {
                Text(summary)
                    .font(.system(size: 11.5))
                    .foregroundColor(TendederoSpecs.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
                    .padding(.top, 4)
            }
        case .downloading(let progress):
            ProgressView(value: progress)
                .frame(maxWidth: 240)
            Text(String(format: L("Downloading %d%%"), Int((progress * 100).rounded())))
                .font(.system(size: 12))
                .foregroundColor(TendederoSpecs.textSecondary)
                .padding(.top, 4)
        case .installing:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L("Installing. Tendedero will relaunch automatically."))
                    .font(.system(size: 12))
                    .foregroundColor(TendederoSpecs.textSecondary)
            }
        case .failed(let message):
            Text(message)
                .font(.system(size: 12))
                .foregroundColor(.red)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
        }
    }
}

private struct AboutReminderControlsView: View {
    @ObservedObject var coordinator: UpdateCoordinator

    var body: some View {
        SettingsCard {
            VStack(alignment: .leading, spacing: 14) {
                SettingsToggleRow(
                    title: L("Check Automatically"),
                    subtitle: L("Check for new releases in the background every 24 hours"),
                    isOn: Binding(
                        get: { coordinator.autoCheckEnabled },
                        set: { coordinator.setAutoCheckEnabled($0) }
                    )
                )

                if let skipped = coordinator.skippedVersion {
                    SettingsDivider()

                    HStack(alignment: .center) {
                        Text(String(format: L("Skipped version v%@"), skipped.description))
                            .font(.system(size: 12.5))
                            .foregroundColor(TendederoSpecs.textBodyMuted)
                        Spacer(minLength: 16)
                        Button(L("Restore Reminder")) {
                            coordinator.restoreSkippedVersion()
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
    }
}

/// Standard GitHub Invertocat vector mark (16x16 coordinate space).
struct GitHubMarkShape: Shape {
    private static let segments: [(c1: CGPoint, c2: CGPoint, end: CGPoint)] = [
        (CGPoint(x: 12.420, y: 0.000), CGPoint(x: 16.000, y: 3.580), CGPoint(x: 16.000, y: 8.000)),
        (CGPoint(x: 16.000, y: 11.436), CGPoint(x: 13.808, y: 14.496), CGPoint(x: 10.550, y: 15.590)),
        (CGPoint(x: 10.150, y: 15.670), CGPoint(x: 10.000, y: 15.420), CGPoint(x: 10.000, y: 15.210)),
        (CGPoint(x: 10.000, y: 14.940), CGPoint(x: 10.010, y: 14.080), CGPoint(x: 10.010, y: 13.010)),
        (CGPoint(x: 10.010, y: 12.260), CGPoint(x: 9.760, y: 11.780), CGPoint(x: 9.470, y: 11.530)),
        (CGPoint(x: 11.250, y: 11.330), CGPoint(x: 13.120, y: 10.650), CGPoint(x: 13.120, y: 7.580)),
        (CGPoint(x: 13.120, y: 6.700), CGPoint(x: 12.810, y: 5.990), CGPoint(x: 12.300, y: 5.430)),
        (CGPoint(x: 12.380, y: 5.230), CGPoint(x: 12.660, y: 4.410), CGPoint(x: 12.220, y: 3.310)),
        (CGPoint(x: 12.220, y: 3.310), CGPoint(x: 11.550, y: 3.090), CGPoint(x: 10.020, y: 4.130)),
        (CGPoint(x: 9.380, y: 3.950), CGPoint(x: 8.700, y: 3.860), CGPoint(x: 8.020, y: 3.860)),
        (CGPoint(x: 7.340, y: 3.860), CGPoint(x: 6.660, y: 3.950), CGPoint(x: 6.020, y: 4.130)),
        (CGPoint(x: 4.490, y: 3.100), CGPoint(x: 3.820, y: 3.310), CGPoint(x: 3.820, y: 3.310)),
        (CGPoint(x: 3.380, y: 4.410), CGPoint(x: 3.660, y: 5.230), CGPoint(x: 3.740, y: 5.430)),
        (CGPoint(x: 3.230, y: 5.990), CGPoint(x: 2.920, y: 6.710), CGPoint(x: 2.920, y: 7.580)),
        (CGPoint(x: 2.920, y: 10.640), CGPoint(x: 4.780, y: 11.330), CGPoint(x: 6.560, y: 11.530)),
        (CGPoint(x: 6.330, y: 11.730), CGPoint(x: 6.120, y: 12.080), CGPoint(x: 6.050, y: 12.600)),
        (CGPoint(x: 5.590, y: 12.810), CGPoint(x: 4.440, y: 13.150), CGPoint(x: 3.720, y: 11.940)),
        (CGPoint(x: 3.570, y: 11.700), CGPoint(x: 3.120, y: 11.110), CGPoint(x: 2.490, y: 11.120)),
        (CGPoint(x: 1.820, y: 11.130), CGPoint(x: 2.220, y: 11.500), CGPoint(x: 2.500, y: 11.650)),
        (CGPoint(x: 2.840, y: 11.840), CGPoint(x: 3.230, y: 12.550), CGPoint(x: 3.320, y: 12.780)),
        (CGPoint(x: 3.480, y: 13.230), CGPoint(x: 4.000, y: 14.090), CGPoint(x: 6.010, y: 13.720)),
        (CGPoint(x: 6.010, y: 14.390), CGPoint(x: 6.020, y: 15.020), CGPoint(x: 6.020, y: 15.210)),
        (CGPoint(x: 6.020, y: 15.420), CGPoint(x: 5.870, y: 15.660), CGPoint(x: 5.470, y: 15.590)),
        (CGPoint(x: 2.203, y: 14.501), CGPoint(x: 0.000, y: 11.443), CGPoint(x: 0.000, y: 8.000)),
        (CGPoint(x: 0.000, y: 3.580), CGPoint(x: 3.580, y: 0.000), CGPoint(x: 8.000, y: 0.000))
    ]

    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        guard side > 0 else { return Path() }

        let scale = side / 16.0
        let originX = rect.minX + (rect.width - side) * 0.5
        let originY = rect.minY + (rect.height - side) * 0.5
        func map(_ p: CGPoint) -> CGPoint {
            CGPoint(x: originX + p.x * scale, y: originY + p.y * scale)
        }

        var path = Path()
        path.move(to: map(CGPoint(x: 8.0, y: 0.0)))
        for segment in Self.segments {
            path.addCurve(
                to: map(segment.end),
                control1: map(segment.c1),
                control2: map(segment.c2)
            )
        }
        path.closeSubpath()
        return path
    }
}
