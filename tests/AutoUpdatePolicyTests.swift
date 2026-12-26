import Foundation

private var checks = 0
func expect(_ actual: Bool, _ expected: Bool, _ label: String) {
    checks += 1
    guard actual == expected else { fatalError("FAIL: \(label): got \(actual), expected \(expected)") }
}

func policy(satisfied: Bool = true, wifi: Bool = true, wifiOnly: Bool = true,
            nightOnly: Bool = false, hour: Int = 12) -> AutoUpdatePolicy {
    AutoUpdatePolicy(networkSatisfied: satisfied, usesWiFi: wifi,
                     wifiOnly: wifiOnly, nightOnly: nightOnly, hour: hour)
}

expect(policy(satisfied: false).allowsAutomaticWork, false, "unknown or unsatisfied Wi-Fi path fails closed")
expect(policy(wifi: false).allowsAutomaticWork, false, "cheap cellular or ethernet is not Wi-Fi")
expect(policy().allowsAutomaticWork, true, "satisfied Wi-Fi allows automation")
expect(policy(wifi: false, wifiOnly: false).allowsAutomaticWork, true, "non-Wi-Fi permitted when preference is off")
expect(policy(satisfied: false, wifiOnly: false).allowsAutomaticWork, false, "offline automatic work is deferred even without Wi-Fi preference")
for hour in 0..<24 {
    expect(policy(nightOnly: true, hour: hour).allowsAutomaticWork,
           [0, 1, 2, 3, 4, 5, 22, 23].contains(hour), "night boundary hour \(hour)")
}
expect(policy(nightOnly: true, hour: 12).allowsCheck(automatic: false), true, "manual daytime refresh remains available")
expect(policy(satisfied: false).allowsCheck(automatic: false), true, "manual offline refresh attempts real fetch and reports its result")
expect(policy(nightOnly: true, hour: 12).allowsCheck(automatic: true), false, "timer and BG refresh honor night gate")
expect(policy(satisfied: false).allowsCheck(automatic: true), false, "automatic refresh honors network gate")
// Re-evaluate the same policy at the side-effect boundary, not a cached decision before await.
expect(policy(nightOnly: true, hour: 22).allowsCheck(automatic: false), true, "manual fetch may start at night")
expect(policy(nightOnly: true, hour: 6).allowsAutomaticWork, false, "crossing 06:00 prevents automatic download and renewal")
expect(policy(satisfied: false).allowsAutomaticWork, false, "network loss after fetch prevents automatic side effects")
print("PASS: \(checks) AutoUpdatePolicy assertions")
