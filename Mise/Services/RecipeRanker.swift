import Foundation
import SwiftData

/// Orders saved recipes by how much of each one is already in Food (fridge, pantry, spices & sauces).
/// Offline and free. Matching is stricter than `NameMatch` (one shared word isn't enough), so "chicken broth"
/// never counts as the chicken breast you have.
enum RecipeRanker {
    struct Match: Identifiable {
        let meal: Meal
        /// Recipe ingredient names you have / don't have. Staples (water, salt, pepper) are in neither.
        let have: [String]
        let missing: [String]
        /// On-hand ingredients that are past prime or need eating soon.
        let aging: Int

        var total: Int { have.count + missing.count }
        var share: Double { total == 0 ? 0 : Double(have.count) / Double(total) }
        var id: PersistentIdentifier { meal.persistentModelID }
    }

    /// Most of the recipe on hand first; then fewest things to buy; then recipes that use up aging food.
    static func rank(_ recipes: [Meal], kitchen: [FridgeItem], now: Date = .now) -> [Match] {
        let live = kitchen.filter { $0.level > 0 }
        let items = live.map { (item: $0, tokens: tokens($0.name)) }.filter { !$0.tokens.isEmpty }
        var out: [Match] = []
        for meal in recipes {
            var have: [String] = []
            var missing: [String] = []
            var aging = 0
            for ing in meal.ingredients {
                let t = tokens(ing.name)
                if t.isEmpty || isStaple(t) { continue }
                if let item = bestItem(for: t, in: items) {
                    have.append(ing.name)
                    if item.freshness(now: now) != .fresh { aging += 1 }
                } else {
                    missing.append(ing.name)
                }
            }
            out.append(Match(meal: meal, have: have, missing: missing, aging: aging))
        }
        return out.sorted { a, b in
            if a.share != b.share { return a.share > b.share }
            if a.missing.count != b.missing.count { return a.missing.count < b.missing.count }
            if a.aging != b.aging { return a.aging > b.aging }
            return a.meal.name.localizedCaseInsensitiveCompare(b.meal.name) == .orderedAscending
        }
    }

    /// Kitchen item for an ingredient: one name's key words must all appear in the other's
    /// ("olive oil" ↔ "Extra virgin olive oil", "oil" → "Olive oil"). Most shared words wins, then the most urgent item.
    static func item(for ingredient: String, in kitchen: [FridgeItem]) -> FridgeItem? {
        let items = kitchen.filter { $0.level > 0 }.map { (item: $0, tokens: tokens($0.name)) }.filter { !$0.tokens.isEmpty }
        return bestItem(for: tokens(ingredient), in: items)
    }

    private static func bestItem(for t: Set<String>, in items: [(item: FridgeItem, tokens: Set<String>)]) -> FridgeItem? {
        guard !t.isEmpty else { return nil }
        var best: (item: FridgeItem, shared: Int)?
        for c in items where t.isSubset(of: c.tokens) || c.tokens.isSubset(of: t) {
            let shared = t.intersection(c.tokens).count
            if best == nil || shared > best!.shared || (shared == best!.shared && FridgeItem.urgencySort(c.item, best!.item)) {
                best = (c.item, shared)
            }
        }
        return best?.item
    }

    // MARK: Names

    /// Same name, different country or habit. Applied to whole words before matching.
    private static let synonyms: [(String, String)] = [
        ("heavy whipping cream", "heavy cream"), ("double cream", "heavy cream"), ("whipping cream", "heavy cream"),
        ("spring onion", "scallion"), ("green onion", "scallion"), ("fresh coriander", "cilantro"), ("coriander leaves", "cilantro"),
        ("courgette", "zucchini"), ("aubergine", "eggplant"), ("capsicum", "bell pepper"), ("chilli", "chili"), ("chile", "chili"),
        ("prawn", "shrimp"), ("rocket", "arugula"), ("beef mince", "ground beef"), ("minced beef", "ground beef"),
        ("garbanzo bean", "chickpea"), ("garbanzo", "chickpea"), ("parmigiano reggiano", "parmesan"), ("parmigiano", "parmesan"),
        ("parm", "parmesan"), ("plain flour", "all purpose flour"), ("all-purpose flour", "all purpose flour"),
        ("caster sugar", "sugar"), ("granulated sugar", "sugar"), ("icing sugar", "powdered sugar"), ("confectioners sugar", "powdered sugar"),
        ("bicarbonate of soda", "baking soda"), ("tomato puree", "tomato paste"), ("coriander seed", "coriander"),
    ]

    static func tokens(_ name: String) -> Set<String> {
        var s = " " + name.lowercased().replacingOccurrences(of: #"[^\p{L}\p{N}%\- ]"#, with: " ", options: .regularExpression) + " "
        for (from, to) in synonyms {
            s = s.replacingOccurrences(of: #"(?<=[\s])"# + NSRegularExpression.escapedPattern(for: from) + #"s?(?=[\s])"#,
                                       with: to, options: .regularExpression)
        }
        return NameMatch.keyTokens(s)
    }

    private static let stapleWords: Set<String> = ["water", "salt", "pepper", "black", "ice", "kosher", "sea", "flaky", "table",
                                                   "ground", "cold", "hot", "warm", "boiling", "cracked", "pasta", "reserved",
                                                   "starchy", "cooking", "tap"]

    /// Water, salt, black pepper and ice: assumed on hand, so they neither help nor hurt a recipe.
    static func isStaple(_ t: Set<String>) -> Bool {
        guard t.isSubset(of: stapleWords) else { return false }
        return !t.isDisjoint(with: ["water", "salt", "pepper", "ice"])
    }
}
