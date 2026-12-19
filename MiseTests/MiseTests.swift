import XCTest
import SwiftData
import UIKit
@testable import Mise

// MARK: - Free-text quantity parsing

final class QuantityParserTests: XCTestCase {
    func testCountsUnitsAndFractions() {
        XCTAssertEqual(QuantityParser.parse("2 eggs"), ParsedQuantity(amount: 2, unit: nil, rest: "eggs", hadAmount: true))
        XCTAssertEqual(QuantityParser.parse("1 1/2 cups blueberries"), ParsedQuantity(amount: 1.5, unit: "cup", rest: "blueberries", hadAmount: true))
        XCTAssertEqual(QuantityParser.parse("½ avocado"), ParsedQuantity(amount: 0.5, unit: nil, rest: "avocado", hadAmount: true))
        XCTAssertEqual(QuantityParser.parse("150g salmon"), ParsedQuantity(amount: 150, unit: "g", rest: "salmon", hadAmount: true))
        XCTAssertEqual(QuantityParser.parse("a banana"), ParsedQuantity(amount: 1, unit: nil, rest: "banana", hadAmount: true))
        XCTAssertEqual(QuantityParser.parse("2 tbsp of peanut butter"), ParsedQuantity(amount: 2, unit: "tbsp", rest: "peanut butter", hadAmount: true))
        XCTAssertEqual(QuantityParser.parse("2 large eggs").unit, "large")
        XCTAssertEqual(QuantityParser.parse("greek yogurt"), ParsedQuantity(amount: 1, unit: nil, rest: "greek yogurt", hadAmount: false))
        // "2%" is part of the name, not an amount.
        XCTAssertEqual(QuantityParser.parse("2% milk").rest, "2% milk")
    }
}

// MARK: - Bundled USDA whole-foods table

final class FoodDatabaseTests: XCTestCase {
    let db = FoodDatabase.shared

    func testTableLoadsAndIsWellFormed() {
        XCTAssertGreaterThan(db.foods.count, 300)
        XCTAssertEqual(Set(db.foods.map(\.n)).count, db.foods.count, "names must be unique")
        for f in db.foods {
            XCTAssertGreaterThanOrEqual(f.kcal, 0, f.n)
            XCTAssertLessThan(f.kcal, 950, f.n)
            XCTAssertGreaterThan(f.defaultPortion.g, 0, f.n)
        }
    }

    func testParsesEverydayPhrases() throws {
        let eggs = try XCTUnwrap(db.parse("2 eggs"))
        XCTAssertEqual(eggs.food.n, "Egg")
        XCTAssertEqual(eggs.grams, 100, accuracy: 0.1)
        XCTAssertEqual(eggs.label, "2 large")
        XCTAssertEqual(eggs.nutrients.kcal, 143, accuracy: 1)
        XCTAssertEqual(eggs.nutrients.protein, 12.6, accuracy: 0.1)

        let berries = try XCTUnwrap(db.parse("1 cup blueberries"))
        XCTAssertEqual(berries.grams, 148, accuracy: 0.1)
        XCTAssertEqual(berries.nutrients.fiber, 3.6, accuracy: 0.1)

        XCTAssertEqual(try XCTUnwrap(db.parse("150g chicken breast")).food.n, "Chicken breast")
        XCTAssertEqual(try XCTUnwrap(db.parse("150g chicken breast")).grams, 150, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(db.parse("0.5 avocado")).grams, 100, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(db.parse("3 strawberries")).grams, 36, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(db.parse("3 almonds")).grams, 3.6, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(db.parse("1 tsp olive oil")).grams, 4.5, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(db.parse("2 tbsp peanut butter")).grams, 32, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(db.parse("1 slice sourdough bread")).grams, 50, accuracy: 0.1)
    }

    func testSugarAndSodiumFromUSDA() throws {
        let berries = try XCTUnwrap(db.parse("1 cup blueberries"))
        XCTAssertEqual(berries.nutrients.sugar, 14.7, accuracy: 0.1, "9.96 g/100 g × 148 g")
        let egg = try XCTUnwrap(db.parse("2 eggs"))
        XCTAssertEqual(egg.nutrients.sodium, 142, accuracy: 1)
        XCTAssertGreaterThan(try XCTUnwrap(db.foods.first { $0.n == "Pancakes" }).sug, 0, "stand-in where USDA lists none")
    }

    func testOldMealsStillLoad() throws {
        let old = #"[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Egg","amount":"2 large","nutrients":{"kcal":143,"protein":12.6,"fiber":0,"iron":1.75,"vitC":0,"potassium":138},"isEstimate":false}]"#
        let ings = try JSONDecoder().decode([Ingredient].self, from: Data(old.utf8))
        XCTAssertEqual(ings.first?.nutrients.kcal, 143)
        XCTAssertEqual(ings.first?.nutrients.sugar, 0, "old iron is dropped, not read as sugar")
    }

    func testDoesNotGuessWrongFoods() {
        XCTAssertNil(db.parse("chicken broth"), "must not match chicken breast")
        XCTAssertNil(db.parse("small bag of doritos"), "loose text goes to the AI estimate instead")
        XCTAssertNil(db.parse("2 milk"), "a bare count of a liquid is ambiguous")
    }

    func testSearchRanking() {
        XCTAssertEqual(db.search("greek yogurt").first?.n, "Greek yogurt, nonfat plain")
        XCTAssertTrue(db.search("blueberr").contains { $0.n == "Blueberries" }, "prefix search while typing")
        XCTAssertEqual(db.search("brussel sprouts").first?.n, "Brussels sprouts")
    }
}

// MARK: - Fridge logic

@MainActor
final class FridgeTests: XCTestCase {
    var container: ModelContainer!
    var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try ModelContainer(for: Food.self, LogEntry.self, FridgeItem.self, PurchaseRecord.self, ShoppingItem.self, Meal.self, WeightEntry.self,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    func testShelfLife() {
        XCTAssertEqual(ShelfLife.days(for: "Salmon fillet"), 2)
        XCTAssertEqual(ShelfLife.days(for: "Pasture-raised eggs"), 28)
        XCTAssertEqual(ShelfLife.days(for: "Grapefruit"), 21)
        XCTAssertEqual(ShelfLife.days(for: "Ground flaxseed"), 180)
        XCTAssertEqual(ShelfLife.days(for: "Ground beef"), 2)
        XCTAssertEqual(ShelfLife.days(for: "Baby spinach"), 5)
        XCTAssertEqual(ShelfLife.days(for: "Mystery item"), 7)
    }

    func testFreshness() {
        let cal = Calendar.current
        let past = FridgeItem(name: "Spinach", addedAt: cal.date(byAdding: .day, value: -6, to: .now)!, shelfDays: 5)
        let soon = FridgeItem(name: "Avocado", addedAt: cal.date(byAdding: .day, value: -4, to: .now)!, shelfDays: 5)
        let fresh = FridgeItem(name: "Eggs", shelfDays: 28)
        [past, soon, fresh].forEach(context.insert)
        XCTAssertEqual(past.freshness(), .past)
        XCTAssertEqual(soon.freshness(), .soon)
        XCTAssertEqual(fresh.freshness(), .fresh)
        XCTAssertEqual([fresh, soon, past].sorted(by: FridgeItem.urgencySort).map(\.name), ["Spinach", "Avocado", "Eggs"])
    }

    func testExpiryModes() {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        func day(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: today)! }

        let milk = FridgeItem(name: "Milk", addedAt: day(-10), shelfDays: 7)
        context.insert(milk)
        milk.setExpiry(.date)
        XCTAssertEqual(milk.expiresOn, day(-3), "switching keeps the same end date")
        XCTAssertEqual(milk.freshness(), .past)
        milk.setExpiresOn(day(10))
        XCTAssertEqual(milk.daysLeft(), 10)
        XCTAssertEqual(milk.freshness(), .fresh)
        XCTAssertEqual(milk.shelfDays, 20, "span from purchase to the printed date")
        milk.setExpiresOn(day(2))
        XCTAssertEqual(milk.freshness(), .soon, "last quarter of a 12-day span")
        XCTAssertEqual(milk.statusText(), "Expires in 2d")

        milk.setExpiry(.keeps)
        XCTAssertEqual(milk.shelfDays, 12)
        XCTAssertEqual(milk.daysLeft(), 2, "switching back keeps the same end date")

        milk.setExpiry(.none)
        XCTAssertFalse(milk.tracksFreshness)
        XCTAssertEqual(milk.freshness(), .fresh, "no date is never flagged")
        XCTAssertEqual(milk.statusText(), "No date")
        let soon = FridgeItem(name: "Spinach", addedAt: day(-4), shelfDays: 5)
        context.insert(soon)
        XCTAssertEqual([milk, soon].sorted(by: FridgeItem.urgencySort).map(\.name), ["Spinach", "Milk"], "no date sorts last")

        let cheese = FridgeItem(name: "Cheese", addedAt: day(-5), shelfDays: 28)
        context.insert(cheese)
        cheese.setExpiry(.date)
        cheese.setExpiresOn(day(15))
        cheese.restock()
        XCTAssertEqual(cheese.expiresOn, day(20), "a restocked dated item gets a new date the same span away")
        let snap = cheese.snapshot
        let copy = snap.make()
        XCTAssertEqual(copy.expiry, .date)
        XCTAssertEqual(copy.expiresOn, day(20), "undo keeps the date")
    }

    func testNameMatching() {
        let eggs = FridgeItem(name: "Pasture-raised eggs", shelfDays: 28)
        let spinach = FridgeItem(name: "Baby spinach", shelfDays: 5)
        let yogurt = FridgeItem(name: "Fage 0% Greek Yogurt", shelfDays: 12)
        [eggs, spinach, yogurt].forEach(context.insert)
        let items = [eggs, spinach, yogurt]
        XCTAssertTrue(NameMatch.bestFridgeMatch(for: "Egg", in: items) === eggs)
        XCTAssertTrue(NameMatch.bestFridgeMatch(for: "Spinach, cooked", in: items) === spinach)
        XCTAssertTrue(NameMatch.bestFridgeMatch(for: "Greek yogurt, nonfat plain", in: items) === yogurt)
        XCTAssertNil(NameMatch.bestFridgeMatch(for: "Salmon", in: items))
    }

    func testLoggingUsesUpFridgeAndUndoRestores() throws {
        let eggs = FridgeItem(name: "Pasture-raised eggs", shelfDays: 28, level: 1)
        let spinach = FridgeItem(name: "Baby spinach", shelfDays: 5, level: 3)
        context.insert(eggs); context.insert(spinach)

        let out = Journal.log(name: "Egg", servingLabel: "2 large", perServing: Nutrients(kcal: 143, protein: 12.6),
                              isEstimate: false, source: "test", day: .now, context: context)
        XCTAssertTrue(out.message.contains("used up"), out.message)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<LogEntry>()), 1)
        XCTAssertEqual(try context.fetch(FetchDescriptor<FridgeItem>()).map(\.name), ["Baby spinach"])

        out.undo()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<LogEntry>()), 0)
        let names = try context.fetch(FetchDescriptor<FridgeItem>()).map(\.name).sorted()
        XCTAssertEqual(names, ["Baby spinach", "Pasture-raised eggs"])
    }

    func testLoggingMealDrawsDownEachIngredientOnce() throws {
        let spinach = FridgeItem(name: "Baby spinach", shelfDays: 5, level: 3)
        let eggs = FridgeItem(name: "Eggs", shelfDays: 28, level: 4)
        context.insert(spinach); context.insert(eggs)
        let meal = Meal(name: "Scramble", servings: 2, ingredients: [
            Ingredient(name: "Egg", amount: "3 large", nutrients: Nutrients(kcal: 215, protein: 19)),
            Ingredient(name: "Spinach", amount: "2 cups", nutrients: Nutrients(kcal: 14, protein: 1.7, fiber: 1.3)),
        ])
        context.insert(meal)
        Journal.logMeal(meal, day: .now, context: context)

        XCTAssertEqual(spinach.level, 2)
        XCTAssertEqual(eggs.level, 3)
        XCTAssertEqual(meal.timesMade, 1)
        let entry = try XCTUnwrap(context.fetch(FetchDescriptor<LogEntry>()).first)
        XCTAssertEqual(entry.total.kcal, (215 + 14) / 2, accuracy: 0.01, "logs one of two servings")
    }

    // MARK: Logging from the Food tab

    private func yogurtTub(servings: Double = 4, level: Int = 4) -> FridgeItem {
        let tub = FridgeItem(name: "Greek yogurt", shelfDays: 12, level: level)
        tub.servingLabel = "1 cup (170 g)"
        tub.nutrients = Nutrients(kcal: 100, protein: 17)
        tub.source = FoodSource.openFoodFacts.rawValue
        tub.setPackageServings(servings)
        context.insert(tub)
        return tub
    }

    func testAmountLeftStaysInStep() {
        let tub = yogurtTub(servings: 8)
        XCTAssertEqual(tub.servingsLeft, 8)
        tub.setServingsLeft(5)
        XCTAssertEqual(tub.level, 3, "5 of 8 shows three quarters")
        tub.setServingsLeft(0.5)
        XCTAssertEqual(tub.level, 1, "any amount left shows one segment")
        tub.setLevel(2)
        XCTAssertEqual(tub.servingsLeft, 4)
        tub.setPackageServings(4)
        XCTAssertEqual(tub.servingsLeft, 2, "changing the package size keeps the share left")
        XCTAssertEqual(tub.amountText, "2 of 4 servings")

        let loose = FridgeItem(name: "Kale", shelfDays: 6, level: 3)
        loose.setPackageServings(6)
        XCTAssertEqual(loose.servingsLeft, 4.5, "a known size starts from the quarters shown")
        XCTAssertEqual(FoodPlace.guess(shelfDays: 180), .pantry)
        XCTAssertEqual(FridgeItem(name: "Rice", shelfDays: 180).foodPlace, .pantry)
    }

    func testLoggingKitchenItemAddsNutrientsAndDrawsDownServings() throws {
        let tub = yogurtTub()
        var d = try XCTUnwrap(FoodDraft.forItem(tub, foods: []))
        XCTAssertEqual(d.servingLabel, "1 cup (170 g)")
        XCTAssertEqual(d.pantry?.packageServings, 4)
        d.servings = 1.5

        let out = Journal.logFromPantry(tub, draft: d, day: .now, context: context)
        let entry = try XCTUnwrap(context.fetch(FetchDescriptor<LogEntry>()).first)
        XCTAssertEqual(entry.total.kcal, 150, accuracy: 0.01)
        XCTAssertEqual(entry.total.protein, 25.5, accuracy: 0.01)
        XCTAssertEqual(tub.servingsLeft, 2.5, accuracy: 0.001)
        XCTAssertEqual(tub.level, 3)
        XCTAssertTrue(out.message.contains("2.5 left"), out.message)
        XCTAssertEqual(try context.fetch(FetchDescriptor<Food>()).map(\.name), ["Greek yogurt"], "saved for one tap")

        out.undo()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<LogEntry>()), 0)
        XCTAssertEqual(tub.servingsLeft, 4)
        XCTAssertEqual(tub.level, 4)
    }

    func testLoggingLastServingsRemovesItemAndUndoBringsItBack() throws {
        let tub = yogurtTub(servings: 2)
        var d = try XCTUnwrap(FoodDraft.forItem(tub, foods: []))
        d.servings = 2
        let out = Journal.logFromPantry(tub, draft: d, day: .now, context: context)
        XCTAssertTrue(out.message.contains("used up"), out.message)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<FridgeItem>()), 0)

        out.undo()
        let back = try XCTUnwrap(context.fetch(FetchDescriptor<FridgeItem>()).first)
        XCTAssertEqual(back.name, "Greek yogurt")
        XCTAssertEqual(back.servingsLeft, 2, "restored exactly, nutrition included")
        XCTAssertEqual(back.kcal, 100)
    }

    func testPackageSizeEnteredWhileLogging() throws {
        let kale = FridgeItem(name: "Kale", shelfDays: 6, level: 4)
        context.insert(kale)
        var d = try XCTUnwrap(FoodDraft.forItem(kale, foods: []), "kale is in the USDA table")
        XCTAssertEqual(d.source, .wholeFoods)
        XCTAssertEqual(d.pantry?.afterText(eating: 1), "¾ left", "unknown size: one quarter")
        d.pantry?.packageServings = 5
        XCTAssertEqual(d.pantry?.afterText(eating: 1), "4 of 5 servings left")
        Journal.logFromPantry(kale, draft: d, day: .now, context: context)
        XCTAssertEqual(kale.packageServings, 5)
        XCTAssertEqual(kale.servingsLeft, 4)
        XCTAssertTrue(kale.hasNutrition, "nutrition is kept for next time")
    }

    func testTypedLogDrawsDownByCalories() throws {
        let tub = yogurtTub()
        Journal.log(name: "Greek yogurt, nonfat plain", servingLabel: "2 cups", perServing: Nutrients(kcal: 200, protein: 34),
                    isEstimate: false, source: "test", day: .now, context: context)
        XCTAssertEqual(tub.servingsLeft, 2, accuracy: 0.001, "200 kcal ÷ 100 kcal per serving")
    }

    func testMealDrawsDownIngredientsByShareEaten() throws {
        let tub = yogurtTub()
        let meal = Meal(name: "Yogurt bowls", servings: 2, ingredients: [
            Ingredient(name: "Greek yogurt", amount: "2 cups", nutrients: Nutrients(kcal: 200, protein: 34)),
        ])
        context.insert(meal)
        Journal.logMeal(meal, day: .now, context: context)
        XCTAssertEqual(tub.servingsLeft, 3, accuracy: 0.001, "one of two servings uses half the yogurt")
    }

    func testSavedFoodMatchesKitchenItemByBarcode() throws {
        let chips = FridgeItem(name: "Classic Potato Chips", shelfDays: 180)
        chips.barcode = "028400090858"
        chips.servingLabel = "1 oz"; chips.kcal = 160
        chips.setPackageServings(8)
        let other = FridgeItem(name: "Chips", shelfDays: 180)
        context.insert(chips); context.insert(other)
        let food = Food(name: "Lay's", barcode: "028400090858", servingLabel: "1 oz", nutrients: Nutrients(kcal: 160),
                        source: "test", isEstimate: false)
        context.insert(food)
        Journal.logFood(food, servings: 2, day: .now, context: context)
        XCTAssertEqual(chips.servingsLeft, 6, accuracy: 0.001)
        XCTAssertEqual(other.level, 4)
    }

    func testCorrectionUpdatesSavedFoodByBarcode() throws {
        let saved = Food(name: "100% organic butter beans", barcode: "0661475004605", servingLabel: "0.5 cup (130 g)",
                         nutrients: Nutrients(kcal: 179, protein: 10), source: FoodSource.openFoodFacts.rawValue, isEstimate: false)
        context.insert(saved)
        let can = FridgeItem(name: "Butter beans", shelfDays: 180)
        can.barcode = "661475004605"
        can.servingLabel = "0.5 cup (130 g)"
        can.nutrients = Nutrients(kcal: 100, protein: 6)
        can.source = FoodSource.manual.rawValue
        context.insert(can)
        KitchenSync.saveCorrection(can, context: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Food>()), 1, "updates the saved copy, no duplicate")
        XCTAssertEqual(saved.kcal, 100)
        XCTAssertEqual(saved.source, FoodSource.manual.rawValue)
        XCTAssertNotNil(saved.correctedAt, "dated, so only a newer USDA record can replace it")
    }

    private func ymd(_ y: Int, _ m: Int, _ d: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: y, month: m, day: d))!
    }

    private func usdaRecord(kcal: Double, dated: Date?) -> ProductInfo {
        ProductInfo(name: "Butter beans", brand: "", barcode: "661475004605", servingLabel: "0.5 cup (130 g)",
                    nutrients: Nutrients(kcal: kcal), source: .usdaBranded, dataDate: dated)
    }

    func testCorrectionWinsUnlessUSDAIsNewer() {
        let saved = Food(name: "Butter beans", barcode: "661475004605", servingLabel: "0.5 cup (130 g)",
                         nutrients: Nutrients(kcal: 100), source: FoodSource.manual.rawValue, isEstimate: false)
        saved.dataDate = ymd(2017, 3, 1)
        saved.correctedAt = ymd(2026, 12, 12)
        XCTAssertFalse(BarcodeService.supersedes(usdaRecord(kcal: 179, dated: ymd(2017, 3, 1)), saved), "the old record you corrected")
        XCTAssertFalse(BarcodeService.supersedes(usdaRecord(kcal: 179, dated: ymd(2025, 6, 1)), saved), "older than your correction")
        XCTAssertFalse(BarcodeService.supersedes(usdaRecord(kcal: 179, dated: nil), saved), "undated never replaces")
        XCTAssertTrue(BarcodeService.supersedes(usdaRecord(kcal: 105, dated: ymd(2027, 1, 5)), saved), "label changed after you corrected it")

        // Saved before correction dates existed: as of when it was saved, never the old record.
        let old = Food(name: "Butter beans", barcode: "661475004605", servingLabel: "0.5 cup (130 g)",
                       nutrients: Nutrients(kcal: 100), source: FoodSource.manual.rawValue, isEstimate: false)
        old.createdAt = ymd(2026, 12, 1)
        XCTAssertFalse(BarcodeService.supersedes(usdaRecord(kcal: 179, dated: ymd(2017, 3, 1)), old))

        // Not corrected: a newer record than the one saved replaces it.
        let plain = Food(name: "Eggs", barcode: "1", servingLabel: "1 egg", nutrients: Nutrients(kcal: 70),
                         source: FoodSource.openFoodFacts.rawValue, isEstimate: false)
        plain.dataDate = ymd(2020, 1, 1)
        XCTAssertTrue(BarcodeService.supersedes(usdaRecord(kcal: 72, dated: ymd(2022, 1, 1)), plain))
    }

    func testAdoptingNewerUSDADataUpdatesSavedFoodAndItems() throws {
        let saved = Food(name: "Butter beans", barcode: "0661475004605", servingLabel: "0.5 cup (130 g)",
                         nutrients: Nutrients(kcal: 100), source: FoodSource.manual.rawValue, isEstimate: false)
        saved.correctedAt = ymd(2026, 12, 12)
        context.insert(saved)
        let can = FridgeItem(name: "Butter beans", shelfDays: 180)
        can.barcode = "661475004605"
        can.nutrients = Nutrients(kcal: 100)
        context.insert(can)
        let fresh = usdaRecord(kcal: 105, dated: ymd(2027, 1, 5))
        XCTAssertEqual(KitchenSync.adoptedNote(fresh, wasCorrected: true), "Newer USDA data (2027) replaced your numbers")
        KitchenSync.adopt(fresh, into: saved, context: context)
        XCTAssertEqual(saved.kcal, 105)
        XCTAssertNil(saved.correctedAt)
        XCTAssertEqual(saved.source, FoodSource.usdaBranded.rawValue)
        XCTAssertEqual(can.kcal, 105, "the can in Food updates too")
    }

    func testEditingAScannedFoodInTheLogEditorIsACorrection() {
        var d = FoodDraft(product: usdaRecord(kcal: 179, dated: ymd(2017, 3, 1)))
        var unchanged = d
        unchanged.servings = 2
        unchanged.markCorrection()
        XCTAssertNil(unchanged.correctedAt, "logging more servings isn't a correction")
        XCTAssertEqual(unchanged.source, .usdaBranded)

        d.perServing.kcal = 100
        d.markCorrection(now: ymd(2026, 12, 17))
        XCTAssertEqual(d.correctedAt, ymd(2026, 12, 17))
        XCTAssertEqual(d.source, .manual, "your numbers, so no old-data nudge")
    }

    func testCacheKeepsCorrectionUnlessNumbersChange() {
        let f = Journal.cache(name: "Butter beans", brand: "", barcode: "661475004605", servingLabel: "0.5 cup (130 g)",
                              nutrients: Nutrients(kcal: 100), source: FoodSource.manual.rawValue, isEstimate: false,
                              correctedAt: ymd(2026, 12, 12), context: context)
        Journal.cache(name: "Butter beans", brand: "", barcode: "661475004605", servingLabel: "0.5 cup (130 g)",
                      nutrients: Nutrients(kcal: 100), source: FoodSource.manual.rawValue, isEstimate: false, context: context)
        XCTAssertEqual(f.correctedAt, ymd(2026, 12, 12), "logging it again keeps the correction")
        Journal.cache(name: "Butter beans", brand: "", barcode: "661475004605", servingLabel: "0.5 cup (130 g)",
                      nutrients: Nutrients(kcal: 179), source: FoodSource.usdaBranded.rawValue, isEstimate: false, context: context)
        XCTAssertNil(f.correctedAt, "replaced by other numbers")
    }

    // MARK: Purchase history

    private func records() throws -> [PurchaseRecord] {
        try context.fetch(FetchDescriptor<PurchaseRecord>(sortBy: [SortDescriptor(\.boughtAt)]))
    }

    func testHistoryRecordsUseUpAndUndo() throws {
        let tub = yogurtTub(servings: 1)
        PurchaseHistory.bought(tub, context: context)
        XCTAssertEqual(try records().map(\.status), [.onHand])

        var d = try XCTUnwrap(FoodDraft.forItem(tub, foods: []))
        d.servings = 1
        let out = Journal.logFromPantry(tub, draft: d, day: .now, context: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<FridgeItem>()), 0)
        let r = try XCTUnwrap(records().first)
        XCTAssertEqual(r.status, .usedUp, "the item is gone but its purchase stays in history")
        XCTAssertNotNil(r.finishedAt)
        XCTAssertEqual(r.kcal, 100, "nutrition is kept for adding it again")

        out.undo()
        XCTAssertEqual(r.status, .onHand)
        XCTAssertNil(r.finishedAt)
        XCTAssertEqual(try context.fetch(FetchDescriptor<FridgeItem>()).first?.purchaseID, r.id, "restored item keeps its record")
    }

    func testRestockStartsANewPurchase() throws {
        let kale = FridgeItem(name: "Kale", shelfDays: 6)
        context.insert(kale)
        PurchaseHistory.bought(kale, context: context)
        kale.restock()
        PurchaseHistory.bought(kale, context: context)
        XCTAssertEqual(try records().map(\.status), [.restocked, .onHand])
        PurchaseHistory.finished(kale, .removed, context: context)
        XCTAssertEqual(try records().last?.status, .removed)
    }

    func testBackfillAndAddAgain() throws {
        let tub = yogurtTub(servings: 4)
        tub.barcode = "0661475004605"
        PurchaseHistory.backfill(context: context)
        let r = try XCTUnwrap(records().first)
        XCTAssertEqual(tub.purchaseID, r.id, "items from before the history get a record")
        PurchaseHistory.backfill(context: context)
        XCTAssertEqual(try records().count, 1, "backfill runs once per item")

        PurchaseHistory.finished(tub, .usedUp, context: context)
        context.delete(tub)
        let again = PurchaseHistory.addAgain(r, context: context)
        XCTAssertEqual(again.name, "Greek yogurt")
        XCTAssertEqual(again.kcal, 100, "comes back with its nutrition")
        XCTAssertEqual(again.packageServings, 4)
        XCTAssertEqual(again.servingsLeft, 4, "as a full package")
        XCTAssertEqual(try records().count, 2, "adding again is a new purchase")
    }

    // MARK: Shopping list

    func testMealThatUsesUpFoodsListsThemAndUndoTakesThemOff() throws {
        let eggs = FridgeItem(name: "Eggs", shelfDays: 28, level: 1)
        let spinach = FridgeItem(name: "Baby spinach", shelfDays: 5, level: 1)
        let rice = FridgeItem(name: "Rice", shelfDays: 180, level: 4)
        [eggs, spinach, rice].forEach(context.insert)
        [eggs, spinach, rice].forEach { PurchaseHistory.bought($0, context: context) }
        let meal = Meal(name: "Fried rice", ingredients: [
            Ingredient(name: "Egg", amount: "2 large", nutrients: Nutrients(kcal: 143)),
            Ingredient(name: "Spinach", amount: "1 cup", nutrients: Nutrients(kcal: 7)),
            Ingredient(name: "Rice", amount: "1 cup", nutrients: Nutrients(kcal: 200)),
        ])
        context.insert(meal)

        let out = Journal.logMeal(meal, day: .now, context: context)
        XCTAssertEqual(Set(out.usedUp), ["Eggs", "Baby spinach"], "the alert names what ran out")
        XCTAssertEqual(ToastCenter.list(["Eggs", "Baby spinach"]), "Eggs and Baby spinach")
        XCTAssertEqual(Set(try context.fetch(FetchDescriptor<ShoppingItem>()).map(\.name)), ["Eggs", "Baby spinach"])
        XCTAssertEqual(rice.level, 3, "rice is still on hand, not on the list")

        out.undo()
        out.undo()   // the alert's Undo after the toast's: harmless
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ShoppingItem>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<LogEntry>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<FridgeItem>()), 3, "undo once, not twice")
    }

    func testBuyingFromTheListRestoresTheFood() throws {
        let tub = yogurtTub(servings: 1)
        PurchaseHistory.bought(tub, context: context)
        var d = try XCTUnwrap(FoodDraft.forItem(tub, foods: []))
        d.servings = 1
        Journal.logFromPantry(tub, draft: d, day: .now, context: context)
        let entry = try XCTUnwrap(context.fetch(FetchDescriptor<ShoppingItem>()).first)
        XCTAssertNil(ShoppingList.add(name: "greek YOGURT", context: context), "no duplicates")

        let back = ShoppingList.bought(entry, context: context)
        XCTAssertEqual(back.name, "Greek yogurt")
        XCTAssertEqual(back.kcal, 100, "nutrition comes back from the purchase history")
        XCTAssertEqual(back.servingsLeft, 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ShoppingItem>()), 0, "off the list")

        let typed = try XCTUnwrap(ShoppingList.add(name: "Oat milk", context: context))
        let milk = ShoppingList.bought(typed, context: context)
        XCTAssertEqual(milk.shelfDays, 7)
        XCTAssertNotNil(milk.purchaseID, "buying is a purchase in history")
    }

    func testNutrientUpgradeFillsWhatTheTableKnows() throws {
        let egg = try XCTUnwrap(FoodDatabase.shared.parse("2 eggs"))
        let meal = Meal(name: "Eggs", ingredients: [
            Ingredient(name: egg.food.name, amount: egg.label, nutrients: Nutrients(kcal: egg.nutrients.kcal, protein: 12.6)),
            Ingredient(name: "Mystery sauce", amount: "1 tbsp", nutrients: Nutrients(kcal: 40)),
        ])
        context.insert(meal)
        let entry = LogEntry(date: .now, name: egg.food.name, servingLabel: egg.label, servings: 1,
                             perServing: Nutrients(kcal: egg.nutrients.kcal), isEstimate: false, source: FoodSource.wholeFoods.rawValue)
        context.insert(entry)
        let defaults = UserDefaults(suiteName: "upgrade-test")!
        defaults.removePersistentDomain(forName: "upgrade-test")
        NutrientUpgrade.runOnce(context: context, defaults: defaults)
        XCTAssertEqual(meal.ingredients[0].nutrients.sodium, 142, accuracy: 1)
        XCTAssertEqual(meal.ingredients[1].nutrients.sodium, 0, "unknown foods are left alone")
        XCTAssertEqual(entry.sodium, 142, accuracy: 1)
        XCTAssertTrue(defaults.bool(forKey: NutrientUpgrade.flag))
    }

    func testTypedItemsGetNutritionFromTheSameDatabase() throws {
        let berries = FridgeItem(name: "Blueberries", shelfDays: 5)
        let broth = FridgeItem(name: "Chicken broth", shelfDays: 7)
        let eggs = FridgeItem(name: "Organic eggs", shelfDays: 28)
        [berries, broth, eggs].forEach(context.insert)
        let saved = Food(name: "Organic eggs", brand: "Vital Farms", barcode: "0861745000027", servingLabel: "1 egg (50 g)",
                         nutrients: Nutrients(kcal: 70, protein: 6.25, sodium: 71.4), source: FoodSource.openFoodFacts.rawValue, isEstimate: false)
        context.insert(saved)

        berries.autofillNutrition(foods: [saved])
        XCTAssertEqual(berries.servingLabel, "1 cup")
        XCTAssertEqual(berries.kcal, 84, accuracy: 1)
        XCTAssertEqual(berries.source, FoodSource.wholeFoods.rawValue)
        broth.autofillNutrition(foods: [saved])
        XCTAssertFalse(broth.hasNutrition, "no loose match: chicken broth is not chicken breast")
        eggs.autofillNutrition(foods: [saved])
        XCTAssertEqual(eggs.sodium, 71.4, "your saved food wins over the USDA table")
        XCTAssertEqual(eggs.brand, "Vital Farms")

        XCTAssertEqual(FoodDatabase.matchSaved("eggs", in: [saved]).first?.name, "Organic eggs", "same search as Log food")
    }

    func testSpicesAndSaucesFromTheDatabase() {
        let db = FoodDatabase.shared
        XCTAssertEqual(db.searchSeasonings("cumin").first?.name, "Cumin")
        XCTAssertEqual(db.searchSeasonings("cumin").first?.defaultPortion.l, "1 tsp, whole")
        XCTAssertEqual(db.searchSeasonings("worcest").first?.name, "Worcestershire sauce")
        XCTAssertEqual(db.searchSeasonings("worcest").first?.defaultPortion.l, "1 tbsp")
        XCTAssertNotNil(db.seasoningMatch("garlic powder"))
        XCTAssertNil(db.seasoningMatch("garlic"), "fresh garlic is produce")
        XCTAssertNil(db.seasoningMatch("sugar"), "sugar isn't a seasoning")
        XCTAssertTrue(db.searchSeasonings("soy sauce").first?.isSeasoning == true)
    }

    func testSpicesArentDrawnDownWithoutAPackageSize() {
        let cumin = FridgeItem(name: "Cumin", shelfDays: 365, place: .spices)
        cumin.fileAsSeasoning()
        context.insert(cumin)
        XCTAssertEqual(cumin.expiry, ExpiryMode.none)
        XCTAssertFalse(cumin.tracksAmount)
        cumin.use(servings: 1)
        XCTAssertEqual(cumin.level, 4, "a teaspoon doesn't empty a quarter of the jar")
        var d = FoodDraft(); d.attach(cumin)
        XCTAssertEqual(d.pantry?.afterText(eating: 1), "Not tracked")
        cumin.setPackageServings(20)
        cumin.use(servings: 2)
        XCTAssertEqual(cumin.servingsLeft, 18, "tracked once you set the jar size")
    }

    func testSeasoningsMoveFromSettingsIntoFood() throws {
        let defaults = UserDefaults(suiteName: "spices-test-\(UUID())")!
        let settings = AppSettings.shared
        let before = settings.pantry
        defer { settings.pantry = before }
        settings.pantry = ["soy sauce", "gochujang"]
        SpiceMigration.runOnce(settings: settings, defaults: defaults, context: context)
        let items = try context.fetch(FetchDescriptor<FridgeItem>())
        XCTAssertEqual(Set(items.map(\.name)), ["Soy sauce", "Gochujang"])
        XCTAssertTrue(items.allSatisfy { $0.foodPlace == .spices })
        XCTAssertTrue(try XCTUnwrap(items.first { $0.name == "Soy sauce" }).hasNutrition)
        XCTAssertTrue(settings.pantry.isEmpty)
        SpiceMigration.runOnce(settings: settings, defaults: defaults, context: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<FridgeItem>()), 2, "runs once")
    }

    func testBuyingAUSDAItemFromTheListFillsNutrition() throws {
        let s = try XCTUnwrap(ShoppingList.add(name: "Blueberries", context: context))
        let item = ShoppingList.bought(s, context: context)
        XCTAssertEqual(item.servingLabel, "1 cup")
        XCTAssertEqual(item.kcal, 84, accuracy: 1)
    }

    func testCacheDeduplicatesByBarcode() throws {
        Journal.cache(name: "Chips", brand: "Lay's", barcode: "028400090858", servingLabel: "1 oz", nutrients: Nutrients(kcal: 160),
                      source: "test", isEstimate: false, context: context)
        Journal.cache(name: "Classic Chips", brand: "Lay's", barcode: "028400090858", servingLabel: "1 oz", nutrients: Nutrients(kcal: 160),
                      source: "test", isEstimate: false, context: context)
        XCTAssertEqual(try context.fetch(FetchDescriptor<Food>()).map(\.name), ["Classic Chips"])
    }

    func testRankingPrefersAgingIngredients() {
        let old = FridgeItem(name: "Baby spinach", addedAt: Calendar.current.date(byAdding: .day, value: -7, to: .now)!, shelfDays: 5)
        context.insert(old)
        let a = Meal(name: "Spinach omelet", ingredients: [Ingredient(name: "Spinach", amount: "1 cup", nutrients: Nutrients(kcal: 300, protein: 25))])
        let b = Meal(name: "Toast", ingredients: [Ingredient(name: "White bread", amount: "2 slices", nutrients: Nutrients(kcal: 300, protein: 25))])
        context.insert(a); context.insert(b)
        let ranked = MealRanker.rank(meals: [b, a], fridge: [old], liked: [], mode: .lose)
        XCTAssertEqual(ranked.first?.meal.name, "Spinach omelet")
        XCTAssertTrue(ranked.first!.reasons.contains { $0.text.contains("past prime") })
    }
}

// MARK: - Foods I like

final class LikedFoodsTests: XCTestCase {
    func testPluralsAndTyposCollapseToOneFood() throws {
        var list: [LikedFood] = []
        guard case let .added(b) = LikedFoods.add("blueberries", to: &list) else { return XCTFail() }
        XCTAssertEqual(b.name, "Blueberries")
        XCTAssertEqual(b.group, .fruit)
        XCTAssertTrue(b.superfood)
        XCTAssertEqual(LikedFoods.add("blueberry", to: &list), .duplicate(b))
        XCTAssertEqual(LikedFoods.add("Bluberries", to: &list), .duplicate(b), "typo is recognized")
        XCTAssertEqual(LikedFoods.add("  ", to: &list), .empty)
        XCTAssertEqual(list.count, 1)
    }

    func testCorrectedNamesGroupsAndStars() throws {
        let typo = try XCTUnwrap(LikedFoods.resolve("brocolli"))
        XCTAssertEqual(typo.name, "Broccoli")
        XCTAssertEqual(typo.group, .veg)
        XCTAssertTrue(typo.superfood)

        let eggs = try XCTUnwrap(LikedFoods.resolve("eggs"))
        XCTAssertEqual(eggs.name, "Eggs", "keeps your wording when it's only a plural")
        XCTAssertEqual(eggs.group, .protein)
        XCTAssertFalse(eggs.superfood)

        XCTAssertEqual(LikedFoods.resolve("greek yogurt")?.name, "Greek yogurt")
        XCTAssertEqual(LikedFoods.resolve("greek yogurt")?.group, .dairy)
        XCTAssertEqual(LikedFoods.resolve("salmon")?.superfood, true)
        XCTAssertEqual(LikedFoods.resolve("lentils")?.group, .legume)
        XCTAssertEqual(LikedFoods.resolve("walnuts")?.group, .nuts)
        XCTAssertEqual(LikedFoods.resolve("iceberg lettuce")?.superfood, false)
        XCTAssertEqual(LikedFoods.resolve("white rice")?.group, .grain)

        let unknown = try XCTUnwrap(LikedFoods.resolve("dragon fruit"))
        XCTAssertEqual(unknown.name, "Dragon fruit")
        XCTAssertEqual(unknown.group, .other)
    }

    func testMigrationMergesOldDuplicates() {
        let list = LikedFoods.migrate(["blueberry", "blueberries", "eggs", "salmon"])
        XCTAssertEqual(list.map(\.name), ["Blueberry", "Eggs", "Salmon"])
        XCTAssertEqual(LikedFoods.sorted(list).map(\.group), [.fruit, .protein, .protein])
    }

    func testEditDistance() {
        XCTAssertEqual(FoodDatabase.editDistance("bluberry", "blueberry"), 1)
        XCTAssertEqual(FoodDatabase.editDistance("kitten", "sitting"), 3)
        XCTAssertNil(FoodDatabase.shared.closeSpelling("beans and rice"), "no forced guesses")
    }
}

// MARK: - Weight: one weigh-in per day

@MainActor
final class WeightTests: XCTestCase {
    func testOneWeighInPerDay() throws {
        let container = try ModelContainer(for: WeightEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: .now)!
        let evening = noon.addingTimeInterval(6 * 3600)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: noon)!

        XCTAssertNotNil(WeightLog.record(142, at: noon, context: context))
        XCTAssertNil(WeightLog.record(150, at: evening, context: context), "second weigh-in the same day is refused")
        XCTAssertEqual(WeightLog.entry(on: evening, context: context)?.pounds, 142, "the first one is kept")
        XCTAssertNotNil(WeightLog.record(141.6, at: tomorrow, context: context), "a new day takes a new weigh-in")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WeightEntry>()), 2)
    }
}

// MARK: - Barcode parsing (fixtures are trimmed real API responses)

final class BarcodeTests: XCTestCase {
    let off = #"{"code": "0028400090858", "status": 1, "product": {"product_name": "Classic Potato Chips", "brands": "Lay's", "serving_size": "1 portion (28.3 g)", "serving_quantity": 28.3, "nutriments": {"energy-kcal_100g": 565.371024734982, "energy-kcal_serving": 160, "fiber_100g": 3.53356890459364, "fiber_serving": 1, "sugars_100g": 3.5, "sugars_serving": 1, "sodium_100g": 0.6, "sodium_serving": 0.17, "potassium_100g": 1.23674911660777, "potassium_serving": 0.35, "proteins_100g": 7.06713780918728, "proteins_serving": 2}}}"#

    let usda = #"{"totalHits": 1, "foods": [{"fdcId": 2756888, "description": "Fage Total 0% Nonfat Greek Strained Yogurt", "gtinUpc": "00689544083016", "brandOwner": "", "brandName": "Fage", "servingSize": 180.0, "servingSizeUnit": "g", "householdServingFullText": "", "foodNutrients": [{"nutrientId": 1003, "nutrientName": "Protein", "unitName": "G", "value": 10.0}, {"nutrientId": 1008, "nutrientName": "Energy", "unitName": "KCAL", "value": 50.0}, {"nutrientId": 1079, "nutrientName": "Fiber, total dietary", "unitName": "G", "value": 0.0}]}]}"#

    func testOpenFoodFactsPerServingAndMineralUnits() throws {
        let p = try XCTUnwrap(BarcodeService.parseOFF(Data(off.utf8), code: "028400090858"))
        XCTAssertEqual(p.name, "Classic Potato Chips")
        XCTAssertEqual(p.brand, "Lay's")
        XCTAssertEqual(p.servingLabel, "1 portion (28.3 g)")
        XCTAssertEqual(p.nutrients.kcal, 160, accuracy: 0.01)
        XCTAssertEqual(p.nutrients.protein, 2, accuracy: 0.01)
        XCTAssertEqual(p.nutrients.sugar, 1, accuracy: 0.001, "sugar stays in grams")
        XCTAssertEqual(p.nutrients.potassium, 350, accuracy: 0.01)
        XCTAssertEqual(p.nutrients.sodium, 170, accuracy: 0.01, "OFF sodium grams must become mg")
        XCTAssertEqual(p.source, .openFoodFacts)
    }

    func testOpenFoodFactsFallsBackTo100g() throws {
        let json = #"{"status": 1, "product": {"product_name": "Oat Bar", "nutriments": {"energy-kcal_100g": 400, "proteins_100g": 10}}}"#
        let p = try XCTUnwrap(BarcodeService.parseOFF(Data(json.utf8), code: "1"))
        XCTAssertEqual(p.servingLabel, "100 g")
        XCTAssertEqual(p.nutrients.kcal, 400)
        XCTAssertNil(BarcodeService.parseOFF(Data(#"{"status": 0}"#.utf8), code: "1"))
    }

    func testUSDAScalesToServingAndMatchesPaddedUPC() throws {
        let p = try XCTUnwrap(BarcodeService.parseUSDA(Data(usda.utf8), code: "689544083016"))
        XCTAssertEqual(p.brand, "Fage")
        XCTAssertEqual(p.servingLabel, "180 g")
        XCTAssertEqual(p.nutrients.kcal, 90, accuracy: 0.01)
        XCTAssertEqual(p.nutrients.protein, 18, accuracy: 0.01)
        XCTAssertNil(BarcodeService.parseUSDA(Data(usda.utf8), code: "123456789012"), "different product")
    }

    func testPackageServings() throws {
        let json = #"{"status": 1, "product": {"product_name": "Chips", "serving_size": "28 g", "serving_quantity": 28, "product_quantity": "226", "nutriments": {"energy-kcal_serving": 160}}}"#
        XCTAssertEqual(try XCTUnwrap(BarcodeService.parseOFF(Data(json.utf8), code: "1")).packageServings, 8, "226 g ÷ 28 g, to the nearest half")
        XCTAssertEqual(try XCTUnwrap(BarcodeService.parseOFF(Data(off.utf8), code: "1")).packageServings, 0, "unknown package size")
        XCTAssertEqual(BarcodeService.metricAmount("16 oz/454 g"), 454)
        XCTAssertEqual(BarcodeService.metricAmount("1.5 L"), 1500)
        XCTAssertEqual(BarcodeService.metricAmount("12 OZ"), 0)
        XCTAssertEqual(BarcodeService.packageServings(454, serving: 170), 2.5)
        XCTAssertEqual(BarcodeService.packageServings(20, serving: 28), 0, "less than one serving is not a package count")
    }

    func testUSDAKeepsNewestRecordAndItsDate() throws {
        let json = #"{"foods": [{"description": "BUTTER BEANS", "gtinUpc": "661475004605", "servingSize": 130, "servingSizeUnit": "g", "publishedDate": "2022-12-22", "modifiedDate": "2017-07-14", "foodNutrients": [{"nutrientId": 1008, "value": 138}]}, {"description": "BUTTER BEANS", "gtinUpc": "0661475004605", "servingSize": 130, "servingSizeUnit": "g", "publishedDate": "2025-06-01", "modifiedDate": "2025-05-20", "foodNutrients": [{"nutrientId": 1008, "value": 77}]}]}"#
        let p = try XCTUnwrap(BarcodeService.parseUSDA(Data(json.utf8), code: "661475004605"))
        XCTAssertEqual(p.nutrients.kcal, 100, accuracy: 0.2, "the 2025 record: 77 kcal/100 g × 130 g")
        XCTAssertEqual(DataAge.year(p.dataDate), "2025", "age is when the maker last changed the label data")
    }

    func testOpenFoodFactsDateAndPickingTheNewerSource() throws {
        let json = #"{"status": 1, "product": {"product_name": "Beans", "last_modified_t": 1587654646, "nutriments": {"energy-kcal_100g": 138}}}"#
        let off = try XCTUnwrap(BarcodeService.parseOFF(Data(json.utf8), code: "1"))
        XCTAssertEqual(DataAge.year(off.dataDate), "2020")

        var usda = off
        usda.source = .usdaBranded
        usda.dataDate = BarcodeService.day("2025-05-20")
        XCTAssertEqual(BarcodeService.newer(usda, off, preferFirst: false)?.source, .usdaBranded, "newer data wins")
        usda.dataDate = BarcodeService.day("2017-07-14")
        XCTAssertEqual(BarcodeService.newer(usda, off, preferFirst: true)?.source, .openFoodFacts, "even over a personal-key preference")
        usda.dataDate = nil
        var undated = off
        undated.dataDate = nil
        XCTAssertEqual(BarcodeService.newer(usda, undated, preferFirst: true)?.source, .usdaBranded, "no dates: USDA with a key")
        XCTAssertEqual(BarcodeService.newer(usda, undated, preferFirst: false)?.source, .openFoodFacts, "no dates: OFF without one")
        XCTAssertEqual(BarcodeService.newer(nil, off, preferFirst: true)?.source, .openFoodFacts)
    }

    func testStaleData() {
        let now = BarcodeService.day("2026-12-16")!
        let old = BarcodeService.day("2020-04-23")
        let recent = BarcodeService.day("2025-06-01")
        XCTAssertTrue(DataAge.isStale(old, source: FoodSource.openFoodFacts.rawValue, now: now))
        XCTAssertFalse(DataAge.isStale(recent, source: FoodSource.usdaBranded.rawValue, now: now))
        XCTAssertFalse(DataAge.isStale(old, source: FoodSource.label.rawValue, now: now), "a label photo is never stale")
        XCTAssertFalse(DataAge.isStale(nil, source: FoodSource.openFoodFacts.rawValue, now: now), "unknown age is not flagged")
        XCTAssertEqual(DataAge.badge(source: FoodSource.openFoodFacts.rawValue, date: old), "Open Food Facts · 2020")
        XCTAssertEqual(DataAge.badge(source: FoodSource.manual.rawValue, date: old), "Manual")
    }

    func testSameCodeIgnoresLeadingZeros() {
        XCTAssertTrue(BarcodeService.sameCode("0661475004605", "661475004605"))
        XCTAssertFalse(BarcodeService.sameCode("661475004605", "661475004606"))
        XCTAssertFalse(BarcodeService.sameCode("", ""), "no code never matches")
    }

    func testUPCVariantsAndTidy() {
        XCTAssertEqual(BarcodeService.upcVariants("689544083016"), ["689544083016", "0689544083016", "00689544083016"])
        XCTAssertTrue(BarcodeService.upcVariants("0028400090858").contains("028400090858"))
        XCTAssertEqual(BarcodeService.tidy("FAGE TOTAL 0% YOGURT"), "Fage Total 0% Yogurt")
        XCTAssertEqual(BarcodeService.tidy("Lay's Classic"), "Lay's Classic")
    }
}

// MARK: - OpenAI request/response handling (no network)

final class AIServiceTests: XCTestCase {
    func testRequestBody() throws {
        let body = AIService.body(model: .luna, instructions: "sys", content: [AIService.text("hi")], schemaName: "food",
                                  schema: Schemas.food, maxTokens: 100, effort: "low")
        XCTAssertEqual(body["model"] as? String, "gpt-6-luna")
        XCTAssertEqual(body["instructions"] as? String, "sys")
        XCTAssertEqual(body["max_output_tokens"] as? Int, 100)
        XCTAssertEqual(body["store"] as? Bool, false)
        XCTAssertEqual((body["reasoning"] as? [String: Any])?["effort"] as? String, "low")
        let format = try XCTUnwrap((body["text"] as? [String: Any])?["format"] as? [String: Any])
        XCTAssertEqual(format["type"] as? String, "json_schema")
        XCTAssertEqual(format["name"] as? String, "food")
        XCTAssertEqual(format["strict"] as? Bool, true)
        XCTAssertNil(body["temperature"])
        XCTAssertTrue(JSONSerialization.isValidJSONObject(body))

        let img = AIService.image(UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10)).image { _ in })
        XCTAssertEqual(img["type"] as? String, "input_image")
        XCTAssertTrue((img["image_url"] as? String ?? "").hasPrefix("data:image/jpeg;base64,"))
        XCTAssertEqual(AIService.text("x")["type"] as? String, "input_text")
    }

    /// Strict structured outputs require additionalProperties:false and every property listed in required.
    func testSchemasAreStrict() {
        func check(_ node: Any, path: String) {
            guard let obj = node as? [String: Any] else { return }
            if obj["type"] as? String == "object" {
                let props = obj["properties"] as? [String: Any] ?? [:]
                XCTAssertEqual(obj["additionalProperties"] as? Bool, false, path)
                XCTAssertEqual(Set(obj["required"] as? [String] ?? []), Set(props.keys), path)
                for (k, v) in props { check(v, path: path + "." + k) }
            }
            if let items = obj["items"] { check(items, path: path + "[]") }
        }
        check(Schemas.food, path: "food")
        check(Schemas.receipt, path: "receipt")
        check(Schemas.ideas, path: "ideas")
    }

    func testReadsMessageAfterReasoning() throws {
        let resp = #"{"status":"completed","output":[{"type":"reasoning","summary":[]},{"type":"message","role":"assistant","content":[{"type":"output_text","text":"{\"name\":\"Ramen\",\"brand\":\"\",\"serving_label\":\"1 bowl\",\"kcal\":700,\"protein_g\":25,\"fiber_g\":4,\"sugar_g\":3,\"sodium_mg\":2,\"potassium_mg\":500,\"is_estimate\":true}","annotations":[]}]}]}"#
        let text = try AIService.outputText(Data(resp.utf8))
        let food = try JSONDecoder().decode(AIFood.self, from: Data(text.utf8))
        XCTAssertEqual(food.name, "Ramen")
        XCTAssertEqual(food.nutrients.kcal, 700)
        XCTAssertTrue(food.is_estimate)
    }

    func testRefusalsTruncationAndErrors() {
        let refusal = #"{"status":"completed","output":[{"type":"message","content":[{"type":"refusal","refusal":"no"}]}]}"#
        XCTAssertThrowsError(try AIService.outputText(Data(refusal.utf8))) {
            guard case AIError.refusal = $0 else { return XCTFail("\($0)") }
        }
        let cut = #"{"status":"incomplete","incomplete_details":{"reason":"max_output_tokens"},"output":[]}"#
        XCTAssertThrowsError(try AIService.outputText(Data(cut.utf8))) {
            guard case AIError.truncated = $0 else { return XCTFail("\($0)") }
        }
        let err = #"{"error":{"message":"Incorrect API key provided","type":"invalid_request_error","code":"invalid_api_key"}}"#
        XCTAssertEqual(AIService.errorMessage(Data(err.utf8)), "Incorrect API key provided")
        XCTAssertTrue(AIError.http(401, "x").localizedDescription.contains("rejected"))
        XCTAssertTrue(AIError.http(429, "You exceeded your current quota").localizedDescription.contains("out of credits"))
    }

    func testMealFactoryPrefersUSDAValues() throws {
        let json = #"{"meals":[{"name":"Gochujang eggs","why":"Uses spinach","servings":1,"steps":["Cook"],"ingredients":[{"name":"eggs","amount":"2 large","kcal":999,"protein_g":0,"fiber_g":0,"sugar_g":0,"sodium_mg":0,"potassium_mg":0},{"name":"gochujang","amount":"1 tbsp","kcal":30,"protein_g":1,"fiber_g":0.5,"sugar_g":0.3,"sodium_mg":0,"potassium_mg":40}]}]}"#
        let ideas = try JSONDecoder().decode(AIMealIdeas.self, from: Data(json.utf8))
        let meal = MealFactory.make(from: ideas.meals[0])
        let ings = meal.ingredients
        XCTAssertEqual(ings[0].nutrients.kcal, 143, accuracy: 1, "eggs come from the USDA table, not the AI number")
        XCTAssertFalse(ings[0].isEstimate)
        XCTAssertEqual(ings[1].nutrients.kcal, 30)
        XCTAssertTrue(ings[1].isEstimate)
        XCTAssertTrue(meal.hasEstimates)
    }
}

// MARK: - Live OpenAI calls (skipped unless OPENAI_API_KEY is set for the test run)
//
//   TEST_RUNNER_OPENAI_API_KEY=sk-... xcodebuild ... test -only-testing:MiseTests/LiveAITests
// Uses a few cents' worth of tokens at most. Inputs are synthetic: no personal data.

final class LiveAITests: XCTestCase {
    private func service(_ model: AIModel = .luna) throws -> AIService {
        let key = ProcessInfo.processInfo.environment["OPENAI_API_KEY"] ?? ""
        try XCTSkipIf(key.isEmpty, "OPENAI_API_KEY not set")
        return AIService(apiKey: key, model: model)
    }

    /// Renders lines of text onto a white card, like a photo of a label or receipt.
    private func card(_ lines: [String], width: CGFloat = 700) -> UIImage {
        let font = UIFont.monospacedSystemFont(ofSize: 30, weight: .semibold)
        let height = CGFloat(lines.count) * 44 + 60
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height)).image { ctx in
            UIColor.white.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            for (i, line) in lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: 30, y: 30 + CGFloat(i) * 44), withAttributes: [.font: font, .foregroundColor: UIColor.black])
            }
        }
    }

    func testEstimateFromText() async throws {
        let food = try await service().estimateFood("1 medium banana")
        XCTAssertTrue((80...130).contains(food.kcal), "\(food)")
        XCTAssertTrue(food.is_estimate)
    }

    func testReadNutritionLabel() async throws {
        let label = card(["Nutrition Facts", "Serving size 1 cup (240mL)", "Calories 150", "Total Fat 8g", "Sodium 120mg",
                          "Total Carbohydrate 12g", "  Dietary Fiber 0g", "  Total Sugars 12g", "Protein 8g",
                          "Vitamin D 2.5mcg 10%", "Calcium 300mg 25%", "Iron 0mg 0%", "Potassium 380mg 8%"])
        let food = try await service().readLabel(label)
        XCTAssertEqual(food.kcal, 150, accuracy: 0.5, "\(food)")
        XCTAssertEqual(food.protein_g, 8, accuracy: 0.5)
        XCTAssertEqual(food.fiber_g, 0, accuracy: 0.5)
        XCTAssertEqual(food.potassium_mg, 380, accuracy: 1)
        XCTAssertEqual(food.sugar_g, 12, accuracy: 0.5)
        XCTAssertEqual(food.sodium_mg, 120, accuracy: 1)
        XCTAssertFalse(food.is_estimate)
    }

    func testParseReceipt() async throws {
        let receipt = card(["GROCERY MARKET #42", "ORG BABY SPINACH     3.49", "WILD SALMON FLT     12.99", "BANANAS ORG          0.99",
                            "PAPER TOWELS 6PK     4.99", "BAG FEE              0.10", "TAX                  0.45", "TOTAL               23.01"])
        let items = try await service().parseReceipt(receipt)
        let names = items.map { $0.name.lowercased() }
        XCTAssertTrue(names.contains { $0.contains("spinach") }, "\(names)")
        XCTAssertTrue(names.contains { $0.contains("salmon") }, "\(names)")
        XCTAssertTrue(names.contains { $0.contains("banana") }, "\(names)")
        XCTAssertFalse(names.contains { $0.contains("towel") || $0.contains("tax") || $0.contains("bag") }, "\(names)")
        XCTAssertLessThanOrEqual(items.first { $0.name.lowercased().contains("salmon") }?.shelf_days ?? 99, 3)
    }

    func testSuggestMeals() async throws {
        let ideas = try await service().suggestMeals(context: """
        Fridge: Baby spinach (past prime), Salmon fillet (eat within 1 day), Eggs (fresh), Greek yogurt (fresh).
        Foods I like: eggs, salmon, spinach. Seasonings I have: soy sauce, garlic, sesame oil, lemon.
        Goal: lose gently, 1750 kcal and 125 g protein a day. Saved meals: Blueberry Greek Yogurt Bowl.
        """)
        XCTAssertEqual(ideas.count, 3)
        for idea in ideas {
            XCTAssertFalse(idea.ingredients.isEmpty, idea.name)
            XCTAssertFalse(idea.steps.isEmpty, idea.name)
            XCTAssertGreaterThan(MealFactory.make(from: idea).perServing.kcal, 100, idea.name)
        }
    }

    /// Every model offered in settings accepts the same request.
    func testOtherModelsAcceptRequest() async throws {
        for model in AIModel.allCases where model != .luna {
            let food = try await service(model).estimateFood("1 large egg")
            XCTAssertTrue((50...110).contains(food.kcal), "\(model): \(food)")
        }
    }
}
