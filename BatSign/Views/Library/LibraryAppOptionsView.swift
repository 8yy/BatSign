import SwiftUI

/// Reuses imported chooser drafts without mixing signed results with their source.
enum BSLibraryAppOptionsDraft {
    static func load(app: any AppInfoPresentable, defaults: UserDefaults = .standard) -> BSInstallCustomization {
        if let key = key(app: app), let data = defaults.data(forKey: key),
           let draft = try? JSONDecoder().decode(BSInstallCustomization.self, from: data) {
            return draft
        }
        return BSInstallCustomization(name: app.name ?? "App", bundleIdentifier: app.identifier ?? "")
    }

    static func save(_ customization: BSInstallCustomization, app: any AppInfoPresentable, defaults: UserDefaults = .standard) {
        guard let key = key(app: app), let data = try? JSONEncoder().encode(customization) else { return }
        defaults.set(data, forKey: key)
    }

    private static func key(app: any AppInfoPresentable) -> String? {
        guard let id = app.uuid else { return nil }
        return app.isSigned ? "BatSign.libraryCustomization.\(id)" : "BatSign.importCustomization.\(id)"
    }
}

/// The final signing boundary. Validation and the value snapshot happen together,
/// so neither a later editor change nor global advanced defaults can change a job.
enum BSLibrarySigning {
    static func proceed(
        app: any AppInfoPresentable,
        customization: BSInstallCustomization?,
        enqueue: (any AppInfoPresentable, Options, Data?) -> Bool
    ) -> Bool {
        guard let customization, customization.isValid else { return false }
        let options = customization.signingOptions
        let iconData = customization.iconData
        return enqueue(app, options, iconData)
    }
}

struct BSLibraryAppOptionsPresentation: Identifiable {
    let app: any AppInfoPresentable
    var startsOnInstallOptions = false
    var installAsCopy = false
    let id = UUID()
}

enum BSLibraryAppOptionsAction {
    case info, update, install, export, advancedSigning, remove
}

/// One presentation owns the menu and install options. External actions are
/// handed to Library only after this sheet has completely dismissed.
struct LibraryAppOptionsView: View {
    private enum Screen: Hashable { case installOptions }
    let app: any AppInfoPresentable
    let hasUpdate: Bool
    let onAction: (BSLibraryAppOptionsAction) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var path: [Screen]
    @State private var customization: BSInstallCustomization
    @State private var editingField: BSInstallCustomizationField?
    @State private var signingRefused = false

    init(presentation: BSLibraryAppOptionsPresentation, hasUpdate: Bool, onAction: @escaping (BSLibraryAppOptionsAction) -> Void) {
        app = presentation.app
        self.hasUpdate = hasUpdate
        self.onAction = onAction
        var draft = BSLibraryAppOptionsDraft.load(app: presentation.app)
        if presentation.installAsCopy { draft.duplicate = true }
        _customization = State(initialValue: draft)
        _path = State(initialValue: presentation.startsOnInstallOptions ? [.installOptions] : [])
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 4) {
                    appHeader
                        .padding(.bottom, 10)
                    menuButton("Install Options", symbol: "slider.horizontal.3", identifier: "library-install-options") {
                        path.append(.installOptions)
                    }
                    Divider().padding(.vertical, 5)
                    menuButton("Get Info", symbol: "info.circle") { onAction(.info) }
                    if hasUpdate {
                        menuButton("Update", symbol: "arrow.down.circle") { onAction(.update) }
                    }
                    menuButton("Install", symbol: "square.and.arrow.down") { onAction(.install) }
                    menuButton(app.isSigned ? "Re-sign" : "Sign", symbol: "signature") {
                        path.append(.installOptions)
                    }
                    menuButton("Install as a copy", symbol: "plus.square.on.square") {
                        customization.duplicate = true
                        BSLibraryAppOptionsDraft.save(customization, app: app)
                        path.append(.installOptions)
                    }
                    if app.isSigned {
                        menuButton("Export", symbol: "square.and.arrow.up") { onAction(.export) }
                    }
                    menuButton("Advanced Signing", symbol: "gearshape.2", identifier: "library-advanced-signing") {
                        onAction(.advancedSigning)
                    }
                    Divider().padding(.vertical, 5)
                    menuButton("Remove", symbol: "trash", role: .destructive) { onAction(.remove) }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 16)
                .bsFittedSheetContent()
            }
            .navigationTitle("App Options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .navigationDestination(for: Screen.self) { _ in installOptions }
        }
        .bsFittedSheet()
        .bsLiquidGlassSheet(onOutsideTap: { dismiss() })
        .sheet(item: $editingField) { field in
            BSInstallCustomizationView(field: field, initialCustomization: customization) { updated in
                customization = updated
                BSLibraryAppOptionsDraft.save(updated, app: app)
            }
            .bsLiquidGlassSheet(onOutsideTap: { editingField = nil })
            .interactiveDismissDisabled()
        }
        .alert("Couldn’t start signing", isPresented: $signingRefused) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(customization.validationMessage ?? "Check the app and selected certificate, then try again. Your install options are kept here.")
        }
    }

    private var appHeader: some View {
        HStack(spacing: 12) {
            if customization.iconData != nil {
                BSInstallIconPreview(data: customization.iconData, size: 48)
            } else {
                BSAppIconView(app: app, size: 48)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(customization.appName)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Text(customization.effectiveBundleIdentifier.isEmpty ? "No bundle ID" : customization.effectiveBundleIdentifier)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .accessibilityElement(children: .combine)
    }

    private var installOptions: some View {
        ScrollView {
            VStack(spacing: 12) {
                BSInstallOptionsSummary(customization: customization, subtitle: "Applied when you tap Proceed") {
                    editingField = $0
                }
                Button {
                    BSHaptics.tap()
                    let accepted = BSLibrarySigning.proceed(app: app, customization: customization) { app, options, iconData in
                        AutoSignManager.shared.enqueue(app: app, reason: .autoSign, options: options, iconData: iconData, force: true)
                    }
                    if accepted {
                        BSLibraryAppOptionsDraft.save(customization, app: app)
                        dismiss()
                    } else {
                        signingRefused = true
                    }
                } label: {
                    Text("Proceed")
                        .font(.body.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: BS.controlHeight)
                }
                .buttonStyle(.plain)
                .foregroundStyle(customization.isValid ? BS.onSurface : Color.secondary)
                .disabled(!customization.isValid)
                .accessibilityIdentifier("library-install-proceed")
                .accessibilityHint("Signs this app with the install options above.")
                Button("Cancel") { dismiss() }
                    .frame(maxWidth: .infinity, minHeight: BS.controlHeight)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 16)
            .bsFittedSheetContent()
        }
        .navigationTitle("Install Options")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func menuButton(_ title: String, symbol: String, role: ButtonRole? = nil, identifier: String = "", action: @escaping () -> Void) -> some View {
        Button(role: role) {
            BSHaptics.tap()
            action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).frame(width: 22)
                Text(title).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if title == "Install Options" {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .padding(.horizontal, 8)
        }
        .buttonStyle(.plain)
        .foregroundStyle(role == .destructive ? Color.red : Color.primary)
        .accessibilityIdentifier(identifier)
    }
}
