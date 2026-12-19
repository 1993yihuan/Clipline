import AppKit
import SwiftUI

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
