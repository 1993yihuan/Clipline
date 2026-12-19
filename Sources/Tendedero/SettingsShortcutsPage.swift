import AppKit
import SwiftUI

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
