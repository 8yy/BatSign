import Foundation
import AltSourceKit
import SwiftUI
import PhotosUI
import UIKit
import ImageIO
import UniformTypeIdentifiers
import CoreTransferable

/// Per-install choices exposed from the app detail page.
///
/// This deliberately contains only install identity. It is converted to a
/// sanitized signing snapshot at the download boundary; global signing defaults
/// and advanced injection/tweak options are never mutated by this flow.
struct BSInstallCustomization: Codable, Equatable, Sendable {
    var appName: String
    var bundleIdentifier: String
    var duplicate: Bool
    var iconData: Data?
    var iconName: String?
    var copySuffix: String
    let originalName: String
    let originalBundleIdentifier: String

    init(app: ASRepository.App) {
        self.init(name: app.currentName, bundleIdentifier: app.id ?? "")
    }

    init(name: String, bundleIdentifier: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let bundle = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        appName = name
        self.bundleIdentifier = bundle
        duplicate = false
        iconData = nil
        copySuffix = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
        originalName = name
        originalBundleIdentifier = bundle
    }

    static func loadDraft(for app: ASRepository.App, defaults: UserDefaults = .standard) -> Self {
        let key = "BatSign.installCustomization.\(app.currentUniqueId)"
        return defaults.data(forKey: key)
            .flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self(app: app)
    }

    func saveDraft(for app: ASRepository.App, defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: "BatSign.installCustomization.\(app.currentUniqueId)")
    }

    var effectiveBundleIdentifier: String {
        let trimmed = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard duplicate, trimmed == originalBundleIdentifier, !trimmed.isEmpty else { return trimmed }
        return "\(trimmed).copy\(copySuffix)"
    }

    var isValid: Bool {
        !appName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && hasValidBundleIdentifier
    }

    /// Final actions validate the whole model; focused editors validate only their field.
    var validationMessage: String? {
        if appName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Enter an app name in Install options, then try again."
        }
        if !hasValidBundleIdentifier {
            if bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "No bundle ID is available. Enter the app's bundle ID in Install options, then try again. No ID will be guessed."
            }
            return "Enter a valid Bundle ID in Install options: use dot-separated letters, numbers or hyphens, up to 255 bytes including any copy suffix."
        }
        return nil
    }

    var hasValidBundleIdentifier: Bool {
        let value = effectiveBundleIdentifier
        guard value.utf8.count <= 255, value.contains(".") else { return false }
        return value.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { component in
            !component.isEmpty && component.utf8.allSatisfy {
                (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45
            }
        }
    }

    var signingOptions: Options {
        var options = Options.defaultOptions
        let name = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        let identifier = effectiveBundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        // The summary presents these as the installed identity, not unknown IPA
        // metadata. Export nonempty values even when they match the catalogue.
        options.appName = name.isEmpty ? nil : name
        options.appIdentifier = identifier.isEmpty ? nil : identifier
        options.signingOption = .default
        options.ppqProtection = false
        options.dynamicProtection = false
        options.identifiers = [:]
        options.displayNames = [:]
        options.injectionFiles = []
        options.injectionFileConfigurations = nil
        options.disInjectionFiles = []
        options.removeFiles = []
        options.fileSharing = false
        options.itunesFileSharing = false
        options.proMotion = false
        options.gameMode = false
        options.ipadFullscreen = false
        options.removeURLScheme = false
        options.removeProvisioning = false
        options.changeLanguageFilesForCustomDisplayName = options.appName != nil
        options.injectIntoExtensions = false
        options.experiment_supportLiquidGlass = false
        options.experiment_disableLiquidGlass = false
        options.experiment_replaceSubstrateWithEllekit = false
        options.post_installAppAfterSigned = true
        options.post_deleteAppAfterSigned = false
        return options
    }
}

/// Import one frame without retaining or fully decoding an arbitrary source image.
enum BSInstallIconImport {
    private static let maximumBytes = 10 * 1024 * 1024

    static func load(url: URL) -> Data? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize,
              size > 0, size <= maximumBytes,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        // Bound the read itself too: a provider's file can change after stat.
        guard let data = try? handle.read(upToCount: maximumBytes + 1),
              !data.isEmpty, data.count <= maximumBytes,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 16_384, height <= 16_384,
              width * height <= 64 * 1024 * 1024 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1024,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}

struct BSInstallIconPreview: View {
    let data: Data?
    let size: CGFloat
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: BS.iconRadius(size), style: .continuous)
                    .fill(Color.secondary.opacity(0.12))
                    .overlay {
                        Image(systemName: "photo")
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: BS.iconRadius(size), style: .continuous))
        .task(id: data) {
            image = nil
            guard let data, data.count <= 10 * 1024 * 1024 else { return }
            let pixelSize = max(1, min(384, Int(size * 3)))
            let decoded = await Task.detached(priority: .utility) {
                guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                      let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: pixelSize
                      ] as CFDictionary) else { return nil as UIImage? }
                return UIImage(cgImage: thumbnail)
            }.value
            guard !Task.isCancelled else { return }
            image = decoded
        }
        .accessibilityLabel("Selected app icon")
    }
}

private struct BSInstallIconTransfer: Transferable {
    let data: Data
    private enum ImportError: Error { case invalidImage }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            guard let data = BSInstallIconImport.load(url: received.file) else { throw ImportError.invalidImage }
            return Self(data: data)
        }
    }
}

enum BSInstallCustomizationField: String, Identifiable {
    case icon, name, bundleIdentifier, duplicate
    var id: String { rawValue }
    var title: String {
        switch self {
        case .icon: return "App Icon"
        case .name: return "App Name"
        case .bundleIdentifier: return "Bundle ID"
        case .duplicate: return "Install as a copy"
        }
    }
}

struct BSInstallCustomizationView: View {
    let field: BSInstallCustomizationField
    let onConfirm: (BSInstallCustomization) -> Void
    /// Optional suspension snapshot; nil means the user explicitly cancelled.
    let onDraftChange: ((BSInstallCustomization?) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var customization: BSInstallCustomization
    @State private var photo: PhotosPickerItem?
    @State private var presentingPhotos = false
    @State private var showingIconChoices = false
    @State private var showingFiles = false
    @State private var nameError: String?
    @State private var isLoadingIcon = false

    init(
        app: ASRepository.App,
        field: BSInstallCustomizationField,
        initialCustomization: BSInstallCustomization,
        onConfirm: @escaping (BSInstallCustomization) -> Void
    ) {
        self.init(field: field, initialCustomization: initialCustomization, onConfirm: onConfirm)
    }

    init(
        field: BSInstallCustomizationField,
        initialCustomization: BSInstallCustomization,
        onDraftChange: ((BSInstallCustomization?) -> Void)? = nil,
        onConfirm: @escaping (BSInstallCustomization) -> Void
    ) {
        self.field = field
        self.onConfirm = onConfirm
        self.onDraftChange = onDraftChange
        _customization = State(initialValue: initialCustomization)
    }

    private var validName: Bool {
        !customization.appName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var validBundleIdentifier: Bool {
        customization.hasValidBundleIdentifier
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    switch field {
                    case .icon:
                        HStack(spacing: 14) {
                            BSInstallIconPreview(data: customization.iconData, size: 64)
                                .accessibilityIdentifier("install-icon-editor-preview")
                            VStack(alignment: .leading, spacing: 4) {
                                if isLoadingIcon {
                                    ProgressView("Loading image…")
                                } else if customization.iconData != nil {
                                    Text("Image loaded")
                                        .font(.subheadline.weight(.medium))
                                        .accessibilityIdentifier("install-icon-loaded")
                                    Text("Tap Save to use this icon.")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text("Original icon")
                                        .font(.subheadline.weight(.medium))
                                    Text("Choose an image to preview it here.")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.vertical, 6)
                        Button {
                            showingIconChoices = true
                        } label: {
                            Label("Choose Icon", systemImage: "photo")
                        }
                        .disabled(isLoadingIcon)
                        .confirmationDialog("App Icon", isPresented: $showingIconChoices) {
                            Button("Use Original Icon") {
                                customization.iconData = nil
                                customization.iconName = nil
                            }
                            Button("Choose from Photos") { presentingPhotos = true }
                            Button("Choose from Files", systemImage: "folder") { showingFiles = true }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("Choose the icon for this installed copy.")
                        }
                        if customization.iconData != nil {
                            Button("Use Original Icon", role: .destructive) {
                                customization.iconData = nil
                                customization.iconName = nil
                            }
                        }
                    case .name:
                        TextField("App Name", text: $customization.appName)
                            .textInputAutocapitalization(.words)
                    case .bundleIdentifier:
                        TextField("Bundle ID", text: $customization.bundleIdentifier)
                            .font(.system(.body, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    case .duplicate:
                        Toggle("Install as a copy", isOn: $customization.duplicate)
                    }
                } header: {
                    Text(field.title)
                } footer: {
                    Text(_fieldDescription)
                }
                if let nameError {
                    Section {
                        Label(nameError, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(BS.danger)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .bsScreen()
            .navigationTitle(field.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        onDraftChange?(nil)
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: {
                        switch field {
                        case .name:
                            guard validName else {
                                nameError = "Enter an app name."
                                return
                            }
                        case .bundleIdentifier, .duplicate:
                            guard validBundleIdentifier else {
                                nameError = "Enter a valid Bundle ID: dot-separated letters, numbers or hyphens, up to 255 bytes including any copy suffix."
                                return
                            }
                        case .icon:
                            break
                        }
                        BSHaptics.tap()
                        onConfirm(customization)
                        dismiss()
                    })
                    .disabled(isLoadingIcon)
                }
            }
            .photosPicker(isPresented: $presentingPhotos, selection: $photo, matching: .images)
            .fileImporter(isPresented: $showingFiles, allowedContentTypes: [.image], allowsMultipleSelection: false) { result in
                guard case .success(let urls) = result, let url = urls.first else { return }
                guard let data = BSInstallIconImport.load(url: url) else {
                    nameError = "Choose a valid image under 10 MB and 64 megapixels."
                    return
                }
                customization.iconData = data
                customization.iconName = "Custom"
                nameError = nil
            }
            .onChange(of: customization) { updated in
                onDraftChange?(updated)
            }
            .task(id: photo) {
                guard let item = photo else { return }
                isLoadingIcon = true
                defer { isLoadingIcon = false }
                let imported = try? await item.loadTransferable(type: BSInstallIconTransfer.self)
                guard !Task.isCancelled else { return }
                if let imported {
                    customization.iconData = imported.data
                    customization.iconName = "Custom"
                    nameError = nil
                } else {
                    nameError = "Choose a valid image under 10 MB and 64 megapixels."
                }
            }
        }
    }

    private var _fieldDescription: String {
        switch field {
        case .icon: return "Select the icon used for this signed install."
        case .name: return "This name is applied to the signed app."
        case .bundleIdentifier:
            return customization.originalBundleIdentifier.isEmpty
                ? "No bundle ID was provided. Enter the app's bundle ID to continue; BatSign does not guess it."
                : "The identifier is applied during signing."
        case .duplicate: return "Creates a separate identity when the bundle ID is unchanged. A valid Bundle ID is required; edit Bundle ID first if it is missing or invalid."
        }
    }
}
