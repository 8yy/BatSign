//
//  Bundle+versions.swift
//  Loader
//
//  Created by samara on 18.03.2025.
//

import Foundation.NSBundle

extension Bundle {
	/// Get the name of the app
	public var name: String {
		if
			let displayName = object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
			!displayName.isEmpty
		{
			return displayName
		}
		if
			let name = object(forInfoDictionaryKey: "CFBundleName") as? String,
			!name.isEmpty
		{
			return name
		}
		return object(forInfoDictionaryKey: "CFBundleExecutable") as? String ?? ""
	}
	
	/// Get the executable name of the app
	public var exec: String {
		if let raw = infoDictionary?["CFBundleExecutable"] as? String, !raw.isEmpty,
		   URL(fileURLWithPath: raw).lastPathComponent == raw,
		   FileManager.default.fileExists(atPath: bundleURL.appendingPathComponent(raw).path) {
			return raw
		}
		return executableURL?.lastPathComponent ?? ""
	}
	
	/// Get the "short" version of the app
	public var version: String {
		if let version = object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
			return version
		}
		
		return object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
	}
	
	/// Get the icon of the app
	public var iconFileName: String? {
		if
			let icons = infoDictionary?["CFBundleIcons"] as? [String: Any],
			let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
			let files = primary["CFBundleIconFiles"] as? [String],
			let name = files.last
		{
			return name
		}
		
		if
			let iPadIcons = infoDictionary?["CFBundleIcons~ipad"] as? [String: Any],
			let primary = iPadIcons["CFBundlePrimaryIcon"] as? [String: Any],
			let files = primary["CFBundleIconFiles"] as? [String],
			let name = files.last
		{
			return name
		}
		
		if
			let iconFiles = infoDictionary?["CFBundleIconFiles"] as? [String],
			let name = iconFiles.last ?? iconFiles.first
		{
			return name
		}
		
		if
			let iPhoneIconFiles = infoDictionary?["CFBundleIconFiles~iphone"] as? [String],
			let name = iPhoneIconFiles.last ?? iPhoneIconFiles.first
		{
			return name
		}
		
		if
			let iPadIconFiles = infoDictionary?["CFBundleIconFiles~ipad"] as? [String],
			let name = iPadIconFiles.last ?? iPadIconFiles.first
		{
			return name
		}
		
		if let iconFile = infoDictionary?["CFBundleIconFile"] as? String {
			return iconFile
		}
		
		return nil
	}
}
