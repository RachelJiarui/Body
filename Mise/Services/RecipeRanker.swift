import Foundation
import SwiftData

/// Orders saved recipes by how much of each one is already in Food (fridge, pantry, spices & sauces).
/// Offline and free. Uses the same matcher as the ingredient highlights (`MatchIndex`), so "Have 3 of 4" on a row
/// always agrees with the checks on the recipe page. Similar items count as on hand.
enum RecipeRanker {
    struct Match: Identifiable {
        let meal: Meal
        /// Recipe ingredient names you have (or have something similar to) / don't have. Staples are in neither.
        let have: [String]
        let missing: [String]
        /// On-hand ingredients that are past prime or need eating soon.
        let aging: Int

        var total: Int { have.count + missing.count }
        var share: Double { total == 0 ? 0 : Double(have.count) / Double(total) }
        var id: PersistentIdentifier { meal.persistentModelID }
    }

    /// How much of one recipe is on hand.
    static func evaluate(_ meal: Meal, kitchen: [FridgeItem], index: MatchIndex = MatchIndex(), now: Date = .now) -> Match {
        var have: [String] = []
        var missing: [String] = []
        var aging = 0
        for ing in meal.ingredients {
            if FoodKeys.isStaple(key: index.key(for: ing.name)) { continue }
            if let m = index.match(ing.name, in: kitchen) {
                have.append(ing.name)
                if m.item.freshness(now: now) != .fresh { aging += 1 }
            } else {
                missing.append(ing.name)
            }
        }
        return Match(meal: meal, have: have, missing: missing, aging: aging)
    }

    /// Most of the recipe on hand first; then fewest things to buy; then recipes that use up aging food. False on a tie.
    static func before(_ a: Match, _ b: Match) -> Bool {
        if a.share != b.share { return a.share > b.share }
        if a.missing.count != b.missing.count { return a.missing.count < b.missing.count }
        return a.aging > b.aging
    }

    static func rank(_ recipes: [Meal], kitchen: [FridgeItem], index: MatchIndex = MatchIndex(), now: Date = .now) -> [Match] {
        recipes.map { evaluate($0, kitchen: kitchen, index: index, now: now) }.sorted { a, b in
            if before(a, b) { return true }
            if before(b, a) { return false }
            return a.meal.name.localizedCaseInsensitiveCompare(b.meal.name) == .orderedAscending
        }
    }
}
