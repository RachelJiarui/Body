import Foundation

// MARK: - What the person asked for

/// A per-serving number range. Either end may be open.
struct NumberRange: Equatable {
    var min: Double?
    var max: Double?

    var isSet: Bool { min != nil || max != nil }
    func contains(_ v: Double) -> Bool { (min.map { v >= $0 } ?? true) && (max.map { v <= $0 } ?? true) }

    /// Both ranges at once: the tighter end wins.
    func intersect(_ o: NumberRange) -> NumberRange {
        NumberRange(min: [min, o.min].compactMap { $0 }.max(), max: [max, o.max].compactMap { $0 }.min())
    }

    /// "≤ 500 kcal", "300–600 kcal", "≥ 30 g protein".
    func label(unit: String) -> String {
        switch (min, max) {
        case let (lo?, hi?): return "\(Fmt.num(lo))–\(Fmt.num(hi)) \(unit)"
        case let (lo?, nil): return "≥ \(Fmt.num(lo)) \(unit)"
        case let (nil, hi?): return "≤ \(Fmt.num(hi)) \(unit)"
        default: return unit
        }
    }
}

/// A food to look for in recipes: a Food item (`inFood`) or any food by name.
struct IngredientPick: Hashable, Identifiable {
    let name: String
    var inFood = false
    var id: String { FoodKeys.tidy(name) }
}

enum RecipeSort: String, CaseIterable, Identifiable {
    case best, protein, calories, lean, name
    var id: String { rawValue }
    var label: String {
        switch self {
        case .best: "Best match"
        case .protein: "Most protein"
        case .calories: "Fewest calories"
        case .lean: "Most protein per calorie"
        case .name: "A–Z"
        }
    }
    var short: String {
        switch self {
        case .best: "Best match"
        case .protein: "Protein"
        case .calories: "Calories"
        case .lean: "Protein per kcal"
        case .name: "A–Z"
        }
    }
    var icon: String {
        switch self {
        case .best: "sparkle.magnifyingglass"
        case .protein: "dumbbell"
        case .calories: "flame"
        case .lean: "scalemass"
        case .name: "textformat"
        }
    }
}

/// Everything chosen in the filter bar. The search text is kept separately (it's parsed on every keystroke).
struct RecipeFilters: Equatable {
    var ingredients: [IngredientPick] = []
    /// Every picked food must be in the recipe (true) or any one of them (false).
    var matchAll = true
    var kcal = NumberRange()
    var protein = NumberRange()
    var sort: RecipeSort = .best

    /// Something narrows the list (sort alone doesn't).
    var narrows: Bool { !ingredients.isEmpty || kcal.isSet || protein.isSet }

    mutating func toggle(_ pick: IngredientPick) {
        if let i = ingredients.firstIndex(where: { $0.id == pick.id }) { ingredients.remove(at: i) } else { ingredients.append(pick) }
    }
    func has(_ pick: IngredientPick) -> Bool { ingredients.contains { $0.id == pick.id } }
}

// MARK: - Reading the search box

/// Free text → words to look for plus number limits, so "chicken under 500 cal 30g protein" just works.
struct ParsedQuery: Equatable {
    var terms: [String] = []
    var kcal = NumberRange()
    var protein = NumberRange()
    /// What the numbers were read as, for showing back ("≤ 500 kcal").
    var understood: [String] {
        var out: [String] = []
        if kcal.isSet { out.append(kcal.label(unit: "kcal")) }
        if protein.isSet { out.append(protein.label(unit: "g protein")) }
        return out
    }
    var isEmpty: Bool { terms.isEmpty && !kcal.isSet && !protein.isSet }
}

enum RecipeQueryParser {
    private static let below = #"under|below|less than|fewer than|max|maximum|at most|up to|no more than|<=|<|≤"#
    private static let above = #"over|above|more than|at least|min|minimum|>=|>|≥"#
    private static let kcalUnit = #"(?:k?cals?|kcals?|calories?|calorie)"#
    private static let proteinUnit = #"(?:g|gr|grams?)?\s*(?:of\s+)?protein"#

    /// Words that don't say anything about which recipe: "recipes with chicken" = "chicken".
    static let stopwords: Set<String> = ["recipe", "meal", "with", "and", "the", "a", "an", "for", "of", "in", "some",
                                         "dish", "food", "per", "serving", "that", "has", "have", "using", "use", "&", "+"]

    static func parse(_ text: String) -> ParsedQuery {
        var q = ParsedQuery()
        var s = " " + text.lowercased().replacingOccurrences(of: "–", with: "-") + " "

        func take(_ pattern: String, _ handle: ([String?]) -> Void) {
            guard let re = try? NSRegularExpression(pattern: pattern) else { return }
            while let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) {
                let groups = (1..<m.numberOfRanges).map { i -> String? in
                    let r = m.range(at: i)
                    return r.location == NSNotFound ? nil : Range(r, in: s).map { String(s[$0]) }
                }
                handle(groups)
                if let r = Range(m.range, in: s) { s.replaceSubrange(r, with: " ") }
            }
        }
        func num(_ g: String?) -> Double? { g.flatMap { Double($0) } }

        // Ranges: "400-600 cal", "between 20 and 40 g protein".
        take(#"(?:between\s+)?(\d{2,4})\s*(?:-|to|and)\s*(\d{2,4})\s*"# + kcalUnit + #"\b"#) { g in
            if let a = num(g[0]), let b = num(g[1]) { q.kcal = q.kcal.intersect(NumberRange(min: Swift.min(a, b), max: Swift.max(a, b))) }
        }
        take(#"(?:between\s+)?(\d{1,3})\s*(?:-|to|and)\s*(\d{1,3})\s*"# + proteinUnit + #"\b"#) { g in
            if let a = num(g[0]), let b = num(g[1]) { q.protein = q.protein.intersect(NumberRange(min: Swift.min(a, b), max: Swift.max(a, b))) }
        }
        // "under 500 calories", "500 cal" (a bare amount of calories means at most).
        take(#"(?:(\#(below))|(\#(above)))?\s*(\d{2,4})\s*\#(kcalUnit)\b"#) { g in
            guard let v = num(g[2]) else { return }
            q.kcal = q.kcal.intersect(g[1] != nil ? NumberRange(min: v) : NumberRange(max: v))
        }
        // "30g protein", "at least 30 grams of protein", "under 15 g protein" (a bare amount of protein means at least).
        take(#"(?:(\#(below))|(\#(above)))?\s*(\d{1,3})\s*\#(proteinUnit)\b"#) { g in
            guard let v = num(g[2]) else { return }
            q.protein = q.protein.intersect(g[0] != nil ? NumberRange(max: v) : NumberRange(min: v))
        }
        // "protein 30", "protein over 30g".
        take(#"\bprotein\s*(?:(\#(below))|(\#(above)))?\s*(\d{1,3})\s*(?:g|grams?)?\b"#) { g in
            guard let v = num(g[2]) else { return }
            q.protein = q.protein.intersect(g[0] != nil ? NumberRange(max: v) : NumberRange(min: v))
        }
        // "under 500" with no unit: hundreds are calories.
        take(#"(?:(\#(below))|(\#(above)))\s*(\d{3,4})\b"#) { g in
            guard let v = num(g[2]) else { return }
            q.kcal = q.kcal.intersect(g[1] != nil ? NumberRange(min: v) : NumberRange(max: v))
        }
        take(#"\bhigh[\s-]?protein\b|\bprotein[\s-]?(?:packed|rich|heavy)\b"#) { _ in
            q.protein = q.protein.intersect(NumberRange(min: 25))
        }
        take(#"\blow[\s-]?(?:cal|cals|calorie|calories|kcal)\b"#) { _ in
            q.kcal = q.kcal.intersect(NumberRange(max: 450))
        }

        q.terms = TextNorm.tokens(s).filter { !stopwords.contains($0) }
        return q
    }
}

// MARK: - Searching

/// Finds recipes (saved recipes and my meals) by name, ingredient, calories and protein. Offline, free, instant.
/// Ingredients are compared by matching key with the same rules as the Food highlights, so "chicken" finds
/// chicken thighs but not chicken broth, and "prawns" finds shrimp.
struct RecipeSearch {
    struct Hit: Identifiable {
        let meal: Meal
        let kitchen: RecipeRanker.Match
        let score: Int
        /// Recipe ingredients that matched the search words or picked foods, in recipe order.
        let matched: [String]
        var id: Meal.ID { meal.id }
    }

    /// One recipe, pre-cut for matching.
    struct Entry {
        let meal: Meal
        let per: Nutrients
        let nameWords: [String]
        let nameText: String
        let otherWords: [String]
        /// (shown name, matching key, words of name and key), staples left out.
        let ingredients: [(name: String, key: String, words: [String])]
    }

    let entries: [Entry]
    let index: MatchIndex
    let kitchen: [FridgeItem]
    private let kitchenMatches: [Meal.ID: RecipeRanker.Match]

    init(meals: [Meal], kitchen: [FridgeItem], index: MatchIndex = MatchIndex(), now: Date = .now) {
        self.index = index
        self.kitchen = kitchen
        var entries: [Entry] = []
        var matches: [Meal.ID: RecipeRanker.Match] = [:]
        for meal in meals {
            var ings: [(name: String, key: String, words: [String])] = []
            for ing in meal.ingredients {
                let key = index.key(for: ing.name)
                if FoodKeys.isStaple(key: key) { continue }
                ings.append((ing.name, key, Array(Set(TextNorm.tokens(ing.name) + TextNorm.tokens(key)))))
            }
            entries.append(Entry(meal: meal, per: meal.perServing,
                                 nameWords: TextNorm.tokens(meal.name),
                                 nameText: TextNorm.normalized(meal.name),
                                 otherWords: TextNorm.tokens(meal.sourceAuthor + " " + (meal.platform?.label ?? "")),
                                 ingredients: ings))
            matches[meal.id] = RecipeRanker.evaluate(meal, kitchen: kitchen, index: index, now: now)
        }
        self.entries = entries
        self.kitchenMatches = matches
    }

    /// Recipes that fit, best first (or in the chosen order).
    func run(text: String, filters: RecipeFilters) -> [Hit] {
        let parsed = RecipeQueryParser.parse(text)
        let kcal = filters.kcal.intersect(parsed.kcal)
        let protein = filters.protein.intersect(parsed.protein)
        let terms = parsed.terms.map { Self.expand($0) }
        let picks = filters.ingredients.map { (pick: $0, key: index.key(for: $0.name)) }
        let byRelevance = !terms.isEmpty || !picks.isEmpty

        var hits: [Hit] = []
        for e in entries {
            guard kcal.contains(e.per.kcal), protein.contains(e.per.protein) else { continue }
            var score = 0
            var matched = Set<String>()

            if !picks.isEmpty {
                var found = 0
                for p in picks {
                    let names = ingredientsMatching(p.key, pick: p.pick, in: e)
                    if !names.isEmpty { found += 1; matched.formUnion(names) }
                }
                if filters.matchAll ? found < picks.count : found == 0 { continue }
                score += found * 40
            }

            var allTerms = true
            for alternatives in terms {
                let s = termScore(alternatives, in: e, matched: &matched)
                if s == 0 { allTerms = false; break }
                score += s
            }
            guard allTerms else { continue }
            if !parsed.terms.isEmpty {
                let phrase = parsed.terms.joined(separator: " ")
                if e.nameText.hasPrefix(phrase) { score += 25 } else if e.nameText.contains(phrase) { score += 15 }
            }

            let order = e.ingredients.map(\.name).filter { matched.contains($0) }
            hits.append(Hit(meal: e.meal, kitchen: kitchenMatches[e.meal.id]!, score: score, matched: order))
        }
        return sort(hits, by: filters.sort, relevance: byRelevance)
    }

    /// How many recipes would show with these filters: for live counts on buttons.
    func count(text: String, filters: RecipeFilters) -> Int { run(text: text, filters: filters).count }

    /// Recipes that use a food (by matching key), for counts next to foods in the picker.
    func recipeCount(for pick: IngredientPick) -> Int {
        let key = index.key(for: pick.name)
        return entries.filter { !ingredientsMatching(key, pick: pick, in: $0).isEmpty }.count
    }

    /// Ingredient keys used across recipes, most common first: ("garlic", 4).
    func commonIngredients(limit: Int = 30) -> [(key: String, count: Int)] {
        var counts: [String: Int] = [:]
        for e in entries { for k in Set(e.ingredients.map(\.key)) { counts[k, default: 0] += 1 } }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(limit).map { ($0.key, $0.value) }
    }

    /// Foods to turn the typed words into an ingredient filter: Food items first, then recipe ingredients, then the food table.
    /// Only foods that at least one recipe uses are offered (a filter with no results helps no one).
    func ingredientSuggestions(for text: String, limit: Int = 6) -> [(pick: IngredientPick, count: Int)] {
        let words = RecipeQueryParser.parse(text).terms
        guard let last = words.last, last.count >= 2 else { return [] }
        let phrase = words.joined(separator: " ")
        func fits(_ name: String) -> Bool {
            let n = TextNorm.tokens(name)
            return words.allSatisfy { w in n.contains { $0 == w || $0.hasPrefix(w) } } || TextNorm.normalized(name).hasPrefix(phrase)
        }
        var out: [(pick: IngredientPick, count: Int)] = []
        var seen = Set<String>()
        func offer(_ pick: IngredientPick) {
            let k = index.key(for: pick.name)
            guard !seen.contains(k) else { return }
            seen.insert(k)
            let c = recipeCount(for: pick)
            if c > 0 { out.append((pick, c)) }
        }
        for item in kitchen where item.level > 0 && fits(item.name) { offer(IngredientPick(name: item.name, inFood: true)) }
        for (key, _) in commonIngredients(limit: 200) where fits(key) { offer(IngredientPick(name: key)) }
        return Array(out.prefix(limit))
    }

    // MARK: Matching

    func ingredientsMatching(_ key: String, pick: IngredientPick, in e: Entry) -> [String] {
        e.ingredients.filter { ing in
            if pick.inFood && index.isNever(ingredient: ing.name, item: pick.name) { return false }
            return KeyMatch.relation(recipe: ing.key, item: key) != .none
        }.map(\.name)
    }

    /// A typed word plus what it means elsewhere ("prawn" → also "shrimp").
    static func expand(_ term: String) -> [String] {
        let syn = TextNorm.tokens(FoodKeys.applySynonyms(term))
        return Array(Set([term] + syn)).sorted()
    }

    /// 0 = the word isn't in this recipe. Name beats ingredients beats who posted it.
    private func termScore(_ alternatives: [String], in e: Entry, matched: inout Set<String>) -> Int {
        var best = 0
        for t in alternatives {
            best = Swift.max(best, Self.wordScore(t, in: e.nameWords) * 3)
            for ing in e.ingredients {
                let s = Self.wordScore(t, in: ing.words)
                if s > 0 { matched.insert(ing.name); best = Swift.max(best, s * 2) }
            }
            best = Swift.max(best, Self.wordScore(t, in: e.otherWords))
        }
        return best
    }

    /// 10 exact, 7 start of a word (typing "chick"), 4 one or two letters off (5+ letter words).
    static func wordScore(_ term: String, in words: [String]) -> Int {
        var best = 0
        for w in words {
            if w == term { return 10 }
            if term.count >= 2 && w.hasPrefix(term) { best = Swift.max(best, 7); continue }
            if term.count >= 5, w.first == term.first, abs(w.count - term.count) <= 2 {
                let limit = term.count >= 8 ? 2 : 1
                if FoodDatabase.editDistance(term, w) <= limit { best = Swift.max(best, 4) }
            }
        }
        return best
    }

    // MARK: Order

    private func sort(_ hits: [Hit], by sort: RecipeSort, relevance: Bool) -> [Hit] {
        func name(_ a: Hit, _ b: Hit) -> Bool { a.meal.name.localizedCaseInsensitiveCompare(b.meal.name) == .orderedAscending }
        func kitchenFirst(_ a: Hit, _ b: Hit) -> Bool {
            if RecipeRanker.before(a.kitchen, b.kitchen) { return true }
            if RecipeRanker.before(b.kitchen, a.kitchen) { return false }
            if a.meal.loved != b.meal.loved { return a.meal.loved }
            return name(a, b)
        }
        func lean(_ m: Meal) -> Double { let p = m.perServing; return p.kcal > 0 ? p.protein / p.kcal : 0 }
        return hits.sorted { a, b in
            switch sort {
            case .best:
                if relevance && a.score != b.score { return a.score > b.score }
                return kitchenFirst(a, b)
            case .protein:
                let x = a.meal.perServing.protein, y = b.meal.perServing.protein
                return x != y ? x > y : name(a, b)
            case .calories:
                let x = a.meal.perServing.kcal, y = b.meal.perServing.kcal
                return x != y ? x < y : name(a, b)
            case .lean:
                let x = lean(a.meal), y = lean(b.meal)
                return x != y ? x > y : name(a, b)
            case .name:
                return name(a, b)
            }
        }
    }
}
