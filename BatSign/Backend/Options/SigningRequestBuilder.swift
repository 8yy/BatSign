//
//  SigningRequestBuilder.swift
//  BatSign
//
//  Created by samara on 14.10.2026.
//

import Foundation

// MARK: - SigningPackageContext

/// Everything about the package being signed that is *not* an option: the app
/// itself and the certificate that will sign it.
struct SigningPackageContext {
	let app: any AppInfoPresentable
	let certificate: CertificatePair?

	init(app: any AppInfoPresentable, certificate: CertificatePair? = nil) {
		self.app = app
		self.certificate = certificate
	}
}

// MARK: - SigningReplacement

/// One replacement that was actually applied, in the order it was applied.
///
/// Kept as a record rather than the raw lookup tables because the tables say
/// what *could* replace something and this says what *did* — which is what an
/// audit of a signed package has to answer.
struct SigningReplacement: Equatable {
	enum Source: String, Equatable, Sendable {
		/// `identifier.<ppqString>` appended to the bundle identifier.
		case ppqProtection
		/// Matched an entry of `identifiers`.
		case identifierMap
		/// Matched an entry of `displayNames`.
		case displayNameMap
	}

	let from: String
	let to: String
	let source: Source
}

// MARK: - SigningRemovals

/// The two removal lists, carried as one value so downstream code asks for
/// "what gets removed" once instead of pulling two arrays apart.
struct SigningRemovals: Equatable {
	/// App files to delete (i.e. `Frameworks/CydiaSubstrate.framework`).
	let files: [String]
	/// Mach-o load paths to strip (i.e. `@executable_path/demo1.dylib`).
	let loadPaths: [String]
}

// MARK: - ResolvedInjectionFile

/// One entry of `options.injectionFiles`, with the effective injection
/// settings already applied to it.
///
/// Mirrors the precedence `TweakHandler` uses at inject time: a per-file
/// configuration only wins when it opted into `useCustomSettings`, and its
/// own path/folder fields fall back to `@executable_path` / `/Frameworks/`
/// the same way. Files nested *inside* an extracted package are resolved by
/// `TweakHandler` during extraction — their package-root configuration does
/// not exist until then — so this covers the top-level selections, which is
/// everything that lives in `options.injectionFiles`.
struct ResolvedInjectionFile: Equatable {
	let url: URL
	let kind: TweakFileKind
	/// The stored per-file override, nil when global settings apply.
	let configuration: TweakInjectionConfiguration?
	let injectPath: SigningOptions.InjectPath
	let injectFolder: SigningOptions.InjectFolder
	let injectIntoExtensions: Bool
}

// MARK: - SigningRequest

/// An immutable snapshot of one signing run: the package, the options *after*
/// identifier and name resolution, the certificate, and the resolved lists.
///
/// Built once, handed to the signing pipeline. Nothing downstream re-reads
/// the shared options or the live app — a mutation during signing changes
/// nothing about a request that was already accepted.
struct SigningRequest {
	let package: SigningPackageContext
	/// The snapshot the replacements were applied to. Pass this — not the
	/// shared options — to `BSCore.signPackageFile`.
	let options: SigningOptions
	let resolvedAppIdentifier: String?
	let resolvedAppName: String?
	/// Applied identifier replacements, in application order.
	let identifierReplacements: [SigningReplacement]
	/// Applied display-name replacements, in application order.
	let displayNameReplacements: [SigningReplacement]
	let injectionFiles: [ResolvedInjectionFile]
	let removals: SigningRemovals
	let certificate: CertificatePair?
}

// MARK: - SigningRequestBuilder

/// Turns (app, options, certificate) into a `SigningRequest`.
///
/// This is the extracted body of `SigningView.onAppear`'s PPQ/identifier/name
/// resolution, kept order for order: PPQ appends `.<ppqString>` to the app's
/// identifier when protection is on, the identifier map is checked next and
/// *overwrites* it, then the display-name map — with `app.identifier` and
/// `app.name` as the lookup keys throughout, exactly as the view does it.
///
/// The one behavioral difference is deliberate: the view read the PPQ flags
/// from the shared `OptionsManager` while reading the maps from its local
/// copy. This builder reads everything from the single snapshot it is handed,
/// so the result cannot depend on which store a flag came from.
enum SigningRequestBuilder {

	static func resolve(
		context: SigningPackageContext,
		options: SigningOptions
	) -> SigningRequest {
		var resolved = options
		var identifierReplacements: [SigningReplacement] = []
		var displayNameReplacements: [SigningReplacement] = []

		if
			resolved.ppqProtection,
			let base = context.app.identifier,
			let certificate = context.certificate,
			certificate.ppQCheck
		{
			let replacement = "\(base).\(resolved.ppqString)"
			identifierReplacements.append(
				SigningReplacement(from: base, to: replacement, source: .ppqProtection)
			)
			resolved.appIdentifier = replacement
		}

		if let base = context.app.identifier, let replacement = resolved.identifiers[base] {
			identifierReplacements.append(
				SigningReplacement(from: base, to: replacement, source: .identifierMap)
			)
			resolved.appIdentifier = replacement
		}

		if let base = context.app.name, let replacement = resolved.displayNames[base] {
			displayNameReplacements.append(
				SigningReplacement(from: base, to: replacement, source: .displayNameMap)
			)
			resolved.appName = replacement
		}

		let injectionFiles = _resolvedInjectionFiles(in: resolved)
		let removals = SigningRemovals(files: resolved.removeFiles, loadPaths: resolved.disInjectionFiles)

		return SigningRequest(
			package: context,
			options: resolved,
			resolvedAppIdentifier: resolved.appIdentifier,
			resolvedAppName: resolved.appName,
			identifierReplacements: identifierReplacements,
			displayNameReplacements: displayNameReplacements,
			injectionFiles: injectionFiles,
			removals: removals,
			certificate: context.certificate
		)
	}

	/// Same shape `BSCore.signPackageFile` takes, for callers that already
	/// hold the pieces instead of a context.
	static func resolve(
		app: any AppInfoPresentable,
		options: SigningOptions,
		certificate: CertificatePair?
	) -> SigningRequest {
		resolve(context: SigningPackageContext(app: app, certificate: certificate), options: options)
	}

	/// File-level configuration lookup, keyed exactly as `TweakHandler`
	/// keys it: `url.standardizedFileURL.absoluteString`.
	private static func _resolvedInjectionFiles(in options: SigningOptions) -> [ResolvedInjectionFile] {
		options.injectionFiles.map { url in
			let configuration = options.injectionFileConfigurations?[url.standardizedFileURL.absoluteString]
			let usesFileSettings = configuration?.useCustomSettings == true
			return ResolvedInjectionFile(
				url: url,
				kind: TweakFileKind(fileExtension: url.pathExtension),
				configuration: configuration,
				injectPath: usesFileSettings ? (configuration?.injectPath ?? .executable_path) : options.injectPath,
				injectFolder: usesFileSettings ? (configuration?.injectFolder ?? .frameworks) : options.injectFolder,
				injectIntoExtensions: usesFileSettings
					? (configuration?.injectIntoExtensions ?? false)
					: options.injectIntoExtensions
			)
		}
	}
}
