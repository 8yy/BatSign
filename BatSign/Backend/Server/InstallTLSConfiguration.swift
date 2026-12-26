import Foundation

enum InstallTLSConfiguration {
	static let hostname = "install.0xx.si"
	static let manifestEndpoint = URL(string: "https://install.0xx.si/genPlist")!

	static func identityDirectory(in documents: URL) -> URL? {
		let directory = documents.appendingPathComponent("InstallTLS", isDirectory: true)
		guard let name = try? String(contentsOf: directory.appendingPathComponent("commonName.txt"), encoding: .utf8)
			.trimmingCharacters(in: .whitespacesAndNewlines), name == hostname else { return nil }
		for filename in ["server.crt", "server.pem"] {
			guard let attributes = try? FileManager.default.attributesOfItem(atPath: directory.appendingPathComponent(filename).path),
			      attributes[.type] as? FileAttributeType == .typeRegular,
			      let size = attributes[.size] as? NSNumber, size.intValue > 0 else { return nil }
		}
		return directory
	}
}
