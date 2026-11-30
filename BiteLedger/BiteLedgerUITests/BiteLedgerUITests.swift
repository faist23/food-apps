//
//  BiteLedgerUITests.swift
//  BiteLedgerUITests
//
//  Created by Craig Faist on 2/16/26.
//

import XCTest

final class BiteLedgerUITests: XCTestCase {

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.

        // In UI tests it is usually best to stop immediately when a failure occurs.
        continueAfterFailure = false

        // In UI tests it’s important to set the initial state - such as interface orientation - required for your tests before they run. The setUp method is a good place to do this.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    /// Smoke test: launch, visit every tab, and open/close the Add Food sheet. Catches
    /// screens that crash or fail to load (e.g. a store error screen) before a device does.
    @MainActor
    func testSmoke_everyTabLoads_andAddFoodSheetOpens() throws {
        let app = XCUIApplication()
        app.launch()

        let tabs = app.tabBars
        XCTAssertTrue(tabs.buttons["Today"].waitForExistence(timeout: 20), "app didn't reach the tab bar")
        XCTAssertFalse(app.staticTexts["Unable to Load Data"].exists, "store failed to open")

        // Today → Add Food sheet
        XCTAssertTrue(app.staticTexts["BREAKFAST"].waitForExistence(timeout: 10))
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Add Food'")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Add Food"].waitForExistence(timeout: 10), "Add Food sheet didn't open")
        XCTAssertTrue(app.textFields["Search"].exists)
        app.navigationBars["Add Food"].buttons["Cancel"].tap()
        XCTAssertTrue(app.staticTexts["BREAKFAST"].waitForExistence(timeout: 10), "Add Food sheet didn't close")

        // History
        tabs.buttons["History"].tap()
        XCTAssertTrue(app.staticTexts["Total Days"].waitForExistence(timeout: 15), "History didn't load")

        // Recipes
        tabs.buttons["Recipes"].tap()
        XCTAssertTrue(app.navigationBars["My Recipes"].waitForExistence(timeout: 10), "Recipes didn't load")

        // Settings
        tabs.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10), "Settings didn't load")
    }

    @MainActor
    func testLaunchPerformance() throws {
        // This measures how long it takes to launch your application.
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            XCUIApplication().launch()
        }
    }
}
