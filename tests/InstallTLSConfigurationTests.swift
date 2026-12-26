import Foundation

@main
struct InstallTLSConfigurationTests {
	static func main() throws {
		let documents = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: documents) }
		let directory = documents.appendingPathComponent("InstallTLS", isDirectory: true)
		expect(InstallTLSConfiguration.hostname == "install.0xx.si", "the install hostname must be owned by BatSign's operator")
		expect(InstallTLSConfiguration.identityDirectory(in: documents) == nil, "missing provisioning must fail closed")
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		try Data("test certificate".utf8).write(to: directory.appendingPathComponent("server.crt"))
		try Data("test key".utf8).write(to: directory.appendingPathComponent("server.pem"))
		try Data("i.ryuksign.com\n".utf8).write(to: directory.appendingPathComponent("commonName.txt"))
		expect(InstallTLSConfiguration.identityDirectory(in: documents) == nil, "an upgrade must not reuse Ryuk's persisted identity")
		try Data("install.0xx.si\n".utf8).write(to: directory.appendingPathComponent("commonName.txt"))
		expect(InstallTLSConfiguration.identityDirectory(in: documents) == directory, "a complete custom identity reaches TLS parsing and trust validation")
		try Data().write(to: directory.appendingPathComponent("server.pem"))
		expect(InstallTLSConfiguration.identityDirectory(in: documents) == nil, "partial provisioning must fail closed")
		print("PASS: custom install host, missing identity, stale Ryuk identity, complete and partial provisioning")
	}

	private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
		guard condition() else { fatalError(message) }
	}
}
