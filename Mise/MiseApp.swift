import SwiftUI
import SwiftData

@main
struct MiseApp: App {
    @State private var settings = AppSettings.shared
    @State private var toast = ToastCenter()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(settings)
                .environment(toast)
                .tint(Theme.fern)
        }
        .modelContainer(Self.container)
    }

    /// The store stays in the app's own Application Support. `groupContainer: .none` matters: with the App Group
    /// entitlement (for the share extension), SwiftData's default would silently open a new, empty store in the
    /// group container. `-inMemory` gives UI tests a clean, throwaway store.
    static let container: ModelContainer = {
        let schema = Schema([Food.self, LogEntry.self, FridgeItem.self, PurchaseRecord.self, ShoppingItem.self, Meal.self,
                             WeightEntry.self, RecipeImport.self, MatchKey.self, NeverMatch.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: ProcessInfo.processInfo.arguments.contains("-inMemory"),
                                        groupContainer: .none)
        do {
            return try ModelContainer(for: schema, configurations: config)
        } catch {
            fatalError("Couldn't open the data store: \(error)")
        }
    }()
}

struct RootView: View {
    enum Tab: String { case today, food, meals, me }

    @Environment(\.modelContext) private var context
    @Environment(ToastCenter.self) private var toast
    @Environment(\.scenePhase) private var phase
    @Environment(AppSettings.self) private var settings
    @State private var tab: Tab = .today

    var body: some View {
        TabView(selection: $tab) {
            TodayView()
                .tabItem { Label("Today", systemImage: "checklist") }.tag(Tab.today)
            FridgeView()
                .tabItem { Label("Food", systemImage: "basket") }.tag(Tab.food)
            MealsView()
                .tabItem { Label("Meals", systemImage: "frying.pan") }.tag(Tab.meals)
            MeView()
                .tabItem { Label("Me", systemImage: "person.crop.circle") }.tag(Tab.me)
        }
        .overlay { ToastOverlay() }
        .alert("Used up", isPresented: Binding(get: { toast.usedUp != nil }, set: { if !$0 { toast.usedUp = nil } }),
               presenting: toast.usedUp) { alert in
            Button("OK", role: .cancel) {}
            Button("Undo") { alert.undo(); toast.message = nil; toast.undo = nil }
        } message: { alert in
            Text("You used up \(ToastCenter.list(alert.names)). \(alert.names.count == 1 ? "It's" : "They're") on your shopping list.")
        }
        .onChange(of: phase) { _, p in
            guard p == .active else { return }
            Reminders.refresh(context: context)
            // Recipes shared from TikTok / Instagram while the app was closed.
            RecipeImporter.shared.resume(context: context, settings: settings)
            MatchCache.sync(context: context)
        }
        .task {
            #if DEBUG
            DemoData.seedIfRequested(context: context)
            #endif
            SpiceMigration.runOnce(context: context)
            PurchaseHistory.backfill(context: context)
            NutrientUpgrade.runOnce(context: context)
            RecipeImporter.shared.onMessage = { [toast] in toast.show($0) }
            RecipeImporter.shared.resume(context: context, settings: settings)
            MatchCache.sync(context: context)
            #if DEBUG
            if let i = ProcessInfo.processInfo.arguments.firstIndex(of: "-tab"),
               i + 1 < ProcessInfo.processInfo.arguments.count,
               let t = Tab(rawValue: ProcessInfo.processInfo.arguments[i + 1]) { tab = t }
            #endif
        }
    }
}

#if DEBUG
/// Launch with `-seedDemo` to fill an empty store with realistic sample data (for screenshots and manual testing).
@MainActor
enum DemoData {
    static func seedIfRequested(context: ModelContext) {
        guard ProcessInfo.processInfo.arguments.contains("-seedDemo"),
              ((try? context.fetchCount(FetchDescriptor<LogEntry>())) ?? 0) == 0 else { return }
        let db = FoodDatabase.shared
        let cal = Calendar.current
        let now = Date.now
        func ago(_ d: Int, hour: Int = 12) -> Date {
            cal.date(bySettingHour: hour, minute: 15, second: 0, of: cal.date(byAdding: .day, value: -d, to: now)!)!
        }
        func ing(_ q: String) -> Ingredient {
            let p = db.parse(q)!
            return Ingredient(name: p.food.name, amount: p.label, nutrients: p.nutrients)
        }

        let s = AppSettings.shared
        s.applyPreset(.lose)
        s.targetWeight = 138
        s.likedFoods = LikedFoods.migrate(["eggs", "blueberries", "salmon", "spinach", "greek yogurt", "avocado", "lentils", "dragon fruit"])
        s.pantry = []
        for name in ["Gochujang", "Soy sauce", "Sesame oil", "Honey", "Olive oil", "Cinnamon"] {
            let item = FridgeItem(name: name, shelfDays: 365, place: .spices)
            item.fileAsSeasoning()
            if let w = FoodDatabase.shared.seasoningMatch(name) { item.attach(w) }
            context.insert(item)
        }

        let bowl = Meal(name: "Blueberry Greek Yogurt Bowl", ingredients: [ing("greek yogurt"), ing("1 cup blueberries"), ing("0.25 cup oats")],
                        steps: "1. Spoon yogurt into a bowl.\n2. Top with blueberries and oats.", loved: true)
        let toast = Meal(name: "Spinach & Egg Avocado Toast",
                         ingredients: [ing("2 eggs"), ing("1 cup spinach"), ing("0.5 avocado"), ing("1 slice sourdough bread")], loved: true)
        let salmon = Meal(name: "Seared Salmon, Spinach & Rice",
                          ingredients: [ing("150 g salmon"), ing("2 cups spinach"), ing("1 cup white rice"), ing("1 tsp sesame oil")])
        [bowl, toast, salmon].forEach(context.insert)

        let recipe = SavedRecipeFactory.make(from: AIRecipe(
            is_recipe: true, name: "Miso Butter Salmon", servings: 2, servings_stated: true,
            ingredients: [
                .init(name: "salmon", amount: "2 fillets (300 g)", amount_stated: true, key: "salmon", kcal: 624, protein_g: 61, fiber_g: 0, sugar_g: 0, sodium_mg: 177, potassium_mg: 1100),
                .init(name: "white miso", amount: "1 tbsp", amount_stated: true, key: "miso", kcal: 34, protein_g: 2, fiber_g: 1, sugar_g: 1, sodium_mg: 630, potassium_mg: 36),
                .init(name: "butter", amount: "2 tbsp", amount_stated: true, key: "butter", kcal: 204, protein_g: 0, fiber_g: 0, sugar_g: 0, sodium_mg: 182, potassium_mg: 7),
                .init(name: "honey", amount: "1 tsp", amount_stated: true, key: "honey", kcal: 21, protein_g: 0, fiber_g: 0, sugar_g: 6, sodium_mg: 0, potassium_mg: 4),
                .init(name: "scallions", amount: "2", amount_stated: false, key: "scallion", kcal: 10, protein_g: 1, fiber_g: 1, sugar_g: 1, sodium_mg: 5, potassium_mg: 83),
            ],
            steps: ["Mix the miso, softened butter and honey.", "Spread it over the salmon.", "Bake 12 minutes at 400°F.", "Top with sliced scallions."],
            notes: "The scallion amount was guessed."))
        recipe.sourceURL = "https://www.tiktok.com/@example/video/1"
        recipe.sourcePlatform = RecipePlatform.tiktok.rawValue
        recipe.sourceAuthor = "example"
        context.insert(recipe)

        let eggs = SavedRecipeFactory.make(from: AIRecipe(
            is_recipe: true, name: "Garlic Spinach Eggs", servings: 1, servings_stated: true,
            ingredients: [
                .init(name: "Eggs", amount: "2 large", amount_stated: true, key: "egg", kcal: 143, protein_g: 12.6, fiber_g: 0, sugar_g: 0.4, sodium_mg: 142, potassium_mg: 138),
                .init(name: "Spinach", amount: "2 cups", amount_stated: true, key: "spinach", kcal: 14, protein_g: 1.7, fiber_g: 1.3, sugar_g: 0.3, sodium_mg: 47, potassium_mg: 334),
                .init(name: "Garlic", amount: "2 cloves", amount_stated: true, key: "garlic", kcal: 9, protein_g: 0.4, fiber_g: 0.1, sugar_g: 0, sodium_mg: 1, potassium_mg: 24),
                .init(name: "Olive oil", amount: "1 tsp", amount_stated: true, key: "olive oil", kcal: 40, protein_g: 0, fiber_g: 0, sugar_g: 0, sodium_mg: 0, potassium_mg: 0),
                .init(name: "Salt", amount: "to taste", amount_stated: true, key: "salt", kcal: 0, protein_g: 0, fiber_g: 0, sugar_g: 0, sodium_mg: 0, potassium_mg: 0),
            ],
            steps: ["Warm the oil and garlic.", "Wilt the spinach.", "Add the eggs and scramble."], notes: ""))
        eggs.sourceURL = "https://www.instagram.com/p/EXAMPLE1/"
        eggs.sourcePlatform = RecipePlatform.instagram.rawValue
        eggs.sourceAuthor = "example"
        eggs.createdAt = .now.addingTimeInterval(-86400)
        context.insert(eggs)

        let fridge: [(String, Int, Int, Int)] = [
            ("Baby spinach", 6, 5, 2), ("Salmon fillet", 1, 2, 2), ("Avocado", 4, 5, 3), ("Pasture-raised eggs", 5, 28, 3),
            ("Blueberries", 2, 5, 3), ("Greek yogurt", 3, 12, 2), ("Sourdough bread", 2, 6, 3), ("Broccoli", 1, 5, 4),
        ]
        for f in fridge { context.insert(FridgeItem(name: f.0, addedAt: ago(f.1), shelfDays: f.2, level: f.3)) }

        let doritos = Food(name: "Doritos Nacho Cheese", brand: "Doritos", servingLabel: "1 bag (28 g)",
                           nutrients: Nutrients(kcal: 150, protein: 2, fiber: 1, sugar: 1, sodium: 210, potassium: 50),
                           source: FoodSource.openFoodFacts.rawValue, isEstimate: false)
        doritos.useCount = 3; doritos.lastUsed = ago(2)
        context.insert(doritos)

        for d in [1, 2, 3, 5, 6] {
            context.insert(LogEntry(date: ago(d, hour: 8), name: bowl.name, servingLabel: bowl.servingLabel, servings: 1,
                                    perServing: bowl.perServing, isEstimate: false, source: FoodSource.meal.rawValue))
            context.insert(LogEntry(date: ago(d, hour: 13), name: toast.name, servingLabel: toast.servingLabel, servings: 1,
                                    perServing: toast.perServing, isEstimate: false, source: FoodSource.meal.rawValue))
            context.insert(LogEntry(date: ago(d, hour: 19), name: "Ramen with friends", servingLabel: "1 bowl", servings: 1,
                                    perServing: Nutrients(kcal: 750, protein: 28, fiber: 4), isEstimate: true, source: FoodSource.quick.rawValue))
        }
        bowl.timesMade = 6; toast.timesMade = 4
        context.insert(LogEntry(date: ago(0, hour: 8), name: bowl.name, servingLabel: bowl.servingLabel, servings: 1,
                                perServing: bowl.perServing, isEstimate: false, source: FoodSource.meal.rawValue))
        let egg = db.parse("2 eggs")!
        context.insert(LogEntry(date: ago(0, hour: 11), name: egg.food.name, servingLabel: egg.label, servings: 1,
                                perServing: egg.nutrients, isEstimate: false, source: FoodSource.wholeFoods.rawValue))

        for (d, lb) in [(24, 144.2), (18, 143.5), (12, 143.1), (6, 142.4), (1, 142.0)] {
            context.insert(WeightEntry(date: ago(d, hour: 7), pounds: lb))
        }
        try? context.save()
    }
}
#endif
