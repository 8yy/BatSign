import XCTest
import UIKit

final class RefreshAcceptanceUITests: XCTestCase {
    private struct Configuration: Decodable { let runID: String; let generation: Int }
    private struct RequestRecord: Decodable {
        let id: Int
        let path: String
        let generation: Int
        let startedAt: Double
        let delay: Double
        let completedAt: Double?
        let delivered: Bool
    }
    private struct Stats: Decodable { let runID: String; let requests: [RequestRecord] }

    private func request<T: Decodable>(_ path: String, body: [String: Any]? = nil, as: T.Type) throws -> T {
        let done = expectation(description: "Local fixture \(path)")
        var request = URLRequest(url: FixtureConfiguration.baseURL.appendingPathComponent(path))
        request.timeoutInterval = 1
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let body {
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        var result: Result<T, Error>?
        URLSession.shared.dataTask(with: request) { data, response, error in
            defer { done.fulfill() }
            result = Result {
                if let error { throw error }
                guard (response as? HTTPURLResponse)?.statusCode == 200, let data else {
                    throw NSError(domain: "RefreshFixtureHTTP", code: 1)
                }
                return try JSONDecoder().decode(T.self, from: data)
            }
        }.resume()
        wait(for: [done], timeout: 2)
        return try XCTUnwrap(result).get()
    }

    @discardableResult
    private func configure(_ testCase: String, artwork: Bool, delay: Int) throws -> Int {
        let config = try request("control", body: ["artwork": artwork, "delay": delay, "case": testCase], as: Configuration.self)
        XCTAssertEqual(config.runID, FixtureConfiguration.runID)
        return config.generation
    }

    private func stats() throws -> [RequestRecord] {
        let result = try request("stats", as: Stats.self)
        XCTAssertEqual(result.runID, FixtureConfiguration.runID, "Must use this runner's fixture, not an occupied/stale server")
        return result.requests
    }

    private func sourcePath(_ testCase: String) -> String {
        "/source-\(FixtureConfiguration.runID)-\(testCase).json"
    }

    private func appName(_ testCase: String, index: Int) -> String {
        "Refresh \(FixtureConfiguration.runID.prefix(8)) \(testCase) App \(String(format: "%04d", index))"
    }

    private func waitForRequest(_ message: String, timeout: TimeInterval, matching: (RequestRecord) -> Bool) throws -> RequestRecord {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let record = try stats().first(where: matching) { return record }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        XCTFail(message)
        throw NSError(domain: "RefreshFixtureMissingRequest", code: 1)
    }

    private func hasGreenArtwork(_ element: XCUIElement) -> Bool {
        guard element.exists, element.isHittable, let image = element.screenshot().image.cgImage else { return false }
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let rendered = pixels.withUnsafeMutableBytes { data -> Bool in
            guard let context = CGContext(data: data.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard rendered else { return false }
        return stride(from: 0, to: pixels.count, by: 4).filter { pixels[$0] < 70 && pixels[$0 + 1] > 170 && pixels[$0 + 2] < 110 }.count > 100
    }

    private func openCatalog(_ testCase: String) throws -> XCUIApplication {
        continueAfterFailure = false
        try configure(testCase, artwork: false, delay: 0)
        let app = XCUIApplication(bundleIdentifier: "app.batsign.ios")
        app.launchArguments = ["-BatSign.defaultTab", "apps", "-seedsource", FixtureConfiguration.baseURL.absoluteString + sourcePath(testCase)]
        app.launch()
        app.tabBars.buttons["Apps"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 15), app.debugDescription)
        for _ in 0..<3 {
            search.tap()
            if app.keyboards.firstMatch.waitForExistence(timeout: 3) { break }
        }
        XCTAssertTrue(app.keyboards.firstMatch.exists, app.debugDescription)
        if search.buttons["Clear text"].exists { search.buttons["Clear text"].tap() }
        search.typeText(appName(testCase, index: 2499))
        let last = app.scrollViews.buttons.matching(NSPredicate(format: "label CONTAINS %@", appName(testCase, index: 2499))).firstMatch
        XCTAssertTrue(last.waitForExistence(timeout: 30), app.debugDescription)
        _ = try waitForRequest("Initial local catalog GET must complete", timeout: 3) {
            $0.path == self.sourcePath(testCase) && $0.delivered && $0.completedAt != nil
        }
        // Leave search text intact, but remove the keyboard before testing scroll gestures.
        search.typeText("\n")
        let keyboardDismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.keyboards.firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for: [keyboardDismissed], timeout: 3), .completed)
        return app
    }

    func testSettingsUsesRefreshedSourceArtwork() throws {
        let testCase = "artwork"
        let app = try openCatalog(testCase)
        defer { app.terminate() }
        app.tabBars.buttons["Settings"].tap()
        let sources = app.buttons["Sources"].firstMatch
        XCTAssertTrue(sources.waitForExistence(timeout: 10), app.debugDescription)
        sources.tap()
        app.buttons["Manage Sources"].tap()
        let generation = try configure(testCase, artwork: true, delay: 0)
        let afterID = try stats().map(\.id).max() ?? 0
        let refreshStarted = Date().timeIntervalSince1970
        let list = app.scrollViews.firstMatch
        // Refresh this screen explicitly; tab retention does not guarantee on-entry tasks rerun.
        list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
            .press(forDuration: 0.1, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
        _ = try waitForRequest("Manage Sources pull must fetch the updated local source", timeout: 15) {
            $0.id > afterID && $0.path == self.sourcePath(testCase) && $0.generation == generation
                && $0.startedAt >= refreshStarted && $0.delivered
        }
        let name = "Refresh Acceptance Source \(FixtureConfiguration.runID) \(testCase)"
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        for _ in 0..<8 {
            if row.isHittable { break }
            app.scrollViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(row.isHittable, app.debugDescription)
        _ = try waitForRequest("Current repository icon must be fetched from the local fixture", timeout: 5) {
            $0.path == "/icon-\(FixtureConfiguration.runID)-\(generation).png" && $0.delivered
        }
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in self.hasGreenArtwork(row) }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 10), .completed, "A successful image GET alone is insufficient; green pixels must render")
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Settings Sources Current Local Artwork"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testActivityPullRefreshStartsRealSourceCheckAndKeepsTabsUsable() throws {
        let testCase = "activity"
        let app = try openCatalog(testCase)
        defer { app.terminate() }
        app.tabBars.buttons["Activity"].tap()
        XCTAssertTrue(app.navigationBars["Activity"].waitForExistence(timeout: 5), app.debugDescription)
        let scroll = app.scrollViews.firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 5), app.debugDescription)
        let generation = try configure(testCase, artwork: false, delay: 8)
        let afterID = try stats().map(\.id).max() ?? 0
        let gestureStarted = Date().timeIntervalSince1970
        scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
            .press(forDuration: 0.1, thenDragTo: scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
        let delayed = try waitForRequest("Activity pull must start an actual local source GET", timeout: 15) {
            $0.id > afterID && $0.path == self.sourcePath(testCase) && $0.generation == generation
                && $0.startedAt >= gestureStarted && $0.delay == 8 && $0.completedAt == nil
        }
        let checking = app.descendants(matching: .any).matching(identifier: "library-update-checking").firstMatch
        XCTAssertTrue(checking.waitForExistence(timeout: 2), "Real shared update work must be reflected in Activity")
        XCTAssertNil(try XCTUnwrap(try stats().first { $0.id == delayed.id }).completedAt)
        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertNil(try XCTUnwrap(try stats().first { $0.id == delayed.id }).completedAt,
                     "Tab interaction must succeed while the same source GET is pending")
        let completed = try waitForRequest("Activity's observed delayed GET must finish", timeout: 15) {
            $0.id == delayed.id && $0.completedAt != nil && $0.delivered
        }
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(completed.completedAt) - completed.startedAt, 8)
    }

    func testSlowRefreshRetainsLastCatalogEntryAndTabInteraction() throws {
        let testCase = "slow"
        let app = try openCatalog(testCase)
        defer { app.terminate() }
        // No navigation/re-entry after this point until the gesture's GET is observed.
        let generation = try configure(testCase, artwork: true, delay: 8)
        let afterID = try stats().map(\.id).max() ?? 0
        let search = app.searchFields.firstMatch
        let row = app.scrollViews.buttons.matching(NSPredicate(format: "label CONTAINS %@", appName(testCase, index: 2499))).firstMatch
        let scroll = app.scrollViews.containing(.button, identifier: row.label).firstMatch
        XCTAssertTrue(scroll.isHittable, app.debugDescription)
        let gestureStarted = Date().timeIntervalSince1970
        scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
            .press(forDuration: 0.1, thenDragTo: scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
        let delayed = try waitForRequest("Pull gesture did not start an actual delayed source GET", timeout: 3) {
            $0.id > afterID && $0.path == self.sourcePath(testCase) && $0.generation == generation
                && $0.startedAt >= gestureStarted && $0.delay == 8 && $0.completedAt == nil
        }
        XCTAssertTrue(row.exists, app.debugDescription)
        XCTAssertEqual(search.value as? String, appName(testCase, index: 2499))
        app.tabBars.buttons["Activity"].tap()
        XCTAssertTrue(app.navigationBars["Activity"].waitForExistence(timeout: 3), app.debugDescription)
        // Prove the tab switch happened while that exact request was still delayed.
        let stillPending = try XCTUnwrap(try stats().first { $0.id == delayed.id })
        XCTAssertNil(stillPending.completedAt, "Interaction must be checked during the 8-second fetch, not afterward")
        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 3), app.debugDescription)
        app.tabBars.buttons["Apps"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription)
        search.buttons["Clear text"].tap()
        search.typeText(appName(testCase, index: 0))
        XCTAssertTrue(app.scrollViews.buttons.matching(NSPredicate(format: "label CONTAINS %@", appName(testCase, index: 0))).firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        let completed = try waitForRequest("Observed delayed GET must eventually deliver the catalog", timeout: 15) {
            $0.id == delayed.id && $0.completedAt != nil && $0.delivered
        }
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(completed.completedAt) - completed.startedAt, 8)
    }
}
