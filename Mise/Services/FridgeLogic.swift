import Foundation
import SwiftData
import SwiftUI

enum Freshness: Int, Comparable {
    case past = 0, soon = 1, fresh = 2
    static func < (a: Freshness, b: Freshness) -> Bool { a.rawValue < b.rawValue }

    var color: Color {
        switch self {
        case .past: .secondary
        case .soon: Theme.pistachio
        case .fresh: Theme.fern
        }
    }
}

extension FridgeItem {
    var expiry: ExpiryMode {
        get { ExpiryMode(rawValue: expiryMode) ?? .keeps }
        set { expiryMode = newValue.rawValue }
    }
    /// False for "No date" items, and for a date mode that has no date yet.
    var tracksFreshness: Bool { expiry == .keeps || (expiry == .date && expiresOn != nil) }

    func ageDays(now: Date = .now) -> Int { max(0, Calendar.current.days(from: addedAt, to: now)) }

    /// Days until it goes off (negative once past). "No date" items report a large number so they sort last.
    func daysLeft(now: Date = .now) -> Int {
        switch expiry {
        case .keeps: return shelfDays - ageDays(now: now)
        case .date: return expiresOn.map { Calendar.current.days(from: now, to: $0) } ?? 100_000
        case .none: return 100_000
        }
    }

    /// Whole keeping time, for the "eat soon" threshold (the last quarter of it).
    private var spanDays: Int {
        if expiry == .date, let end = expiresOn { return max(1, Calendar.current.days(from: addedAt, to: end)) }
        return shelfDays
    }

    func freshness(now: Date = .now) -> Freshness {
        guard tracksFreshness else { return .fresh }
        let left = daysLeft(now: now)
        if left < 0 { return .past }
        if left <= max(1, spanDays / 4) { return .soon }
        return .fresh
    }

    func statusText(now: Date = .now) -> String {
        guard tracksFreshness else { return "No date" }
        let age = ageDays(now: now), left = daysLeft(now: now)
        if expiry == .date, let end = expiresOn {
            let day = end.formatted(.dateTime.month(.abbreviated).day())
            switch freshness(now: now) {
            case .past: return "Expired \(day)"
            case .soon: return left == 0 ? "Expires today" : "Expires in \(left)d"
            case .fresh: return "Expires \(day)"
            }
        }
        switch freshness(now: now) {
        case .past: return "Past prime · \(age)d old"
        case .soon: return left == 0 ? "Eat today" : "Eat within \(left)d"
        case .fresh: return age == 0 ? "Fresh · added today" : "Fresh · \(age)d old"
        }
    }

    /// Switches how freshness is tracked, carrying the current end date across so nothing jumps.
    func setExpiry(_ mode: ExpiryMode, now: Date = .now) {
        if mode == .date, expiresOn == nil || expiry != .date {
            expiresOn = Calendar.current.date(byAdding: .day, value: shelfDays, to: Calendar.current.startOfDay(for: addedAt))
        }
        if mode == .keeps, expiry == .date, let end = expiresOn {
            shelfDays = max(1, min(365, Calendar.current.days(from: addedAt, to: end)))
        }
        expiry = mode
    }

    /// Sets the printed date; `shelfDays` follows so a later restock keeps the same span.
    func setExpiresOn(_ date: Date) {
        expiresOn = date
        shelfDays = max(1, min(365, Calendar.current.days(from: addedAt, to: date)))
    }

    static let levelLabels = ["Gone", "¼ left", "½ left", "¾ left", "Full"]
    var levelLabel: String { Self.levelLabels[max(0, min(4, level))] }

    // MARK: Amount left

    /// Quarters shown on the meter for a fraction left: anything above zero shows at least one segment.
    static func quarters(_ fraction: Double) -> Int {
        fraction <= 0.0001 ? 0 : min(4, max(1, Int((fraction * 4 - 0.0001).rounded(.up))))
    }

    var knowsServings: Bool { packageServings > 0 }

    /// "6 of 8 servings" when the package size is known, else "½ left".
    var amountText: String {
        knowsServings ? "\(Fmt.num(servingsLeft)) of \(Fmt.num(packageServings)) servings" : levelLabel
    }

    /// Uses `servings` of the item. Without a known package size, one use is one quarter.
    /// False for spices and sauces with no package size: a teaspoon of cumin shouldn't drop the jar by a quarter.
    var tracksAmount: Bool { foodPlace != .spices || knowsServings }

    func use(servings: Double?) {
        if knowsServings, let s = servings, s > 0 {
            setServingsLeft(servingsLeft - s)
        } else if tracksAmount {
            setLevel(level - 1)
        }
    }

    /// Files it under Spices & sauces, with no freshness date (jars and bottles keep for months).
    func fileAsSeasoning() {
        foodPlace = .spices
        if expiry == .keeps { setExpiry(.none) }
    }

    func setLevel(_ n: Int) {
        level = max(0, min(4, n))
        if knowsServings { servingsLeft = packageServings * Double(level) / 4 }
    }

    func setServingsLeft(_ v: Double) {
        guard knowsServings else { return }
        servingsLeft = max(0, min(packageServings, v))
        level = Self.quarters(servingsLeft / packageServings)
    }

    /// Sets the package size, keeping the share that is left.
    func setPackageServings(_ n: Double) {
        guard n > 0 else { packageServings = 0; servingsLeft = 0; return }
        let fraction = knowsServings ? servingsLeft / packageServings : Double(level) / 4
        packageServings = n
        servingsLeft = n * fraction
    }

    /// A new full package. A dated item gets a new date the same span away (edit it to the printed one).
    func restock() {
        level = 4
        servingsLeft = packageServings
        addedAt = .now
        if expiry == .date {
            expiresOn = Calendar.current.date(byAdding: .day, value: shelfDays, to: Calendar.current.startOfDay(for: .now))
        }
    }

    // MARK: Undo

    /// Every stored value, so an undo can restore an item exactly, even one that was deleted.
    struct Snapshot {
        let name: String, addedAt: Date, shelfDays: Int, level: Int, place: String, brand: String, barcode: String
        let servingLabel: String, nutrients: Nutrients, isEstimate: Bool, source: String
        let packageServings: Double, servingsLeft: Double
        var dataDate: Date?
        var purchaseID: UUID?
        var expiryMode: String = ExpiryMode.keeps.rawValue
        var expiresOn: Date?

        func apply(to f: FridgeItem) {
            f.name = name; f.addedAt = addedAt; f.shelfDays = shelfDays; f.level = level; f.place = place
            f.brand = brand; f.barcode = barcode; f.servingLabel = servingLabel; f.nutrients = nutrients
            f.isEstimate = isEstimate; f.source = source; f.packageServings = packageServings; f.servingsLeft = servingsLeft
            f.dataDate = dataDate; f.purchaseID = purchaseID
            f.expiryMode = expiryMode; f.expiresOn = expiresOn
        }

        /// A new item with these values; a fully used one comes back with at least a little left.
        func make() -> FridgeItem {
            let f = FridgeItem(name: name, shelfDays: shelfDays)
            apply(to: f)
            if f.level <= 0 { f.level = 1 }
            if f.knowsServings, f.servingsLeft <= 0 { f.servingsLeft = f.packageServings / 4 }
            return f
        }
    }

    var snapshot: Snapshot {
        Snapshot(name: name, addedAt: addedAt, shelfDays: shelfDays, level: level, place: place, brand: brand, barcode: barcode,
                 servingLabel: servingLabel, nutrients: nutrients, isEstimate: isEstimate, source: source,
                 packageServings: packageServings, servingsLeft: servingsLeft, dataDate: dataDate, purchaseID: purchaseID,
                 expiryMode: expiryMode, expiresOn: expiresOn)
    }

    /// Fills in nutrition from a product lookup (barcode) without touching the amount left.
    func apply(product p: ProductInfo) {
        if brand.isEmpty { brand = p.brand }
        barcode = p.barcode
        servingLabel = p.servingLabel
        nutrients = p.nutrients
        source = p.source.rawValue
        isEstimate = false
        dataDate = p.dataDate
        if p.packageServings > 0 { setPackageServings(p.packageServings) }
    }

    /// Most urgent first: past prime, then eat soon, then by fewest days left.
    static func urgencySort(_ a: FridgeItem, _ b: FridgeItem) -> Bool {
        let fa = a.freshness(), fb = b.freshness()
        if fa != fb { return fa < fb }
        return a.daysLeft() < b.daysLeft()
    }
}

/// Rough keep times (days from purchase, home fridge or pantry), loosely following USDA FoodKeeper.
enum ShelfLife {
    private static let rules: [(keys: [String], days: Int)] = [
        (["ground beef", "ground turkey", "ground chicken", "ground pork", "ground lamb", "mince"], 2),
        (["salmon", "fish", "shrimp", "prawn", "cod", "tilapia", "halibut", "trout", "scallop", "crab", "lobster",
          "mussel", "clam", "oyster", "seafood", "mahi", "sea bass", "swordfish", "catfish"], 2),
        (["chicken", "turkey breast", "poultry", "duck"], 2),
        (["steak", "beef", "pork", "lamb", "veal"], 4),
        (["bacon", "hot dog", "frankfurter"], 7),
        (["deli", "ham", "sliced turkey", "salami", "prosciutto"], 5),
        (["sausage", "chorizo"], 3),
        (["leftover", "cooked", "soup", "stew"], 4),
        (["raspberr", "blackberr"], 3),
        (["strawberr", "blueberr", "berr", "cherr", "grape tomato", "cherry tomato"], 5),
        (["banana", "avocado", "peach", "plum", "pear", "nectarine", "mango", "melon", "pineapple", "kiwi", "papaya"], 5),
        (["orange", "lemon", "lime", "grapefruit", "clementine", "mandarin", "tangerine"], 21),
        (["grape"], 7),
        (["apple"], 30),
        (["spinach", "lettuce", "arugula", "greens", "spring mix", "romaine", "cilantro", "basil", "parsley", "mint", "herb", "sprout"], 5),
        (["kale", "chard", "collard", "bok choy"], 6),
        (["mushroom", "corn", "asparagus"], 4),
        (["broccoli", "cauliflower", "zucchini", "green bean", "brussels", "eggplant", "tomato", "scallion", "green onion"], 5),
        (["pepper", "cucumber", "squash", "snap pea", "snow pea"], 7),
        (["carrot", "cabbage", "beet", "radish", "ginger", "celery"], 21),
        (["onion", "garlic", "potato", "sweet potato", "yam", "shallot"], 30),
        (["tofu", "hummus", "pesto", "fresh pasta", "salsa"], 6),
        (["tempeh", "kimchi"], 14),
        (["milk", "half and half", "cream"], 7),
        (["yogurt", "cottage", "ricotta", "sour cream", "cream cheese", "mozzarella", "feta", "goat cheese"], 12),
        (["cheddar", "parmesan", "swiss", "gouda", "cheese"], 28),
        (["egg"], 28),
        (["butter"], 60),
        (["bread", "bagel", "bun", "roll", "croissant", "muffin", "pita", "naan"], 6),
        (["tortilla", "wrap"], 14),
        (["juice"], 7),
        (["rice", "pasta", "oat", "quinoa", "flour", "sugar", "bean", "lentil", "chickpea", "nut", "seed",
          "canned", "cereal", "cracker", "chip", "sauce", "oil", "vinegar", "honey", "syrup", "spice", "coffee", "tea"], 180),
    ]

    static func days(for name: String) -> Int {
        let s = " " + name.lowercased() + " "
        for rule in rules where rule.keys.contains(where: { s.contains($0) }) { return rule.days }
        return 7
    }
}

/// Fuzzy name matching between what you ate and what is in the fridge.
enum NameMatch {
    private static let stop: Set<String> = [
        "fresh", "organic", "raw", "cooked", "large", "small", "medium", "baby", "whole", "sliced", "chopped", "frozen",
        "pack", "the", "and", "with", "bag", "bunch", "plain", "nonfat", "lowfat", "free", "range", "pasture", "raised",
        "wild", "boneless", "skinless", "family", "size", "count", "extra", "virgin", "low", "fat", "reduced", "natural",
        "style", "brand", "fillet", "piece", "cup", "tbsp", "tsp", "slice", "oz", "lb", "of", "for", "in", "on",
        "roasted", "grilled", "baked", "boiled", "fried", "steamed", "sauteed", "seared", "homemade", "meat", "only",
    ]

    static func keyTokens(_ s: String) -> Set<String> {
        Set(TextNorm.tokens(s).filter { $0.count >= 3 && !stop.contains($0) && Double($0) == nil })
    }

    static func score(_ a: String, _ b: String) -> Int { keyTokens(a).intersection(keyTokens(b)).count }

    /// Best kitchen item for a food name; the same barcode wins outright, then ties go to the most urgent item.
    static func bestFridgeMatch(for name: String, barcode: String = "", in items: [FridgeItem]) -> FridgeItem? {
        let live = items.filter { $0.level > 0 }
        if !barcode.isEmpty, let same = live.first(where: { $0.barcode == barcode }) { return same }
        let candidates = live.map { ($0, score(name, $0.name)) }.filter { $0.1 > 0 }
        return candidates.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : FridgeItem.urgencySort($0.0, $1.0) }.first?.0
    }
}

/// One food drawn from the kitchen when something is logged without picking a kitchen item directly.
struct PantryUse {
    var name: String
    var barcode: String = ""
    /// Calories of the amount eaten; divided by the item's calories per serving to get servings used.
    var kcal: Double

    /// Servings of `item` this use takes, when both calorie counts are known.
    func servings(of item: FridgeItem) -> Double? {
        guard item.hasNutrition, item.kcal > 0, kcal > 0 else { return nil }
        return kcal / item.kcal
    }
}

extension FoodDraft {
    /// A draft for logging a kitchen item. Nutrition comes from the item itself, then a saved food with the same barcode
    /// or name, then the bundled USDA table. Nil when none of those know it (the caller asks the AI).
    @MainActor
    static func forItem(_ item: FridgeItem, foods: [Food], db: FoodDatabase = .shared) -> FoodDraft? {
        var d = FoodDraft()
        if item.hasNutrition {
            d.servingLabel = item.servingLabel
            d.perServing = item.nutrients
            d.isEstimate = item.isEstimate
            d.source = FoodSource(rawValue: item.source) ?? .manual
            d.dataDate = item.dataDate
        } else if let f = foods.first(where: { (!item.barcode.isEmpty && $0.barcode == item.barcode)
                                               || $0.name.caseInsensitiveCompare(item.name) == .orderedSame }) {
            d = FoodDraft(food: f)
        } else if let w = db.bestMatch(item.name) {
            d.servingLabel = w.defaultPortion.l
            d.perServing = w.nutrients(grams: w.defaultPortion.g)
            d.source = .wholeFoods
        } else {
            return nil
        }
        d.markBaseline()
        d.attach(item)
        return d
    }

    /// Links the draft to a kitchen item so logging it draws that item down.
    mutating func attach(_ item: FridgeItem) {
        name = item.name
        if brand.isEmpty { brand = item.brand }
        if barcode.isEmpty { barcode = item.barcode }
        pantry = PantryLink(id: item.persistentModelID, level: item.level,
                            fraction: item.knowsServings ? item.servingsLeft / item.packageServings : Double(item.level) / 4,
                            packageServings: item.packageServings, tracksAmount: item.tracksAmount)
    }
}

/// The kitchen item a draft was opened from, and its amount when it was opened.
struct PantryLink: Hashable {
    var id: PersistentIdentifier
    var level: Int
    /// Share of the package left, 0...1.
    var fraction: Double
    /// Editable in the log screen; 0 = unknown.
    var packageServings: Double
    var tracksAmount = true

    /// What the item shows after eating `servings`.
    func afterText(eating servings: Double) -> String {
        if !tracksAmount && packageServings <= 0 { return "Not tracked" }
        if packageServings > 0 {
            let left = max(0, packageServings * fraction - servings)
            return left <= 0.0001 ? "Used up" : "\(Fmt.num(left)) of \(Fmt.num(packageServings)) servings left"
        }
        let n = max(0, level - 1)
        return n == 0 ? "Used up" : FridgeItem.levelLabels[n]
    }
}


/// Keeps `PurchaseRecord`s in step with the Food tab. Every add or restock opens a record; using up, deleting or
/// restocking closes it; undo reopens it.
@MainActor
enum PurchaseHistory {
    static func record(id: UUID?, context: ModelContext) -> PurchaseRecord? {
        guard let id else { return nil }
        var fd = FetchDescriptor<PurchaseRecord>(predicate: #Predicate { $0.id == id })
        fd.fetchLimit = 1
        return try? context.fetch(fd).first
    }

    /// A new package of `item` (just added, or restocked: the previous record closes as restocked).
    static func bought(_ item: FridgeItem, context: ModelContext) {
        if let old = record(id: item.purchaseID, context: context), old.finishedAt == nil {
            old.finishedAt = .now
            old.outcome = PurchaseRecord.Outcome.restocked.rawValue
        }
        let r = PurchaseRecord(item: item)
        context.insert(r)
        item.purchaseID = r.id
    }

    /// The item left the Food tab.
    static func finished(_ item: FridgeItem, _ outcome: PurchaseRecord.Outcome, context: ModelContext) {
        guard let r = record(id: item.purchaseID, context: context) else { return }
        r.update(from: item)
        r.finishedAt = .now
        r.outcome = outcome.rawValue
    }

    /// Undo of `finished`.
    static func reopen(_ id: UUID?, context: ModelContext) {
        guard let r = record(id: id, context: context) else { return }
        r.finishedAt = nil
        r.outcome = PurchaseRecord.Outcome.onHand.rawValue
    }

    /// Name, place or nutrition changed: the open record follows.
    static func sync(_ item: FridgeItem, context: ModelContext) {
        record(id: item.purchaseID, context: context)?.update(from: item)
    }

    /// Items added before the history existed get a record dated when they were added.
    static func backfill(context: ModelContext) {
        let items = (try? context.fetch(FetchDescriptor<FridgeItem>(predicate: #Predicate { $0.purchaseID == nil }))) ?? []
        guard !items.isEmpty else { return }
        for item in items {
            let r = PurchaseRecord(item: item)
            context.insert(r)
            item.purchaseID = r.id
        }
        try? context.save()
    }

    /// Puts a past purchase back in the Food tab as a fresh, full package, with its nutrition.
    @discardableResult
    static func addAgain(_ r: PurchaseRecord, context: ModelContext) -> FridgeItem {
        let items = (try? context.fetch(FetchDescriptor<FridgeItem>())) ?? []
        let existing = items.first { (!r.barcode.isEmpty && BarcodeService.sameCode($0.barcode, r.barcode))
                                     || $0.name.caseInsensitiveCompare(r.name) == .orderedSame }
        let item = existing ?? FridgeItem(name: r.name, shelfDays: r.shelfDays, place: FoodPlace(rawValue: r.place))
        if existing == nil {
            item.brand = r.brand; item.barcode = r.barcode
            item.expiryMode = r.expiryMode
            context.insert(item)
        }
        if !item.hasNutrition, !r.servingLabel.isEmpty {
            item.servingLabel = r.servingLabel; item.nutrients = r.nutrients; item.isEstimate = r.isEstimate
            item.source = r.source; item.dataDate = r.dataDate
        }
        if !item.knowsServings, r.packageServings > 0 { item.packageServings = r.packageServings }
        item.restock()
        bought(item, context: context)
        try? context.save()
        return item
    }
}


@MainActor
enum ShoppingList {
    /// Adds a food to buy, unless it is already on the list. Returns the new entry.
    @discardableResult
    static func add(name: String, brand: String = "", barcode: String = "", recordID: UUID? = nil,
                    context: ModelContext) -> ShoppingItem? {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return nil }
        let list = (try? context.fetch(FetchDescriptor<ShoppingItem>())) ?? []
        if list.contains(where: { $0.name.caseInsensitiveCompare(n) == .orderedSame
                                  || (!barcode.isEmpty && BarcodeService.sameCode($0.barcode, barcode)) }) { return nil }
        let s = ShoppingItem(name: n, brand: brand, barcode: barcode, recordID: recordID)
        context.insert(s)
        return s
    }

    static func add(_ item: FridgeItem, context: ModelContext) -> ShoppingItem? {
        add(name: item.name, brand: item.brand, barcode: item.barcode, recordID: item.purchaseID, context: context)
    }

    /// Bought: back in the Food tab as a full package (with its nutrition when the purchase is known), off the list.
    @discardableResult
    static func bought(_ s: ShoppingItem, context: ModelContext) -> FridgeItem {
        let item: FridgeItem
        if let r = PurchaseHistory.record(id: s.recordID, context: context) {
            item = PurchaseHistory.addAgain(r, context: context)
        } else {
            let items = (try? context.fetch(FetchDescriptor<FridgeItem>())) ?? []
            if let existing = items.first(where: { $0.name.caseInsensitiveCompare(s.name) == .orderedSame }) {
                item = existing
                item.restock()
            } else {
                item = FridgeItem(name: s.name, shelfDays: ShelfLife.days(for: s.name))
                item.brand = s.brand; item.barcode = s.barcode
                context.insert(item)
            }
            let foods = (try? context.fetch(FetchDescriptor<Food>())) ?? []
            if !item.hasNutrition, !s.barcode.isEmpty, let f = foods.first(where: { BarcodeService.sameCode($0.barcode, s.barcode) }) {
                item.attach(f)
            }
            item.autofillNutrition(foods: foods)
            PurchaseHistory.bought(item, context: context)
        }
        context.delete(s)
        try? context.save()
        return item
    }
}


extension FridgeItem {
    /// Nutrition, brand and barcode from a saved food.
    func attach(_ f: Food) {
        if brand.isEmpty { brand = f.brand }
        if barcode.isEmpty { barcode = f.barcode }
        servingLabel = f.servingLabel
        nutrients = f.nutrients
        isEstimate = f.isEstimate
        source = f.source
        dataDate = f.dataDate
    }

    /// Nutrition for one default USDA portion (e.g. "1 cup" of blueberries).
    func attach(_ w: WholeFood) {
        servingLabel = w.defaultPortion.l
        nutrients = w.nutrients(grams: w.defaultPortion.g)
        isEstimate = false
        source = FoodSource.wholeFoods.rawValue
        dataDate = nil
    }

    /// For a typed or receipt item: nutrition from a saved food with the same name, else a strict USDA match
    /// (every word must match, so "chicken broth" never becomes chicken breast). Leaves it blank otherwise.
    @MainActor
    func autofillNutrition(foods: [Food], db: FoodDatabase = .shared) {
        guard !hasNutrition else { return }
        if let f = foods.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { attach(f) }
        else if let w = db.bestMatch(name) { attach(w) }
    }
}


/// Spices & sauces used to be a list of names in settings (`pantry`); they're Food items now.
@MainActor
enum SpiceMigration {
    static let flag = "spices.items.v1"

    static func runOnce(settings: AppSettings = .shared, defaults: UserDefaults = .standard, context: ModelContext) {
        guard !defaults.bool(forKey: flag) else { return }
        defaults.set(true, forKey: flag)
        let names = settings.pantry
        guard !names.isEmpty else { return }
        let items = (try? context.fetch(FetchDescriptor<FridgeItem>())) ?? []
        let foods = (try? context.fetch(FetchDescriptor<Food>())) ?? []
        for raw in names {
            let name = raw.prefix(1).uppercased() + raw.dropFirst()
            guard !items.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { continue }
            let item = FridgeItem(name: name, shelfDays: 365, place: .spices)
            item.fileAsSeasoning()
            if let w = FoodDatabase.shared.seasoningMatch(name) { item.attach(w) } else { item.autofillNutrition(foods: foods) }
            context.insert(item)
        }
        settings.pantry = []
        try? context.save()
    }
}
