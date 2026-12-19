import AppKit
import SwiftUI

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

                // Motion Card
                SettingsCard {
                    VStack(alignment: .leading, spacing: 10) {
                        SettingsToggleRow(
                            title: L("Card 3D tilt & breeze"),
                            subtitle: L("Tilt cards gently toward the pointer and sway in a breeze"),
                            isOn: Binding(
                                get: { store.snapshot.cardMotionEnabled },
                                set: { store.setCardMotionEnabled($0) }
                            )
                        )

                        if store.snapshot.systemReducesMotion {
                            Text(L("Paused while Reduce Motion is turned on in macOS Accessibility settings."))
                                .font(.system(size: 11.5))
                                .foregroundColor(TendederoSpecs.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(TendederoSpecs.nestedSurface)
                                )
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
