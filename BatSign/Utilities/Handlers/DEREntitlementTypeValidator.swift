import CoreFoundation
import Foundation

/// Rejects plist values that the engine.s DER entitlement encoder cannot
/// represent without assertions or lossy conversion. This is deliberately kept
/// separate from the signing handler so the type contract can be tested without
/// loading certificates, the engine module, or invoking the native sealer.
enum DEREntitlementTypeValidator {
	static func supports(_ value: Any) -> Bool {
		if let dictionary = value as? [String: Any] {
			return dictionary.allSatisfy { key, nested in
				!key.isEmpty && supports(nested)
			}
		}
		if let array = value as? [Any] {
			return array.allSatisfy(supports)
		}
		if let number = value as? NSNumber {
			// CFBoolean is bridged through NSNumber; handle it before checking
			// numeric encodings so valid plist booleans remain supported.
			if CFGetTypeID(number) == CFBooleanGetTypeID() { return true }
			let type = String(cString: number.objCType)
			guard type != "d" && type != "f" else { return false }
			// The native plist reader decodes binary plist integer bytes as an
			// unsigned value, then casts to int64_t before DER encoding. Negative
			// plist integers therefore become large unsigned values and would be
			// encoded with the wrong sign. Accept only non-negative values fitting
			// the native uint64 -> int64 representation.
			guard let integer = UInt64(number.stringValue) else { return false }
			return integer <= UInt64(Int64.max)
		}
		if value is String || value is NSString { return true }
		return false
	}
}
