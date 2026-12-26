//
//  DylibHandler.swift
//  BatSign
//
//  Created by samara on 8/17/24.
//  Copyright (c) 2024 Samara M (khcrysalis)
//

import Foundation
import BatSignEngineKit
import OSLog

class TweakHandler {
	private struct InjectedDylib {
		let name: String
		let injectPath: Options.InjectPath
		let injectFolder: Options.InjectFolder
		let injectIntoExtensions: Bool
		let extensionTargetBundleIdentifiers: [String]?
	}
	private struct InjectedFramework {
		let url: URL
		let injectPath: Options.InjectPath
		let injectIntoExtensions: Bool
		let extensionTargetBundleIdentifiers: [String]?
	}
	private struct PackageConfigurationRoot {
		let url: URL
		let configuration: TweakInjectionConfiguration
	}

	private let _fileManager = FileManager.default
	private var _urlsToInject: [URL] = []
	private var _directoriesToCheck: [URL] = []
	private var _injectedDylibNames: [InjectedDylib] = []
	private var _injectedFrameworks: [InjectedFramework] = []
	private var _injectedDylibLoadPaths = Set<String>()
	private var _packageConfigurationRoots: [PackageConfigurationRoot] = []

	private let _app: URL
	private var _options: Options
	private var _urls: [URL]

	init(
		app: URL,
		options: Options = OptionsManager.shared.options
	) {
		self._app = app
		self._options = options
		self._urls = options.injectionFiles
	}

	private func _configuration(for url: URL) -> TweakInjectionConfiguration? {
		let key = url.standardizedFileURL.absoluteString
		if let exact = _options.injectionFileConfigurations?[key] { return exact }
		let path = url.standardizedFileURL.path
		return _packageConfigurationRoots.last(where: { path.hasPrefix($0.url.standardizedFileURL.path + "/") })?.configuration
	}

	private func _injectPath(for configuration: TweakInjectionConfiguration?) -> Options.InjectPath {
		guard let configuration, configuration.useCustomSettings else { return _options.injectPath }
		return configuration.injectPath ?? .executable_path
	}

	private func _injectFolder(for configuration: TweakInjectionConfiguration?) -> Options.InjectFolder {
		guard let configuration, configuration.useCustomSettings else { return _options.injectFolder }
		return configuration.injectFolder ?? .frameworks
	}

	private func _injectsIntoExtensions(_ configuration: TweakInjectionConfiguration?) -> Bool {
		guard let configuration, configuration.useCustomSettings else { return _options.injectIntoExtensions }
		return configuration.injectIntoExtensions
	}
	
	private func _checkEllekit() async throws {
		let frameworksPath = _app.appendingPathComponent("Frameworks").appendingPathComponent("CydiaSubstrate.framework")

		func addEllekit() async throws {
			guard let ellekitURL = Bundle.main.url(forResource: "ellekit", withExtension: "deb") else {
				throw TweakHandlerError.missingFile("embedded ellekit.deb")
			}
			// Avoid injecting the same package twice if an earlier pass already added it.
			if !_urls.contains(where: { $0.standardizedFileURL == ellekitURL.standardizedFileURL }) {
				self._urls.insert(ellekitURL, at: 0)
			}
			
			try _fileManager.createDirectoryIfNeeded(at: _app.appendingPathComponent("Frameworks"))
		}
		// we should check if CydiaSubstrate.framework exists, if it doesn't
		// just add ellekit
		// experiment_replaceSubstrateWithEllekit:
		// 	for this version, we need to replace CydiaSubstrate.framework with
		//	our own version containing ElleKit
		// other:
		// 	just return if it exists, should work fine
		if _fileManager.fileExists(atPath: frameworksPath.path) {
			if _options.experiment_replaceSubstrateWithEllekit {
				Logger.misc.info("Attempting to replace Substrate with ElleKit")
				try await addEllekit()
				// Only remove the existing framework after confirming that the
				// replacement package is available to unpack.
				try _fileManager.removeFileIfNeeded(at: frameworksPath)
			} else {
				return
			}
		} else {
			guard !_urls.isEmpty else { return }
			try await addEllekit()
		}
	}

	public func getInputFiles() async throws {
		Logger.misc.info("Attempting to inject")
		
		if !_options.experiment_replaceSubstrateWithEllekit {
			guard !_urls.isEmpty else { return }
		}

		try await _checkEllekit()

		let baseTmpDir = _fileManager.temporaryDirectory.appendingPathComponent("BatSignTweak_\(UUID().uuidString)")
		try _fileManager.createDirectoryIfNeeded(at: baseTmpDir)
		defer { try? _fileManager.removeItem(at: baseTmpDir) }

			// check for appropriate files, if theres debs
		// it will extract then add a url, if theres no url, i.e.
		// you haven't added a deb, it will skip
		for url in _urls {
			switch url.pathExtension.lowercased() {
			case "dylib":
				try await _handleDylib(at: url)
			case "deb":
				try await _handleDeb(at: url, baseTmpDir: baseTmpDir)
			case "framework":
				let configuration = _configuration(for: url)
				let destinationURL = _app.appendingPathComponent("Frameworks", isDirectory: true)
					.appendingPathComponent(url.lastPathComponent, isDirectory: true)
				try _placeTweakItem(url, at: destinationURL)
				try await _handleDylib(framework: destinationURL, configuration: configuration)
			case "bundle":
				let destinationURL = _app.appendingPathComponent(url.lastPathComponent, isDirectory: true)
				try _placeTweakItem(url, at: destinationURL)
			case "appex":
				try _placeAppExtension(url)
			default:
				throw TweakHandlerError.unsupportedFileExtension(url.pathExtension)
			}
		}
		
		// check contents of data.tar's extracted from debs
		if !_directoriesToCheck.isEmpty {
			try await _handleDirectories(at: _directoriesToCheck)
			if !_urlsToInject.isEmpty {
				try await _handleExtractedDirectoryContents(at: _urlsToInject)
			}
		}

		// Per-file managed settings can independently opt in/out of app-extension injection.
		let extensionDylibs = _injectedDylibNames.filter(\.injectIntoExtensions)
		let extensionFrameworks = _injectedFrameworks.filter(\.injectIntoExtensions)
		if !extensionDylibs.isEmpty || !extensionFrameworks.isEmpty {
			try _injectIntoAllExtensions(dylibNames: extensionDylibs, frameworks: extensionFrameworks)
		}
	}

	/// Copies a component without silently keeping an older same-named bundle.
	/// A stale framework executable can otherwise be injected while the user
	/// expects the newly selected version.
	private func _placeTweakItem(_ source: URL, at destination: URL) throws {
		try _fileManager.createDirectoryIfNeeded(at: destination.deletingLastPathComponent())
		guard !_fileManager.fileExists(atPath: destination.path) else {
			throw TweakHandlerError.destinationAlreadyExists(destination.lastPathComponent)
		}
		try _fileManager.copyItem(at: source, to: destination)
	}

	/// App extensions are nested signed bundles, not dylibs. Place and re-ID the
	/// extension before the signing handler seals the host app's PlugIns folder.
	private func _placeAppExtension(_ source: URL) throws {
		let infoURL = source.appendingPathComponent("Info.plist")
		guard
			let info = NSDictionary(contentsOf: infoURL)?.mutableCopy() as? NSMutableDictionary,
			let oldIdentifier = info["CFBundleIdentifier"] as? String, !oldIdentifier.isEmpty
		else {
			throw TweakHandlerError.missingFile("Info.plist / CFBundleIdentifier in \(source.lastPathComponent)")
		}

		let hostInfoURL = _app.appendingPathComponent("Info.plist")
		let hostIdentifier = _options.appIdentifier
			?? (NSDictionary(contentsOf: hostInfoURL)?["CFBundleIdentifier"] as? String)
		guard let hostIdentifier, !hostIdentifier.isEmpty else {
			throw TweakHandlerError.missingFile("host app CFBundleIdentifier")
		}

		let rawSuffix = oldIdentifier.hasPrefix(hostIdentifier + ".")
			? String(oldIdentifier.dropFirst(hostIdentifier.count + 1))
			: source.deletingPathExtension().lastPathComponent
		let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-")
		let suffix = rawSuffix.unicodeScalars.map { allowed.contains($0) ? String($0) : "-" }.joined()
			.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
		guard !suffix.isEmpty else {
			throw TweakHandlerError.invalidBundleMetadata(source.lastPathComponent)
		}

		let pluginsURL = _app.appendingPathComponent("PlugIns", isDirectory: true)
		try _fileManager.createDirectoryIfNeeded(at: pluginsURL)
		let destinationURL = pluginsURL.appendingPathComponent(source.lastPathComponent, isDirectory: true)
		guard !_fileManager.fileExists(atPath: destinationURL.path) else {
			throw TweakHandlerError.destinationAlreadyExists(destinationURL.lastPathComponent)
		}
		try _fileManager.copyItem(at: source, to: destinationURL)
		let destinationInfoURL = destinationURL.appendingPathComponent("Info.plist")
		defer {
			// If metadata editing fails, don't leave a half-installed extension in
			// the target app. The vault's original bundle is never mutated.
			if !FileManager.default.fileExists(atPath: destinationInfoURL.path) {
				try? _fileManager.removeItem(at: destinationURL)
			}
		}
		guard
			let copiedInfo = NSDictionary(contentsOf: destinationInfoURL)?.mutableCopy() as? NSMutableDictionary
		else {
			try? _fileManager.removeItem(at: destinationURL)
			throw TweakHandlerError.invalidBundleMetadata(source.lastPathComponent)
		}
		copiedInfo["CFBundleIdentifier"] = "\(hostIdentifier).\(suffix)"
		guard copiedInfo.write(to: destinationInfoURL, atomically: true) else {
			try? _fileManager.removeItem(at: destinationURL)
			throw TweakHandlerError.invalidBundleMetadata(source.lastPathComponent)
		}
		Logger.misc.info("Placed app extension \(destinationURL.lastPathComponent) as \(hostIdentifier).\(suffix)")
	}
	
	// finally, handle extracted contents
	private func _handleExtractedDirectoryContents(at urls: [URL]) async throws {
		for url in urls {
			switch url.pathExtension.lowercased() {
			case "dylib":
				try await _handleDylib(at: url)
				case "framework":
						let configuration = _configuration(for: url)
						let destinationURL = _app.appendingPathComponent("Frameworks").appendingPathComponent(url.lastPathComponent)
						if _fileManager.fileExists(atPath: destinationURL.path) {
							guard _injectedFrameworks.contains(where: { $0.url.standardizedFileURL == destinationURL.standardizedFileURL }) else {
								throw TweakHandlerError.destinationAlreadyExists(destinationURL.lastPathComponent)
							}
						} else {
							try _fileManager.moveItem(at: url, to: destinationURL)
						}
						try await _handleDylib(framework: destinationURL, configuration: configuration)
					case "bundle":
						let destinationURL = _app.appendingPathComponent(url.lastPathComponent)
						guard !_fileManager.fileExists(atPath: destinationURL.path) else {
							throw TweakHandlerError.destinationAlreadyExists(destinationURL.lastPathComponent)
						}
						try _fileManager.moveItem(at: url, to: destinationURL)
				case "appex":
					try _placeAppExtension(url)
			default:
				Logger.misc.warning("Unsupported file type: \(url.lastPathComponent), skipping.")
			}
		}
	}
	
	// Inject imported dylib file
	private func _handleDylib(at url: URL) async throws {
		let configuration = _configuration(for: url)
		let injectPath = _injectPath(for: configuration)
		var injectFolder = _injectFolder(for: configuration)
		// We check for "@rpath" and "/Frameworks/", if they're both enabled force
		// the inject folder to be root "/" instead, as the @rpath is already in
		// frameworks
		if injectPath == .rpath && injectFolder == .frameworks {
			injectFolder = .root
		}
		var destinationURL = _app
		if injectFolder == .frameworks {
			destinationURL = destinationURL.appendingPathComponent("Frameworks")
		}
		
		destinationURL = destinationURL.appendingPathComponent(url.lastPathComponent)
		guard let appexe = Bundle(url: _app)?.executableURL else {
			throw TweakHandlerError.missingFile("app executable for \(_app.lastPathComponent)")
		}
		let loadPath = "\(injectPath.rawValue)\(injectFolder.rawValue)\(destinationURL.lastPathComponent)"
		let injectionKey = "\(appexe.path)|\(loadPath)"
		if _fileManager.fileExists(atPath: destinationURL.path) {
			guard _injectedDylibLoadPaths.contains(injectionKey) else {
				throw TweakHandlerError.destinationAlreadyExists(destinationURL.lastPathComponent)
			}
		} else {
			guard _fileManager.fileExists(atPath: url.path) else {
				throw TweakHandlerError.missingFile(url.lastPathComponent)
			}
			// Inputs can be persistent vault files; only mutate the app's copy.
			try _fileManager.createDirectoryIfNeeded(at: destinationURL.deletingLastPathComponent())
			try _fileManager.copyItem(at: url, to: destinationURL)
		}
		
		// change paths because some tweaks hardlink, which is not ideal.
		// this is not a good solution, at most this would work for basic tweaks
		// we recommend you use newer theos to compile, and make sure it works
		// using the ellekit framework
		let changedSubstratePath = BatSignEngine.changeDylibPath(
			appExecutable: destinationURL.path,
			for: "/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate",
			with: "@rpath/CydiaSubstrate.framework/CydiaSubstrate"
		)
		if !changedSubstratePath && BatSignEngine.listDylibs(appExecutable: destinationURL.path).contains("/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate") {
			throw TweakHandlerError.pathRewriteFailed(file: destinationURL.lastPathComponent)
		}
		// Multiple packages can carry the same dylib. Repeating the same load
		// command is invalid noise and can make the loader attempt it twice.
		if !_injectedDylibLoadPaths.contains(injectionKey) {
			guard BatSignEngine.injectDyLib(appExecutable: appexe.path, with: loadPath) else {
				throw TweakHandlerError.injectionFailed(file: destinationURL.lastPathComponent, target: appexe.lastPathComponent)
			}
			_injectedDylibLoadPaths.insert(injectionKey)
		}

			let extensionTargets = configuration?.useCustomSettings == true ? configuration?.extensionTargetBundleIdentifiers : nil
			if !_injectedDylibNames.contains(where: { $0.name == destinationURL.lastPathComponent && $0.injectPath == injectPath && $0.injectFolder == injectFolder && $0.injectIntoExtensions == _injectsIntoExtensions(configuration) && $0.extensionTargetBundleIdentifiers == extensionTargets }) {
			_injectedDylibNames.append(InjectedDylib(
				name: destinationURL.lastPathComponent,
				injectPath: injectPath,
				injectFolder: injectFolder,
				injectIntoExtensions: _injectsIntoExtensions(configuration),
				extensionTargetBundleIdentifiers: configuration?.useCustomSettings == true ? configuration?.extensionTargetBundleIdentifiers : nil
			))
		}
	}
	
	// Inject imported framework dir
	private func _handleDylib(framework: URL, configuration: TweakInjectionConfiguration? = nil) async throws {
		guard
			let fexe = Bundle(url: framework)?.executableURL,
			let appexe = Bundle(url: _app)?.executableURL
		else {
			throw TweakHandlerError.missingFile("framework executable for \(framework.lastPathComponent)")
		}
		
		// change paths because some tweaks hardlink, which is not ideal.
		// this is not a good solution, at most this would work for basic tweaks
		// we recommend you use newer theos to compile, and make sure it works
		// using the ellekit framework
		let changedSubstratePath = BatSignEngine.changeDylibPath(
			appExecutable: fexe.path,
			for: "/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate",
			with: "@rpath/CydiaSubstrate.framework/CydiaSubstrate"
		)
		if !changedSubstratePath && BatSignEngine.listDylibs(appExecutable: fexe.path).contains("/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate") {
			throw TweakHandlerError.pathRewriteFailed(file: framework.lastPathComponent)
		}
		// Framework bundles always live under App/Frameworks, independently of
		// the destination selected for standalone .dylib files.
		let injectPath = _injectPath(for: configuration)
		let frameworkLoadPath = injectPath == .rpath
			? "@rpath/\(framework.lastPathComponent)/\(fexe.lastPathComponent)"
			: "@executable_path/Frameworks/\(framework.lastPathComponent)/\(fexe.lastPathComponent)"
		let injectionKey = "\(appexe.path)|\(frameworkLoadPath)"
		if !_injectedDylibLoadPaths.contains(injectionKey) {
			guard BatSignEngine.injectDyLib(appExecutable: appexe.path, with: frameworkLoadPath) else {
				throw TweakHandlerError.injectionFailed(file: framework.lastPathComponent, target: appexe.lastPathComponent)
			}
			_injectedDylibLoadPaths.insert(injectionKey)
		}
			let extensionTargets = configuration?.useCustomSettings == true ? configuration?.extensionTargetBundleIdentifiers : nil
			if !_injectedFrameworks.contains(where: { $0.url.standardizedFileURL == framework.standardizedFileURL && $0.injectPath == injectPath && $0.injectIntoExtensions == _injectsIntoExtensions(configuration) && $0.extensionTargetBundleIdentifiers == extensionTargets }) {
			_injectedFrameworks.append(InjectedFramework(
				url: framework,
				injectPath: injectPath,
				injectIntoExtensions: _injectsIntoExtensions(configuration),
				extensionTargetBundleIdentifiers: configuration?.useCustomSettings == true ? configuration?.extensionTargetBundleIdentifiers : nil
			))
		}
	}
	
	// Extracy imported deb file
	private func _handleDeb(at url: URL, baseTmpDir: URL) async throws {
		let uniqueSubDir = baseTmpDir.appendingPathComponent(UUID().uuidString)
		try _fileManager.createDirectoryIfNeeded(at: uniqueSubDir)
		if let configuration = _configuration(for: url) {
			_packageConfigurationRoots.append(PackageConfigurationRoot(url: uniqueSubDir, configuration: configuration))
		}
		
		// I don't particularly like this code
		// but it somehow works well enough,
		// do note large lzma's are slow as hell
		
		let handler = try AR(with: url)
		let arFiles = try await handler.extract()
		var memberNames = Set<String>()
		var foundDataArchive = false
		
		for arFile in arFiles {
			guard memberNames.insert(arFile.name).inserted else {
				throw ARError.badArchive("Duplicate member name")
			}
			// an ar member gets to name its own path, and the deb it came out of
			// is untrusted, so the name has to stay inside the subdirectory
			guard !isUnsafeArchiveMember(arFile.name, base: uniqueSubDir) else {
				throw TweakHandlerError.unsafeArchiveMember(arFile.name)
			}
			
			let outputPath = uniqueSubDir.appendingPathComponent(arFile.name)
			try arFile.content.write(to: outputPath)
			
			if arFile.name == "data.tar" {
				var fileToProcess = outputPath
				try extractFile(at: &fileToProcess)
				_directoriesToCheck.append(fileToProcess)
				foundDataArchive = true
			} else if ["data.tar.lzma", "data.tar.gz", "data.tar.xz", "data.tar.bz2"].contains(arFile.name) {
				var fileToProcess = outputPath
				try extractFile(at: &fileToProcess)
				try extractFile(at: &fileToProcess)
				_directoriesToCheck.append(fileToProcess)
				foundDataArchive = true
			} else if arFile.name.hasPrefix("data.tar.") {
				throw TweakHandlerError.unsupportedFileExtension(arFile.name)
			}
		}
		guard foundDataArchive else { throw TweakHandlerError.missingFile("data.tar archive") }
	}
	
	// Read extracted deb file, locate all neccessary contents to copy over to the .app
	private func _handleDirectories(at urls: [URL]) async throws {
		enum DirectoryType: String {
			case frameworks = "Frameworks"
			case dynamicLibraries = "MobileSubstrate/DynamicLibraries"
			case applicationSupport = "Application Support"
		}
		let directoryPaths: [DirectoryType: [String]] = [
			.frameworks: ["Library/Frameworks/", "var/jb/Library/Frameworks/"],
			.dynamicLibraries: ["Library/MobileSubstrate/DynamicLibraries/", "var/jb/Library/MobileSubstrate/DynamicLibraries/"],
			.applicationSupport: ["Library/Application Support/", "var/jb/Library/Application Support/"]
		]
		for baseURL in urls {
			for (directoryType, paths) in directoryPaths {
				for path in paths {
					let directoryURL = baseURL.appendingPathComponent(path)
					guard _fileManager.fileExists(atPath: directoryURL.path) else {
						Logger.misc.warning("Directory does not exist: \(directoryURL.path). Skipping.")
						continue
					}
					switch directoryType {
					case .dynamicLibraries:
						_urlsToInject.append(contentsOf: try await _locateDylibFiles(in: directoryURL))
					case .frameworks:
						_urlsToInject.append(contentsOf: try await _locateFrameworkDirectories(in: directoryURL))
					case .applicationSupport:
						try await _searchForBundles(in: directoryURL)
					}
				}
			}
		}
	}

	// Discovers all .appex bundles in the app's PlugIns and Extensions directories
	private func _discoverAppExtensions() -> [URL] {
		var extensions: [URL] = []
		let plugInsPath = _app.appendingPathComponent("PlugIns")
		let extensionsPath = _app.appendingPathComponent("Extensions")
		for directory in [plugInsPath, extensionsPath] {
			guard _fileManager.fileExists(atPath: directory.path) else { continue }
			do {
				let contents = try _fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
				extensions.append(contentsOf: contents.filter { $0.pathExtension.lowercased() == "appex" && $0.hasDirectoryPath })
			} catch {
				Logger.misc.warning("Failed to enumerate \(directory.path): \(error.localizedDescription)")
			}
		}
		return extensions
	}

	// Injects a dylib into an extension's executable
	private func _injectIntoExtension(extensionURL: URL, dylib: InjectedDylib) throws {
		guard let extensionExecutable = Bundle(url: extensionURL)?.executableURL else {
			throw TweakHandlerError.missingFile("extension executable for \(extensionURL.lastPathComponent)")
		}
		let injectPath: String
		if dylib.injectPath == .rpath {
			injectPath = "@rpath/\(dylib.name)"
		} else if dylib.injectFolder == .frameworks {
			injectPath = "@executable_path/../../Frameworks/\(dylib.name)"
		} else {
			// @executable_path for an .appex resolves to App/PlugIns/X.appex.
			injectPath = "@executable_path/../../\(dylib.name)"
		}
		let injectionKey = "\(extensionExecutable.path)|\(injectPath)"
		if !_injectedDylibLoadPaths.contains(injectionKey) {
			guard BatSignEngine.injectDyLib(appExecutable: extensionExecutable.path, with: injectPath) else {
				throw TweakHandlerError.injectionFailed(file: dylib.name, target: extensionURL.lastPathComponent)
			}
			_injectedDylibLoadPaths.insert(injectionKey)
		}
		Logger.misc.info("Injected \(dylib.name) into extension: \(extensionURL.lastPathComponent)")
	}

	// Injects all dylibs/framework executables into each discovered extension.
	private func _injectIntoAllExtensions(dylibNames: [InjectedDylib], frameworks: [InjectedFramework]) throws {
		let extensions = _discoverAppExtensions()
		let discoveredIdentifiers = Set(extensions.compactMap { Bundle(url: $0)?.bundleIdentifier })
		let requestedIdentifiers = Set((dylibNames.compactMap(\.extensionTargetBundleIdentifiers).flatMap { $0 }) + (frameworks.compactMap(\.extensionTargetBundleIdentifiers).flatMap { $0 }))
		let missingIdentifiers = requestedIdentifiers.subtracting(discoveredIdentifiers)
		guard missingIdentifiers.isEmpty else {
			throw TweakHandlerError.missingExtensionTargets(missingIdentifiers.sorted())
		}
		guard !extensions.isEmpty else {
			Logger.misc.info("No app extensions found for injection")
			return
		}
		Logger.misc.info("Found \(extensions.count) app extension(s) for injection")
			for extensionURL in extensions {
				let extensionIdentifier = Bundle(url: extensionURL)?.bundleIdentifier
				let matchingDylibs = dylibNames.filter { dylib in
					guard let targets = dylib.extensionTargetBundleIdentifiers, !targets.isEmpty else { return true }
					return extensionIdentifier.map(targets.contains) ?? false
				}
				let matchingFrameworks = frameworks.filter { framework in
					guard let targets = framework.extensionTargetBundleIdentifiers, !targets.isEmpty else { return true }
					return extensionIdentifier.map(targets.contains) ?? false
				}
				guard !matchingDylibs.isEmpty || !matchingFrameworks.isEmpty else { continue }
				guard let extensionIdentifier else {
					throw TweakHandlerError.missingFile("extension bundle identifier for \(extensionURL.lastPathComponent)")
				}
				guard let extensionExecutable = Bundle(url: extensionURL)?.executableURL else {
					throw TweakHandlerError.missingFile("extension executable for \(extensionURL.lastPathComponent)")
				}
				for dylib in matchingDylibs {
					try _injectIntoExtension(extensionURL: extensionURL, dylib: dylib)
				}
				for injectedFramework in matchingFrameworks {
				let framework = injectedFramework.url
				guard let frameworkExecutable = Bundle(url: framework)?.executableURL else {
					throw TweakHandlerError.missingFile("framework executable for \(framework.lastPathComponent)")
				}
				let loadPath = injectedFramework.injectPath == .rpath
					? "@rpath/\(framework.lastPathComponent)/\(frameworkExecutable.lastPathComponent)"
					: "@executable_path/../../Frameworks/\(framework.lastPathComponent)/\(frameworkExecutable.lastPathComponent)"
				let changed = BatSignEngine.changeDylibPath(appExecutable: frameworkExecutable.path, for: "/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate", with: "@rpath/CydiaSubstrate.framework/CydiaSubstrate")
				if !changed && BatSignEngine.listDylibs(appExecutable: frameworkExecutable.path).contains("/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate") {
					throw TweakHandlerError.pathRewriteFailed(file: framework.lastPathComponent)
				}
				let injectionKey = "\(extensionExecutable.path)|\(loadPath)"
				if !_injectedDylibLoadPaths.contains(injectionKey) {
					guard BatSignEngine.injectDyLib(appExecutable: extensionExecutable.path, with: loadPath) else {
						throw TweakHandlerError.injectionFailed(file: framework.lastPathComponent, target: extensionURL.lastPathComponent)
					}
					_injectedDylibLoadPaths.insert(injectionKey)
				}
			}
		}
	}
}

// MARK: - Find correct files in debs
extension TweakHandler {
	private func _searchForBundles(in directory: URL) async throws {
		let fileManager = FileManager.default
		let allFiles = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])

		let bundleDirectories = allFiles.filter { url in
			let attributes = try? fileManager.attributesOfItem(atPath: url.path)
			let isSymlink = attributes?[.type] as? FileAttributeType == .typeSymbolicLink
			return url.pathExtension.lowercased() == "bundle" && url.hasDirectoryPath && !isSymlink
		}
		
		for bundleURL in bundleDirectories {
			_urlsToInject.append(bundleURL)
		}
		
		let directoriesToSearch = allFiles.filter { url in
			let attributes = try? fileManager.attributesOfItem(atPath: url.path)
			let isSymlink = attributes?[.type] as? FileAttributeType == .typeSymbolicLink
			return url.hasDirectoryPath && !bundleDirectories.contains(url) && !isSymlink
		}
		
		for dirURL in directoriesToSearch {
			try await _searchForBundles(in: dirURL)
		}
	}

	private func _locateDylibFiles(in directory: URL) async throws -> [URL] {
		let fileManager = FileManager.default
		let files = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [])

		let dylibFiles = files.filter { url in
			let attributes = try? fileManager.attributesOfItem(atPath: url.path)
			let isSymlink = attributes?[.type] as? FileAttributeType == .typeSymbolicLink
			return url.pathExtension.lowercased() == "dylib" && !isSymlink
		}
		
		return dylibFiles
	}

	private func _locateFrameworkDirectories(in directory: URL) async throws -> [URL] {
		let fileManager = FileManager.default
		let files = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])

		let frameworkDirectories = files.filter { url in
			let attributes = try? fileManager.attributesOfItem(atPath: url.path)
			let isSymlink = attributes?[.type] as? FileAttributeType == .typeSymbolicLink
			return url.pathExtension.lowercased() == "framework" && url.hasDirectoryPath && !isSymlink
		}
		
		return frameworkDirectories
	}
}

// tars and ars both let every member name its own path, and nothing stops that
// path from climbing out of the directory the archive is being unpacked into
func isUnsafeArchiveMember(_ name: String, base: URL) -> Bool {
	// both separators are legal, and one of them can be used to hide the other
	let normalized = name.replacingOccurrences(of: "\\", with: "/")
	guard !normalized.isEmpty,
		!normalized.contains("\0"),
		!normalized.hasPrefix("/"),
		!(normalized.count >= 2 && normalized[normalized.index(after: normalized.startIndex)] == ":") else {
		return true
	}
	
	let basePath = base.standardized.path
	let resolved = base.appendingPathComponent(normalized).standardized.path
	return resolved != basePath && !resolved.hasPrefix(basePath + "/")
}

enum TweakHandlerError: Error, LocalizedError {
	case unsupportedFileExtension(String)
	case decompressionFailed(String)
	case missingFile(String)
	case noAccess
	case unsafeArchiveMember(String)
	case unsupportedArchiveEntry(String)
	case archiveLimitExceeded
	case injectionFailed(file: String, target: String)
	case pathRewriteFailed(file: String)
	case destinationAlreadyExists(String)
	case invalidBundleMetadata(String)
	case missingExtensionTargets([String])

	var errorDescription: String? {
		switch self {
		case .unsupportedFileExtension(let name):
			"\(name) is not a format this app can inject."
		case .decompressionFailed(let name):
			"\(name) could not be unpacked — the file may be damaged."
		case .missingFile(let name):
			"\(name) does not contain a file the injection needs."
		case .noAccess:
			"The tweak file could not be read."
		case .unsafeArchiveMember(let name):
			"The tweak tries to write outside its own folder (\(name)), so it was refused."
		case .unsupportedArchiveEntry(let name):
			"The archive uses an unsupported TAR entry type or metadata record (\(name))."
		case .archiveLimitExceeded:
			"The tweak package exceeds the safe unpacking limits."
		case .injectionFailed(let file, let target):
			"Couldn't inject \(file) into \(target). The Mach-O may be unsupported or lack room for another load command."
		case .pathRewriteFailed(let file):
			"Couldn't update the CydiaSubstrate load path in \(file)."
		case .destinationAlreadyExists(let name):
			"Couldn't add \(name) because a component with that name already exists in the app."
			case .invalidBundleMetadata(let name):
				"Couldn't update the bundle metadata for \(name)."
			case .missingExtensionTargets(let identifiers):
				"Selected app extension target(s) were not found in this app: \(identifiers.joined(separator: ", ")). No broader extension injection was performed."
		}
	}
}
