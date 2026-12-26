import Foundation

/// Behavior tests for the same public type predicate used by the native sealer
/// before it enters the native DER entitlement encoder.
@main
struct EntitlementDERTypeTests {
    static func main() throws {
        try expectAllowed([String: Any]())
        try expectAllowed([
            "application-identifier": "com.example.demo",
            "get-task-allow": true,
            "aps-environment": "development",
            "nested": ["enabled": false, "count": 7, "names": ["one", "two"]]
        ])
        try expectAllowed(["integer": NSNumber(value: Int64.max), "zero": 0])
        try expectAllowed(["maximum": NSNumber(value: Int64.max)])
        try expectAllowed(["one": 1, "nested-zero": ["value": NSNumber(value: UInt64(0))]])

        try expectRejected(1.25, "top-level floating point")
        try expectRejected(["number": 1.25], "dictionary floating point")
        try expectRejected(["nested": ["number": 2.0]], "deeply nested floating point")
        try expectRejected(["date": Date(timeIntervalSince1970: 1)], "dictionary date")
        try expectRejected(["data": Data([0x01])], "dictionary data")
        try expectRejected(["nested": ["date": Date(timeIntervalSince1970: 1)]], "nested date")
        try expectRejected(["nested": ["data": Data([0x01])]], "nested data")
        try expectRejected(["array": [true, Data([0x01])]], "unsupported value inside array")
        try expectRejected(["": "empty entitlement key"], "empty dictionary key")
        try expectRejected(["negative-overflow": NSNumber(value: UInt64.max)], "unsigned integer outside signed 64-bit range")
        try expectRejected(["nested-overflow": ["value": NSNumber(value: UInt64.max - 1)]], "nested unsigned integer outside signed 64-bit range")
        try expectRejected(-1, "top-level negative integer unsupported by native plist reader")
        try expectRejected(["negative": -1], "dictionary negative integer unsupported by native plist reader")
        try expectRejected(["nested-negative": ["array": [0, -1]]], "nested negative integer unsupported by native plist reader")
        try expectRejected(NSNumber(value: Int64.min), "minimum signed integer unsupported by native plist reader")
        try expectRejected(["null": NSNull()], "null object")

        // Foundation bridges CFBoolean through NSNumber. Check true/false
        // explicitly so that future refactoring does not reject valid plist
        // booleans or mistake them for floating-point numbers.
        try expectAllowed(["yes": NSNumber(value: true), "no": NSNumber(value: false)])

        print("PASS: supported entitlement DER types and nested unsupported plist values")
    }

    private static func expectAllowed(_ value: Any, _ label: String = "supported value") throws {
        guard DEREntitlementTypeValidator.supports(value) else {
            throw Failure(description: "rejected valid entitlement types: \(label)")
        }
    }

    private static func expectRejected(_ value: Any, _ label: String) throws {
        guard !DEREntitlementTypeValidator.supports(value) else {
            throw Failure(description: "accepted unsupported entitlement type: \(label)")
        }
    }

    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }
}
