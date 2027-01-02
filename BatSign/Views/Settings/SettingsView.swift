//
//  SettingsView.swift
//  BatSign
//
//  BatSign's settings root.
//
//  The settings home is deliberately compact and easy to scan.
//
//  * Six collapsed groups give the user a clear first choice. Related controls
//    share a group, so the home screen does not ask the user to scan every
//    setting before finding the right area.
//
//  * Rows use the shared icon tiles and system semantic colours. The list,
//    controls and typography adapt to light/dark appearance and Dynamic Type.
//
//  * Existing destinations, preference keys, managers and bindings remain in
//    place. Grouping changes the navigation surface without resetting choices.
//

import SwiftUI
import CoreData
import NimbleViews
import UIKit
import LocalAuthentication
import UserNotifications

// MARK: - Rows

/// Quiet, monochrome icon treatment for a Settings row, matching the restrained
/// native settings language used by Odysseus Mobile.
struct BSRowLabel: View {
    let glyph: BSGlyph
    var tint: Color = .secondary
    let title: String

    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 25

    private var symbolName: String {
        switch glyph {
        case .gear: "gearshape"
        case .launch: "app"
        case .refresh: "arrow.clockwise"
        case .clock: "clock"
        case .wifi: "wifi"
        case .moon: "moon"
        case .shield: "checkmark.shield"
        case .pulse: "waveform.path.ecg"
        case .swap: "arrow.triangle.2.circlepath"
        case .bell: "bell"
        case .badge: "app.badge"
        case .seal: "checkmark.seal"
        case .drive: "externaldrive"
        case .activity: "clock.arrow.circlepath"
        case .health: "heart"
        case .transfer: "arrow.up.arrow.down"
        case .sliders: "slider.horizontal.3"
        case .archive: "archivebox"
        case .install: "arrow.down.app"
        case .puzzle: "puzzlepiece.extension"
        case .brush: "paintbrush"
        case .face: "faceid"
        case .folder: "folder"
        case .bin: "trash"
        case .bat: "sparkles"
        case .plus: "plus"
        case .link: "link"
        case .share: "square.and.arrow.up"
        case .more: "ellipsis"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbolName)
                .font(.system(size: 19, weight: .regular))
                .foregroundStyle(.secondary)
                .frame(width: iconSize, height: iconSize)
                .accessibilityHidden(true)
            Text(.localized(title))
                .foregroundStyle(.primary)
        }
        .contentShape(Rectangle())
    }
}

/// Compact app identity row at the top of Settings.
private struct BSProfileHeader: View {
    var body: some View {
        HStack(spacing: 14) {
            Image("BatSignLogo")
                .resizable()
                .scaledToFit()
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .accessibilityLabel("BatSign")
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("BatSign")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(BS.onSurface)
                    Text(verbatim: "v\(Bundle.main.version)")
                        .font(.caption2.monospaced().weight(.medium))
                        .foregroundStyle(.tertiary)
                }
                Text(.localized("On-device signing, built around your workflow"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 5)
    }
}

// MARK: - View

struct SettingsView: View {
    @Environment(\.accessibilityReduceMotion) private var _reduceMotion
    @Environment(\.dynamicTypeSize) private var _dynamicTypeSize
    @ObservedObject private var _pending = BSPendingSign.shared
    @ObservedObject private var _tabSelection = BSTabSelection.shared
    @FetchRequest(entity: Signed.entity(), sortDescriptors: []) private var _signedApps: FetchedResults<Signed>
    @FetchRequest(entity: Imported.entity(), sortDescriptors: []) private var _importedApps: FetchedResults<Imported>
    @FetchRequest(entity: CertificatePair.entity(), sortDescriptors: []) private var _certificates: FetchedResults<CertificatePair>
    @FetchRequest(entity: AltSource.entity(), sortDescriptors: []) private var _sources: FetchedResults<AltSource>
    @AppStorage("BatSign.autoDeleteOldVersions") private var _autoDeleteOldVersions: Bool = true
    @AppStorage("BatSign.biometricLock") private var _biometricLock: Bool = false
    @AppStorage("BatSign.defaultTab") private var _defaultTabRaw: String = TabEnum.apps.rawValue
    @AppStorage("BatSign.badgeUpdates") private var _badgeUpdates: Bool = false
    @StateObject private var autoUpdateManager = AutoUpdateManager.shared
    @StateObject private var autoSignManager = AutoSignManager.shared
    @State private var _settingsPath = NavigationPath()
    @State private var _lockSetupError: String?
    @State private var _notificationStatus = "Checking permission…"
    @State private var _heartPulsing = false

    /// Native Form destinations for the detailed settings pages.
    enum Route: String, Hashable, CaseIterable {
        case about, appearance, signing, archive, installation
        case tweaks, certificates, storage, activity, certHealth
        case backup, reset
        case general, automation, privacy, files, signingSetup, appearanceSetup, sources, appUpdates
    }

    var body: some View {
        NavigationStack(path: $_settingsPath) {
            List {
                _communityCard()
                Section {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Your BatSign")
                            .font(.headline)
                        (_dynamicTypeSize.isAccessibilitySize
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                            : AnyLayout(HStackLayout(spacing: 0))) {
                            _summaryMetric("Signed", count: _signedApps.count, symbol: "checkmark.seal.fill") {
                                _tabSelection.openActivityLibrary(scope: "signed")
                            }
                            _summaryMetric("Imports", count: _importedApps.count, symbol: "square.and.arrow.down.fill") {
                                _tabSelection.openActivityLibrary(scope: "imported")
                            }
                            _summaryMetric("Certificates", count: _certificates.count, symbol: "person.text.rectangle.fill") {
                                _settingsPath.append(Route.certificates)
                            }
                            _summaryMetric("Sources", count: _sources.count, symbol: "tray.full.fill") {
                                _settingsPath.append(Route.sources)
                            }
                        }
                    }
                    .padding(.vertical, 6)
                    .accessibilityIdentifier("settings.summary-card")
                }
                .listRowBackground(BS.cardFill)
                Section("Your setup") {
                    NavigationLink(value: Route.certificates) { BSRowLabel(glyph: .seal, title: "Certificates") }
                    NavigationLink(value: Route.sources) { BSRowLabel(glyph: .drive, title: "Sources") }
                    NavigationLink(value: Route.installation) { BSRowLabel(glyph: .install, title: "Installation") }
                }
                .listRowBackground(BS.cardFill)
                Section("Preferences") {
                    NavigationLink(value: Route.general) { BSRowLabel(glyph: .launch, title: "General") }
                    NavigationLink(value: Route.appearanceSetup) { BSRowLabel(glyph: .brush, title: "Appearance") }
                        .accessibilityIdentifier("settings.appearance")
                    NavigationLink(value: Route.appUpdates) { BSRowLabel(glyph: .refresh, title: "Updates") }
                    NavigationLink(value: Route.automation) { BSRowLabel(glyph: .clock, title: "Automation") }
                }
                .listRowBackground(BS.cardFill)
                Section("Storage & Files") {
                    NavigationLink(value: Route.storage) { BSRowLabel(glyph: .drive, title: "Storage") }
                    NavigationLink(value: Route.files) { BSRowLabel(glyph: .folder, title: "Files") }
                    NavigationLink(value: Route.reset) {
                        HStack(spacing: 12) {
                            Image(systemName: "trash")
                                .font(.system(size: 19, weight: .regular))
                                .frame(width: 25, height: 25)
                                .accessibilityHidden(true)
                            Text(.localized("Reset"))
                        }
                        .foregroundStyle(BS.danger)
                        .contentShape(Rectangle())
                    }
                }
                .listRowBackground(BS.cardFill)
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.large)
            .listStyle(.insetGrouped)
            .listRowSpacing(0)
            .scrollContentBackground(.hidden)
            .background(BS.groupedScreen.ignoresSafeArea())
            .tint(BS.accent)
            .navigationDestination(for: Route.self) { _screen($0) }
            .environment(\.defaultMinListRowHeight, 48)
            .accessibilityIdentifier("settings.list")
            .onChange(of: _badgeUpdates) { _ in autoUpdateManager.updateBadgeFromState() }
            .alert("App Lock", isPresented: Binding(get: { _lockSetupError != nil }, set: { if !$0 { _lockSetupError = nil } })) {
                Button("OK", role: .cancel) { _lockSetupError = nil }
            } message: { Text(_lockSetupError ?? "") }
            #if DEBUG
            .onAppear {
                guard
                    let i = CommandLine.arguments.firstIndex(of: "-settingsEntry"),
                    CommandLine.arguments.count > i + 1,
                    let route = Route(rawValue: CommandLine.arguments[i + 1])
                else { return }
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    _settingsPath.append(route)
                }
            }
            #endif
        }
    }
}

// MARK: - Sections
extension SettingsView {
    private func _summaryMetric(
        _ title: String,
        count: Int,
        symbol: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(count.formatted())
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.primary)
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(.localized(title)))
        .accessibilityValue(Text(count.formatted()))
    }

    @ViewBuilder
    private func _profile() -> some View {
        Section {
            NavigationLink(value: Route.about) {
                BSProfileHeader()
            }
        }
    }

    /// A quiet, inline reminder on the Settings home — no onboarding page,
    /// modal, or repeated animation. The native Link supplies its own affordance.
    @ViewBuilder
    private func _communityCard() -> some View {
        Section {
            Link(destination: URL(string: "https://t.me/batsigner")!) {
                HStack(spacing: 12) {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color(bsHex: 0x26A5E4))
                        .frame(width: 38, height: 38)
                        .background(Color(bsHex: 0x26A5E4).opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(.localized("Join BatSign Telegram channel"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "arrow.up.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(.localized("Opens the BatSign Telegram channel"))
        }
        .listRowBackground(BS.cardFill)
    }

    @ViewBuilder
    private func _general() -> some View {
        Section {
            Picker(selection: $_defaultTabRaw) {
                ForEach(TabEnum.defaultTabs, id: \.self) { tab in
                    Text(tab.title).tag(tab.rawValue)
                }
            } label: {
                BSRowLabel(glyph: .launch, tint: .blue, title: "Launch Tab")
            }
        }

        Section {
            Toggle(isOn: Binding(
                get: { !OptionsManager.shared.options.post_deleteAppAfterSigned },
                set: { newValue in
                    OptionsManager.shared.options.post_deleteAppAfterSigned = !newValue
                    OptionsManager.shared.saveOptions()
                }
            )) {
                BSRowLabel(glyph: .drive, tint: .blue, title: "Keep Downloaded Apps")
            }
        }
    }

    @ViewBuilder
    private func _appearance() -> some View {
        Section {
            NavigationLink(value: Route.appearance) {
                BSRowLabel(glyph: .brush, tint: .pink, title: "Appearance")
            }
        }
    }

    @ViewBuilder
    private func _signing() -> some View {
        Section {
            Toggle(isOn: Binding(
                get: { OptionsManager.shared.options.signingOption == .adhoc },
                set: { newValue in
                    OptionsManager.shared.options.signingOption = newValue ? .adhoc : .default
                    OptionsManager.shared.saveOptions()
                }
            )) {
                BSRowLabel(glyph: .seal, tint: .purple, title: "Ad-hoc Signing")
            }
            Toggle(isOn: Binding(
                get: { UserDefaults.standard.object(forKey: "BatSign.removeWatchPlaceholder") as? Bool ?? true },
                set: { newValue in
                    UserDefaults.standard.set(newValue, forKey: "BatSign.removeWatchPlaceholder")
                }
            )) {
                BSRowLabel(glyph: .clock, tint: .purple, title: "Remove Watch Placeholder")
            }
            Toggle(isOn: Binding(
                get: { UserDefaults.standard.object(forKey: "BatSign.removeSupportedDevices") as? Bool ?? false },
                set: { newValue in
                    UserDefaults.standard.set(newValue, forKey: "BatSign.removeSupportedDevices")
                }
            )) {
                BSRowLabel(glyph: .install, tint: .purple, title: "Remove Supported Devices")
            }
            NavigationLink(value: Route.signing) {
                BSRowLabel(glyph: .sliders, tint: .purple, title: "All Signing Options")
            }
            NavigationLink(value: Route.archive) {
                BSRowLabel(glyph: .archive, tint: .orange, title: "Archive & Compression")
            }
            NavigationLink(value: Route.installation) {
                BSRowLabel(glyph: .install, tint: .cyan, title: "Installation")
            }
            NavigationLink(value: Route.tweaks) {
                BSRowLabel(glyph: .puzzle, tint: .mint, title: "Tweak Vault")
            }
        }
    }

    @ViewBuilder
    private func _islandSkin() -> some View {
        Section {
            Picker(selection: Binding(
                get: { UserDefaults.standard.string(forKey: "islandSkin") ?? "pixel" },
                set: { picked in
                    UserDefaults.standard.set(picked, forKey: "islandSkin")
                }
            )) {
                Text(.localized("Pixel Bat (default)")).tag("pixel")
                Text(.localized("Winged Bat")).tag("bat")
                Text(.localized("Minimal")).tag("minimal")
                Text(.localized("Block Press")).tag("block")
            } label: {
                BSRowLabel(glyph: .activity, tint: .indigo, title: "Dynamic Island Skin")
            }
            if !(Bundle.main.builtInPlugInsURL.flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) } ?? []).contains(where: { $0.pathExtension == "appex" && $0.lastPathComponent.contains("LiveActivity") }) {
                Label("Live Activity is unavailable in this signed build. Its extension needs a matching provisioning profile.", systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func _updateAutomation() -> some View {
        Section {
            Toggle(isOn: Binding(
                get: { autoUpdateManager.isAutoUpdateEnabled },
                set: { autoUpdateManager.isAutoUpdateEnabled = $0 }
            )) {
                BSRowLabel(glyph: .refresh, tint: .blue, title: "Update Automatically")
            }
            Picker(selection: Binding(
                get: { Int(autoUpdateManager.intervalHours) },
                set: { autoUpdateManager.intervalHours = Double($0) }
            )) {
                Text(.localized("Hourly")).tag(1)
                Text(.localized("Every 3 Hours")).tag(3)
                Text(.localized("Every 6 Hours")).tag(6)
                Text(.localized("Every 12 Hours")).tag(12)
                Text(.localized("Daily")).tag(24)
            } label: {
                BSRowLabel(glyph: .clock, tint: .indigo, title: "Check Interval")
            }
            Picker(selection: Binding(
                get: { autoUpdateManager.isWifiOnly },
                set: { autoUpdateManager.isWifiOnly = $0 }
            )) {
                Text(.localized("Any Connection")).tag(false)
                Text(.localized("Wi-Fi Only")).tag(true)
            } label: {
                BSRowLabel(glyph: .wifi, tint: .cyan, title: "Download Over")
            }
            Picker(selection: Binding(
                get: { autoUpdateManager.isNightWindowOnly },
                set: { autoUpdateManager.isNightWindowOnly = $0 }
            )) {
                Text(.localized("Anytime")).tag(false)
                Text(.localized("Night Only")).tag(true)
            } label: {
                BSRowLabel(glyph: .moon, tint: .purple, title: "Active Window")
            }
        }
    }

    @ViewBuilder
    private func _importAutomation() -> some View {
        Section {
            Picker(selection: Binding(
                get: { _pending.mode },
                set: { _pending.setMode($0) }
            )) {
                ForEach(BSSigningMode.allCases) { mode in
                    Text(.localized(mode.title)).tag(mode)
                }
            } label: {
                BSRowLabel(glyph: .install, tint: .blue, title: "When Apps Arrive")
            }
            Toggle(isOn: Binding(
                get: { autoSignManager.isAutoSignEnabled },
                set: { autoSignManager.isAutoSignEnabled = $0 }
            )) {
                BSRowLabel(glyph: .seal, tint: .green, title: "Auto-Sign Imported Apps")
            }
            Toggle(isOn: Binding(
                get: { autoUpdateManager.isAutoRenewEnabled },
                set: { autoUpdateManager.isAutoRenewEnabled = $0 }
            )) {
                BSRowLabel(glyph: .shield, tint: .teal, title: "Keep Apps Signed")
            }
            Toggle(isOn: Binding(
                get: { autoUpdateManager.isSelfHealEnabled },
                set: { autoUpdateManager.isSelfHealEnabled = $0 }
            )) {
                BSRowLabel(glyph: .pulse, tint: .mint, title: "Self-Heal Revoked Apps")
            }
            Toggle(isOn: $_autoDeleteOldVersions) {
                BSRowLabel(glyph: .swap, tint: .orange, title: "Replace Old Versions")
            }
        }
    }

    @ViewBuilder
    private func _data() -> some View {
        Section {
            NavigationLink(value: Route.certificates) {
                BSRowLabel(glyph: .seal, tint: .green, title: "Certificates")
            }
            NavigationLink(value: Route.storage) {
                BSRowLabel(glyph: .drive, tint: .gray, title: "Storage")
            }
            NavigationLink(value: Route.activity) {
                BSRowLabel(glyph: .activity, tint: .indigo, title: "Activity")
            }
            NavigationLink(value: Route.certHealth) {
                BSRowLabel(glyph: .health, tint: .red, title: "Certificate Health")
            }
            NavigationLink(value: Route.backup) {
                BSRowLabel(glyph: .transfer, tint: .brown, title: "Backup & Restore")
            }
        }
    }

    @ViewBuilder
    private func _privacy() -> some View {
        Section {
            Toggle(isOn: Binding(get: { _biometricLock }, set: { enabled in
                guard enabled else { _biometricLock = false; return }
                let context = LAContext()
                var error: NSError?
                guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
                    _lockSetupError = "Set a device passcode or enable authentication before turning on App Lock."
                    return
                }
                _biometricLock = true
            })) {
                BSRowLabel(glyph: .face, tint: .blue, title: "Face ID Lock")
            }
            Toggle(isOn: Binding(
                get: { autoUpdateManager.notificationsEnabled },
                set: { autoUpdateManager.notificationsEnabled = $0 }
            )) {
                BSRowLabel(glyph: .bell, tint: .red, title: "Notifications")
            }
            LabeledContent("iOS Permission", value: _notificationStatus)
                .task {
                    let settings = await UNUserNotificationCenter.current().notificationSettings()
                    switch settings.authorizationStatus {
                    case .authorized: _notificationStatus = "Allowed"
                    case .denied: _notificationStatus = "Not Allowed"
                    case .provisional, .ephemeral: _notificationStatus = "Limited"
                    case .notDetermined: _notificationStatus = "Not Requested"
                    @unknown default: _notificationStatus = "Unknown"
                    }
                }
            Button("Open iOS Notification Settings") {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                UIApplication.shared.open(url)
            }
            Toggle(isOn: $_badgeUpdates) {
                BSRowLabel(glyph: .badge, tint: .mint, title: "Badge App Icon")
            }
        }
    }

    @ViewBuilder
    private func _files() -> some View {
        Section {
            Button {
                guard let url = URL.documentsDirectory.toSharedDocumentsURL() else { return }
                UIApplication.open(url)
            } label: {
                BSRowLabel(glyph: .folder, tint: .yellow, title: "Open Documents")
            }
            .foregroundStyle(.primary)
            Button {
                guard let url = FileManager.default.archives.toSharedDocumentsURL() else { return }
                UIApplication.open(url)
            } label: {
                BSRowLabel(glyph: .archive, tint: .orange, title: "Open Archives")
            }
            .foregroundStyle(.primary)
        }
    }

    @ViewBuilder
    private func _danger() -> some View {
        Section {
            NavigationLink(value: Route.reset) {
                HStack(spacing: 12) {
                    BSIconTile(glyph: .bin, tint: .red, size: 34)
                        .accessibilityHidden(true)
                    Text(.localized("Reset"))
                        .foregroundStyle(.red)
                }
            }
        }
    }

    @ViewBuilder
    private func _footer() -> some View {
        Section {
            HStack {
                Spacer()
                VStack(spacing: 4) {
                    Text(verbatim: "BatSign \(Bundle.main.version)")
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
    }
}

// MARK: - Destinations

extension SettingsView {
    private func _groupedForm<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        Form {
            content().listRowBackground(BS.cardFill)
        }
        .scrollContentBackground(.hidden)
        .background(BS.groupedScreen.ignoresSafeArea())
        .tint(BS.accent)
    }

    @ViewBuilder
    func _screen(_ route: Route) -> some View {
        switch route {
        case .general: _groupedForm { _general() }.navigationTitle("General")
        case .automation: _groupedForm { _updateAutomation(); _importAutomation() }.navigationTitle("Automation")
        case .privacy: _groupedForm { _privacy() }.navigationTitle("Privacy & App Lock")
        case .files: _groupedForm { _files() }.navigationTitle("Files")
        case .signingSetup: _groupedForm { _signing() }.navigationTitle("Signing & Files")
        case .appearanceSetup: AppearanceView()
        case .appUpdates: BatSignUpdatesView().navigationTitle("Updates")
        case .sources: SourcePreferencesView()
        case .about: AboutView()
        case .appearance: AppearanceView()
        case .signing: ConfigurationView()
        case .archive: ArchiveView()
        case .installation: InstallationView()
        case .tweaks: TweakVaultView()
        case .certificates: CertificatesView()
        case .storage: StorageView()
        case .activity: BSActivityView()
        case .certHealth: CertHealthView()
        case .backup: BackupRestoreView()
        case .reset: ResetView()
        }
    }
}
