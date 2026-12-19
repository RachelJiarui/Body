import XCTest

/// Drives the real app: log a food from free text in two taps, undo it, stock the kitchen, and log from it.
final class MiseUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testLogFoodFromTextThenUndo() {
        let app = XCUIApplication()
        app.launchArguments = ["-inMemory"]
        app.launch()

        app.buttons["addFood"].tap()
        let search = app.textFields["foodSearch"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.typeText("2 eggs")

        let best = app.buttons["bestMatch"]
        XCTAssertTrue(best.waitForExistence(timeout: 5))
        XCTAssertTrue(best.label.contains("2 large"), best.label)
        best.tap()
        // Opens the amount screen with what was typed filled in, like every other result.
        let log = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Log · 143 kcal'")).firstMatch
        XCTAssertTrue(log.waitForExistence(timeout: 5), "amount screen, not logged straight away")
        log.tap()

        let row = app.buttons["Egg, 2 large, 143 calories"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "entry appears in today's log with its kcal")

        let undo = app.buttons["Undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 3), "toast offers undo")
        undo.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 3), "undo removes the entry")
    }

    func testAddFoodToKitchen() {
        let app = XCUIApplication()
        app.launchArguments = ["-inMemory"]
        app.launch()

        app.tabBars.buttons["Food"].tap()
        let input = app.textFields["fridgeInput"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("salmon, baby spinach, eggs")
        app.buttons["fridgeAdd"].tap()

        XCTAssertTrue(app.staticTexts["Salmon"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Baby spinach"].exists)
        XCTAssertTrue(app.staticTexts["Eggs"].exists)
        if app.keyboards.firstMatch.exists { app.buttons["Done"].firstMatch.tap() }

        // Delete a row; it leaves the list but stays in History.
        app.cells.containing(.staticText, identifier: "Eggs").firstMatch.swipeLeft()
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 3))
        delete.tap()
        XCTAssertTrue(app.staticTexts["Eggs"].waitForNonExistence(timeout: 3), "deleted from Food")
        app.buttons["foodHistory"].tap()
        let eggs = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Eggs' AND label CONTAINS 'Removed'")).firstMatch
        XCTAssertTrue(eggs.waitForExistence(timeout: 3), "history keeps deleted items")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Salmon' AND label CONTAINS 'On hand'")).firstMatch.exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Shopping list: type an item, tick it when bought, and it moves into the Food list.
        XCTAssertFalse(app.textFields["shoppingInput"].exists)
        app.buttons["shoppingList"].tap()
        XCTAssertTrue(app.navigationBars["Shopping List"].waitForExistence(timeout: 3))
        let list = app.textFields["shoppingInput"]
        XCTAssertTrue(list.waitForExistence(timeout: 2))
        list.tap()
        list.typeText("blueberr")
        let suggested = app.buttons["listSuggestion.Blueberries"]
        XCTAssertTrue(suggested.waitForExistence(timeout: 3), "same database as Log food")
        suggested.tap()
        XCTAssertTrue(app.buttons["buy.Blueberries"].waitForExistence(timeout: 3))
        list.tap()
        list.typeText("oat milk\n")
        let buy = app.buttons["buy.Oat milk"]
        XCTAssertTrue(buy.waitForExistence(timeout: 3))
        buy.tap()
        XCTAssertTrue(buy.waitForNonExistence(timeout: 3), "off the list once bought")

        app.navigationBars["Shopping List"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["shoppingList"].waitForExistence(timeout: 3))
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["Spices & sauces"].waitForExistence(timeout: 2), "seasonings live in the Food tab")
        // Spices & sauces: a normal list, added from the USDA spice and sauce data.
        let spice = app.textFields["spiceInput"]
        XCTAssertTrue(spice.waitForExistence(timeout: 2))
        spice.tap()
        spice.typeText("cumi")
        let cumin = app.buttons["spiceSuggestion.Cumin"]
        XCTAssertTrue(cumin.waitForExistence(timeout: 3), "USDA spices as you type")
        cumin.tap()
        let cuminRow = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '8 kcal'")).firstMatch
        XCTAssertTrue(cuminRow.waitForExistence(timeout: 3), "added as a list row with its nutrition (1 tsp cumin ≈ 8 kcal)")
        XCTAssertTrue(app.staticTexts["Cumin"].exists)

        app.swipeDown()
        XCTAssertTrue(app.staticTexts["Oat milk"].waitForExistence(timeout: 3), "bought food is back in the Food list")
    }

    func testAddFoodFromDatabaseSuggestions() {
        let app = XCUIApplication()
        app.launchArguments = ["-inMemory"]
        app.launch()

        app.tabBars.buttons["Food"].tap()
        let input = app.textFields["fridgeInput"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("blueberr")
        let pick = app.buttons["addSuggestion.Blueberries"]
        XCTAssertTrue(pick.waitForExistence(timeout: 3), "USDA suggestions while typing, as in Log food")
        pick.tap()
        XCTAssertTrue(app.staticTexts["Blueberries"].waitForExistence(timeout: 3))
        let line = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '84 kcal'")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 3), "added with its nutrition")
    }

    func testLogFromFoodOnHand() {
        let app = XCUIApplication()
        app.launchArguments = ["-inMemory"]
        app.launch()

        app.tabBars.buttons["Food"].tap()
        let input = app.textFields["fridgeInput"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("kale")
        app.buttons["fridgeAdd"].tap()
        XCTAssertTrue(app.staticTexts["Kale"].waitForExistence(timeout: 3))
        if app.keyboards.firstMatch.exists { app.buttons["Done"].firstMatch.tap() }

        app.tabBars.buttons["Today"].tap()
        XCTAssertTrue(app.buttons["addFood"].waitForExistence(timeout: 5))
        app.buttons["addFood"].tap()
        let item = app.buttons["onHand.Kale"]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "food on hand is listed in Log food")
        item.tap()

        let left = app.staticTexts["leftAfter"]
        XCTAssertTrue(left.waitForExistence(timeout: 5), "opens the check screen, doesn't log straight away")
        XCTAssertTrue(left.label.hasSuffix("¾ left"), left.label)
        let log = app.buttons.matching(NSPredicate(format: "label MATCHES 'Log [0-9]+ kcal'")).firstMatch
        XCTAssertTrue(log.exists)
        log.tap()

        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Kale,'")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "entry appears in today's log")
        app.tabBars.buttons["Food"].tap()
        let badge = app.descendants(matching: .any)["amountLeft"]
        XCTAssertTrue(badge.waitForExistence(timeout: 3))
        XCTAssertEqual(badge.label, "¾ left", "kale drops by one quarter")
    }

    func testWeightOncePerDay() {
        let app = XCUIApplication()
        app.launchArguments = ["-inMemory"]
        app.launch()

        app.tabBars.buttons["Me"].tap()
        let field = app.textFields["weightInput"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("142.4")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 2), "Done closes the number pad")
        app.buttons["Log weight"].tap()

        XCTAssertTrue(app.staticTexts["weightLogged"].waitForExistence(timeout: 3) || app.otherElements["weightLogged"].exists,
                      "logged state replaces the input")
        XCTAssertFalse(app.textFields["weightInput"].exists, "no second weigh-in today")
    }

    /// A saved recipe shows its source, ingredient count, servings and numbered steps.
    func testSavedRecipeDetail() {
        let app = XCUIApplication()
        app.launchArguments = ["-inMemory", "-seedDemo", "-tab", "meals"]
        app.launch()
        app.swipeUp()
        let order = app.segmentedControls["recipeOrder"]
        XCTAssertTrue(order.waitForExistence(timeout: 5))
        order.buttons["Newest"].tap()   // the order is remembered between runs
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Miso Butter Salmon'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("5 ingredients") && row.label.contains("serves 2"), row.label)
        XCTAssertTrue(row.label.contains(#/~[0-9]+ kcal · 32 g protein per serving/#), row.label)
        XCTAssertFalse(row.label.contains("@example"), row.label)
        row.tap()
        XCTAssertTrue(app.buttons["recipeSourceLink"].waitForExistence(timeout: 3) || app.links["recipeSourceLink"].exists,
                      "links back to the video")
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '@example'")).firstMatch.exists)
        XCTAssertTrue(app.buttons["ingredient.scallions"].label.contains("~2"), "a guessed amount is marked")
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["Bake 12 minutes at 400°F."].waitForExistence(timeout: 3), "numbered steps")
    }

    /// Recipe ingredients show what you have; tapping one shows its matching key, which the dropdown changes;
    /// "Not the same" undoes a match; Food items show their key too.
    func testIngredientMatchingKeys() {
        let app = XCUIApplication()
        app.launchArguments = ["-inMemory", "-seedDemo", "-tab", "meals"]
        app.launch()
        app.swipeUp()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Miso Butter Salmon'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()

        let salmon = app.buttons["ingredient.salmon"]
        XCTAssertTrue(salmon.waitForExistence(timeout: 3))
        XCTAssertEqual(salmon.value as? String, "You have it")
        XCTAssertTrue(salmon.label.contains("You have: Salmon fillet"), salmon.label)
        XCTAssertTrue(app.staticTexts["Ingredients 5 · have 2"].exists, "header counts what you have")
        let butter = app.buttons["ingredient.butter"]
        XCTAssertEqual(butter.value as? String, "Not in Food")

        // Tap → matching key → type to filter → pick.
        butter.tap()
        let link = app.buttons["matchKeyLink"]
        XCTAssertTrue(link.waitForExistence(timeout: 3))
        XCTAssertTrue(link.label.contains("butter"), link.label)
        link.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        search.tap()
        search.typeText("hon")
        let honey = app.buttons["key.honey"]
        XCTAssertTrue(honey.waitForExistence(timeout: 3), "filtered to honey")
        XCTAssertFalse(app.buttons["key.salmon"].exists, "filter hides other keys")
        honey.tap()
        XCTAssertTrue(app.buttons["matchKeyLink"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["matchKeyLink"].label.contains("honey"), app.buttons["matchKeyLink"].label)
        XCTAssertTrue(app.buttons["matchKeyLink"].label.contains("Set by you"))
        app.navigationBars.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Ingredients 5 · have 3"].waitForExistence(timeout: 3))

        // Not the same.
        salmon.tap()
        XCTAssertTrue(app.buttons["notTheSame"].waitForExistence(timeout: 3))
        app.buttons["notTheSame"].tap()
        XCTAssertTrue(app.staticTexts["Nothing in your Food matches"].waitForExistence(timeout: 3))
        app.navigationBars.buttons["Done"].tap()
        XCTAssertEqual(app.buttons["ingredient.salmon"].value as? String, "Not in Food")

        // A Food item shows its key.
        app.tabBars.buttons["Food"].tap()
        let spinach = app.staticTexts["Baby spinach"].firstMatch
        XCTAssertTrue(spinach.waitForExistence(timeout: 5))
        spinach.tap()
        let itemKey = app.buttons["matchKeyLink"]
        XCTAssertTrue(itemKey.waitForExistence(timeout: 3))
        XCTAssertTrue(itemKey.label.contains("spinach") && itemKey.label.contains("Automatic"), itemKey.label)
    }

    /// "What I have" orders saved recipes by how much of each is in Food, and says what's missing.
    func testSortSavedRecipesByWhatIHave() {
        let app = XCUIApplication()
        app.launchArguments = ["-inMemory", "-seedDemo", "-tab", "meals"]
        app.launch()
        app.swipeUp()
        let order = app.segmentedControls["recipeOrder"]
        XCTAssertTrue(order.waitForExistence(timeout: 5))
        // The choice is remembered in UserDefaults, which outlive -inMemory runs (and a launch-argument override
        // would pin it), so start from "Newest" by tapping it.
        order.buttons["Newest"].tap()
        let sort = order.buttons["What I have"]
        func recipeRows() -> [String] {
            app.buttons.allElementsBoundByIndex.map(\.label).filter { $0.contains("Miso Butter Salmon") || $0.contains("Garlic Spinach Eggs") }
        }
        XCTAssertTrue(recipeRows().first?.contains("Miso Butter Salmon") == true, "newest first by default: \(recipeRows())")
        sort.tap()
        let rows = recipeRows()
        XCTAssertTrue(rows.first?.contains("Garlic Spinach Eggs") == true, "\(rows)")
        XCTAssertTrue(rows.first?.contains("Have 3 of 4") == true, "\(rows)")
        XCTAssertTrue(rows.first?.contains("need garlic") == true, "\(rows)")
        XCTAssertTrue(rows.last?.contains(#/~[0-9]+ kcal · 32 g protein per serving/#) == true, "\(rows)")
        XCTAssertTrue(rows.last?.contains("Have 2 of 5") == true, "\(rows)")
    }

    /// Paste a link → an import row appears in Saved Recipes (it reads, or explains what's missing).
    func testSaveRecipeFromLink() {
        let app = XCUIApplication()
        app.launchArguments = ["-inMemory", "-tab", "meals"]
        app.launch()
        app.navigationBars.buttons["Add"].tap()
        app.buttons["Save recipe from link"].tap()
        let field = app.textFields["recipeLink"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["saveRecipe"].isEnabled, "nothing to save yet")
        field.tap()
        field.typeText("https://www.tiktok.com/@example/video/1234567890")
        app.buttons["saveRecipe"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["recipeImport"].firstMatch.waitForExistence(timeout: 5))
    }

    /// Saves screenshots for design review. Skipped unless SCREENSHOT_DIR is set (TEST_RUNNER_SCREENSHOT_DIR=… xcodebuild test).
    func testScreenshots() throws {
        let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] ?? ""
        try XCTSkipIf(dir.isEmpty, "SCREENSHOT_DIR not set")
        let app = XCUIApplication()
        app.launchArguments = ["-inMemory", "-seedDemo"]
        app.launch()
        func snap(_ name: String) {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
        app.buttons["addFood"].tap()
        XCTAssertTrue(app.buttons["onHand.Salmon fillet"].waitForExistence(timeout: 5))
        snap("log-on-hand")
        app.buttons["onHand.Salmon fillet"].tap()
        XCTAssertTrue(app.staticTexts["leftAfter"].waitForExistence(timeout: 5))
        snap("log-from-food")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 3))
        app.buttons["Close"].tap()

        app.tabBars.buttons["Food"].tap()
        let add = app.textFields["fridgeInput"]
        add.tap()
        add.typeText("blue")
        snap("food-add-suggestions")
        add.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4))
        app.buttons["Done"].firstMatch.tap()
        app.staticTexts["Greek yogurt"].tap()
        XCTAssertTrue(app.navigationBars["Edit item"].waitForExistence(timeout: 3))
        app.segmentedControls["expiryMode"].buttons["Expires on"].tap()
        snap("food-item-expiry")
        app.buttons["Done"].firstMatch.tap()
        app.buttons["foodHistory"].tap()
        XCTAssertTrue(app.navigationBars["History"].waitForExistence(timeout: 3))
        snap("food-history")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        app.tabBars.buttons["Me"].tap()
        app.navigationBars.buttons["gearshape"].firstMatch.tap()
        snap("settings")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        app.swipeUp()
        snap("me-liked")
        defer {
            app.buttons["Done"].firstMatch.tap()
            app.tabBars.buttons["Meals"].tap()
            app.swipeUp()
            app.segmentedControls["recipeOrder"].buttons["Newest"].tap()
            Thread.sleep(forTimeInterval: 1)
            snap("meals-saved-recipes")
            app.segmentedControls["recipeOrder"].buttons["What I have"].tap()
            Thread.sleep(forTimeInterval: 1)
            snap("meals-saved-recipes-by-kitchen")
            app.segmentedControls["recipeOrder"].buttons["Newest"].tap()
            app.swipeDown()
            app.buttons.matching(NSPredicate(format: "label CONTAINS 'Miso Butter Salmon'")).firstMatch.tap()
            snap("saved-recipe-detail")
            app.buttons["ingredient.butter"].tap()
            _ = app.buttons["matchKeyLink"].waitForExistence(timeout: 3)
            snap("ingredient-match-sheet")
            app.buttons["matchKeyLink"].tap()
            let search = app.searchFields.firstMatch
            _ = search.waitForExistence(timeout: 3)
            search.tap()
            search.typeText("but")
            sleep(1)
            snap("match-key-picker")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            app.navigationBars.buttons.element(boundBy: 0).tap()
            app.navigationBars.buttons["Done"].tap()
            app.swipeUp()
            snap("saved-recipe-steps")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            app.swipeDown()
            app.navigationBars.buttons["Add"].tap()
            app.buttons["Save recipe from link"].tap()
            snap("save-recipe-sheet")
        }
        let field = app.textFields["likedInput"]
        field.tap()
        field.typeText("bluberies")
        snap("me-liked-typing")
    }
}


extension XCUIElement {
    func waitForHittable(timeout: TimeInterval) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if exists && isHittable { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return exists && isHittable
    }
}
