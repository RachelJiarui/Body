import SwiftData
import XCTest
@testable import Mise

final class FoodKeysTests: XCTestCase {
    private func key(_ s: String, brand: String = "") -> String { FoodKeys.ruleKey(s, brand: brand) }
    private func rel(_ recipe: String, _ item: String, itemBrand: String = "") -> KeyRelation {
        KeyMatch.relation(recipe: key(recipe), item: key(item, brand: itemBrand))
    }

    func testRuleKeysDropWhatDoesntChangeTheFood() {
        XCTAssertEqual(key("10% Lean Beef"), "beef")
        XCTAssertEqual(key("5% beef mince"), "ground beef")
        XCTAssertEqual(key("Kirkland Organic 93/7 Lean Ground Beef", brand: "Kirkland"), "ground beef")
        XCTAssertEqual(key("Ground beef 85% lean"), "ground beef", "USDA family")
        XCTAssertEqual(key("2 large eggs"), "egg")
        XCTAssertEqual(key("Spring onions, finely sliced"), "scallion")
        XCTAssertEqual(key("Extra virgin olive oil"), "olive oil")
        XCTAssertEqual(key("Unsalted butter (softened)"), "butter")
        XCTAssertEqual(key("Double cream"), "heavy cream")
        XCTAssertEqual(key("  Sharp   Cheddar  "), key("mild cheddar"))
    }

    /// Recipe ingredient → Food item: you have it.
    func testHave() {
        let pairs: [(String, String)] = [
            ("5% beef", "10% Lean Beef"),
            ("5% beef mince", "Kirkland Organic 93/7 Lean Ground Beef"),
            ("ground beef", "Ground beef 85% lean"),
            ("sharp cheddar", "Mild cheddar cheese"),
            ("2% milk", "Whole milk"),
            ("unsalted butter", "Kerrygold butter"),
            ("olive oil", "Extra virgin olive oil"),
            ("oil", "Extra virgin olive oil"),
            ("eggs", "Large eggs"),
            ("spring onions", "Green onions"),
            ("double cream", "Heavy cream"),
            ("courgette", "Zucchini"),
            ("Boneless skinless chicken breasts", "Chicken breast"),
            ("chicken", "Chicken thighs"),
            ("Greek yogurt", "Fage 0% Greek Yogurt"),
            ("fresh spinach", "Baby spinach"),
            ("garlic cloves", "Garlic"),
            ("chicken broth", "Low sodium chicken broth"),
            ("prawns", "Frozen shrimp"),
            ("plain flour", "All-purpose flour"),
            ("parmigiano reggiano", "Parmesan"),
        ]
        for (r, i) in pairs { XCTAssertEqual(rel(r, i), .have, "\(r) ← \(i): keys \(key(r)) / \(key(i))") }
    }

    func testSimilar() {
        let pairs: [(String, String)] = [
            ("cherry tomatoes", "Roma tomatoes"),
            ("red onion", "Yellow onion"),
            ("russet potatoes", "Yukon gold potatoes"),
            ("olive oil", "Oil"),
            ("chicken breast", "Chicken"),
            ("broth", "Chicken broth"),
            ("sugar", "Brown sugar"),
            ("cheese", "Cheddar cheese"),
        ]
        for (r, i) in pairs { XCTAssertEqual(rel(r, i), .similar, "\(r) ← \(i): keys \(key(r)) / \(key(i))") }
    }

    func testNotTheSame() {
        let pairs: [(String, String)] = [
            ("ground beef", "Ground turkey"),
            ("garlic cloves", "Garlic powder"),
            ("garlic", "Garlic powder"),
            ("milk", "Coconut milk"),
            ("onion", "Green onions"),
            ("chicken breast", "Chicken broth"),
            ("chicken", "Chicken broth"),
            ("sesame oil", "Extra virgin olive oil"),
            ("cheese", "Cream cheese"),
            ("chicken broth", "Beef broth"),
            ("butter", "Peanut butter"),
            ("chicken thighs", "Chicken breast"),
            ("tomatoes", "Tomato paste"),
            ("lemon", "Lemon juice"),
            ("sugar", "Powdered sugar"),
        ]
        for (r, i) in pairs { XCTAssertEqual(rel(r, i), .none, "\(r) ← \(i): keys \(key(r)) / \(key(i))") }
    }

    func testStaples() {
        XCTAssertTrue(FoodKeys.isStaple(key: key("Salt")))
        XCTAssertTrue(FoodKeys.isStaple(key: key("salt and pepper to taste")))
        XCTAssertTrue(FoodKeys.isStaple(key: key("1 cup water")))
        XCTAssertFalse(FoodKeys.isStaple(key: key("bell pepper")))
        XCTAssertFalse(FoodKeys.isStaple(key: key("coconut water")))
    }

    func testIndexUsesCacheAndNeverMatch() {
        let beef = FridgeItem(name: "Ground turkey", shelfDays: 3)
        // The rules say turkey isn't beef; a key you set says this "beef mince" is fine with turkey.
        XCTAssertNil(MatchIndex().match("beef mince", in: [beef]))
        let mine = MatchKey(name: "beef mince", key: "ground turkey", source: .you)
        XCTAssertEqual(MatchIndex(cache: [mine]).match("Beef  Mince", in: [beef])?.relation, .have)
        // "Not the same" wins over a match.
        let never = NeverMatch(ingredient: "beef mince", item: "ground turkey")
        XCTAssertNil(MatchIndex(cache: [mine], never: [never]).match("beef mince", in: [beef]))
        // Used-up items don't count.
        beef.level = 0
        XCTAssertNil(MatchIndex(cache: [mine]).match("beef mince", in: [beef]))
    }

    func testStaleRulesRowsAreIgnored() {
        let old = MatchKey(name: "mystery thing", key: "wrong", source: .rules)
        old.rulesVersion = FoodKeys.rulesVersion - 1
        XCTAssertEqual(MatchIndex(cache: [old]).key(for: "mystery thing"), key("mystery thing"))
    }

    @MainActor
    func testCachePrecedenceAndReset() throws {
        let container = try ModelContainer(for: Meal.self, FridgeItem.self, MatchKey.self, NeverMatch.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let ctx = container.mainContext
        let meal = Meal(name: "Tacos")
        meal.ingredients = [Ingredient(name: "Beef mince", amount: "500 g", nutrients: Nutrients(), aiKey: "Ground beef")]
        ctx.insert(meal)
        ctx.insert(FridgeItem(name: "Kerrygold Butter", shelfDays: 60))
        MatchCache.sync(context: ctx)
        XCTAssertEqual(MatchCache.row(for: "beef mince", context: ctx)?.key, "ground beef")
        XCTAssertEqual(MatchCache.row(for: "beef mince", context: ctx)?.source, .ai)
        XCTAssertEqual(MatchCache.row(for: "kerrygold butter", context: ctx)?.source, .rules)

        // Yours beats the import; the import and rules can't overwrite yours.
        MatchCache.set("Beef mince", key: "beef", context: ctx)
        MatchCache.learn("beef mince", key: "ground beef", source: .ai, context: ctx)
        MatchCache.sync(context: ctx)
        XCTAssertEqual(MatchCache.row(for: "beef mince", context: ctx)?.key, "beef")
        // The import beats the rules.
        MatchCache.learn("kerrygold butter", key: "salted butter", source: .ai, context: ctx)
        XCTAssertEqual(MatchCache.row(for: "kerrygold butter", context: ctx)?.key, "salted butter")
        MatchCache.learn("kerrygold butter", key: "butter", source: .rules, context: ctx)
        XCTAssertEqual(MatchCache.row(for: "kerrygold butter", context: ctx)?.key, "salted butter")

        // Back to automatic: the import's key for that ingredient, not the rules.
        MatchCache.reset("beef mince", context: ctx)
        XCTAssertEqual(MatchCache.row(for: "beef mince", context: ctx)?.key, "ground beef")
        XCTAssertEqual(MatchCache.row(for: "beef mince", context: ctx)?.source, .ai)
        XCTAssertTrue(MatchCache.choices(cache: try ctx.fetch(FetchDescriptor<MatchKey>())).contains("ground beef"))
    }
}
