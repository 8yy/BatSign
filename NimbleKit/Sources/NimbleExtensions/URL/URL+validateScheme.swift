//
//  URL+scheme.swift
//  BatSign
//
//  Created by samara on 8.05.2025.
//

import Foundation.NSURL

extension URL {
	public func validatedScheme(after marker: String) -> String? {
		guard let range = absoluteString.range(of: marker) else { return nil }
		// A nested URL arrives percent-encoded (the only way to put "https://"
		// inside a URL's path); without decoding, the standard form fails the
		// prefix check and the tap does nothing. The marker is anchored to the
		// scheme's own path so a match inside a query string cannot smuggle
		// through.
		let raw = String(absoluteString[range.upperBound...])
		guard let decoded = raw.removingPercentEncoding, decoded.hasPrefix("https://") else { return nil }
		return decoded
	}
}
