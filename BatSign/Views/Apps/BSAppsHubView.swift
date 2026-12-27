import SwiftUI
import UIKit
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
            .background {
                BSAppsNativeSearchAppearance()
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// Styles only the search controller installed by the Apps hub's `.searchable`.
/// SwiftUI retains the query binding, delegates, cancel action and focus handling.
private struct BSAppsNativeSearchAppearance: UIViewControllerRepresentable {
    @AppStorage("BatSign.userTintColor") private var tintHex = BS.defaultTintHex

    func makeUIViewController(context: Context) -> BSAppsSearchAppearanceController {
        let controller = BSAppsSearchAppearanceController()
        controller.tintHex = tintHex
        return controller
    }

    func updateUIViewController(_ controller: BSAppsSearchAppearanceController, context: Context) {
        controller.tintHex = tintHex
        controller.applyAppearance()
    }
}

private final class BSAppsSearchAppearanceController: UIViewController {
    var tintHex = BS.defaultTintHex
    private var isApplyingAppearance = false
    private weak var searchOwner: UIViewController?
    private weak var styledSearchBar: UISearchBar?
    private var iconTint: UIColor?

    override func loadView() {
        view = UIView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        view.accessibilityElementsHidden = true
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        applyAppearance()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyAppearance()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyAppearance()
    }

    func applyAppearance() {
        guard !isApplyingAppearance, viewIfLoaded?.window != nil else { return }
        // Only inspect this representable's containment ancestors. Never traverse
        // global windows, replace the search controller, or poll asynchronously.
        var searchBar = searchOwner?.navigationItem.searchController?.searchBar
        if searchBar == nil {
            var ancestor = parent
            var remainingAncestors = 16
            while let controller = ancestor,
                  !(controller is UINavigationController), remainingAncestors > 0 {
                if let searchController = controller.navigationItem.searchController {
                    searchOwner = controller
                    searchBar = searchController.searchBar
                    break
                }
                ancestor = controller.parent
                remainingAncestors -= 1
            }
        }
        guard let searchBar else { return }
        isApplyingAppearance = true
        defer { isApplyingAppearance = false }

        let field = searchBar.searchTextField
        let traits = field.traitCollection
        let primary = UIColor(BS.primary).resolvedColor(with: traits)
        let tertiary = UIColor(BS.tertiary).resolvedColor(with: traits)
        let accent = BS.accentTextUIColor(for: tintHex).resolvedColor(with: traits)
        let fill = UIColor(BS.cardFill).resolvedColor(with: traits)
        let boundary = UIColor(BS.controlStroke).resolvedColor(with: traits)

        // Guard writes: UIKit styling may invalidate layout. Repeated layout
        // callbacks must settle rather than perpetually scheduling more work.
        if field.textColor != primary { field.textColor = primary }
        if field.tintColor != accent { field.tintColor = accent }
        if searchBar.tintColor != accent { searchBar.tintColor = accent }
        if field.backgroundColor != fill { field.backgroundColor = fill }
        if let original = field.attributedPlaceholder {
            let placeholder = NSMutableAttributedString(attributedString: original)
            placeholder.addAttribute(.foregroundColor, value: tertiary,
                                     range: NSRange(location: 0, length: placeholder.length))
            if !original.isEqual(to: placeholder) { field.attributedPlaceholder = placeholder }
        } else if let text = field.placeholder {
            field.attributedPlaceholder = NSAttributedString(
                string: text, attributes: [.foregroundColor: tertiary]
            )
        }
        if field.layer.borderColor != boundary.cgColor { field.layer.borderColor = boundary.cgColor }
        if field.layer.borderWidth != 1 { field.layer.borderWidth = 1 }
        if field.layer.cornerRadius != 10 { field.layer.cornerRadius = 10 }

        // Public UISearchBar image APIs preserve native hit targets and actions.
        // Original rendering prevents UIKit's low-contrast placeholder tint from
        // overriding the semantic icon color. Do not replace the field or labels.
        if styledSearchBar !== searchBar || iconTint != tertiary {
            for (icon, symbol) in [(UISearchBar.Icon.search, "magnifyingglass"), (.clear, "xmark.circle.fill")] {
                let image = UIImage(systemName: symbol)?.withTintColor(tertiary, renderingMode: .alwaysOriginal)
                searchBar.setImage(image, for: icon, state: .normal)
            }
            styledSearchBar = searchBar
            iconTint = tertiary
        }
    }
}
