import AppKit
import SwiftUI

struct SettingsRootView: View {
    @ObservedObject var store: TendederoSettingsStore
    @ObservedObject var navigation: SettingsNavigationModel
    @StateObject private var update: UpdateModel
    let version: String?
    private let updateCoordinator: UpdateCoordinator?

    init(store: TendederoSettingsStore,
         navigation: SettingsNavigationModel,
         version: String? = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
         update: UpdateModel? = nil,
         updateCoordinator: UpdateCoordinator? = nil) {
        self.store = store
        self.navigation = navigation
        self.version = version
        self.updateCoordinator = updateCoordinator
        _update = StateObject(wrappedValue: update ?? updateCoordinator?.updateModel ?? UpdateModel())
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            VStack(spacing: 0) {
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(TendederoSpecs.windowBackground)
                SettingsFooterView(store: store)
                    .padding(.horizontal, 24)
                    .background(TendederoSpecs.footerBackground)
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(TendederoSpecs.footerBorder)
                            .frame(height: 1)
                            .allowsHitTesting(false)
                    }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(TendederoSpecs.windowBackground)
        .ignoresSafeArea(.container, edges: .top)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.syncFromApp()
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(height: 48)

            VStack(spacing: 4) {
                ForEach(TendederoSettingsSection.allCases) { section in
                    if section == .about, let updateCoordinator {
                        SidebarAboutNavItem(
                            section: section,
                            isSelected: navigation.selection == section,
                            updateCoordinator: updateCoordinator,
                            onSelect: { navigation.selection = section }
                        )
                    } else {
                        SidebarNavItem(
                            section: section,
                            isSelected: navigation.selection == section,
                            hasBadge: false,
                            onSelect: { navigation.selection = section }
                        )
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 12)

            Spacer()

            HStack {
                Text("Tendedero")
                    .font(.system(size: 11, weight: .regular))
                Spacer()
                if let version, !version.isEmpty {
                    Text("v\(version)")
                        .font(.system(size: 11, design: .monospaced))
                }
            }
            .foregroundColor(TendederoSpecs.textTertiary)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
        }
        .background(TendederoSpecs.sidebarBackground)
        .frame(width: SettingsWindowGeometry.sidebarWidth)
        .overlay(
            Rectangle()
                .fill(TendederoSpecs.sidebarBorder)
                .frame(width: 1),
            alignment: .trailing
        )
    }

    @ViewBuilder
    private var detail: some View {
        switch navigation.selection {
        case .general:
            GeneralSettingsPage(store: store)
        case .sources:
            SourcesSettingsPage(store: store)
        case .behavior:
            BehaviorSettingsPage(store: store)
        case .shortcuts:
            ShortcutsSettingsPage(store: store)
        case .about:
            AboutSettingsPage(store: store, update: update, version: version, updateCoordinator: updateCoordinator)
        }
    }
}

private struct SidebarAboutNavItem: View {
    let section: TendederoSettingsSection
    let isSelected: Bool
    @ObservedObject var updateCoordinator: UpdateCoordinator
    let onSelect: () -> Void

    var body: some View {
        SidebarNavItem(
            section: section,
            isSelected: isSelected,
            hasBadge: updateCoordinator.presentation.showAboutBadge,
            onSelect: onSelect
        )
    }
}

private struct SidebarNavItem: View {
    let section: TendederoSettingsSection
    let isSelected: Bool
    var hasBadge: Bool = false
    let onSelect: () -> Void
    @State private var isHovered = false

    var body: some View {
        SidebarPointingHandRowBox {
            Button(action: onSelect) {
                HStack(spacing: 10) {
                    Image(systemName: section.symbolName)
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 18, height: 18)
                    Text(section.title)
                        .font(.system(size: 13, weight: .medium))
                    Spacer()
                    if hasBadge {
                        Circle()
                            .fill(Color(red: 1.0, green: 59 / 255, blue: 48 / 255))
                            .frame(width: 7, height: 7)
                            .accessibilityLabel(L("Update available"))
                    }
                }
                .foregroundColor(isSelected || isHovered ? TendederoSpecs.textColor : TendederoSpecs.textBodyMuted)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
                .background(
                    Group {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(TendederoSpecs.sidebarSelectedBackground)
                        } else if isHovered {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(TendederoSpecs.inputBackground)
                        } else {
                            Color.clear
                        }
                    }
                )
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())
            .onHover { hovering in
                isHovered = hovering
            }
            .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : [.isButton])
            .accessibilityLabel(section.title)
            .ignoresSafeArea()
        }
    }
}

private struct SidebarPointingHandRowBox<Content: View>: NSViewRepresentable {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    func makeNSView(context: Context) -> SidebarPointingHandHostingView<Content> {
        let view = SidebarPointingHandHostingView(rootView: content)
        view.sizingOptions = [.intrinsicContentSize]
        view.layoutSubtreeIfNeeded()
        return view
    }

    func updateNSView(_ nsView: SidebarPointingHandHostingView<Content>, context: Context) {
        nsView.rootView = content
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SidebarPointingHandHostingView<Content>, context: Context) -> CGSize? {
        let intrinsic = nsView.fittingSize
        return CGSize(width: proposal.width ?? intrinsic.width, height: intrinsic.height)
    }
}

private final class SidebarPointingHandHostingView<Content: View>: NSHostingView<Content> {
    override var safeAreaInsets: NSEdgeInsets { NSEdgeInsets() }

    override func resetCursorRects() {
        super.resetCursorRects()
        discardCursorRects()
        guard !bounds.isEmpty else { return }
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.pointingHand.set()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            window?.invalidateCursorRects(for: self)
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.invalidateCursorRects(for: self)
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = frame.size != newSize
        super.setFrameSize(newSize)
        if changed {
            window?.invalidateCursorRects(for: self)
        }
    }

    override func setFrameOrigin(_ newOrigin: NSPoint) {
        let changed = frame.origin != newOrigin
        super.setFrameOrigin(newOrigin)
        if changed {
            window?.invalidateCursorRects(for: self)
        }
    }
}

private struct SettingsFooterView: View {
    @ObservedObject var store: TendederoSettingsStore

    var body: some View {
        HStack(spacing: 12) {
            Button {
                store.openScreenshotsFolder()
            } label: {
                Label(L("Open screenshots folder"), systemImage: "folder")
            }
            .buttonStyle(.link)
            .font(.system(size: 12.5, weight: .medium))

            Spacer(minLength: 8)

            Text(L("Changes apply immediately"))
                .font(.system(size: 12))
                .foregroundColor(TendederoSpecs.textTertiary)
        }
        .frame(minHeight: TendederoSpecs.footerHeight)
    }
}
