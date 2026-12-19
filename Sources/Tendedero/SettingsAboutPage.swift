import AppKit
import SwiftUI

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
