import XCTest

final class ExperienceUITests: XCTestCase {
	private func openTab(_ title: String, initialTab: String, appearance: String? = nil) -> XCUIApplication {
		continueAfterFailure = false
		let app = XCUIApplication(bundleIdentifier: "app.batsign.ios")
		app.launchArguments += ["-BatSign.defaultTab", initialTab]
		if let appearance { app.launchArguments += ["-BatSign.userInterfaceStyle", appearance] }
		app.launch()
		let tab = app.tabBars.buttons[title]
		XCTAssertTrue(tab.waitForExistence(timeout: 15), app.debugDescription)
		tab.tap()
		return app
	}

	private func openApps(appearance: String? = nil) -> XCUIApplication {
		openTab("Apps", initialTab: "apps", appearance: appearance)
	}

	private func assertSingleNavigationTitle(_ title: String, in app: XCUIApplication) {
		let bars = app.navigationBars.matching(identifier: title)
		XCTAssertTrue(bars.firstMatch.waitForExistence(timeout: 10), app.debugDescription)
		XCTAssertEqual(bars.count, 1, app.debugDescription)
		XCTAssertEqual(bars.firstMatch.staticTexts.matching(identifier: title).count, 1, app.debugDescription)
	}

	private func openCertificateSheet() -> XCUIApplication {
		let app = openTab("Settings", initialTab: "settings")
		let certificates = app.buttons["Certificates"].firstMatch
		XCTAssertTrue(certificates.waitForExistence(timeout: 10), app.debugDescription)
		certificates.tap()
		assertSingleNavigationTitle("Certificates", in: app)
		let add = app.navigationBars["Certificates"].buttons["Add Certificate"]
		XCTAssertTrue(add.waitForExistence(timeout: 10), app.debugDescription)
		add.tap()
		assertSingleNavigationTitle("Add certificate", in: app)
		return app
	}

	private func waitForDismissal(_ element: XCUIElement) {
		let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
		XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 10), .completed)
	}

	// Live-feed integration coverage: these two tests require the configured
	// sources to serve the named apps. Remote availability/content is not deterministic.
	func testSearchAndDetailReturnPreserveResults() {
		let app = openApps()
		let search = app.searchFields.firstMatch
		XCTAssertTrue(search.waitForExistence(timeout: 30), app.debugDescription)
		search.tap()
		search.typeText("youtube")
		let youtube = app.scrollViews.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "YouTube")).firstMatch
		XCTAssertTrue(youtube.waitForExistence(timeout: 45), app.debugDescription)
		search.buttons["Clear text"].tap()
		search.typeText("telegram")
		XCTAssertEqual(search.value as? String, "telegram")
		let telegram = app.scrollViews.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Telegram")).firstMatch
		XCTAssertTrue(telegram.waitForExistence(timeout: 15), app.debugDescription)
		let label = telegram.label
		telegram.tap()
		let back = app.navigationBars.buttons.matching(NSPredicate(format: "label == 'Apps' OR label == 'Back'")).firstMatch
		XCTAssertTrue(back.waitForExistence(timeout: 10), app.debugDescription)
		back.tap()
		XCTAssertTrue(app.scrollViews.buttons[label].exists, app.debugDescription)
		XCTAssertFalse(app.staticTexts["No Matches"].exists)
		XCTAssertFalse(app.staticTexts["Searching Sources"].exists)
		XCTAssertEqual(app.searchFields.firstMatch.value as? String, "telegram")
	}

	func testRefreshKeepsCatalogUsable() {
		let app = openApps()
		let search = app.searchFields.firstMatch
		XCTAssertTrue(search.waitForExistence(timeout: 30), app.debugDescription)
		search.tap()
		search.typeText("telegram")
		let result = app.scrollViews.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Telegram")).firstMatch
		// Establish that this source's row is loaded before testing retention.
		// An arbitrary catalog row does not imply Telegram's feed has arrived.
		XCTAssertTrue(result.waitForExistence(timeout: 45), "Live-feed prerequisite did not load: " + app.debugDescription)
		let label = result.label
		let resultsList = app.scrollViews.containing(.button, identifier: label).firstMatch
		XCTAssertTrue(resultsList.isHittable, app.debugDescription)
		resultsList.swipeDown()
		XCTAssertTrue(app.scrollViews.buttons[label].exists, "Refresh must retain the already loaded search result: " + app.debugDescription)
		XCTAssertEqual(search.value as? String, "telegram")
		XCTAssertFalse(app.staticTexts["No Matches"].exists)
		XCTAssertFalse(app.staticTexts["Searching Sources"].exists)
		search.buttons["Clear text"].tap()
		search.typeText("telegram")
		XCTAssertTrue(result.waitForExistence(timeout: 15), "Search must work over the retained catalog during refresh: " + app.debugDescription)
	}

	// Local UI coverage below does not fetch a fixture, refresh sources, or
	// depend on catalog/download contents. App startup may still perform background networking.
	func testToolbarRespectsBothAppearances() {
		for (style, name) in [("2", "Dark"), ("1", "Light")] {
			let app = openApps(appearance: style)
			assertSingleNavigationTitle("Apps", in: app)
			let toolbar = app.navigationBars["Apps"]
			let importer = toolbar.buttons["Import IPA"]
			XCTAssertTrue(importer.waitForExistence(timeout: 10), app.debugDescription)
			XCTAssertTrue(importer.isHittable)
			XCTAssertEqual(toolbar.buttons.count, 1, "Apps exposes only Import IPA: " + app.debugDescription)
			XCTAssertEqual(toolbar.buttons.matching(identifier: "Import IPA").count, 1)
			let attachment = XCTAttachment(screenshot: toolbar.screenshot())
			attachment.name = "Apps toolbar - \(name)"
			attachment.lifetime = .keepAlways
			add(attachment)
			app.terminate()
		}
	}

	func testLocalTabNavigationHasSingleTitles() {
		let app = openTab("Activity", initialTab: "activity")
		let tabs = app.tabBars.firstMatch
		XCTAssertEqual(tabs.buttons.count, 3, app.debugDescription)
		for title in ["Activity", "Apps", "Settings", "Activity"] {
			let tab = tabs.buttons[title]
			XCTAssertTrue(tab.isHittable, app.debugDescription)
			tab.tap()
			assertSingleNavigationTitle(title, in: app)
			XCTAssertEqual(app.navigationBars.count, 1, app.debugDescription)
			XCTAssertTrue(tab.isSelected, app.debugDescription)
		}
	}

	func testActivityToolbarMenuFilterAndInstallStatusSheet() {
		let app = openTab("Activity", initialTab: "activity")
		assertSingleNavigationTitle("Activity", in: app)
		let toolbar = app.navigationBars["Activity"]
		let filter = toolbar.buttons["activity-filter"]
		XCTAssertTrue(filter.waitForExistence(timeout: 10), app.debugDescription)
		XCTAssertEqual(toolbar.buttons.matching(identifier: "activity-filter").count, 1)
		XCTAssertTrue(filter.isHittable)
		// Each choice is presented by the toolbar menu, not an inline segmented control.
		XCTAssertEqual(app.segmentedControls.count, 0, app.debugDescription)
		for choice in ["Imports", "Signed", "All"] {
			filter.tap()
			for title in ["All", "Signed", "Imports"] {
				XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 5), app.debugDescription)
			}
			app.buttons[choice].tap()
			XCTAssertTrue(filter.waitForExistence(timeout: 5), app.debugDescription)
			// Native menu pickers may expose selection in either label or value.
			let selection = filter.label + " " + (filter.value as? String ?? "")
			XCTAssertTrue(selection.contains(choice), "Expected \(choice), got \(selection)")
			assertSingleNavigationTitle("Activity", in: app)
		}
		let status = toolbar.buttons["activity-install-status"]
		XCTAssertEqual(toolbar.buttons.matching(identifier: "activity-install-status").count, 1)
		XCTAssertEqual(status.label, "Install status")
		XCTAssertTrue(status.isHittable)
		status.tap()
		assertSingleNavigationTitle("Install Status", in: app)
		let sheetTitle = app.navigationBars["Install Status"]
		let done = sheetTitle.buttons["Done"]
		XCTAssertTrue(done.isHittable, app.debugDescription)
		done.tap()
		waitForDismissal(sheetTitle)
		XCTAssertTrue(status.isHittable, app.debugDescription)
	}

	func testSettingsTelegramRowAndCertificateNavigation() {
		let app = openTab("Settings", initialTab: "settings")
		assertSingleNavigationTitle("Settings", in: app)
		let telegram = app.staticTexts["Join BatSign Telegram channel"]
		XCTAssertTrue(telegram.waitForExistence(timeout: 10), app.debugDescription)
		XCTAssertEqual(app.staticTexts.matching(identifier: "Join BatSign Telegram channel").count, 1)
		XCTAssertTrue(telegram.isHittable)
		// Do not activate the external Telegram link.
		let certificates = app.buttons["Certificates"].firstMatch
		XCTAssertTrue(certificates.isHittable, app.debugDescription)
		certificates.tap()
		assertSingleNavigationTitle("Certificates", in: app)
		let back = app.navigationBars["Certificates"].buttons.matching(
			NSPredicate(format: "label == 'Settings' OR label == 'Back'")
		).firstMatch
		XCTAssertTrue(back.waitForExistence(timeout: 5), app.debugDescription)
		back.tap()
		assertSingleNavigationTitle("Settings", in: app)
		XCTAssertTrue(telegram.isHittable, app.debugDescription)
	}

	func testCertificateSheetHasPlainTextRowsAndSaveDisabledWithoutFiles() {
		let app = openCertificateSheet()
		let toolbar = app.navigationBars["Add certificate"]
		for title in ["Import Certificate File", "Import Provisioning File"] {
			let rows = app.buttons.matching(identifier: title)
			XCTAssertEqual(rows.count, 1, app.debugDescription)
			let row = rows.firstMatch
			XCTAssertTrue(row.isHittable)
			XCTAssertEqual(row.label, title)
			XCTAssertEqual(row.value as? String, "Not selected")
			XCTAssertEqual(row.images.count, 0, "File import rows must remain text-only.")
		}
		for heading in ["Files", "Password", "Certificate name"] {
			// Grouped Form headers may be uppercased by the system.
			let headers = app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", heading))
			XCTAssertEqual(headers.count, 1, app.debugDescription)
		}
		XCTAssertTrue(app.secureTextFields["Enter Password"].exists, app.debugDescription)
		XCTAssertTrue(app.textFields["Nickname (Optional)"].exists, app.debugDescription)
		let save = toolbar.buttons["Save"]
		XCTAssertTrue(save.exists)
		XCTAssertFalse(save.isEnabled)
		XCTAssertEqual(save.value as? String, "Unavailable")
		XCTAssertEqual(toolbar.buttons.matching(identifier: "Save").count, 1)
		XCTAssertEqual(toolbar.buttons.matching(identifier: "Cancel").count, 1)
		toolbar.buttons["Cancel"].tap()
		waitForDismissal(toolbar)
		assertSingleNavigationTitle("Certificates", in: app)
	}

	func testCertificateSheetCancelDiscardsUnsavedName() {
		let app = openCertificateSheet()
		let name = app.textFields["Nickname (Optional)"]
		XCTAssertTrue(name.waitForExistence(timeout: 5), app.debugDescription)
		name.tap()
		name.typeText("Unsaved local certificate")
		let sheet = app.navigationBars["Add certificate"]
		XCTAssertFalse(sheet.buttons["Save"].isEnabled)
		sheet.buttons["Cancel"].tap()
		waitForDismissal(sheet)
		assertSingleNavigationTitle("Certificates", in: app)
		app.navigationBars["Certificates"].buttons["Add Certificate"].tap()
		assertSingleNavigationTitle("Add certificate", in: app)
		XCTAssertEqual(name.value as? String, "Nickname (Optional)")
		XCTAssertFalse(sheet.buttons["Save"].isEnabled)
		sheet.buttons["Cancel"].tap()
		waitForDismissal(sheet)
	}
}
