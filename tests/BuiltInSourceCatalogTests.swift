import Foundation

@main
struct BuiltInSourceCatalogTests {
    static func main() {
        let suite = "BuiltInSourceCatalogTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let catalog = BuiltInSourceCatalog.self
        let inventory = catalog.definitions
        precondition(inventory.count == 11, "All eleven existing Hub sources must be onboarded")
        precondition(Set(inventory.map(\.id)).count == 11, "Inventory must be unique")
        precondition(catalog.missingSources(existingURLs: [], existingIdentifiers: [], defaults: defaults).count == 11)
        let official = inventory[0]
        let variant = official.urlString + "/"
        precondition(catalog.definition(for: variant)?.id == official.id, "Trailing slash variants identify the same subscription")
        precondition(catalog.missingSources(existingURLs: [variant], existingIdentifiers: [], defaults: defaults).count == 10, "Existing URL wins even when repository identifier differs")
        precondition(catalog.missingSources(existingURLs: [], existingIdentifiers: [official.id], defaults: defaults).count == 10)
        catalog.setOptedOut(true, urlString: variant, defaults: defaults)
        let reopened = UserDefaults(suiteName: suite)!
        precondition(catalog.isOptedOut(official.urlString, defaults: reopened), "Removal must persist across launches")
        precondition(catalog.missingSources(existingURLs: [], existingIdentifiers: [], defaults: reopened).count == 10)
        catalog.setOptedOut(true, urlString: "https://custom.example/feed", defaults: defaults)
        precondition(!catalog.isOptedOut("https://custom.example/feed", defaults: defaults), "Custom sources are not onboarding inventory")
        catalog.setOptedOut(false, urlString: official.urlString, defaults: defaults)
        precondition(catalog.missingSources(existingURLs: [], existingIdentifiers: [], defaults: defaults).count == 11, "Explicit re-add restores automatic onboarding")
        precondition(catalog.missingSources(existingURLs: Set(inventory.map(\.urlString)), existingIdentifiers: [], defaults: defaults).isEmpty, "Repeated launch must not duplicate sources")
        print("PASS: eleven-source inventory, URL identity, idempotence, persistent opt-outs, explicit restoration, custom preservation")
    }
}
