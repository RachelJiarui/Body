import Foundation

/// High-level food group, mapped from USDA SR Legacy food categories (see tools/build_foods.py).
enum FoodGroup: String, Codable, CaseIterable, Identifiable {
    case fruit, veg, protein, legume, nuts, dairy, grain, fat, herb, other
    var id: String { rawValue }

    var label: String {
        switch self {
        case .fruit: "Fruit"
        case .veg: "Veg"
        case .protein: "Protein"
        case .legume: "Legume"
        case .nuts: "Nuts & seeds"
        case .dairy: "Dairy"
        case .grain: "Grain"
        case .fat: "Fat"
        case .herb: "Herb"
        case .other: "Other"
        }
    }
}

extension WholeFood {
    var group: FoodGroup { FoodGroup(rawValue: g ?? "") ?? .other }
    var isSuperfood: Bool { sf == true }
    /// "Greek yogurt, nonfat plain" → "Greek yogurt"
    var shortName: String { String(n.split(separator: ",").first ?? Substring(n)).trimmingCharacters(in: .whitespaces) }
}

/// A food the person likes, matched to the USDA table when possible so typos and plurals collapse to one entry.
struct LikedFood: Codable, Hashable, Identifiable {
    var name: String
    /// Normalized identity: "blueberry" for "Blueberries", "blueberry" and a corrected "bluberries".
    var key: String
    var group: FoodGroup
    var superfood: Bool
    var id: String { key }
}

enum LikedFoods {
    enum AddResult: Equatable { case added(LikedFood), duplicate(LikedFood), empty }

    /// Turns typed text into a liked food: exact/plural match first, then a close spelling, else kept as typed ("Other").
    static func resolve(_ text: String, db: FoodDatabase = .shared) -> LikedFood? {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let typedKey = TextNorm.normalized(typed)
        guard !typedKey.isEmpty else { return nil }
        guard let food = db.bestMatch(typed) ?? db.closeSpelling(typed) else {
            return LikedFood(name: capitalized(typed), key: typedKey, group: .other, superfood: false)
        }
        let key = TextNorm.normalized(food.shortName)
        // Keep the person's wording when it only differs by plural/case ("eggs" stays "Eggs"); otherwise show the corrected name.
        let name = typedKey == key ? capitalized(typed) : food.shortName
        return LikedFood(name: name, key: key, group: food.group, superfood: food.isSuperfood)
    }

    static func add(_ text: String, to list: inout [LikedFood], db: FoodDatabase = .shared) -> AddResult {
        guard let food = resolve(text, db: db) else { return .empty }
        if let existing = list.first(where: { $0.key == food.key }) { return .duplicate(existing) }
        list.append(food)
        return .added(food)
    }

    /// Group order, then name — what the list shows.
    static func sorted(_ list: [LikedFood]) -> [LikedFood] {
        let order = Dictionary(uniqueKeysWithValues: FoodGroup.allCases.enumerated().map { ($1, $0) })
        return list.sorted { (order[$0.group] ?? 99, $0.name.lowercased()) < (order[$1.group] ?? 99, $1.name.lowercased()) }
    }

    /// Converts the old plain-string list, merging duplicates.
    static func migrate(_ old: [String]) -> [LikedFood] {
        var out: [LikedFood] = []
        for s in old { _ = add(s, to: &out) }
        return out
    }

    private static func capitalized(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }
}

extension FoodDatabase {
    /// Closest name or alias within a small edit distance (1 for 5–6 letters, 2 for longer), same first letter.
    func closeSpelling(_ text: String) -> WholeFood? {
        let q = TextNorm.normalized(text)
        guard q.count >= 5 else { return nil }
        let limit = q.count <= 6 ? 1 : 2
        var best: (food: WholeFood, distance: Int)?
        for food in foods {
            for candidate in [food.shortName, food.n] + food.a {
                let c = TextNorm.normalized(candidate)
                guard c.first == q.first, abs(c.count - q.count) <= limit else { continue }
                let d = Self.editDistance(q, c)
                if d <= limit, d < (best?.distance ?? .max) { best = (food, d) }
            }
        }
        return best?.food
    }

    /// Levenshtein distance.
    static func editDistance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        for i in 1...a.count {
            var cur = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return prev[b.count]
    }
}
