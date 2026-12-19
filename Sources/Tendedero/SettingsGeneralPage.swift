import AppKit
import SwiftUI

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
