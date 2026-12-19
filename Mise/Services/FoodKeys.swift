import Foundation
import SwiftData

// Matching recipe ingredients to what's in Food, without string equality and without AI at match time.
//
// Every name (a recipe ingredient or a Food item) gets a *matching key*: the plain shopping name of the food it is
// ("10% Lean Beef" → "beef", "Kirkland Organic 93/7 Lean Ground Beef" → "ground beef"). Keys are compared, not names.
// Where a key comes from, strongest first:
//   you      picked it in the key dropdown (never overwritten)
//   ai       returned by the recipe-import call that already happens (no extra request)
//   rules    worked out on the phone (FoodKeys.ruleKey): drop amounts, %, prep and grade words, UK/US synonyms,
//            and fold onto the bundled USDA table's food families
// Keys live in the personal cache (`MatchKey`), which is also the dropdown's list.

// MARK: - Cache

@Model
final class MatchKey {
    enum Source: String, Comparable {
        case rules, ai, you
        private var rank: Int { switch self { case .rules: 0; case .ai: 1; case .you: 2 } }
        static func < (a: Source, b: Source) -> Bool { a.rank < b.rank }

        var label: String {
            switch self {
            case .rules: "Automatic"
            case .ai: "From recipe import"
            case .you: "Set by you"
            }
        }
    }

    /// The original name, tidied (lowercase, single spaces) so "Spring onions" and "spring onions " share a row.
    @Attribute(.unique) var name: String
    var key: String
    var sourceRaw: String
    /// For rules-made rows: the rules version that made them, so better rules can refresh them.
    var rulesVersion: Int = 0
    var updatedAt: Date = Date()

    init(name: String, key: String, source: Source) {
        self.name = name
        self.key = key
        self.sourceRaw = source.rawValue
        self.rulesVersion = source == .rules ? FoodKeys.rulesVersion : 0
    }

    var source: Source { Source(rawValue: sourceRaw) ?? .rules }
}

/// "This ingredient is not that Food item", set from a recipe. About a pair, so it lives beside the cache.
@Model
final class NeverMatch {
    var ingredient: String
    var item: String
    var createdAt: Date = Date()

    init(ingredient: String, item: String) {
        self.ingredient = FoodKeys.tidy(ingredient)
        self.item = FoodKeys.tidy(item)
    }
}

// MARK: - Rules

enum FoodKeys {
    /// Bump when the rules change: rules-made cache rows are then recomputed (AI and your rows are kept).
    static let rulesVersion = 1

    static func tidy(_ s: String) -> String {
        s.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Same food, different country or habit. Applied to whole words before anything else.
    static let synonyms: [(String, String)] = [
        ("heavy whipping cream", "heavy cream"), ("double cream", "heavy cream"), ("whipping cream", "heavy cream"),
        ("spring onion", "scallion"), ("green onion", "scallion"), ("fresh coriander", "cilantro"), ("coriander leaves", "cilantro"),
        ("courgette", "zucchini"), ("aubergine", "eggplant"), ("capsicum", "bell pepper"), ("chilli", "chili"), ("chile", "chili"),
        ("prawn", "shrimp"), ("rocket", "arugula"), ("beef mince", "ground beef"), ("minced beef", "ground beef"),
        ("hamburger meat", "ground beef"), ("mince", "ground beef"), ("garbanzo bean", "chickpea"), ("garbanzo", "chickpea"),
        ("parmigiano reggiano", "parmesan"), ("parmigiano", "parmesan"), ("parm", "parmesan"),
        ("plain flour", "all purpose flour"), ("all-purpose flour", "all purpose flour"),
        ("caster sugar", "sugar"), ("granulated sugar", "sugar"), ("icing sugar", "powdered sugar"), ("confectioners sugar", "powdered sugar"),
        ("bicarbonate of soda", "baking soda"), ("tomato puree", "tomato paste"), ("coriander seed", "coriander"),
        ("scallions", "scallion"), ("eggs", "egg"),
    ]

    /// Words that don't change what a food is: amounts, prep, grade, size, fat level, packaging, marketing.
    static let noise: Set<String> = [
        "fresh", "organic", "raw", "cooked", "large", "small", "medium", "jumbo", "baby", "whole", "sliced", "chopped",
        "diced", "minced", "grated", "shredded", "frozen", "boneless", "skinless", "peeled", "lean", "extra", "fat", "free",
        "low", "reduced", "light", "lite", "nonfat", "lowfat", "skim", "unsalted", "salted", "sharp", "mild", "aged", "grass",
        "fed", "pasture", "raised", "range", "wild", "farm", "natural", "plain", "virgin", "pure", "premium", "original",
        "classic", "family", "size", "pack", "value", "signature", "select", "choice", "of", "the", "and", "with", "for", "in",
        "a", "an", "fine", "finely", "roughly", "thinly", "thickly", "softened", "melted", "room", "temperature", "to", "taste",
        "divided", "optional", "packed", "heaping", "about", "plus", "more", "garnish", "serving", "piece", "cup", "tbsp",
        "tsp", "oz", "lb", "g", "kg", "ml", "bag", "box", "jar", "bottle", "bunch", "head", "clove", "fillet", "filet", "stalk",
        "sprig", "leaf", "pinch", "dash", "handful", "can", "tin", "trimmed", "rinsed", "drained", "halved", "quartered",
        "cubed", "crumbled", "toasted", "roasted", "grilled", "baked", "boiled", "fried", "steamed", "sauteed", "seared",
        "homemade", "store", "bought", "leave", "brand", "kirkland", "great", "inc", "co", "approximately", "or", "your", "favorite", "sodium",
    ]

    /// Key for a name worked out on the phone. Deterministic, so it can always be recomputed.
    static func ruleKey(_ name: String, brand: String = "") -> String {
        var s = " " + name.lowercased() + " "
        s = s.replacingOccurrences(of: #"\([^)]*\)"#, with: " ", options: .regularExpression)
        if let comma = s.firstIndex(of: ",") { s = String(s[..<comma]) + " " }   // "spinach, cooked" → "spinach"
        if !brand.isEmpty {
            for word in tokens(brand) { s = s.replacingOccurrences(of: #"\b"# + NSRegularExpression.escapedPattern(for: word) + #"\b"#, with: " ", options: [.regularExpression, .caseInsensitive]) }
        }
        s = applySynonyms(s)
        let words = tokens(s).filter { !noise.contains($0) && !$0.contains(where: \.isNumber) && $0.count >= 2 }
        let phrase = words.joined(separator: " ")
        guard !phrase.isEmpty else { return tokens(name).filter { !$0.contains(where: \.isNumber) }.joined(separator: " ") }
        return Families.shared.family(for: phrase) ?? phrase
    }

    /// AI keys go through the same vocabulary so both sources agree ("Ground beef" → "ground beef").
    static func canonical(_ key: String) -> String { ruleKey(key) }

    static func applySynonyms(_ text: String) -> String {
        var s = " " + text + " "
        for (from, to) in synonyms {
            s = s.replacingOccurrences(of: #"(?<=[\s\-])"# + NSRegularExpression.escapedPattern(for: from) + #"s?(?=[\s,.\-])"#,
                                       with: to, options: [.regularExpression, .caseInsensitive])
        }
        return s
    }

    /// Lowercased, singular words (letters, digits, %). Hyphens split words.
    static func tokens(_ s: String) -> [String] { TextNorm.tokens(s) }

    // MARK: Staples

    private static let stapleWords: Set<String> = ["water", "salt", "pepper", "black", "ice", "kosher", "sea", "flaky", "table",
                                                   "ground", "cold", "hot", "warm", "boiling", "cracked", "pasta", "reserved",
                                                   "starchy", "cooking", "tap"]

    /// Water, salt, black pepper and ice are assumed on hand, so they neither help nor hurt a recipe.
    static func isStaple(key: String) -> Bool {
        let t = Set(tokens(key))
        guard !t.isEmpty, t.isSubset(of: stapleWords) else { return false }
        return !t.isDisjoint(with: ["water", "salt", "pepper", "ice"])
    }
}

/// Food families from the bundled USDA table: "Ground beef 80/85/90% lean" are all "ground beef", and aliases such as
/// "hamburger meat" or "yellow onion" fold onto their food. Only exact family or alias phrases count, so "beef" stays "beef".
final class Families {
    static let shared = Families(foods: FoodDatabase.shared.foods)
    private var byPhrase: [String: String] = [:]
    /// Every family name, for the key dropdown.
    let all: [String]

    init(foods: [WholeFood]) {
        var phrases: [String: String] = [:]
        var families = Set<String>()
        var singleWordUse: [String: Int] = [:]
        func clean(_ s: String) -> String {
            var t = s.lowercased()
            t = t.replacingOccurrences(of: #"\d+\s*%(\s*lean)?"#, with: " ", options: .regularExpression)
            if let comma = t.firstIndex(of: ",") { t = String(t[..<comma]) }
            return FoodKeys.tokens(FoodKeys.applySynonyms(t)).filter { !FoodKeys.noise.contains($0) && !$0.contains(where: \.isNumber) }
                .joined(separator: " ")
        }
        for f in foods {
            for w in Set(FoodKeys.tokens(f.n)) { singleWordUse[w, default: 0] += 1 }
        }
        for f in foods {
            let family = clean(f.n)
            guard !family.isEmpty else { continue }
            families.insert(family)
            phrases[family] = phrases[family] ?? family
            for alias in f.a {
                let a = clean(alias)
                guard !a.isEmpty, a != family, phrases[a] == nil else { continue }
                // An alias that only adds a variety word ("cherry tomato" for "tomato") keeps its variety.
                if Set(FoodKeys.tokens(a)).isSuperset(of: FoodKeys.tokens(family)) { continue }
                // A one-word alias used by several foods ("chicken") is too vague to fold.
                if !a.contains(" ") && (singleWordUse[a] ?? 0) > 1 { continue }
                phrases[a] = family
            }
        }
        byPhrase = phrases
        all = families.sorted()
    }

    func family(for phrase: String) -> String? { byPhrase[phrase] }
}

// MARK: - Comparing keys

enum KeyRelation: Int, Comparable {
    case none, similar, have
    static func < (a: KeyRelation, b: KeyRelation) -> Bool { a.rawValue < b.rawValue }
}

enum KeyMatch {
    /// Last words that make a different product from the food in front of them: garlic ≠ garlic powder, chicken ≠ chicken broth.
    static let productHeads: Set<String> = [
        "powder", "paste", "sauce", "broth", "stock", "oil", "juice", "extract", "flake", "seasoning", "salt", "milk", "butter",
        "cream", "vinegar", "syrup", "jam", "jelly", "chip", "cube", "bouillon", "water", "flour", "sugar", "zest", "puree",
        "concentrate", "spread", "starch", "wine", "crisp", "dressing", "soup", "cheese", "bread", "noodle", "seed", "leaf",
    ]
    /// Words that make a different food even with the same last word: coconut milk ≠ milk, cream cheese ≠ cheese.
    static let otherFood: Set<String> = [
        "coconut", "almond", "oat", "soy", "rice", "peanut", "cashew", "cream", "cottage", "sour", "ice", "condensed",
        "evaporated", "sweet", "corn", "cocoa", "powdered", "icing", "goat", "sesame", "truffle",
    ]
    /// Words that change flavor enough to matter when both sides name one: chicken broth vs beef broth, sesame vs olive oil.
    static let flavor: Set<String> = [
        "chicken", "beef", "vegetable", "pork", "turkey", "lamb", "fish", "sesame", "chili", "hot", "maple", "apple", "cider",
        "balsamic", "wine", "sherry", "garlic", "onion", "tomato", "lemon", "lime", "orange", "vanilla", "chocolate", "baking",
        "brown", "black", "pinto", "kidney", "navy", "cannellini", "oyster", "hoisin", "worcestershire", "whipped", "bone",
        "greek", "mozzarella", "cheddar", "parmesan", "feta", "ricotta", "swiss", "blue",
    ]

    /// How well a Food item with `item` key covers a recipe ingredient with `recipe` key.
    static func relation(recipe: String, item: String) -> KeyRelation {
        let r = FoodKeys.tokens(recipe), i = FoodKeys.tokens(item)
        guard let rh = r.last, let ih = i.last else { return .none }
        if r == i { return .have }
        let R = Set(r), I = Set(i)
        if rh == ih {
            if R.isSubset(of: I) {   // recipe is the general form: "oil" ← "olive oil"; "sugar" ≈ "brown sugar"
                let extra = I.subtracting(R)
                if !extra.isDisjoint(with: otherFood) { return .none }
                return extra.isDisjoint(with: flavor) ? .have : .similar
            }
            if I.isSubset(of: R) {   // you have the general form: "olive oil" ← "oil"
                return R.subtracting(I).isDisjoint(with: otherFood) ? .similar : .none
            }
            let differing = R.symmetricDifference(I)
            if !differing.isDisjoint(with: otherFood) || !differing.isDisjoint(with: flavor) { return .none }
            return .similar   // "grape tomato" ← "roma tomato"
        }
        // Different last words: only "chicken" vs "chicken breast" style pairs, never a product made from it.
        if r.count == 1, i.first == rh, !productHeads.contains(ih) { return .have }      // recipe "chicken" ← "chicken breast"
        if i.count == 1, r.first == ih, !productHeads.contains(rh) { return .similar }   // recipe "chicken breast" ← "chicken"
        return .none
    }
}

// MARK: - Looking keys up

/// A read-only snapshot of the cache for matching in views. Names not in the cache get rules keys on the fly
/// (the same keys `MatchCache.sync` would store), so nothing is written while a view is drawn.
struct MatchIndex {
    private var keys: [String: String] = [:]
    private var never: Set<String> = []

    init(cache: [MatchKey] = [], never: [NeverMatch] = []) {
        for row in cache where !(row.source == .rules && row.rulesVersion < FoodKeys.rulesVersion) { keys[row.name] = row.key }
        self.never = Set(never.map { $0.ingredient + "\u{1F}" + $0.item })
    }

    func key(for name: String, brand: String = "") -> String {
        keys[FoodKeys.tidy(name)] ?? FoodKeys.ruleKey(name, brand: brand)
    }

    func key(for item: FridgeItem) -> String { key(for: item.name, brand: item.brand) }

    func isNever(ingredient: String, item: String) -> Bool {
        never.contains(FoodKeys.tidy(ingredient) + "\u{1F}" + FoodKeys.tidy(item))
    }

    /// The Food item that best covers an ingredient (have beats similar; then most shared words; then most urgent).
    func match(_ ingredient: String, in kitchen: [FridgeItem]) -> (item: FridgeItem, relation: KeyRelation)? {
        let rk = key(for: ingredient)
        var best: (item: FridgeItem, relation: KeyRelation, shared: Int)?
        for item in kitchen where item.level > 0 && !isNever(ingredient: ingredient, item: item.name) {
            let ik = key(for: item)
            let rel = KeyMatch.relation(recipe: rk, item: ik)
            guard rel != .none else { continue }
            let shared = Set(FoodKeys.tokens(rk)).intersection(FoodKeys.tokens(ik)).count
            if let b = best {
                if rel < b.relation { continue }
                if rel == b.relation && (shared < b.shared || (shared == b.shared && !FridgeItem.urgencySort(item, b.item))) { continue }
            }
            best = (item, rel, shared)
        }
        return best.map { ($0.item, $0.relation) }
    }
}

/// Writes to the personal cache. Stronger sources win: you > AI > rules.
@MainActor
enum MatchCache {
    static func row(for name: String, context: ModelContext) -> MatchKey? {
        let n = FoodKeys.tidy(name)
        var fetch = FetchDescriptor<MatchKey>(predicate: #Predicate { $0.name == n })
        fetch.fetchLimit = 1
        return try? context.fetch(fetch).first
    }

    /// Saves a key unless a stronger source already set one. Returns the row.
    @discardableResult
    static func learn(_ name: String, key: String, source: MatchKey.Source, context: ModelContext) -> MatchKey? {
        let n = FoodKeys.tidy(name)
        let k = FoodKeys.tidy(key)
        guard !n.isEmpty, !k.isEmpty else { return nil }
        if let row = row(for: n, context: context) {
            let stale = row.source == .rules && row.rulesVersion < FoodKeys.rulesVersion
            guard source >= row.source || stale else { return row }
            if row.key != k || row.source != source {
                row.key = k
                row.sourceRaw = source.rawValue
                row.updatedAt = .now
            }
            row.rulesVersion = source == .rules ? FoodKeys.rulesVersion : 0
            return row
        }
        let row = MatchKey(name: n, key: k, source: source)
        context.insert(row)
        return row
    }

    /// Your pick from the dropdown.
    static func set(_ name: String, key: String, context: ModelContext) {
        learn(name, key: key, source: .you, context: context)
        try? context.save()
    }

    /// Back to automatic: the recipe import's key if one exists for this name, else the rules.
    static func reset(_ name: String, context: ModelContext) {
        if let row = row(for: name, context: context) { context.delete(row) }
        let n = FoodKeys.tidy(name)
        let meals = (try? context.fetch(FetchDescriptor<Meal>())) ?? []
        let ai = meals.lazy.flatMap(\.ingredients).first { FoodKeys.tidy($0.name) == n && !($0.aiKey ?? "").isEmpty }?.aiKey
        if let ai { learn(n, key: FoodKeys.canonical(ai), source: .ai, context: context) }
        else { learn(n, key: FoodKeys.ruleKey(n), source: .rules, context: context) }
        try? context.save()
    }

    static func neverMatch(ingredient: String, item: String, context: ModelContext) {
        context.insert(NeverMatch(ingredient: ingredient, item: item))
        try? context.save()
    }

    /// Makes sure every ingredient and Food item has a cache row (and refreshes rows made by older rules).
    /// Runs on launch, when the app comes back, and after an import.
    static func sync(context: ModelContext) {
        let rows = (try? context.fetch(FetchDescriptor<MatchKey>())) ?? []
        var have: [String: MatchKey] = [:]
        for r in rows { have[r.name] = r }
        func ensure(_ name: String, brand: String = "", ai: String? = nil) {
            let n = FoodKeys.tidy(name)
            guard !n.isEmpty else { return }
            if let ai, !ai.isEmpty {
                if let row = have[n], row.source >= .ai { return }
                have[n] = learn(n, key: FoodKeys.canonical(ai), source: .ai, context: context)
                return
            }
            if let row = have[n], !(row.source == .rules && row.rulesVersion < FoodKeys.rulesVersion) { return }
            have[n] = learn(n, key: FoodKeys.ruleKey(name, brand: brand), source: .rules, context: context)
        }
        for meal in (try? context.fetch(FetchDescriptor<Meal>())) ?? [] {
            for ing in meal.ingredients { ensure(ing.name, ai: ing.aiKey) }
        }
        for item in (try? context.fetch(FetchDescriptor<FridgeItem>())) ?? [] { ensure(item.name, brand: item.brand) }
        if context.hasChanges { try? context.save() }
    }

    /// Every key in the cache plus the USDA families: the dropdown's choices.
    static func choices(cache: [MatchKey]) -> [String] {
        Array(Set(cache.map(\.key)).union(Families.shared.all)).sorted()
    }
}
