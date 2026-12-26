import SwiftUI

struct BatSignUpdatesView: View {
    private let installedVersion: String
    private let checker: BatSignReleaseChecker
    private let preferences: BatSignReleasePreferences
    @State private var ignoredTag: String?
    @State private var state: CheckState = .idle
    @State private var checkTask: Task<Void, Never>?

    init(installedVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown",
         checker: BatSignReleaseChecker = BatSignReleaseChecker(),
         preferences: BatSignReleasePreferences = BatSignReleasePreferences()) {
        self.installedVersion = installedVersion
        self.checker = checker
        self.preferences = preferences
        _ignoredTag = State(initialValue: preferences.ignoredTag)
    }

    var body: some View {
        List {
            Section {
                LabeledContent("Installed version", value: installedVersion)
                Button(action: check) {
                    HStack {
                        Text("Check for Updates")
                        Spacer()
                        if case .checking = state { ProgressView().accessibilityLabel("Checking GitHub") }
                    }
                }
                .disabled(isChecking)
            } footer: {
                Text("Manual discovery only. Checks the official 8yy/BatSign GitHub releases. No automatic checks, downloads, or installation.")
            }

            Section("Release information") {
                switch state {
                case .idle:
                    Text("Not checked yet. Tap Check for Updates to contact GitHub.")
                        .foregroundStyle(.secondary)
                case .checking:
                    Text("Checking the official release list…")
                        .foregroundStyle(.secondary)
                case .empty:
                    Text("GitHub returned no published stable releases. This does not confirm that the installed version is current.")
                case .failed(let message):
                    Label("Check failed", systemImage: "exclamationmark.triangle")
                    Text(message).foregroundStyle(.secondary)
                    Text("No update result is available. Check your connection and try again.")
                        .font(.footnote).foregroundStyle(.secondary)
                case .loaded(let release):
                    LabeledContent("Latest stable release", value: release.name)
                    LabeledContent("Version tag", value: release.tag)
                    if let date = release.publishedAt {
                        LabeledContent("Published") {
                            Text(date, format: .dateTime.year().month().day())
                        }
                    } else {
                        LabeledContent("Published", value: "Date unavailable")
                    }
                    Text(comparison(for: release))
                    Link("View Release on GitHub", destination: release.url)
                        .accessibilityHint("Opens the official BatSign release page in your browser. Does not install anything.")
                    if let installed = BatSignVersion(installedVersion), release.version > installed {
                        if ignoredTag == release.tag {
                            Button("Resume This Version") { setIgnoredTag(nil) }
                        } else {
                            Button("Ignore This Version") { setIgnoredTag(release.tag) }
                        }
                    }
                }
            }
            if let ignoredTag {
                Section {
                    Text(ignoredTag)
                    Button("Stop Ignoring This Version") { setIgnoredTag(nil) }
                } header: {
                    Text("Ignored version")
                } footer: {
                    Text("Ignoring only marks this version here. Manual checks still show release information; newer versions are not ignored.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("BatSign Updates")
        .onDisappear {
            checkTask?.cancel()
            checkTask = nil
            if isChecking { state = .idle }
        }
    }

    private var isChecking: Bool {
        if case .checking = state { return true }
        return false
    }

    private func comparison(for release: BatSignRelease) -> String {
        guard let installed = BatSignVersion(installedVersion) else {
            return "The installed version cannot be compared numerically. Review the release page manually."
        }
        if release.version > installed {
            return ignoredTag == release.tag ? "A newer version is available. This version is ignored." : "A newer version is available."
        }
        if release.version == installed { return "The installed version matches the latest published stable release." }
        return "The installed version is newer than the latest published stable release."
    }

    private func setIgnoredTag(_ tag: String?) {
        preferences.ignoredTag = tag
        ignoredTag = tag
    }

    @MainActor
    private func check() {
        guard !isChecking else { return }
        state = .checking
        checkTask = Task { @MainActor in
            do {
                let release = try await checker.check()
                guard !Task.isCancelled else { return }
                state = release.map(CheckState.loaded) ?? .empty
            } catch {
                guard !Task.isCancelled else { return }
                if let error = error as? URLError, error.code == .notConnectedToInternet {
                    state = .failed("You appear to be offline. GitHub could not be reached.")
                } else {
                    state = .failed(error.localizedDescription)
                }
            }
        }
    }

    private enum CheckState {
        case idle, checking, empty
        case loaded(BatSignRelease)
        case failed(String)
    }
}
