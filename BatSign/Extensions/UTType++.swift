//
//  UTType+ipa.swift
//  BatSign
//
//  Created by samara on 11.04.2025.
//

import UniformTypeIdentifiers

	extension UTType {
	static var dylib: UTType = .init(filenameExtension: "dylib", conformingTo: .data) ?? .data
	static var deb: UTType = .init(filenameExtension: "deb", conformingTo: .data) ?? .data
	static var framework: UTType = .init(filenameExtension: "framework", conformingTo: .directory) ?? .directory
	static var tweakBundle: UTType = .init(filenameExtension: "bundle", conformingTo: .directory) ?? .directory
	static var appExtension: UTType = .init(filenameExtension: "appex", conformingTo: .directory) ?? .directory
	// These packages are ZIP archives. Explicit conformance makes Files
	// providers that advertise generic archive/data types compatible with the
	// app's importer filter; content validation still happens after selection.
	static var ipa: UTType = .init("app.batsign.ios.ipa") ?? .init(filenameExtension: "ipa", conformingTo: .archive) ?? .archive
	static var tipa: UTType = .init("app.batsign.ios.tipa") ?? .init(filenameExtension: "tipa", conformingTo: .archive) ?? .archive
	static var entitlements: UTType = .init(filenameExtension: "entitlements", conformingTo: .data)!
	static var p12: UTType = .init(filenameExtension: "p12", conformingTo: .data)!
	static var mobileProvision: UTType = .init(filenameExtension: "mobileprovision", conformingTo: .data)!
}
