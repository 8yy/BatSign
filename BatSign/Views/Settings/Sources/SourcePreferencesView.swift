import SwiftUI
import CoreData

struct SourcePreferencesView: View {
    @AppStorage("BatSign.sources.keepOffline") private var keepOffline = true
    @AppStorage("BatSign.sources.refreshSeconds") private var refreshSeconds = 900
    @State private var cacheBytes: Int64 = 0
    @State private var confirmClear = false
    @State private var clearingCache = false
    @ObservedObject private var viewModel = SourcesViewModel.shared
    @FetchRequest(sortDescriptors: []) private var sources: FetchedResults<AltSource>

    var body: some View {
        Form {
            Section {
                NavigationLink("Manage Sources") { BSSourcesView(embedded: true) }
            }
            Section {
                Toggle("Keep Sources Offline", isOn: $keepOffline)
                Picker("Refresh", selection: $refreshSeconds) {
                    Text("Every Time").tag(0)
                    Text("Every 15 Minutes").tag(900)
                    Text("Every 30 Minutes").tag(1800)
                    Text("Hourly").tag(3600)
                    Text("Every 6 Hours").tag(21600)
                    Text("Daily").tag(86400)
                    Text("Manually").tag(-1)
                }
                Button(role: .destructive) { confirmClear = true } label: {
                    HStack {
                        Text("Clear Source Cache")
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: cacheBytes, countStyle: .file))
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(clearingCache)
                .confirmationDialog("Clear the saved source catalogs?", isPresented: $confirmClear, titleVisibility: .visible) {
                    Button("Clear Source Cache", role: .destructive) {
                        clearSavedCatalogs()
                    }
                }
            } header: {
                Text("Offline Catalog")
            } footer: {
                Text("Cached catalogs remain available offline. Clearing removes saved catalogs from disk. Sources, currently visible catalogs, downloaded apps, and signing certificates remain available.")
            }
            if sources.contains(where: { viewModel.feedErrors[$0.sourceURL?.absoluteString ?? ""] != nil }) {
                Section("Source Refresh") {
                    ForEach(sources) { source in
                        if let key = source.sourceURL?.absoluteString, viewModel.feedErrors[key] != nil {
                            Button {
                                Task { await viewModel.retrySource(source) }
                            } label: {
                                Label("Retry \(source.name ?? "Source")", systemImage: "arrow.clockwise")
                            }
                            .disabled(viewModel.pendingURLs.contains(key))
                        }
                    }
                }
            }
        }
        .navigationTitle("Sources")
        .task { cacheBytes = await SourceFeedLoader.shared.cacheSize() }
        .onChange(of: keepOffline) { enabled in
            if !enabled { clearSavedCatalogs() }
        }
    }

    private func clearSavedCatalogs() {
        guard !clearingCache else { return }
        clearingCache = true
        Task { @MainActor in
            await SourceFeedLoader.shared.clearCache()
            cacheBytes = await SourceFeedLoader.shared.cacheSize()
            clearingCache = false
        }
    }
}
