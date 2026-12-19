import Foundation
import SwiftData

// MARK: - Nutrients

/// The six numbers Mise tracks. Sugar is in grams; sodium and potassium in milligrams.
struct Nutrients: Codable, Hashable {
    var kcal: Double = 0
    var protein: Double = 0
    var fiber: Double = 0
    var sugar: Double = 0
    var sodium: Double = 0
    var potassium: Double = 0

    static let zero = Nutrients()

    // FDA Daily Values (adults and children 4+), used for the %DV rings. Sugar and sodium are limits, not targets:
    // FDA has no DV for total sugar, so the added-sugars limit (50 g) is the yardstick.
    static let sugarDV = 50.0
    static let sodiumDV = 2300.0
    static let potassiumDV = 4700.0

    var sugarPct: Double { sugar / Self.sugarDV * 100 }
    var sodiumPct: Double { sodium / Self.sodiumDV * 100 }
    var potassiumPct: Double { potassium / Self.potassiumDV * 100 }

    init(kcal: Double = 0, protein: Double = 0, fiber: Double = 0, sugar: Double = 0, sodium: Double = 0, potassium: Double = 0) {
        self.kcal = kcal; self.protein = protein; self.fiber = fiber
        self.sugar = sugar; self.sodium = sodium; self.potassium = potassium
    }

    private enum CodingKeys: String, CodingKey { case kcal, protein, fiber, sugar, sodium, potassium }

    /// Missing keys read as 0, so meals saved before sugar and sodium existed still load (their old iron and
    /// vitamin C values are dropped).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v(_ k: CodingKeys) -> Double { (try? c.decodeIfPresent(Double.self, forKey: k)) ?? 0 }
        self.init(kcal: v(.kcal), protein: v(.protein), fiber: v(.fiber), sugar: v(.sugar), sodium: v(.sodium), potassium: v(.potassium))
    }

    static func + (a: Nutrients, b: Nutrients) -> Nutrients {
        Nutrients(kcal: a.kcal + b.kcal, protein: a.protein + b.protein, fiber: a.fiber + b.fiber,
                  sugar: a.sugar + b.sugar, sodium: a.sodium + b.sodium, potassium: a.potassium + b.potassium)
    }
    static func += (a: inout Nutrients, b: Nutrients) { a = a + b }
    static func * (a: Nutrients, k: Double) -> Nutrients {
        Nutrients(kcal: a.kcal * k, protein: a.protein * k, fiber: a.fiber * k,
                  sugar: a.sugar * k, sodium: a.sodium * k, potassium: a.potassium * k)
    }

    /// Short summary like "320 kcal · 24g protein · 6g fiber".
    var summary: String {
        "\(Int(kcal.rounded())) kcal · \(Fmt.macro(protein))g protein · \(Fmt.macro(fiber))g fiber"
    }
}

extension Sequence where Element == Nutrients {
    var sum: Nutrients { reduce(.zero, +) }
}

// MARK: - Sources

enum FoodSource: String, CaseIterable {
    case wholeFoods = "USDA whole foods"
    case usdaBranded = "USDA barcode"
    case openFoodFacts = "Open Food Facts"
    case label = "Label photo"
    case aiText = "AI estimate"
    case aiPhoto = "AI photo estimate"
    case manual = "Manual"
    case quick = "Quick estimate"
    case meal = "Meal"
}

// MARK: - Personal food cache

/// Anything looked up once (barcode, label photo, AI, manual) is saved here so repeat logs are instant and free.
@Model
final class Food {
    var name: String
    var brand: String = ""
    var barcode: String = ""
    var servingLabel: String
    var kcal: Double = 0
    var protein: Double = 0
    var fiber: Double = 0
    var sugar: Double = 0
    var sodium: Double = 0
    var potassium: Double = 0
    var source: String
    var isEstimate: Bool = false
    var useCount: Int = 0
    var lastUsed: Date = Date.distantPast
    var createdAt: Date = Date()
    /// When a database last changed this product's label data (nil for labels, AI and manual entries).
    var dataDate: Date?
    /// When you last corrected these numbers (edited them or read the label). A scan keeps your correction unless
    /// USDA has a record changed after this date.
    var correctedAt: Date?

    init(name: String, brand: String = "", barcode: String = "", servingLabel: String,
         nutrients: Nutrients, source: String, isEstimate: Bool) {
        self.name = name
        self.brand = brand
        self.barcode = barcode
        self.servingLabel = servingLabel
        self.source = source
        self.isEstimate = isEstimate
        self.nutrients = nutrients
    }

    /// Nutrients for one serving (`servingLabel`).
    var nutrients: Nutrients {
        get { Nutrients(kcal: kcal, protein: protein, fiber: fiber, sugar: sugar, sodium: sodium, potassium: potassium) }
        set { kcal = newValue.kcal; protein = newValue.protein; fiber = newValue.fiber
              sugar = newValue.sugar; sodium = newValue.sodium; potassium = newValue.potassium }
    }

    var displayName: String { brand.isEmpty ? name : "\(name) (\(brand))" }
}

// MARK: - Food log

@Model
final class LogEntry {
    var date: Date
    var name: String
    /// What one serving is, e.g. "1 large" or "1 bowl".
    var servingLabel: String
    var servings: Double = 1
    // Per-serving values; totals are `nutrients * servings`.
    var kcal: Double = 0
    var protein: Double = 0
    var fiber: Double = 0
    var sugar: Double = 0
    var sodium: Double = 0
    var potassium: Double = 0
    var isEstimate: Bool = false
    var source: String

    init(date: Date, name: String, servingLabel: String, servings: Double, perServing: Nutrients,
         isEstimate: Bool, source: String) {
        self.date = date
        self.name = name
        self.servingLabel = servingLabel
        self.servings = servings
        self.isEstimate = isEstimate
        self.source = source
        self.perServing = perServing
    }

    var perServing: Nutrients {
        get { Nutrients(kcal: kcal, protein: protein, fiber: fiber, sugar: sugar, sodium: sodium, potassium: potassium) }
        set { kcal = newValue.kcal; protein = newValue.protein; fiber = newValue.fiber
              sugar = newValue.sugar; sodium = newValue.sodium; potassium = newValue.potassium }
    }

    var total: Nutrients { perServing * servings }

    var amountText: String {
        servings == 1 ? servingLabel : "\(Fmt.num(servings)) × \(servingLabel)"
    }
}

// MARK: - Food on hand (fridge and pantry)

enum FoodPlace: String, CaseIterable, Identifiable {
    case fridge, pantry, spices
    var id: String { rawValue }
    var label: String {
        switch self {
        case .fridge: "Fridge"
        case .pantry: "Pantry"
        case .spices: "Spices & sauces"
        }
    }

    /// Long keepers (rice, canned goods, oils) default to the pantry.
    static func guess(shelfDays: Int) -> FoodPlace { shelfDays >= 90 ? .pantry : .fridge }
}

/// How an item's freshness is tracked.
enum ExpiryMode: String, CaseIterable, Identifiable {
    /// Keeps `shelfDays` from the day it was added (the default).
    case keeps
    /// Good until the printed date in `expiresOn`.
    case date
    /// No freshness tracking: never flagged as aging.
    case none
    var id: String { rawValue }
    var label: String {
        switch self {
        case .keeps: "Keeps"
        case .date: "Expires on"
        case .none: "No date"
        }
    }
}

/// Something in the kitchen. The class keeps its original name so existing stores load without a migration;
/// every property added later has a default, which SwiftData migrates automatically.
@Model
final class FridgeItem {
    var name: String
    var addedAt: Date
    /// How many days the item keeps from purchase.
    var shelfDays: Int
    /// Rough amount left in quarters: 4 = full, 1 = a quarter, 0 = gone. Kept in step with `servingsLeft`
    /// when the package size is known.
    var level: Int = 4
    /// `FoodPlace` raw value.
    var place: String = FoodPlace.fridge.rawValue
    var brand: String = ""
    var barcode: String = ""

    /// Nutrition for one serving; empty `servingLabel` means not known yet.
    var servingLabel: String = ""
    var kcal: Double = 0
    var protein: Double = 0
    var fiber: Double = 0
    var sugar: Double = 0
    var sodium: Double = 0
    var potassium: Double = 0
    var isEstimate: Bool = false
    var source: String = ""

    /// Servings in a full package; 0 = unknown, and then each use lowers `level` by a quarter.
    var packageServings: Double = 0
    /// Servings still left; meaningful only when `packageServings > 0`.
    var servingsLeft: Double = 0
    /// When a database last changed this product's label data.
    var dataDate: Date?
    /// The `PurchaseRecord` for the current package (each add or restock starts a new one).
    var purchaseID: UUID?
    /// `ExpiryMode` raw value.
    var expiryMode: String = ExpiryMode.keeps.rawValue
    /// The printed date, when `expiryMode` is `.date`.
    var expiresOn: Date?

    /// Database nutrition old enough that the package label may differ.
    var nutritionIsStale: Bool { DataAge.isStale(dataDate, source: source) }

    init(name: String, addedAt: Date = .now, shelfDays: Int, level: Int = 4, place: FoodPlace? = nil) {
        self.name = name
        self.addedAt = addedAt
        self.shelfDays = shelfDays
        self.level = level
        self.place = (place ?? FoodPlace.guess(shelfDays: shelfDays)).rawValue
    }

    var foodPlace: FoodPlace {
        get { FoodPlace(rawValue: place) ?? .fridge }
        set { place = newValue.rawValue }
    }

    var hasNutrition: Bool { !servingLabel.isEmpty && (kcal > 0 || protein > 0) }

    var nutrients: Nutrients {
        get { Nutrients(kcal: kcal, protein: protein, fiber: fiber, sugar: sugar, sodium: sodium, potassium: potassium) }
        set { kcal = newValue.kcal; protein = newValue.protein; fiber = newValue.fiber
              sugar = newValue.sugar; sodium = newValue.sodium; potassium = newValue.potassium }
    }
}

// MARK: - Purchase history

/// One food bought or added to the Food tab. Kept after the item is used up or deleted, so the history is complete.
@Model
final class PurchaseRecord {
    enum Outcome: String { case onHand = "", usedUp = "Used up", removed = "Removed", restocked = "Restocked" }

    var id: UUID = UUID()
    var name: String = ""
    var brand: String = ""
    var barcode: String = ""
    var place: String = FoodPlace.fridge.rawValue
    var boughtAt: Date = Date()
    var shelfDays: Int = 7
    var expiryMode: String = ExpiryMode.keeps.rawValue
    var expiresOn: Date?
    var servingLabel: String = ""
    var kcal: Double = 0
    var protein: Double = 0
    var fiber: Double = 0
    var sugar: Double = 0
    var sodium: Double = 0
    var potassium: Double = 0
    var isEstimate: Bool = false
    var source: String = ""
    var dataDate: Date?
    var packageServings: Double = 0
    /// When the package left the Food tab, and how.
    var finishedAt: Date?
    var outcome: String = ""

    init(item: FridgeItem) {
        update(from: item)
        boughtAt = item.addedAt
    }

    var nutrients: Nutrients {
        get { Nutrients(kcal: kcal, protein: protein, fiber: fiber, sugar: sugar, sodium: sodium, potassium: potassium) }
        set { kcal = newValue.kcal; protein = newValue.protein; fiber = newValue.fiber
              sugar = newValue.sugar; sodium = newValue.sodium; potassium = newValue.potassium }
    }

    var status: Outcome { Outcome(rawValue: outcome) ?? .onHand }
    var displayName: String { brand.isEmpty ? name : "\(name) (\(brand))" }

    /// Copies what is known about the product (not its dates or outcome).
    func update(from item: FridgeItem) {
        name = item.name; brand = item.brand; barcode = item.barcode; place = item.place; shelfDays = item.shelfDays
        expiryMode = item.expiryMode; expiresOn = item.expiresOn
        if item.hasNutrition {
            servingLabel = item.servingLabel; nutrients = item.nutrients; isEstimate = item.isEstimate
            source = item.source; dataDate = item.dataDate
        }
        if item.knowsServings { packageServings = item.packageServings }
    }
}

// MARK: - Shopping list

/// Something to buy. Used-up items land here automatically; you can also type one in.
@Model
final class ShoppingItem {
    var id: UUID = UUID()
    var name: String = ""
    var brand: String = ""
    var barcode: String = ""
    var addedAt: Date = Date()
    /// The purchase it came from, so buying it again brings back its nutrition and package size.
    var recordID: UUID?

    init(name: String, brand: String = "", barcode: String = "", recordID: UUID? = nil) {
        self.name = name
        self.brand = brand
        self.barcode = barcode
        self.recordID = recordID
    }
}

// MARK: - Saved meals

struct Ingredient: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    /// Amount used in the whole recipe, e.g. "2 large" or "150 g".
    var amount: String
    /// Nutrients for `amount`.
    var nutrients: Nutrients
    var isEstimate: Bool = false
    /// True when a saved recipe never stated this amount and it was guessed. Optional so ingredient JSON saved
    /// before this field existed still decodes (synthesized Codable doesn't use default values for missing keys).
    var amountGuessed: Bool?
    /// Matching key the recipe import returned for this ingredient (hidden; the name above is what's shown).
    /// Kept so the cache can be rebuilt or reset to it. Optional for the same decoding reason as amountGuessed.
    var aiKey: String?
}

@Model
final class Meal {
    var name: String
    var loved: Bool = false
    /// How many servings the recipe makes; logging logs one serving.
    var servings: Int = 1
    var steps: String = ""
    var origin: String = ""
    var ingredientsData: Data = Data()
    var timesMade: Int = 0
    var lastMadeAt: Date?
    var createdAt: Date = Date()

    // Saved recipes (from a TikTok / Instagram / web link). Empty sourceURL = a meal made in the app.
    var sourceURL: String = ""
    var sourcePlatform: String = ""
    var sourceAuthor: String = ""
    /// What had to be guessed when the recipe was read, in one sentence.
    var recipeNotes: String = ""
    var servingsGuessed: Bool = false
    @Attribute(.externalStorage) var thumbnail: Data?

    init(name: String, servings: Int = 1, ingredients: [Ingredient] = [], steps: String = "",
         loved: Bool = false, origin: String = "") {
        self.name = name
        self.servings = max(1, servings)
        self.steps = steps
        self.loved = loved
        self.origin = origin
        self.ingredients = ingredients
    }

    var ingredients: [Ingredient] {
        get { (try? JSONDecoder().decode([Ingredient].self, from: ingredientsData)) ?? [] }
        set { ingredientsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var total: Nutrients { ingredients.map(\.nutrients).sum }
    var perServing: Nutrients { total * (1.0 / Double(max(1, servings))) }
    var hasEstimates: Bool { ingredients.contains(where: \.isEstimate) }
    var servingLabel: String { servings == 1 ? "1 meal" : "1 of \(servings) servings" }

    var isSavedRecipe: Bool { !sourceURL.isEmpty }
    var platform: RecipePlatform? { RecipePlatform(rawValue: sourcePlatform) }

    /// Steps as a list, whether stored numbered ("1. …") or as plain lines.
    var stepList: [String] {
        steps.split(whereSeparator: \.isNewline).map { line in
            line.replacingOccurrences(of: #"^\s*\d+[.)]\s*"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }
    }
}

/// A recipe being read from a shared link or video. Deleted once the recipe is saved as a Meal.
@Model
final class RecipeImport {
    enum Status: String { case queued, working, failed }

    var link: String = ""
    /// Text shared along with the link, or typed by me (a pasted caption, say).
    var note: String = ""
    /// File name of an attached video in `RecipeInbox.directory`.
    var videoFile: String = ""
    var statusRaw: String = Status.queued.rawValue
    var stage: String = ""
    var errorText: String = ""
    /// The post had no readable recipe: attaching the video or pasting the text would help.
    var needsMore: Bool = false
    var createdAt: Date = Date()

    init(link: String = "", note: String = "", videoFile: String = "") {
        self.link = link
        self.note = note
        self.videoFile = videoFile
    }

    var status: Status {
        get { Status(rawValue: statusRaw) ?? .queued }
        set { statusRaw = newValue.rawValue }
    }

    /// "TikTok", "Instagram", a site name, or "Video".
    var sourceLabel: String {
        if let url = URL(string: link), url.host != nil {
            let p = RecipePlatform(url: url)
            return p == .web ? (url.host ?? "Link").replacingOccurrences(of: "www.", with: "") : p.label
        }
        return videoFile.isEmpty ? "Recipe text" : "Video"
    }
}

// MARK: - Weight

@Model
final class WeightEntry {
    var date: Date
    var pounds: Double

    init(date: Date = .now, pounds: Double) {
        self.date = date
        self.pounds = pounds
    }
}

/// One weigh-in per calendar day.
enum WeightLog {
    static func entry(on date: Date, context: ModelContext) -> WeightEntry? {
        let start = Calendar.current.startOfDay(for: date)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start)!
        var fetch = FetchDescriptor<WeightEntry>(predicate: #Predicate { $0.date >= start && $0.date < end })
        fetch.fetchLimit = 1
        return try? context.fetch(fetch).first
    }

    /// Saves the day's weight. Returns nil, changing nothing, if that day already has one.
    @discardableResult
    static func record(_ pounds: Double, at date: Date = .now, context: ModelContext) -> WeightEntry? {
        guard entry(on: date, context: context) == nil else { return nil }
        let e = WeightEntry(date: date, pounds: pounds)
        context.insert(e)
        try? context.save()
        return e
    }
}

// MARK: - Formatting helpers

enum Fmt {
    /// 12 → "12", 2.5 → "2.5", 0.333 → "0.3".
    static func num(_ v: Double) -> String {
        if v.isNaN || v.isInfinite { return "0" }
        if abs(v - v.rounded()) < 0.05 { return String(Int(v.rounded())) }
        return String(format: "%.1f", v)
    }

    /// Grams for display: whole numbers from 10 up ("21g"), one decimal below ("2.5g").
    static func macro(_ v: Double) -> String { v >= 10 ? String(Int(v.rounded())) : num(v) }

    static func pct(_ v: Double) -> String { "\(Int(v.rounded()))%" }

    static let dayKey: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

extension Calendar {
    func days(from a: Date, to b: Date) -> Int {
        dateComponents([.day], from: startOfDay(for: a), to: startOfDay(for: b)).day ?? 0
    }
}
