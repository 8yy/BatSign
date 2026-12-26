import Foundation

private var failures = 0

private func XCTAssertTrue(_ value: @autoclosure () throws -> Bool) rethrows {
    if try !value() { failures += 1; print("FAIL: expected true") }
}

private func XCTAssertNil<T>(_ value: T?) {
    if value != nil { failures += 1; print("FAIL: expected nil") }
}

private func XCTAssertEqual<T: Equatable>(_ actual: T, _ expected: T) {
    if actual != expected { failures += 1; print("FAIL: \(actual) != \(expected)") }
}

private func XCTAssertThrowsError<T>(_ value: @autoclosure () throws -> T, _ context: String = "") {
    do {
        _ = try value()
        failures += 1
        print("FAIL: expected thrown error \(context)")
    } catch {}
}

final class RepositoryDecodingTests {
    private func decode(_ json: String) throws -> ASRepository {
        try JSONDecoder().decode(ASRepository.self, from: Data(json.utf8))
    }

    func testKeepsValidAppsAroundMalformedRecordsInOrder() throws {
        let source = try decode(#"{"apps":[{"bundleIdentifier":"first"},{"name":42},{"bundleIdentifier":"last"}]}"#)
        XCTAssertEqual(source.apps.compactMap(\.id), ["first", "last"])
    }

    func testSkipsPrimitiveNullAndNestedFailuresWithoutLosingLaterApps() throws {
        let source = try decode(#"{"apps":[null,5,"bad",[],{"versions":[{}]},{"bundleIdentifier":"kept"}]}"#)
        XCTAssertEqual(source.apps.compactMap(\.id), ["kept"])
    }

    func testExplicitEmptyArrayIsValid() throws {
        let source = try decode(#"{"apps":[]}"#)
        XCTAssertTrue(source.apps.isEmpty)
    }

    func testMissingNullAndWrongShapedAppsFail() {
        for json in [#"{}"#, #"{"apps":null}"#, #"{"apps":{}}"#, #"{"apps":"bad"}"#, #"{"apps":7}"#] {
            XCTAssertThrowsError(try decode(json), json)
        }
    }

    func testAllRejectedNonemptyArrayFails() {
        XCTAssertThrowsError(try decode(#"{"apps":[{"name":42},null]}"#))
    }

    func testUnrelatedTopLevelSchemaErrorsAreNotSwallowed() {
        for json in [#"{"name":4,"apps":[]}"#, #"{"apps":[],"news":[{}]}"#, #"{"apps":[],"featuredApps":{}}"#, #"[]"#, #"{"apps":[}"#] {
            XCTAssertThrowsError(try decode(json), json)
        }
    }

    func testRejectedAppCountIsExposed() throws {
        let source = try decode(#"{"apps":[{"bundleIdentifier":"valid"}]}"#)
        XCTAssertEqual(source.rejectedAppCount, 0)
        let mixed = try decode(#"{"apps":[null,5,"bad",[],{"versions":[{}]},{"bundleIdentifier":"kept"}]}"#)
        XCTAssertEqual(mixed.rejectedAppCount, 5)
        XCTAssertEqual(try decode(#"{"apps":[]}"#).rejectedAppCount, 0)
    }

    func testMissingAndNullIconsRemainOptional() throws {
        let source = try decode(#"{"apps":[{"bundleIdentifier":"missing"},{"bundleIdentifier":"null","iconURL":null}]}"#)
        XCTAssertNil(source.iconURL)
        XCTAssertEqual(source.apps.count, 2)
        XCTAssertTrue(source.apps.allSatisfy { $0.iconURL == nil })
    }

    func testUnsupportedMarketplaceRecordDoesNotHideOtherApps() throws {
        let source = try decode(#"{"apps":[{"marketplaceID":"123"},{"bundleIdentifier":"ordinary"}]}"#)
        XCTAssertEqual(source.apps.compactMap(\.id), ["ordinary"])
    }

    static var allTests: [(String, (RepositoryDecodingTests) -> () throws -> Void)] = [
        ("testKeepsValidAppsAroundMalformedRecordsInOrder", testKeepsValidAppsAroundMalformedRecordsInOrder),
        ("testSkipsPrimitiveNullAndNestedFailuresWithoutLosingLaterApps", testSkipsPrimitiveNullAndNestedFailuresWithoutLosingLaterApps),
        ("testExplicitEmptyArrayIsValid", testExplicitEmptyArrayIsValid),
        ("testMissingNullAndWrongShapedAppsFail", testMissingNullAndWrongShapedAppsFail),
        ("testAllRejectedNonemptyArrayFails", testAllRejectedNonemptyArrayFails),
        ("testUnrelatedTopLevelSchemaErrorsAreNotSwallowed", testUnrelatedTopLevelSchemaErrorsAreNotSwallowed),
        ("testRejectedAppCountIsExposed", testRejectedAppCountIsExposed),
        ("testMissingAndNullIconsRemainOptional", testMissingAndNullIconsRemainOptional),
        ("testUnsupportedMarketplaceRecordDoesNotHideOtherApps", testUnsupportedMarketplaceRecordDoesNotHideOtherApps),
    ]
}

let suite = RepositoryDecodingTests()
for (name, test) in RepositoryDecodingTests.allTests {
    let before = failures
    do { try test(suite)() }
    catch { failures += 1; print("FAIL: \(name): \(error)") }
    if failures == before { print("PASS: \(name)") }
}
print("\(RepositoryDecodingTests.allTests.count) tests, \(failures) failures")
exit(failures == 0 ? 0 : 1)
