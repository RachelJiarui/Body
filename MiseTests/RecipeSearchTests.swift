import SwiftData
import XCTest
@testable import Mise

final class RecipeQueryParserTests: XCTestCase {
    private func p(_ s: String) -> ParsedQuery { RecipeQueryParser.parse(s) }

    func testPlainWordsDropFiller() {
        XCTAssertEqual(p("Recipes with chicken and rice").terms, ["chicken", "rice"])
        XCTAssertEqual(p("tomatoes").terms, ["tomato"], "singular, like the rest of the app")
        XCTAssertTrue(p("   ").isEmpty)
    }

    func testCalories() {
        XCTAssertEqual(p("chicken under 500 cal").kcal, NumberRange(max: 500))
        XCTAssertEqual(p("chicken under 500 cal").terms, ["chicken"])
        XCTAssertEqual(p("500 calories").kcal, NumberRange(max: 500), "a bare calorie amount is a limit")
        XCTAssertEqual(p("over 600 kcal").kcal, NumberRange(min: 600))
        XCTAssertEqual(p("at least 400 cals").kcal, NumberRange(min: 400))
        XCTAssertEqual(p("400-600 cal").kcal, NumberRange(min: 400, max: 600))
        XCTAssertEqual(p("between 600 and 400 calories").kcal, NumberRange(min: 400, max: 600))
        XCTAssertEqual(p("pasta < 700").kcal, NumberRange(max: 700), "hundreds without a unit are calories")
        XCTAssertEqual(p("low cal soup").kcal, NumberRange(max: 450))
        XCTAssertEqual(p("low cal soup").terms, ["soup"])
    }

    func testProtein() {
        XCTAssertEqual(p("30g protein").protein, NumberRange(min: 30), "a bare protein amount is a minimum")
        XCTAssertEqual(p("30 grams of protein").protein, NumberRange(min: 30))
        XCTAssertEqual(p("protein 25").protein, NumberRange(min: 25))
        XCTAssertEqual(p("under 15 g protein").protein, NumberRange(max: 15))
        XCTAssertEqual(p("20-40g protein").protein, NumberRange(min: 20, max: 40))
        XCTAssertEqual(p("high protein breakfast").protein, NumberRange(min: 25))
        XCTAssertEqual(p("high protein breakfast").terms, ["breakfast"])
    }

    func testBothAtOnceAndSaidBack() {
        let q = p("salmon under 500 cal 30g protein")
        XCTAssertEqual(q.terms, ["salmon"])
        XCTAssertEqual(q.kcal, NumberRange(max: 500))
        XCTAssertEqual(q.protein, NumberRange(min: 30))
        XCTAssertEqual(q.understood, ["≤ 500 kcal", "≥ 30 g protein"])
    }

    func testRanges() {
        XCTAssertEqual(NumberRange(max: 500).intersect(NumberRange(min: 200, max: 700)), NumberRange(min: 200, max: 500))
        XCTAssertEqual(NumberRange(min: 300, max: 600).label(unit: "kcal"), "300–600 kcal")
        XCTAssertTrue(NumberRange().contains(9999))
        XCTAssertFalse(NumberRange(min: 30).contains(29.9))
    }
}

@MainActor
final class RecipeSearchTests: XCTestCase {
    private var context: ModelContext!

    override func setUp() async throws {
        let container = try ModelContainer(for: Meal.self, FridgeItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        context = ModelContext(container)
    }

    /// Ingredients as (name, kcal, protein) for the whole recipe; `servings` divides them.
    @discardableResult
    private func recipe(_ name: String, servings: Int = 1, _ ings: [(String, Double, Double)], saved: Bool = true, loved: Bool = false) -> Meal {
        let m = Meal(name: name, servings: servings,
                     ingredients: ings.map { Ingredient(name: $0.0, amount: "1", nutrients: Nutrients(kcal: $0.1, protein: $0.2, fiber: 0)) },
                     loved: loved)
        if saved { m.sourceURL = "https://example.com/\(name)" }
        context.insert(m)
        return m
    }

    private func item(_ name: String) -> FridgeItem {
        let i = FridgeItem(name: name, shelfDays: 30)
        context.insert(i)
        return i
    }

    private func names(_ hits: [RecipeSearch.Hit]) -> [String] { hits.map(\.meal.name) }

    private var library: [Meal] {
        [recipe("Chicken Tikka Masala", servings: 4, [("chicken thighs", 1200, 120), ("tomato sauce", 200, 6), ("heavy cream", 400, 4), ("garam masala", 10, 0)]),
         recipe("Garlic Butter Shrimp", servings: 2, [("prawns", 400, 80), ("butter", 400, 0), ("garlic", 20, 1)]),
         recipe("Chicken Noodle Soup", servings: 4, [("chicken broth", 100, 20), ("egg noodles", 800, 28), ("carrots", 50, 1), ("celery", 10, 0)]),
         recipe("Spinach Egg Scramble", [("eggs", 210, 18), ("baby spinach", 10, 1), ("olive oil", 40, 0), ("salt", 0, 0)]),
         recipe("Greek Yogurt Bowl", [("greek yogurt", 150, 20), ("blueberries", 80, 1), ("granola", 200, 5)], saved: false, loved: true)]
    }

    func testNameAndIngredientWords() {
        let s = RecipeSearch(meals: library, kitchen: [])
        XCTAssertEqual(names(s.run(text: "masala", filters: .init())), ["Chicken Tikka Masala"])
        XCTAssertEqual(Set(names(s.run(text: "chicken", filters: .init()))), ["Chicken Tikka Masala", "Chicken Noodle Soup"])
        XCTAssertEqual(names(s.run(text: "yogurt", filters: .init())), ["Greek Yogurt Bowl"], "my meals are searched too")
        XCTAssertEqual(names(s.run(text: "spinach eggs", filters: .init())), ["Spinach Egg Scramble"], "every word must match")
        XCTAssertTrue(s.run(text: "spinach shrimp", filters: .init()).isEmpty)
        XCTAssertEqual(names(s.run(text: "celery", filters: .init())), ["Chicken Noodle Soup"], "found by ingredient")
        XCTAssertEqual(s.run(text: "celery", filters: .init()).first?.matched, ["celery"], "says why")
    }

    func testPrefixTypoAndSynonym() {
        let s = RecipeSearch(meals: library, kitchen: [])
        XCTAssertEqual(names(s.run(text: "shri", filters: .init())), ["Garlic Butter Shrimp"], "while typing")
        XCTAssertEqual(names(s.run(text: "shrimpp", filters: .init())), ["Garlic Butter Shrimp"], "one letter off")
        XCTAssertEqual(names(s.run(text: "tikka masla", filters: .init())), ["Chicken Tikka Masala"])
        XCTAssertEqual(names(s.run(text: "prawn", filters: .init())), ["Garlic Butter Shrimp"])
        XCTAssertEqual(names(s.run(text: "blueberries", filters: .init())), ["Greek Yogurt Bowl"])
    }

    func testNameBeatsIngredient() {
        let s = RecipeSearch(meals: library + [recipe("Shrimp Fried Rice", [("rice", 300, 6), ("garlic", 10, 0)])], kitchen: [])
        XCTAssertEqual(names(s.run(text: "garlic", filters: .init())).first, "Garlic Butter Shrimp")
    }

    func testIngredientFilterUsesMatchingKeys() {
        let s = RecipeSearch(meals: library, kitchen: [])
        var f = RecipeFilters()
        f.ingredients = [IngredientPick(name: "chicken")]
        XCTAssertEqual(names(s.run(text: "", filters: f)), ["Chicken Tikka Masala"], "thighs are chicken; broth isn't")
        f.ingredients = [IngredientPick(name: "Shrimp")]
        XCTAssertEqual(names(s.run(text: "", filters: f)), ["Garlic Butter Shrimp"], "prawns are shrimp")
        f.ingredients = [IngredientPick(name: "spinach")]
        XCTAssertEqual(names(s.run(text: "", filters: f)), ["Spinach Egg Scramble"], "baby spinach is spinach")
        f.ingredients = [IngredientPick(name: "salt")]
        XCTAssertTrue(s.run(text: "", filters: f).isEmpty, "staples aren't worth searching for")
    }

    func testAllOrAnyIngredients() {
        let s = RecipeSearch(meals: library, kitchen: [])
        var f = RecipeFilters()
        f.ingredients = [IngredientPick(name: "garlic"), IngredientPick(name: "eggs")]
        XCTAssertTrue(s.run(text: "", filters: f).isEmpty)
        f.matchAll = false
        XCTAssertEqual(Set(names(s.run(text: "", filters: f))), ["Garlic Butter Shrimp", "Spinach Egg Scramble"])
        f.ingredients.append(IngredientPick(name: "olive oil"))
        XCTAssertEqual(names(s.run(text: "", filters: f)).first, "Spinach Egg Scramble", "more of them first")
    }

    func testFoodItemPickRespectsNotTheSame() {
        let spinach = item("Baby spinach")
        let s = RecipeSearch(meals: library, kitchen: [spinach],
                             index: MatchIndex(never: [NeverMatch(ingredient: "baby spinach", item: "Baby spinach")]))
        var f = RecipeFilters()
        f.ingredients = [IngredientPick(name: "Baby spinach", inFood: true)]
        XCTAssertTrue(s.run(text: "", filters: f).isEmpty)
    }

    func testCaloriesAndProteinPerServing() {
        let s = RecipeSearch(meals: library, kitchen: [])
        // Per serving: tikka 452 kcal / 32.5 g, shrimp 410 / 40.5, soup 240 / 12.25, scramble 260 / 19, bowl 430 / 26.
        var f = RecipeFilters()
        f.protein = NumberRange(min: 30)
        XCTAssertEqual(Set(names(s.run(text: "", filters: f))), ["Chicken Tikka Masala", "Garlic Butter Shrimp"])
        f.kcal = NumberRange(max: 420)
        XCTAssertEqual(names(s.run(text: "", filters: f)), ["Garlic Butter Shrimp"])
        XCTAssertEqual(names(s.run(text: "chicken under 300 cal", filters: .init())), ["Chicken Noodle Soup"], "typed limits apply")
        XCTAssertEqual(Set(names(s.run(text: "20g protein", filters: .init()))),
                       ["Chicken Tikka Masala", "Garlic Butter Shrimp", "Greek Yogurt Bowl"])
        XCTAssertEqual(s.count(text: "", filters: f), 1)
    }

    func testSorts() {
        let s = RecipeSearch(meals: library, kitchen: [])
        var f = RecipeFilters()
        f.sort = .protein
        XCTAssertEqual(names(s.run(text: "", filters: f)).first, "Garlic Butter Shrimp")
        f.sort = .calories
        XCTAssertEqual(names(s.run(text: "", filters: f)).first, "Chicken Noodle Soup")
        f.sort = .lean
        XCTAssertEqual(names(s.run(text: "", filters: f)).first, "Garlic Butter Shrimp", "≈0.1 g per kcal")
        f.sort = .name
        XCTAssertEqual(names(s.run(text: "", filters: f)).first, "Chicken Noodle Soup")
    }

    func testBestMatchWithNothingTypedIsWhatYouHave() {
        let kitchen = [item("Eggs"), item("Spinach"), item("Olive oil")]
        let s = RecipeSearch(meals: library, kitchen: kitchen)
        let hits = s.run(text: "", filters: .init())
        XCTAssertEqual(hits.first?.meal.name, "Spinach Egg Scramble")
        XCTAssertEqual(hits.first?.kitchen.missing, [])
    }

    func testSuggestionsOnlyOfferFoodsRecipesUse() {
        let kitchen = [item("Chicken thighs"), item("Chocolate")]
        let s = RecipeSearch(meals: library, kitchen: kitchen)
        let sug = s.ingredientSuggestions(for: "ch")
        XCTAssertEqual(sug.first?.pick.name, "Chicken thighs", "Food items first")
        XCTAssertTrue(sug.first?.pick.inFood == true)
        XCTAssertFalse(sug.contains { $0.pick.name == "Chocolate" }, "no recipe uses it")
        XCTAssertTrue(sug.contains { $0.pick.name.lowercased() == "chicken broth" })
        XCTAssertEqual(s.recipeCount(for: IngredientPick(name: "garlic")), 1)
    }
}
