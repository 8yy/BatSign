import SwiftUI
import CoreData
import AltSourceKit
import NimbleViews
import UniformTypeIdentifiers

/// One navigation context for Apps and Library. Section choices remain
/// available in the toolbar, including when the search field is not active.
struct BSAppsHubView: View {
    @ObservedObject private var tabSelection = BSTabSelection.shared
    @State private var navigationPath = NavigationPath()
    @State private var handledLibraryNavigationRequest: UUID?
    @State private var query = ""
    @State private var isImportingIPA = false

    var body: some View {
        NavigationStack(path: $navigationPath) {
            VStack(spacing: 0) {
                Group {
                    switch tabSelection.appsDestination {
                    case .apps:
                        // Keep this view's identity stable as the query changes.
                        BSAppsView(embeddedQuery: query, embeddedSort: "newest")
                    case .library:
                        LibraryView(embeddedInAppsHub: true)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(BSStoreGround())
            .tint(Color.primary)
            .navigationTitle(tabSelection.appsDestination.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .modifier(BSAppsHubSearch(query: $query))
            .onChange(of: tabSelection.libraryNavigationRequest) { _ in
                applyLibraryNavigationRequest()
            }
            .onAppear {
                applyLibraryNavigationRequest()
            }
            .navigationDestination(for: BSAppItem.self) { item in
                SourceAppsDetailView(sourceURL: item.sourceURL, source: item.source, app: item.app)
            }
            .toolbar {
                if tabSelection.appsDestination == .apps {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            isImportingIPA = true
                        } label: {
                            Image(systemName: "arrow.down")
                                .font(.system(size: 20, weight: .medium))
                                .foregroundStyle(BS.onSurface)
                                .frame(width: BS.controlHeight, height: BS.controlHeight)
                                .contentShape(Circle())
                        }
                        .accessibilityLabel("Import IPA")
                        .accessibilityHint("Choose an app package from Files to import and sign it.")
                        .tint(BS.onSurface)
                    }
                }
            }
            .sheet(isPresented: $isImportingIPA, onDismiss: {
                tabSelection.isImportFilePickerPresented = false
            }) {
                FileImporterRepresentableView(
                    // Providers may report IPA archives as generic ZIP or data.
                    // receive() validates the signature before importing them.
                    allowedContentTypes: [.ipa, .tipa, .zip, .archive, .data],
                    allowsMultipleSelection: false
                ) { urls in
                    // Keep security-scoped admission in the document callback,
                    // but release the chooser presenter only after dismissal.
                    for url in urls {
                        _ = ExternalIPAImport.shared.receive(url)
                    }
                    isImportingIPA = false
                }
                .ignoresSafeArea()
                .onAppear { tabSelection.isImportFilePickerPresented = true }
            }
            .animation(.snappy(duration: 0.2), value: tabSelection.appsDestination)
            .toolbar(.visible, for: .navigationBar)
        }
    }

    private func applyLibraryNavigationRequest() {
        guard handledLibraryNavigationRequest != tabSelection.libraryNavigationRequest else { return }
        handledLibraryNavigationRequest = tabSelection.libraryNavigationRequest
        navigationPath = NavigationPath()
    }
}

/// Library supplies its own explicitly local search. The hub's catalog query is
/// retained while visiting Library and restored on return to Apps.
private struct BSAppsHubSearch: ViewModifier {
    @Binding var query: String
    @ObservedObject private var tabSelection = BSTabSelection.shared

    @ViewBuilder
    func body(content: Content) -> some View {
        if tabSelection.appsDestination == .library {
            content
        } else {
            content.searchable(
                text: $query,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: Text("Search all sources: apps, developers")
            )
        }
    }
}
