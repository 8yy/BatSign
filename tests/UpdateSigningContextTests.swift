import Foundation

var checks = 0
func expect(_ value: Bool, _ label: String) {
    checks += 1
    precondition(value, label)
}
var originalOptions = Options()
originalOptions.appIdentifier = "unrelated.global.override"
originalOptions.ppqProtection = true
originalOptions.identifiers = ["source.id": "wrong.id"]
originalOptions.appName = "Retained name"
let context = UpdateSigningContext(targetUUID: "target", certificateUUID: "cert", effectiveIdentifier: "signed.id", options: originalOptions)
originalOptions.appName = "Changed later"
expect(context.signingOptions.appName == "Retained name", "options remain a snapshot when defaults change")
func allows(_ uuid: String? = "target", _ cert: String? = "cert", _ identifier: String? = "signed.id", _ healthy: Bool = true) -> Bool {
    context.matches(targetUUID: uuid, certificateUUID: cert, effectiveIdentifier: identifier, certificateHealthy: healthy)
}
expect(allows(), "exact target/certificate/identity accepted")
expect(!allows(nil), "deleted target refused")
expect(!allows("other"), "different target refused")
expect(!allows("target", nil), "missing certificate refused")
expect(!allows("target", "replacement"), "replacement/default certificate refused")
expect(!allows("target", "cert", "changed.id"), "changed effective identifier refused")
expect(!allows("target", "cert", "signed.id", false), "expired/revoked certificate refused")
expect(context.signingOptions.appIdentifier == "signed.id", "effective target identifier overrides global override")
expect(context.signingOptions.signingOption == .default, "update uses target certificate signing")
expect(!context.signingOptions.ppqProtection && context.signingOptions.identifiers.isEmpty, "identity cannot be remapped by PPQ or global map")
let roundTrip = try JSONDecoder().decode(UpdateSigningContext.self, from: JSONEncoder().encode(context))
expect(roundTrip == context, "context snapshot is value stable")
print("PASS: \(checks) update signing context assertions")
