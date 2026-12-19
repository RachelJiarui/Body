import Foundation
import SwiftData

// MARK: - Text helpers shared by search and fridge matching

enum TextNorm {
    /// Lowercased, punctuation-free, singularized tokens.
    static func tokens(_ s: String) -> [String] {
        let lowered = s.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        let cleaned = lowered.map { $0.isLetter || $0.isNumber || $0 == "%" ? $0 : " " }
        return String(cleaned).split(separator: " ").map { stem(String($0)) }
    }

    static func stem(_ w: String) -> String {
        guard w.count > 3, !w.hasSuffix("ss"), !w.hasSuffix("us"), !w.hasSuffix("is") else { return w }
        if w.hasSuffix("ies") { return String(w.dropLast(3)) + "y" }
        if w.hasSuffix("oes") || w.hasSuffix("ches") || w.hasSuffix("shes") { return String(w.dropLast(2)) }
        if w.hasSuffix("s") { return String(w.dropLast()) }
        return w
    }

    static func normalized(_ s: String) -> String { tokens(s).joined(separator: " ") }
}

// MARK: - Quantity parsing ("1 1/2 cups blueberries", "2 eggs", "150g salmon")

struct ParsedQuantity: Equatable {
    var amount: Double
    var unit: String?      // canonical: g, kg, oz, lb, ml, cup, tbsp, tsp, slice, piece, large, medium, small, clove, scoop, serving, can, fl oz
    var rest: String
    var hadAmount: Bool
}

enum QuantityParser {
    private static let fractions: [Character: String] = ["½": " 1/2", "¼": " 1/4", "¾": " 3/4", "⅓": " 1/3", "⅔": " 2/3", "⅛": " 1/8"]
    private static let words: [String: Double] = [
        "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
        "eight": 8, "nine": 9, "ten": 10, "half": 0.5, "couple": 2, "dozen": 12,
    ]
    private static let units: [String: String] = [
        "g": "g", "gr": "g", "gram": "g", "grams": "g", "kg": "kg", "kilo": "kg", "kilos": "kg",
        "oz": "oz", "ounce": "oz", "ounces": "oz", "lb": "lb", "lbs": "lb", "pound": "lb", "pounds": "lb",
        "ml": "ml", "milliliter": "ml", "milliliters": "ml",
        "cup": "cup", "cups": "cup", "c": "cup",
        "tbsp": "tbsp", "tbs": "tbsp", "tablespoon": "tbsp", "tablespoons": "tbsp",
        "tsp": "tsp", "teaspoon": "tsp", "teaspoons": "tsp",
        "slice": "slice", "slices": "slice", "piece": "piece", "pieces": "piece", "pc": "piece", "pcs": "piece",
        "large": "large", "medium": "medium", "small": "small", "clove": "clove", "cloves": "clove",
        "scoop": "scoop", "scoops": "scoop", "serving": "serving", "servings": "serving",
        "can": "can", "cans": "can", "fillet": "fillet", "fillets": "fillet", "bowl": "bowl", "bowls": "bowl",
        "handful": "handful", "handfuls": "handful", "stalk": "stalk", "stalks": "stalk",
    ]

    static func parse(_ raw: String) -> ParsedQuantity {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for (k, v) in fractions { s = s.replacingOccurrences(of: String(k), with: v) }
        // Split "150g" / "2x" into "150 g" / "2 x".
        s = s.replacingOccurrences(of: #"(\d)([a-z])"#, with: "$1 $2", options: .regularExpression)
        var toks = s.split(separator: " ").map(String.init)

        var amount: Double = 0
        var had = false
        // Leading numbers: "1", "1.5", "1/2", "1 1/2"
        while let t = toks.first, let v = number(t) {
            amount += v; had = true; toks.removeFirst()
        }
        if !had, let t = toks.first, let v = words[t] {
            amount = v; had = true; toks.removeFirst()
            if toks.first == "of" { toks.removeFirst() } // "a couple of", "half of"
        }
        if toks.first == "x" { toks.removeFirst() }
        if !had { amount = 1 }

        var unit: String?
        if toks.count >= 2, toks[0] == "fl", toks[1] == "oz" { unit = "fl oz"; toks.removeFirst(2) }
        else if toks.count >= 2, toks[0] == "extra", toks[1] == "large" { unit = "large"; toks.removeFirst(2) }
        else if let t = toks.first, let u = units[t], toks.count > 1 || !had { unit = u; toks.removeFirst() }
        if unit != nil, toks.first == "of" { toks.removeFirst() }

        return ParsedQuantity(amount: amount, unit: unit, rest: toks.joined(separator: " "), hadAmount: had)
    }

    static func number(_ t: String) -> Double? {
        if let v = Double(t) { return v }
        let parts = t.split(separator: "/")
        if parts.count == 2, let a = Double(parts[0]), let b = Double(parts[1]), b != 0 { return a / b }
        return nil
    }
}

// MARK: - Whole foods table (bundled, from USDA SR Legacy; values per 100 g)

struct WholeFood: Decodable, Identifiable, Hashable {
    struct Portion: Decodable, Hashable {
        let l: String
        let g: Double
    }

    let n: String
    let a: [String]
    let src: String
    /// High-level group ("fruit", "veg", …) and superfood flag; see tools/build_foods.py.
    let g: String?
    let sf: Bool?
    /// A spice, herb, sauce, condiment or oil: the Food tab's Spices & sauces suggests these first.
    let sp: Bool?
    var isSeasoning: Bool { sp == true }
    let kcal: Double, p: Double, fib: Double, sug: Double, na: Double, k: Double
    let u: [Portion]

    var id: String { n }
    var name: String { n }

    var per100g: Nutrients { Nutrients(kcal: kcal, protein: p, fiber: fib, sugar: sug, sodium: na, potassium: k) }
    func nutrients(grams: Double) -> Nutrients { per100g * (grams / 100) }

    var defaultPortion: Portion { u.first ?? Portion(l: "100 g", g: 100) }

    /// USDA household measures plus grams/ounces.
    var portions: [Portion] {
        var out = u
        for extra in [Portion(l: "100 g", g: 100), Portion(l: "1 oz", g: 28.35)] where !out.contains(where: { $0.l == extra.l }) {
            out.append(extra)
        }
        return out
    }
}

struct ParsedFood {
    let food: WholeFood
    let grams: Double
    let label: String
    var nutrients: Nutrients { food.nutrients(grams: grams) }
}

final class FoodDatabase {
    static let shared = FoodDatabase()

    let foods: [WholeFood]
    private let index: [(food: WholeFood, keys: [[String]])]

    init(foods: [WholeFood]) {
        self.foods = foods
        index = foods.map { f in (f, ([f.n] + f.a).map(TextNorm.tokens)) }
    }

    convenience init(bundle: Bundle = .main) {
        var loaded: [WholeFood] = []
        if let url = bundle.url(forResource: "whole_foods", withExtension: "json"),
           let data = try? Data(contentsOf: url) {
            loaded = (try? JSONDecoder().decode([WholeFood].self, from: data)) ?? []
        }
        self.init(foods: loaded)
    }

    // MARK: Search

    /// Scores 0–100. 60+ means every query word matched.
    static func score(query q: [String], key: [String]) -> Double {
        guard !q.isEmpty, !key.isEmpty else { return 0 }
        if q == key { return 100 }
        if key.starts(with: q) { return 85 - Double(key.count - q.count) }
        var matched = 0
        for (i, w) in q.enumerated() {
            let isLast = i == q.count - 1
            if key.contains(w) || (isLast && w.count >= 2 && key.contains(where: { $0.hasPrefix(w) })) { matched += 1 }
        }
        if matched == q.count { return 70 - Double(key.count - matched) }
        return 40 * Double(matched) / Double(q.count)
    }

    private func scored(_ q: [String]) -> [(food: WholeFood, score: Double)] {
        var out: [(food: WholeFood, score: Double)] = []
        out.reserveCapacity(index.count)
        for entry in index {
            var best = 0.0
            for key in entry.keys { best = max(best, Self.score(query: q, key: key)) }
            out.append((entry.food, best))
        }
        return out
    }

    func search(_ query: String, limit: Int = 25) -> [WholeFood] {
        let q = TextNorm.tokens(query)
        guard !q.isEmpty else { return [] }
        var hits = scored(q).filter { $0.score >= 30 }
        hits.sort { l, r in l.score != r.score ? l.score > r.score : l.food.n.count < r.food.n.count }
        return hits.prefix(limit).map { $0.food }
    }

    /// Strict match: every word of the query must be found, so "chicken broth" does not become chicken breast.
    func bestMatch(_ query: String) -> WholeFood? {
        let q = TextNorm.tokens(query)
        guard !q.isEmpty else { return nil }
        var best: (food: WholeFood, score: Double)?
        for hit in scored(q) {
            guard let b = best else { best = hit; continue }
            if hit.score > b.score || (hit.score == b.score && hit.food.n.count < b.food.n.count) { best = hit }
        }
        guard let best, best.score >= 55 else { return nil }
        return best.food
    }

    // MARK: Parse free text into an exact amount

    func parse(_ text: String) -> ParsedFood? {
        let pq = QuantityParser.parse(text)
        guard let food = bestMatch(pq.rest), let g = Self.grams(for: pq, food: food) else { return nil }
        return ParsedFood(food: food, grams: g.grams, label: g.label)
    }

    private static let volumeWords: Set<String> = ["cup", "tbsp", "tsp", "oz", "fl", "g", "serving", "container"]

    /// Converts a parsed amount into grams. Returns nil when a bare count is ambiguous
    /// (e.g. "2 milk"), so the user picks a portion instead of getting a wrong number.
    static func grams(for pq: ParsedQuantity, food: WholeFood) -> (grams: Double, label: String)? {
        let amt = pq.amount
        switch pq.unit {
        case "g": return (amt, "\(Fmt.num(amt)) g")
        case "kg": return (amt * 1000, "\(Fmt.num(amt)) kg")
        case "oz": return (amt * 28.35, "\(Fmt.num(amt)) oz")
        case "lb": return (amt * 453.6, "\(Fmt.num(amt)) lb")
        case "ml": return (amt, "\(Fmt.num(amt)) ml")
        case "fl oz": return (amt * 29.57, "\(Fmt.num(amt)) fl oz")
        case let unit?:
            if let per = perUnitGrams(unit: unit, food: food) { return (amt * per, "\(Fmt.num(amt)) \(unit)") }
        case nil:
            break
        }
        let p = food.defaultPortion
        guard pq.hadAmount else { return (p.g, p.l) }

        // A bare count: "3 almonds", "2 eggs", "0.5 avocado", "3 strawberries".
        if let noun = TextNorm.tokens(pq.rest).last, let per = perUnitGrams(unit: noun, food: food) {
            return (amt * per, "\(Fmt.num(amt)) \(noun)")
        }
        let parts = p.l.lowercased().split(separator: " ").map(String.init)
        let n = parts.first.flatMap(QuantityParser.number) ?? 1
        let unitWord = parts.count > 1 ? TextNorm.stem(parts[1].trimmingCharacters(in: .punctuationCharacters)) : ""
        if volumeWords.contains(unitWord) {
            for size in ["medium", "large", "small"] {
                if let per = perUnitGrams(unit: size, food: food) { return (amt * per, "\(Fmt.num(amt)) \(size)") }
            }
            return nil
        }
        return (amt * p.g / n, scaledLabel(p.l, by: amt / n))
    }

    /// Grams in one `unit` for this food, derived from USDA household portions.
    static func perUnitGrams(unit: String, food: WholeFood) -> Double? {
        func find(_ word: String) -> Double? {
            for p in food.u {
                let toks = p.l.lowercased().split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init)
                guard toks.count >= 2, toks.dropFirst().contains(where: { TextNorm.stem($0) == word || $0 == word }),
                      let n = QuantityParser.number(toks[0]), n > 0 else { continue }
                return p.g / n
            }
            return nil
        }
        if let g = find(unit) { return g }
        switch unit {
        case "tsp": return find("tbsp").map { $0 / 3 } ?? find("cup").map { $0 / 48 }
        case "tbsp": return find("tsp").map { $0 * 3 } ?? find("cup").map { $0 / 16 }
        case "cup": return find("tbsp").map { $0 * 16 }
        case "piece", "serving": return food.defaultPortion.g / max(1, QuantityParser.number(String(food.defaultPortion.l.split(separator: " ").first ?? "1")) ?? 1)
        default: return nil
        }
    }

    /// "1 large" × 2 → "2 large"; "2 tbsp" × 1.5 → "3 tbsp".
    static func scaledLabel(_ label: String, by k: Double) -> String {
        let parts = label.split(separator: " ", maxSplits: 1).map(String.init)
        if parts.count == 2, let n = QuantityParser.number(parts[0]) {
            return "\(Fmt.num(n * k)) \(parts[1])"
        }
        return k == 1 ? label : "\(Fmt.num(k)) × \(label)"
    }
}


/// One-time fill of sugar and sodium after they replaced iron and vitamin C (Dec 2026). Only values the bundled USDA
/// table can reproduce are filled: the same text must parse to within 15% of the stored calories. Everything else
/// (barcode, label, AI, manual) keeps 0 until it is scanned, read or edited again.
@MainActor
enum NutrientUpgrade {
    static let flag = "nutrients.sugarSodium.v1"

    static func runOnce(context: ModelContext, defaults: UserDefaults = .standard, db: FoodDatabase = .shared) {
        guard !defaults.bool(forKey: flag) else { return }
        run(context: context, db: db)
        defaults.set(true, forKey: flag)
    }

    /// Sugar and sodium for `text`, when it parses to roughly `kcal`.
    static func fill(_ text: String, kcal: Double, db: FoodDatabase) -> (sugar: Double, sodium: Double)? {
        guard kcal > 0, let p = db.parse(text) else { return nil }
        let n = p.nutrients
        guard abs(n.kcal - kcal) <= max(15, kcal * 0.15) else { return nil }
        return (n.sugar, n.sodium)
    }

    static func run(context: ModelContext, db: FoodDatabase) {
        let whole = FoodSource.wholeFoods.rawValue
        for m in (try? context.fetch(FetchDescriptor<Meal>())) ?? [] {
            var ings = m.ingredients
            var changed = false
            for i in ings.indices where ings[i].nutrients.sugar == 0 && ings[i].nutrients.sodium == 0 {
                if let f = fill("\(ings[i].amount) \(ings[i].name)", kcal: ings[i].nutrients.kcal, db: db) {
                    ings[i].nutrients.sugar = f.sugar; ings[i].nutrients.sodium = f.sodium; changed = true
                }
            }
            if changed { m.ingredients = ings }
        }
        for e in (try? context.fetch(FetchDescriptor<LogEntry>())) ?? [] where e.source == whole && e.sugar == 0 && e.sodium == 0 {
            if let f = fill("\(e.servingLabel) \(e.name)", kcal: e.kcal, db: db) { e.sugar = f.sugar; e.sodium = f.sodium }
        }
        for item in (try? context.fetch(FetchDescriptor<FridgeItem>())) ?? [] where item.source == whole && item.sugar == 0 && item.sodium == 0 {
            if let f = fill("\(item.servingLabel) \(item.name)", kcal: item.kcal, db: db) { item.sugar = f.sugar; item.sodium = f.sodium }
        }
        try? context.save()
    }
}


extension FoodDatabase {
    /// Saved foods matching typed words (name or "name (brand)"), best first, then most used. Shared by Log food and
    /// the Food tab so both search the same way.
    @MainActor
    static func matchSaved(_ words: String, in foods: [Food], limit: Int = 6) -> [Food] {
        let q = TextNorm.tokens(words)
        guard !q.isEmpty else { return [] }
        var scored: [(food: Food, score: Double)] = []
        for f in foods {
            let best = max(score(query: q, key: TextNorm.tokens(f.name)), score(query: q, key: TextNorm.tokens(f.displayName)))
            if best >= 30 { scored.append((f, best)) }
        }
        scored.sort { l, r in l.score != r.score ? l.score > r.score : l.food.useCount > r.food.useCount }
        return scored.prefix(limit).map { $0.food }
    }
}


extension FoodDatabase {
    /// Same search as everywhere else, with spices, herbs, sauces and condiments first.
    func searchSeasonings(_ query: String, limit: Int = 6) -> [WholeFood] {
        let hits = search(query, limit: 40)
        return Array((hits.filter(\.isSeasoning) + hits.filter { !$0.isSeasoning }).prefix(limit))
    }

    /// A strict match only when it's a seasoning (so "garlic" stays produce, "garlic powder" is a spice).
    func seasoningMatch(_ name: String) -> WholeFood? {
        guard let w = bestMatch(name), w.isSeasoning else { return nil }
        return w
    }
}
