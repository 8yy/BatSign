//
//  Repository.swift
//  BatSign
//
//  Created by Lakhan Lothiyi on 19/04/2025.
//

import Foundation
import SwiftUI

// Evidently, every repo is silly, they all have slightly different formats :c
// only altstore repo (ofc) has the correct format.
// we're going to use a defensive approach and try to parse many repos.

// MARK: - Repository

public struct ASRepository: Sendable, Decodable, Hashable, Identifiable {
	// Core data
	public var id: String?
	public var name: String?

	// descriptive fields
	public var subtitle: String?
	public var description: String?
	public var website: URL?
	public var iconURL: URL?
	public var headerURL: URL?
	public var tintColor: Color?

	// special fields
	public var patreonURL: URL?
	public var userInfo: UserInfo?

	// apps, news etc.
	public var apps: [App]
	/// Number of app records rejected while decoding this source's apps array.
	public private(set) var rejectedAppCount: Int
	public var featuredApps: [App.ID]?
	public var news: [News]?

	public init(from decoder: any Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		self.id = try container.decodeIfPresent(String.self, forKey: .id)
		self.name = try container.decodeIfPresent(String.self, forKey: .name)

		self.subtitle = try container.decodeIfPresent(
			String.self,
			forKey: .subtitle
		)
		self.description = try container.decodeIfPresent(
			String.self,
			forKey: .description
		)
		self.website = try container.decodeIfPresent(URL.self, forKey: .website)
		self.iconURL = try container.decodeIfPresent(
			URL.self,
			forKey: .iconURL
		)
		self.headerURL = try container.decodeIfPresent(
			URL.self,
			forKey: .headerURL
		)
		self.tintColor =
			try container.decodeIfPresent(Color.self, forKey: .tintColor)

		let patreonString = try container.decodeIfPresent(String.self, forKey: .patreonURL)
		
		// another case of inconsistent altstore stuff
		if
			let string = patreonString,
			!string.isEmpty,
			let url = URL(string: string)
		{
			self.patreonURL = url
		} else {
			self.patreonURL = nil
		}

		self.userInfo = try container.decodeIfPresent(
			UserInfo.self,
			forKey: .userInfo
		)

		let decodedApps = try container.decode([DecodedApp].self, forKey: .apps)
		let apps = decodedApps.compactMap(\.app)
		self.rejectedAppCount = decodedApps.count - apps.count
		guard decodedApps.isEmpty || !apps.isEmpty else {
			throw NSError(
				domain: "BatSignSources",
				code: 44521,
				userInfo: [
					NSLocalizedDescriptionKey: "This source does not contain any apps."
				]
			)
		}
		
		self.apps = apps
		self.featuredApps =
			try container.decodeIfPresent([App.ID].self, forKey: .featuredApps) ?? []
		self.news = try container.decodeIfPresent([News].self, forKey: .news) ?? []
	}

	// Isolate failures to one array element; the required array and source schema
	// still decode strictly. The wrapper also advances past null/scalar records.
	private struct DecodedApp: Decodable {
		let app: App?

		init(from decoder: any Decoder) throws {
			self.app = try? App(from: decoder)
		}
	}

	public enum CodingKeys: String, CodingKey {
		case id = "identifier"
		case name,
		     subtitle,
		     description,
		     website,
		     patreonURL,
		     userInfo,
		     iconURL,
		     headerURL,
		     tintColor,
		     apps,
		     featuredApps,
		     news
	}
	
	public var currentIconURL: URL? {
		iconURL ?? apps.first?.iconURL
	}

	//	func encode(to encoder: any Encoder) throws {
	//		var container = encoder.container(keyedBy: CodingKeys.self)
	//		try container.encode(id, forKey: .id)
	//		try container.encode(name, forKey: .name)
	//
	//		try container.encodeIfPresent(subtitle, forKey: .subtitle)
	//		try container.encodeIfPresent(description, forKey: .description)
	//		try container.encodeIfPresent(website, forKey: .website)
	//
	//		try container.encodeIfPresent(patreonURL, forKey: .patreonURL)
	//		try container.encodeIfPresent(userInfo, forKey: .userInfo)
	//
	//		try container.encodeIfPresent(apps, forKey: .apps)
	//		try container.encodeIfPresent(featuredApps, forKey: .featuredApps)
	//		try container.encodeIfPresent(news, forKey: .news)
	//	}
}

// MARK: - App

extension ASRepository {
	public struct App: Sendable, Decodable, Hashable, Identifiable {
		public var uuid = UUID()
		
		public var id: String?
		public var name: String?

		public var subtitle: String?
		public var description: String?

		public var developer: String?

		public var versions: [Version]?

		public var version: String?

		public var versionDate: DateParsed?
		
		public var date: DateParsed?

		public var versionDescription: String?

		public var downloadURL: URL?

		public var localizedDescription: String?

		public var iconURL: URL?

		public var tintColor: Color?

		public var size: Int64?

		public var category: String?

		public var beta: Bool?

		public var permissions: [Permission]?

		public var appPermissions: AppPermissions?

		public var screenshots: Screenshots?

		public var screenshotURLs: [URL]?
		
		public var marketplaceID: String?

		public struct Screenshots: Decodable, Hashable, Sendable {
			/// One app shot: its URL, and the pixel size the source declared for it
			/// when it declared one. The size matters — the store lays its shot
			/// carousel out at a fixed height, so a shot with no declared shape can
			/// only be drawn once it has loaded.
			public struct Shot: Decodable, Hashable, Sendable {
				public var url: URL
				public var width: Double?
				public var height: Double?

				public init(url: URL, width: Double? = nil, height: Double? = nil) {
					self.url = url
					self.width = width
					self.height = height
				}

				/// Width over height, when the source published both.
				public var aspectRatio: Double? {
					guard let width, let height, width > 0, height > 0 else { return nil }
					return width / height
				}

				public init(from decoder: any Decoder) throws {
					// A bare URL string is the simplest shape a source publishes.
					if let single = try? decoder.singleValueContainer(),
					   let raw = try? single.decode(String.self),
					   let url = URL(string: raw) {
						self.url = url
						return
					}

					let container = try decoder.container(keyedBy: CodingKeys.self)
					var raw = try container.decodeIfPresent(String.self, forKey: .url)
					if raw == nil {
						raw = try container.decodeIfPresent(String.self, forKey: .imageURL)
					}
					guard let raw, let url = URL(string: raw) else {
						throw DecodingError.dataCorruptedError(
							forKey: .url,
							in: container,
							debugDescription: "a screenshot without a usable URL"
						)
					}
					self.url = url
					self.width = Self.number(in: container, forKey: .width)
					self.height = Self.number(in: container, forKey: .height)
				}

				/// A dimension a source may publish as either an integer or a float.
				private static func number(
					in container: KeyedDecodingContainer<CodingKeys>,
					forKey key: CodingKeys
				) -> Double? {
					if let value = try? container.decodeIfPresent(Double.self, forKey: key) {
						return value
					}
					if let value = try? container.decodeIfPresent(Int.self, forKey: key) {
						return Double(value)
					}
					return nil
				}

				public enum CodingKeys: String, CodingKey {
					case url, imageURL, width, height
				}
			}

			public var iPhone: [Shot]?
			public var iPad: [Shot]?

			public init(iPhone: [Shot]? = nil, iPad: [Shot]? = nil) {
				self.iPhone = iPhone
				self.iPad = iPad
			}

			/// One entry that survives being unreadable.
			///
			/// A shot that carries no usable URL is dropped rather than thrown:
			/// throwing here would fail the whole app record, so one malformed
			/// screenshot in a repository would take the entire app with it.
			private struct LenientShot: Decodable {
				let shot: Shot?

				init(from decoder: any Decoder) throws {
					shot = try? Shot(from: decoder)
				}
			}

			public init(from decoder: any Decoder) throws {
				// theres a bunch of ways this shit can be formatted
				// 1. an array of urls (strings)
				// 2. an array of dictionaries that contain url, width, height.
				// 3. a mix of 1 and 2, having urls or dictionaries
				// 4. a dictionary with properties for iphone and ipad, which are arrays of above types

				// One, two and three all arrive as a bare array of shots.
				if let list = try? decoder.singleValueContainer().decode([LenientShot].self) {
					let shots = list.compactMap(\.shot)
					self.iPhone = shots.isEmpty ? nil : shots
					self.iPad = nil
					return
				}

				// Four: split by the device the shots were taken on.
				let container = try decoder.container(keyedBy: CodingKeys.self)
				let phone = (try? container.decodeIfPresent([LenientShot].self, forKey: .iPhone)) ?? nil
				let pad = (try? container.decodeIfPresent([LenientShot].self, forKey: .iPad)) ?? nil
				let phoneShots = phone?.compactMap(\.shot) ?? []
				let padShots = pad?.compactMap(\.shot) ?? []
				self.iPhone = phoneShots.isEmpty ? nil : phoneShots
				self.iPad = padShots.isEmpty ? nil : padShots
			}

			public enum CodingKeys: String, CodingKey {
				case iPhone = "iphone"
				case iPad = "ipad"
			}
		}

		public init(from decoder: any Decoder) throws {
			let container = try decoder.container(keyedBy: CodingKeys.self)
			self.id = try container.decodeIfPresent(String.self, forKey: .id)
			self.name = try container.decodeIfPresent(String.self, forKey: .name)

			self.subtitle = try container.decodeIfPresent(
				String.self,
				forKey: .subtitle
			)
			self.description = try container.decodeIfPresent(
				String.self,
				forKey: .description
			)

			self.developer = try container.decodeIfPresent(String.self, forKey: .developer)

			self.versions = try container.decodeIfPresent(
				[Version].self,
				forKey: .versions
			)

			self.version = try container.decodeIfPresent(
				String.self,
				forKey: .version
			)

			self.versionDate = try container.decodeIfPresent(
				DateParsed.self,
				forKey: .versionDate
			)
			
			self.date = try container.decodeIfPresent(
				DateParsed.self,
				forKey: .date
			)

			self.versionDescription = try container.decodeIfPresent(
				String.self,
				forKey: .versionDescription
			)

			self.downloadURL = try container.decodeIfPresent(URL.self, forKey: .downloadURL)

			self.localizedDescription =
				try container.decodeIfPresent(
					String.self,
					forKey: .localizedDescription
				)

			self.iconURL = try container.decodeIfPresent(URL.self, forKey: .iconURL)

			self.tintColor =
				try container.decodeIfPresent(Color.self, forKey: .tintColor)

			self.size =
				(try? container.decodeIfPresent(Int64.self, forKey: .size))
					?? (try? container.decodeIfPresent(String.self, forKey: .size))
					.flatMap { Int64($0) }

			self.category = try container.decodeIfPresent(
				String.self,
				forKey: .category
			)

			self.beta =
				(try? container.decodeIfPresent(Bool.self, forKey: .beta)) ?? false

			self.permissions = try container.decodeIfPresent(
				[Permission].self,
				forKey: .permissions
			)
			self.appPermissions = try container.decodeIfPresent(
				AppPermissions.self,
				forKey: .appPermissions
			)

			self.screenshots = try container.decodeIfPresent(
				Screenshots.self,
				forKey: .screenshots
			)

			self.screenshotURLs =
				try container.decodeIfPresent([URL].self, forKey: .screenshotURLs)
			
			if
				let marketplaceID = try container.decodeIfPresent(String.self, forKey: .marketplaceID),
				!marketplaceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
			{
				throw NSError(
					domain: "BatSignSources",
					code: 112789, userInfo: [NSLocalizedDescriptionKey: "AltStore PAL repositories aren't supported: \(id ?? "")"]
				)
			}
		}

		//		func encode(to encoder: any Encoder) throws {
		//			var container = encoder.container(keyedBy: CodingKeys.self)
		//			try container.encode(id, forKey: .id)
		//			try container.encode(name, forKey: .name)
		//
		//			try container.encodeIfPresent(subtitle, forKey: .subtitle)
		//			try container.encodeIfPresent(description, forKey: .description)
		//
		//			try container.encode(developer, forKey: .developer)
		//
		//			try container.encode(versions, forKey: .versions)
		//
		//			try container.encode(version, forKey: .version)
		//
		//			try container.encode(versionDate, forKey: .versionDate)
		//
		//			try container.encodeIfPresent(versionDescription, forKey: .versionDescription)
		//
		//			try container.encode(downloadURL, forKey: .downloadURL)
		//
		//			try container.encode(localizedDescription, forKey: .localizedDescription)
		//
		//			try container.encode(iconURL, forKey: .iconURL)
		//
		//			try container.encodeIfPresent(tintColor, forKey: .tintColor)
		//
		//			if let size = size {
		//				try container.encode(size, forKey: .size)
		//			}
		//
		//			try container.encode(category, forKey: .category)
		//			try container.encode(beta, forKey: .beta)
		//
		//			// try container.encode(permissions, forKey: .permissions)
		//			// try container.encode(appPermissions, forKey: .appPermissions)
		//
		//			try container.encode(screenshots, forKey: .screenshots)
		//		}

		public enum CodingKeys: String, CodingKey {
			case id = "bundleIdentifier"
			case name, subtitle, description
			case developer = "developerName"
			case versions, version, versionDate, date, versionDescription, downloadURL,
			     localizedDescription, iconURL, tintColor, size, category, beta
			case permissions, appPermissions
			case screenshots, screenshotURLs
			case marketplaceID
		}
		
		public var currentAppVersion: Version? {
			versions?.first
		}

		/// The app's shots, whichever shape the source published them in: the
		/// device-split object first, then the flat URL array, so a page never
		/// ends up with an empty Preview because a source chose the other form.
		public var allScreenshots: [Screenshots.Shot] {
			if let phone = screenshots?.iPhone, !phone.isEmpty { return phone }
			if let pad = screenshots?.iPad, !pad.isEmpty { return pad }
			return (screenshotURLs ?? []).map { Screenshots.Shot(url: $0) }
		}
		
		public var currentName: String {
			var name = name ?? "Unknown"
			// additional check for blank names
			if name.isEmpty { name = "Unknown" }
			
			if let id, id.hasSuffix("Beta") {
				name += " (BETA)"
			}
			
			return name
		}
		
		public var currentVersion: String? {
			currentAppVersion?.version ?? version
		}
		
		public var currentDownloadUrl: URL? {
			currentAppVersion?.downloadURL ?? downloadURL
		}
		
		public var currentDate: DateParsed? {
			currentAppVersion?.date ?? versionDate ?? date
		}
		
		public var currentDescription: String? {
			subtitle ?? localizedDescription
		}
		
		// "UNIQUE" hahaha
		public var currentUniqueId: String {
			"\(id ?? uuid.uuidString).\(downloadURL?.absoluteString ?? uuid.uuidString)"
		}

		public struct Version: Decodable, Hashable, Identifiable, Comparable, Sendable {
			public var id: String { version + (build ?? "") }
			public var version: String
			public var build: String?
			public var date: DateParsed?
			public var localizedDescription: String?
			public var downloadURL: URL?
			public var size: UInt?
			public var minOSVersion: OSVersion?

			public init(from decoder: any Decoder) throws {
				let container = try decoder.container(keyedBy: CodingKeys.self)
				self.version = try container.decode(String.self, forKey: .version)
				self.build = try container.decodeIfPresent(
					String.self,
					forKey: .build
				)
				self.date = try? container.decodeIfPresent(
					DateParsed.self,
					forKey: .date
				)
				self.localizedDescription =
					try container.decodeIfPresent(
						String.self,
						forKey: .localizedDescription
					)
				self.downloadURL = try container.decodeIfPresent(
					URL.self,
					forKey: .downloadURL
				)
				self.size =
					(try? container.decodeIfPresent(UInt.self, forKey: .size))
						?? (try? container.decodeIfPresent(String.self, forKey: .size))
						.flatMap { UInt($0) }
				self.minOSVersion = try container.decodeIfPresent(
					OSVersion.self,
					forKey: .minOSVersion
				)
			}

			static public func < (lhs: Self, rhs: Self) -> Bool {
				// compare id
				lhs.id < rhs.id
			}

			public enum CodingKeys: String, CodingKey {
				case version
				case build = "buildVersion"
				case date, localizedDescription, downloadURL, size, minOSVersion
			}
		}
	}
}

// MARK: - News

extension ASRepository {
	public struct News: Sendable, Decodable, Hashable, Identifiable {
		public var id: String
		public var title: String
		public var caption: String
		public var tintColor: Color?
		public var imageURL: URL?
		public var url: URL?
		public var appID: App.ID?
		public var date: DateParsed?
		public var notify: Bool

		public init(from decoder: any Decoder) throws {
			let container = try decoder.container(keyedBy: CodingKeys.self)
			self.id = try container.decode(String.self, forKey: .id)
			self.title = try container.decode(String.self, forKey: .title)
			self.caption = try container.decode(String.self, forKey: .caption)
			self.tintColor = try container.decodeIfPresent(
				Color.self,
				forKey: .tintColor
			)
			self.imageURL = try container.decodeIfPresent(URL.self, forKey: .imageURL)
			self.url = try container.decodeIfPresent(URL.self, forKey: .url)
			self.appID = try container.decodeIfPresent(App.ID.self, forKey: .appID)
			self.date = try container.decodeIfPresent(DateParsed.self, forKey: .date)
			self.notify =
				try container.decodeIfPresent(Bool.self, forKey: .notify) ?? false
		}

		public enum CodingKeys: String, CodingKey {
			case id = "identifier"
			case title, caption, tintColor, imageURL, url, appID, date, notify
		}
	}
}

extension ASRepository {
	public struct Permission: Decodable, Hashable, Sendable {
		public var type: String
		public var usageDescription: String
	}
}

extension ASRepository {
	public struct AppPermissions: Decodable, Hashable, Sendable {
		public var entitlements: [Entitlement]?
		public var privacy: [Privacy]?

		public struct Entitlement: Decodable, Hashable, Sendable {
			public var name: String

			public init(from decoder: any Decoder) throws {
				let container = try decoder.singleValueContainer()
				self.name = try container.decode(String.self)
			}
		}

		public struct Privacy: Decodable, Hashable, Sendable {
			public var name: String
			public var usageDescription: String
		}

		public struct PrivacyDictionary: Decodable, Hashable, Sendable {
			private var _permissions: [String: String]
			
			public var privacyArray: [Privacy] {
				_permissions.map { Privacy(name: $0.key, usageDescription: $0.value) }
			}
			
			public init(from decoder: any Decoder) throws {
				let container = try decoder.singleValueContainer()
				self._permissions = try container.decode([String: String].self)
			}
		}

		public init(from decoder: any Decoder) throws {
			let container = try decoder.container(keyedBy: CodingKeys.self)
			self.entitlements = try? container.decodeIfPresent(
				[Entitlement].self,
				forKey: .entitlements
			)
			// some people are silly and are using empty dictionaries instead of empty arrays so lets ignore decoding errors
			self.privacy = try? container.decodeIfPresent(
				[Privacy].self,
				forKey: .privacy
			)
			// lets not ignore the silly people
			if self.privacy == nil {
				if let privacyDict = try? container.decodeIfPresent(
					PrivacyDictionary.self,
					forKey: .privacy
				) {
					self.privacy = privacyDict.privacyArray
				}
			}
		}

		public enum CodingKeys: String, CodingKey {
			case entitlements
			case privacy
		}
	}
}

extension ASRepository {
	public struct UserInfo: Decodable, Hashable, Sendable {
		public var patreonAccessToken: String?
	}
}

// MARK: - DateParsed

// everyone keeps using different formats for dates, even altstore

// taken from meret
public struct DateParsed: Codable, Equatable, Hashable, Comparable, Sendable {
	public let date: Date
	public let rawDate: RawDate
	
	public enum RawDate: Decodable, Hashable, Sendable {
		case number(Double)
		case string(String)
	}
	
	// ISO8601 formatters (more accurate for machine-generated dates)
	private static let isoFormatters: [ISO8601DateFormatter] = [
		{
			let formatter = ISO8601DateFormatter()
			formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
			return formatter
		}(),
		{
			let formatter = ISO8601DateFormatter()
			formatter.formatOptions = [.withInternetDateTime]
			return formatter
		}()
	]
	
	// legacy formatters
	private static let formatters: [DateFormatter] = {
		let locale = Locale(identifier: "en_US_POSIX")
		let tz = TimeZone(secondsFromGMT: 0)
		
		return [
			"yyyy-MM-dd'T'HH:mm:ss.SSSZ",
			"yyyy-MM-dd'T'HH:mm:ssZ",
			"yyyy-MM-dd'T'HH:mm:ss",
			"yyyy-MM-dd'T'HH:mm",            // AltStudio
			"yyyy-MM-dd",
			"EEE, dd MMM yyyy HH:mm:ss zzz", // RFC1123
			"EEE MMM dd HH:mm:ss Z yyyy",    // Twitter
			"yyyy-MM-dd HH:mm:ss",
		].map {
			let formatter = DateFormatter()
			formatter.dateFormat = $0
			formatter.locale = locale
			formatter.timeZone = tz
			return formatter
		}
	}()
	
	public init(from decoder: Decoder) throws {
		let container = try decoder.singleValueContainer()
		
		// prevent nil
		if container.decodeNil() {
			throw DecodingError.valueNotFound(
				Date.self,
				.init(
					codingPath: decoder.codingPath,
					debugDescription: "Found nil for date. Mark the date optional."
				)
			)
		}
		
		// timestamp (e.g., 1699999999.0)
		if let timestamp = try? container.decode(Double.self) {
			self.date = Date(timeIntervalSince1970: timestamp)
			self.rawDate = .number(timestamp)
			return
		}
		
		// string formats
		let dateString = try container.decode(String.self).trimmingCharacters(in: .whitespacesAndNewlines)
		self.rawDate = .string(dateString)
		
		// ISO8601 formatters
		for formatter in Self.isoFormatters {
			if let date = formatter.date(from: dateString) {
				self.date = date
				return
			}
		}
		
		// legacy formatters
		for formatter in Self.formatters {
			if let date = formatter.date(from: dateString) {
				self.date = date
				return
			}
		}
		
		// numeric timestamp string
		if let timestamp = Double(dateString) {
			self.date = Date(timeIntervalSince1970: timestamp)
			return
		}
		
		throw DecodingError.dataCorruptedError(
			in: container,
			debugDescription: "Failed to decode date from: \(dateString)"
		)
	}
	
	public func encode(to encoder: Encoder) throws {
		var container = encoder.singleValueContainer()
		try container.encode(date)
	}
	
	public static func == (lhs: Self, rhs: Self) -> Bool {
		lhs.date == rhs.date
	}
	
	public static func < (lhs: Self, rhs: Self) -> Bool {
		lhs.date < rhs.date
	}
}


public struct OSVersion: Decodable, Hashable, CustomStringConvertible, Sendable {
	public var description: String {
		return "\(majorVersion).\(minorVersion).\(patchVersion)"
	}

	public var majorVersion: UInt
	public var minorVersion: UInt
	public var patchVersion: UInt

	public init(from decoder: any Decoder) throws {
		let container = try decoder.singleValueContainer()
		let versionString = try container.decode(String.self)

		let components = versionString.split(separator: ".").compactMap { UInt($0) }

		self.majorVersion = components[safe: 0] ?? 0
		self.minorVersion = components[safe: 1] ?? 0
		self.patchVersion = components[safe: 2] ?? 0
	}
}
