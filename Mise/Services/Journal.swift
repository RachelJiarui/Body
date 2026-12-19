import Foundation
import SwiftData
import SwiftUI
import UserNotifications

/// Everything that writes to the food log goes through here, so kitchen amounts, the food cache,
/// reminders and undo stay consistent.
@MainActor
enum Journal {
    struct Outcome {
        let message: String
        let undo: () -> Void
        /// Kitchen items this log finished; they were added to the shopping list.
        var usedUp: [String] = []
    }

    /// Logs a food. Each of `uses` (default: the food itself) is matched against the kitchen and drawn down:
    /// by servings (calories eaten ÷ calories per serving) when the item's package size and nutrition are known,
    /// otherwise by one quarter.
    @discardableResult
    static func log(name: String, servingLabel: String, servings: Double = 1, perServing: Nutrients,
                    isEstimate: Bool, source: String, day: Date, barcode: String = "", uses: [PantryUse]? = nil,
                    context: ModelContext) -> Outcome {
        let entry = LogEntry(date: timestamp(for: day), name: name, servingLabel: servingLabel, servings: servings,
                             perServing: perServing, isEstimate: isEstimate, source: source)
        context.insert(entry)

        let kitchen = (try? context.fetch(FetchDescriptor<FridgeItem>())) ?? []
        var touched: [(item: FridgeItem, before: FridgeItem.Snapshot)] = []
        let wanted = uses ?? [PantryUse(name: name, barcode: barcode, kcal: perServing.kcal * servings)]
        for use in wanted {
            let available = kitchen.filter { f in !touched.contains(where: { $0.item === f }) && !f.isDeleted }
            guard let match = NameMatch.bestFridgeMatch(for: use.name, barcode: use.barcode, in: available) else { continue }
            touched.append((match, match.snapshot))
            match.use(servings: use.servings(of: match))
        }
        return finish(entry: entry, name: name, touched: touched, context: context)
    }

    /// Logs a kitchen item picked by the person: nutrients × servings go in the log and exactly that item drops by
    /// `servings` (one quarter when its package size is still unknown). Saves the item's nutrition for next time.
    @discardableResult
    static func logFromPantry(_ item: FridgeItem, draft d: FoodDraft, day: Date, context: ModelContext) -> Outcome {
        if d.saveToMyFoods {
            let food = cache(name: d.name, brand: d.brand, barcode: d.barcode, servingLabel: d.servingLabel,
                             nutrients: d.perServing, source: d.source.rawValue, isEstimate: d.isEstimate,
                             dataDate: d.dataDate, correctedAt: d.correctedAt, context: context)
            food.useCount += 1
            food.lastUsed = .now
        }
        let entry = LogEntry(date: timestamp(for: day), name: d.name, servingLabel: d.servingLabel, servings: d.servings,
                             perServing: d.perServing, isEstimate: d.isEstimate, source: d.source.rawValue)
        context.insert(entry)

        let before = item.snapshot
        if d.source != .quick {
            item.servingLabel = d.servingLabel
            item.nutrients = d.perServing
            item.isEstimate = d.isEstimate
            item.source = d.source.rawValue
            item.dataDate = d.dataDate
        }
        if item.brand.isEmpty { item.brand = d.brand }
        if item.barcode.isEmpty { item.barcode = d.barcode }
        if let pkg = d.pantry?.packageServings, pkg != item.packageServings { item.setPackageServings(pkg) }
        PurchaseHistory.sync(item, context: context)
        item.use(servings: d.servings)
        return finish(entry: entry, name: d.name, touched: [(item, before)], context: context)
    }

    /// Saves, removes used-up items, and builds the toast and its undo.
    private static func finish(entry: LogEntry, name: String, touched: [(item: FridgeItem, before: FridgeItem.Snapshot)],
                               context: ModelContext) -> Outcome {
        var msg = "Logged \(name)"
        if let first = touched.first {
            let item = first.item
            msg += item.level <= 0 ? " · \(item.name) used up"
                : " · \(item.name) \(item.knowsServings ? "\(Fmt.num(item.servingsLeft)) left" : item.levelLabel)"
            if touched.count > 1 { msg += " +\(touched.count - 1)" }
        }
        let removed = touched.filter { $0.item.level <= 0 }.map(\.before)
        let kept = touched.filter { $0.item.level > 0 }
        var listed: [ShoppingItem] = []
        for t in touched where t.item.level <= 0 {
            PurchaseHistory.finished(t.item, .usedUp, context: context)
            if let s = ShoppingList.add(t.item, context: context) { listed.append(s) }
            context.delete(t.item)
        }
        try? context.save()
        Reminders.refresh(context: context)

        let once = UndoOnce()
        let undo = {
            guard once.claim() else { return }
            context.delete(entry)
            for s in listed { context.delete(s) }
            for t in kept { t.before.apply(to: t.item) }
            for r in removed {
                context.insert(r.make())
                PurchaseHistory.reopen(r.purchaseID, context: context)
            }
            try? context.save()
            Reminders.refresh(context: context)
        }
        return Outcome(message: msg, undo: undo, usedUp: removed.map(\.name))
    }

    @discardableResult
    static func logFood(_ food: Food, servings: Double = 1, day: Date, context: ModelContext) -> Outcome {
        food.useCount += 1
        food.lastUsed = .now
        return log(name: food.name, servingLabel: food.servingLabel, servings: servings, perServing: food.nutrients,
                   isEstimate: food.isEstimate, source: food.source, day: day, barcode: food.barcode, context: context)
    }

    /// Logs `servings` of a meal. Each ingredient is drawn from the kitchen in proportion to what was eaten:
    /// one serving of a meal that makes two uses half of every ingredient.
    @discardableResult
    static func logMeal(_ meal: Meal, servings: Double = 1, day: Date, context: ModelContext) -> Outcome {
        meal.timesMade += 1
        meal.lastMadeAt = .now
        let share = servings / Double(max(1, meal.servings))
        let uses = meal.ingredients.map { PantryUse(name: $0.name, kcal: $0.nutrients.kcal * share) }
        return log(name: meal.name, servingLabel: meal.servingLabel, servings: servings, perServing: meal.perServing,
                   isEstimate: meal.hasEstimates, source: FoodSource.meal.rawValue, day: day,
                   uses: uses.isEmpty ? [PantryUse(name: meal.name, kcal: meal.perServing.kcal * servings)] : uses,
                   context: context)
    }

    /// Saves a looked-up food to the personal cache, or updates the existing copy. `correctedAt` marks your own
    /// numbers; without it, an existing correction is kept unless the numbers actually change.
    @discardableResult
    static func cache(name: String, brand: String, barcode: String, servingLabel: String, nutrients: Nutrients,
                      source: String, isEstimate: Bool, dataDate: Date? = nil, correctedAt: Date? = nil,
                      context: ModelContext) -> Food {
        let all = (try? context.fetch(FetchDescriptor<Food>())) ?? []
        let existing = all.first { f in
            (!barcode.isEmpty && f.barcode == barcode) ||
            (f.name.caseInsensitiveCompare(name) == .orderedSame && f.servingLabel == servingLabel)
        }
        if let f = existing {
            let changed = f.nutrients != nutrients || f.servingLabel != servingLabel
            f.name = name; f.brand = brand; f.servingLabel = servingLabel; f.nutrients = nutrients
            f.source = source; f.isEstimate = isEstimate; f.dataDate = dataDate
            if let correctedAt { f.correctedAt = correctedAt } else if changed { f.correctedAt = nil }
            if !barcode.isEmpty { f.barcode = barcode }
            return f
        }
        let f = Food(name: name, brand: brand, barcode: barcode, servingLabel: servingLabel,
                     nutrients: nutrients, source: source, isEstimate: isEstimate)
        f.dataDate = dataDate
        f.correctedAt = correctedAt
        context.insert(f)
        return f
    }

    /// Today → now. A past day → that day at the current clock time (for backfilling).
    static func timestamp(for day: Date) -> Date {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return .now }
        let t = cal.dateComponents([.hour, .minute], from: .now)
        return cal.date(bySettingHour: t.hour ?? 12, minute: t.minute ?? 0, second: 0, of: day) ?? day
    }
}

/// The toast and the used-up alert both offer Undo for the same log; only the first tap counts.
final class UndoOnce {
    private var used = false
    func claim() -> Bool { defer { used = true }; return !used }
}

// MARK: - Daily reminder

@MainActor
enum Reminders {
    nonisolated static let prefix = "mise.reminder."

    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    /// Schedules one-shot reminders for the next 7 days at the chosen time, skipping today if something is logged.
    static func refresh(context: ModelContext, settings: AppSettings = .shared) {
        let start = Calendar.current.startOfDay(for: .now)
        var fd = FetchDescriptor<LogEntry>(predicate: #Predicate { $0.date >= start })
        fd.fetchLimit = 1
        let loggedToday = ((try? context.fetchCount(fd)) ?? 0) > 0
        schedule(enabled: settings.reminderEnabled, minutes: settings.reminderMinutes, loggedToday: loggedToday)
    }

    nonisolated static func schedule(enabled: Bool, minutes: Int, loggedToday: Bool) {
        UNUserNotificationCenter.current().getPendingNotificationRequests { pending in
            let center = UNUserNotificationCenter.current()
            let ids = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
            center.removePendingNotificationRequests(withIdentifiers: ids)
            guard enabled else { return }
            let cal = Calendar.current
            for offset in 0..<7 {
                guard let day = cal.date(byAdding: .day, value: offset, to: .now),
                      let fire = cal.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day),
                      fire > .now, !(offset == 0 && loggedToday) else { continue }
                let content = UNMutableNotificationContent()
                content.title = "What did you eat today?"
                content.body = "A quick log keeps your streak going."
                content.sound = .default
                let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
                let req = UNNotificationRequest(identifier: prefix + Fmt.dayKey.string(from: fire),
                                                content: content,
                                                trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false))
                center.add(req)
            }
        }
    }
}

// MARK: - "Cook next" ranking (local, free)

struct MealSuggestion: Identifiable {
    struct Reason: Hashable {
        enum Kind { case aging, haveAll, liked, goal }
        let kind: Kind
        let text: String
        var item: String?
    }
    let meal: Meal
    let score: Int
    let reasons: [Reason]
    var id: PersistentIdentifier { meal.persistentModelID }
}

enum MealRanker {
    static func goalFit(_ n: Nutrients, _ mode: GoalMode) -> Bool {
        switch mode {
        case .lose: n.kcal <= 600 && n.protein >= 20
        case .maintain: n.kcal >= 300 && n.kcal <= 850
        case .gain: n.protein >= 30 || n.kcal >= 650
        }
    }

    static func rank(meals: [Meal], fridge: [FridgeItem], liked: [String], mode: GoalMode, now: Date = .now) -> [MealSuggestion] {
        meals.map { meal in
            var score = 0
            var reasons: [MealSuggestion.Reason] = []
            var have = 0
            for ing in meal.ingredients {
                guard let f = NameMatch.bestFridgeMatch(for: ing.name, in: fridge) else { continue }
                have += 1
                switch f.freshness(now: now) {
                case .past: score += 5; reasons.append(.init(kind: .aging, text: "Uses \(f.name) (past prime)", item: f.name))
                case .soon: score += 3; reasons.append(.init(kind: .aging, text: "Uses \(f.name) (eat soon)", item: f.name))
                case .fresh: score += 1
                }
            }
            if !meal.ingredients.isEmpty, have > 0, have == meal.ingredients.count {
                score += 2; reasons.append(.init(kind: .haveAll, text: "You have everything"))
            }
            let likedHits = liked.filter { l in meal.ingredients.contains { NameMatch.score($0.name, l) > 0 } || NameMatch.score(meal.name, l) > 0 }
            if !likedHits.isEmpty {
                score += 2 * min(3, likedHits.count)
                reasons.append(.init(kind: .liked, text: "Has \(likedHits.prefix(2).joined(separator: " & ")) you like"))
            }
            if meal.loved { score += 3 }
            if goalFit(meal.perServing, mode) { score += 3; reasons.append(.init(kind: .goal, text: "Fits your goal")) }
            if let last = meal.lastMadeAt, Calendar.current.days(from: last, to: now) < 2 { score -= 3 }
            return MealSuggestion(meal: meal, score: score, reasons: reasons)
        }
        .sorted { $0.score != $1.score ? $0.score > $1.score : $0.meal.name < $1.meal.name }
    }

    /// Context for the AI "new ideas" request.
    static func ideasContext(fridge: [FridgeItem], settings: AppSettings, meals: [Meal], focusIngredients: [String] = []) -> String {
        let items = fridge.filter { $0.foodPlace != .spices }.sorted(by: FridgeItem.urgencySort)
            .map { "\($0.name) (\($0.statusText().lowercased()), \($0.amountText.lowercased()))" }
        let seasonings = fridge.filter { $0.foodPlace == .spices }.map(\.name) + settings.pantry
        let loved = meals.filter(\.loved).map(\.name)
        var lines: [String] = []
        if !focusIngredients.isEmpty {
            lines.append("Key ingredients I want to use: \(focusIngredients.joined(separator: ", ")).")
        }
        lines.append("Weight goal: \(settings.goalMode.label.lowercased()) (\(settings.goalMode.note)) Daily targets: \(settings.kcalTarget) kcal, \(settings.proteinTarget) g protein, \(settings.fiberTarget) g fiber.")
        lines.append("Food on hand (fridge and pantry), most urgent first: \(items.isEmpty ? "empty" : items.joined(separator: "; ")).")
        lines.append("Foods I like: \(settings.likedFoods.isEmpty ? "not set" : settings.likedFoods.map(\.name).joined(separator: ", ")).")
        lines.append("Seasonings and sauces I have: \(seasonings.isEmpty ? "basics only" : seasonings.joined(separator: ", ")).")
        lines.append("Meals I loved: \(loved.isEmpty ? "none yet" : loved.joined(separator: "; ")).")
        lines.append("Saved meals (do not repeat): \(meals.isEmpty ? "none" : meals.map(\.name).joined(separator: "; ")).")
        return lines.joined(separator: "\n")
    }
}
