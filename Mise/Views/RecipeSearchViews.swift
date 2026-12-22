import SwiftUI

// MARK: - Filter bar

/// Sort · Ingredients · Calories · Protein, under the search field. A set filter turns fern and shows its value.
struct RecipeFilterBar: View {
    @Binding var filters: RecipeFilters
    var onOpen: (RecipeFilterSheet) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Picker("Sort", selection: $filters.sort) {
                        ForEach(RecipeSort.allCases) { Label($0.label, systemImage: $0.icon).tag($0) }
                    }
                } label: {
                    FilterPill(text: filters.sort.short, icon: "arrow.up.arrow.down", active: filters.sort != .best)
                }
                .accessibilityIdentifier("filter.sort")
                .accessibilityLabel("Sort: \(filters.sort.label)")

                FilterPill(text: ingredientsText, icon: "carrot", active: !filters.ingredients.isEmpty,
                           onTap: { onOpen(.ingredients) }, onClear: { filters.ingredients = [] })
                    .accessibilityIdentifier("filter.ingredients")
                FilterPill(text: filters.kcal.isSet ? filters.kcal.label(unit: "kcal") : "Calories", icon: "flame",
                           active: filters.kcal.isSet, onTap: { onOpen(.calories) }, onClear: { filters.kcal = NumberRange() })
                    .accessibilityIdentifier("filter.calories")
                FilterPill(text: filters.protein.isSet ? filters.protein.label(unit: "g protein") : "Protein", icon: "dumbbell",
                           active: filters.protein.isSet, onTap: { onOpen(.protein) }, onClear: { filters.protein = NumberRange() })
                    .accessibilityIdentifier("filter.protein")

                if filters != RecipeFilters() {
                    Button("Clear all") { withAnimation(.snappy) { filters = RecipeFilters() } }
                        .font(.subheadline.weight(.medium)).foregroundStyle(Theme.fern)
                        .buttonStyle(.plain).padding(.horizontal, 6)
                        .accessibilityIdentifier("filter.clear")
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 2)
        }
    }

    private var ingredientsText: String {
        guard let first = filters.ingredients.first else { return "Ingredients" }
        let more = filters.ingredients.count - 1
        return first.name + (more > 0 ? " +\(more)" : "")
    }
}

enum RecipeFilterSheet: String, Identifiable {
    case ingredients, calories, protein
    var id: String { rawValue }
}

/// A capsule: mint with a chevron when off, fern with the value and an ✕ when on.
struct FilterPill: View {
    let text: String
    let icon: String
    var active = false
    var onTap: (() -> Void)?
    var onClear: (() -> Void)?

    var body: some View {
        if let onTap {
            HStack(spacing: 0) {
                Button(action: onTap) { label }.buttonStyle(.plain)
                if active, let onClear {
                    Button { withAnimation(.snappy) { onClear() } } label: {
                        Image(systemName: "xmark").font(.caption2.weight(.bold))
                            .frame(width: 26, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear \(text)")
                }
            }
            .padding(.trailing, active && onClear != nil ? 4 : 0)
            .foregroundStyle(active ? Theme.onFern : .primary)
            .background(active ? Theme.fern : Theme.mint, in: Capsule())
        } else {
            label
                .foregroundStyle(active ? Theme.onFern : .primary)
                .background(active ? Theme.fern : Theme.mint, in: Capsule())
        }
    }

    private var label: some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.caption.weight(.semibold))
            Text(text).lineLimit(1)
            if !active || onClear == nil { Image(systemName: "chevron.down").font(.caption2.weight(.bold)).opacity(0.6) }
        }
        .font(.footnote.weight(.semibold))
        .padding(.leading, 11).padding(.trailing, active && onClear != nil ? 2 : 11).padding(.vertical, 7)
        .contentShape(Capsule())
    }
}

// MARK: - A recipe in a list

struct RecipeRow: View {
    let hit: RecipeSearch.Hit
    /// Say which ingredients matched the search.
    var showMatches = false

    private var meal: Meal { hit.meal }

    var body: some View {
        HStack(spacing: 12) {
            RecipeThumbnail(data: meal.thumbnail, platform: meal.platform, size: 48, isRecipe: meal.isSavedRecipe)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    if meal.loved { Image(systemName: "heart.fill").font(.caption).foregroundStyle(Theme.fern) }
                    Text(meal.name).lineLimit(2)
                }
                let serving = meal.perServing
                Text("\(meal.hasEstimates ? "~" : "")\(serving.kcal.whole) kcal · \(Fmt.macro(serving.protein)) g protein per serving")
                    .font(.subheadline).fontDesign(.rounded).monospacedDigit()
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if showMatches && !hit.matched.isEmpty {
                    matchLine
                } else {
                    kitchenLine
                }
            }
            Spacer(minLength: 4)
        }
    }

    /// "With salmon, scallions · have 2 of 5".
    private var matchLine: some View {
        let k = hit.kitchen
        return (Text("With " + hit.matched.map { $0.lowercased() }.joined(separator: ", ")).fontWeight(.semibold).foregroundStyle(Theme.fern)
                + Text(k.total > 0 ? " · have \(k.have.count) of \(k.total)" : "").foregroundStyle(.secondary))
            .font(.caption).lineLimit(2)
    }

    /// "Have 5 of 7 · need cream, basil", or a fern "Have everything".
    @ViewBuilder
    private var kitchenLine: some View {
        let m = hit.kitchen
        if m.total == 0 {
            Text("\(meal.ingredients.count) ingredients · serves \(meal.servingsGuessed ? "~" : "")\(meal.servings)")
                .font(.caption).foregroundStyle(.secondary)
        } else if m.missing.isEmpty {
            Label("Have everything", systemImage: "refrigerator.fill")
                .font(.caption.weight(.semibold)).foregroundStyle(Theme.fern)
        } else {
            (Text("Have \(m.have.count) of \(m.total)").fontWeight(.semibold).foregroundStyle(m.have.isEmpty ? Color.secondary : Theme.fern)
             + Text(" · need " + m.missing.map { $0.lowercased() }.joined(separator: ", ")).foregroundStyle(.secondary))
                .font(.caption).lineLimit(2)
        }
    }
}

// MARK: - Ingredient picker

/// Pick foods from Food, from your recipes, or any food; each shows how many recipes use it.
struct IngredientFilterSheet: View {
    @Binding var filters: RecipeFilters
    let search: RecipeSearch
    /// The search box's text, for the live count.
    let text: String

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var q: String { query.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        NavigationStack {
            List {
                if !filters.ingredients.isEmpty {
                    Section {
                        FlowLayout(spacing: 6) {
                            ForEach(filters.ingredients) { p in
                                Chip(text: p.name, systemImage: "xmark", selected: true) { withAnimation(.snappy) { filters.toggle(p) } }
                            }
                        }
                        .padding(.vertical, 2)
                        if filters.ingredients.count > 1 {
                            Picker("Match", selection: $filters.matchAll) {
                                Text("Has all of these").tag(true)
                                Text("Has any").tag(false)
                            }
                            .pickerStyle(.segmented)
                            .accessibilityIdentifier("ingredientMatchMode")
                        }
                    } header: { SectionTitle("Looking for") }
                }

                if q.isEmpty {
                    let food = foodRows
                    if !food.isEmpty {
                        Section { ForEach(food, id: \.pick.id) { row($0.pick, count: $0.count) } } header: { SectionTitle("In your Food") }
                    }
                    let common = recipeRows(excluding: Set(food.map { search.index.key(for: $0.pick.name) }))
                    if !common.isEmpty {
                        Section { ForEach(common, id: \.pick.id) { row($0.pick, count: $0.count) } } header: { SectionTitle("In your recipes") }
                    }
                } else {
                    Section { ForEach(typedRows, id: \.pick.id) { row($0.pick, count: $0.count) } }
                }
            }
            .listSectionSpacing(14)
            .themedBackground()
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Any food")
            .textInputAutocapitalization(.never)
            .navigationTitle("Ingredients")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Clear") { withAnimation(.snappy) { filters.ingredients = [] } }.disabled(filters.ingredients.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                let n = search.count(text: text, filters: filters)
                Button(n == 1 ? "Show 1 recipe" : "Show \(n) recipes") { dismiss() }
                    .buttonStyle(.primary)
                    .padding(.horizontal).padding(.bottom, 8)
                    .accessibilityIdentifier("showRecipes")
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ pick: IngredientPick, count: Int) -> some View {
        let on = filters.has(pick)
        return Button { withAnimation(.snappy) { filters.toggle(pick) } } label: {
            HStack(spacing: 12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(on ? Theme.fern : Color.secondary.opacity(0.5))
                Text(pick.name).foregroundStyle(count == 0 && !on ? .secondary : .primary)
                if pick.inFood { Image(systemName: "refrigerator").font(.caption).foregroundStyle(.tertiary) }
                Spacer()
                Text(count == 0 ? "no recipes" : count == 1 ? "1 recipe" : "\(count) recipes")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("pick.\(pick.name)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Food items (not used up), the ones recipes use first.
    private var foodRows: [(pick: IngredientPick, count: Int)] {
        var out: [(pick: IngredientPick, count: Int)] = []
        var seen = Set<String>()
        for item in search.kitchen where item.level > 0 {
            let pick = IngredientPick(name: item.name, inFood: true)
            guard seen.insert(pick.id).inserted else { continue }
            out.append((pick, search.recipeCount(for: pick)))
        }
        return out.sorted { $0.count != $1.count ? $0.count > $1.count : $0.pick.name < $1.pick.name }
    }

    /// Foods your recipes use that aren't already listed from Food.
    private func recipeRows(excluding keys: Set<String>) -> [(pick: IngredientPick, count: Int)] {
        search.commonIngredients(limit: 40).filter { !keys.contains($0.key) }
            .map { (IngredientPick(name: Self.display($0.key)), $0.count) }
    }

    /// Typed: matching Food items, recipe ingredients and table foods, then the words themselves.
    private var typedRows: [(pick: IngredientPick, count: Int)] {
        let words = TextNorm.tokens(q)
        func fits(_ name: String) -> Bool {
            let n = TextNorm.tokens(name)
            return words.allSatisfy { w in n.contains { $0.hasPrefix(w) } }
        }
        var out: [(pick: IngredientPick, count: Int)] = []
        var seen = Set<String>()
        func add(_ pick: IngredientPick) {
            guard seen.insert(search.index.key(for: pick.name)).inserted else { return }
            out.append((pick, search.recipeCount(for: pick)))
        }
        for item in search.kitchen where item.level > 0 && fits(item.name) { add(IngredientPick(name: item.name, inFood: true)) }
        for c in search.commonIngredients(limit: 300) where fits(c.key) { add(IngredientPick(name: Self.display(c.key))) }
        for food in FoodDatabase.shared.search(q, limit: 8) { add(IngredientPick(name: food.shortName)) }
        let typed = IngredientPick(name: Self.display(q))
        if !out.contains(where: { $0.pick.id == typed.id }) {
            let c = search.recipeCount(for: typed)
            out.insert((typed, c), at: out.firstIndex { $0.count < c } ?? out.count)
        }
        // Foods recipes use first, keeping each group's order.
        return out.enumerated().sorted { a, b in
            (a.element.count > 0) != (b.element.count > 0) ? a.element.count > 0 : a.offset < b.offset
        }.map(\.element)
    }

    static func display(_ key: String) -> String { key.prefix(1).uppercased() + key.dropFirst() }
}

// MARK: - Calories / protein

/// Quick ranges plus custom min and max, with a live count.
struct NutrientRangeSheet: View {
    let title: String
    let unit: String
    let presets: [(label: String, range: NumberRange)]
    @Binding var range: NumberRange
    let count: (NumberRange) -> Int

    @Environment(\.dismiss) private var dismiss
    @State private var minText = ""
    @State private var maxText = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    FlowLayout(spacing: 6) {
                        ForEach(presets, id: \.label) { p in
                            Chip(text: p.label, selected: range == p.range) {
                                let r = range == p.range ? NumberRange() : p.range
                                range = r
                                minText = r.min.map(Fmt.num) ?? ""
                                maxText = r.max.map(Fmt.num) ?? ""
                            }
                            .accessibilityIdentifier("preset.\(p.label)")
                        }
                    }
                    .padding(.vertical, 2)
                } header: { SectionTitle("Per serving") }
                Section {
                    HStack(spacing: 10) {
                        TextField("Min", text: $minText).keyboardType(.numberPad).focused($focused)
                            .accessibilityIdentifier("rangeMin")
                        Text("to").foregroundStyle(.secondary)
                        TextField("Max", text: $maxText).keyboardType(.numberPad).focused($focused)
                            .accessibilityIdentifier("rangeMax")
                        Text(unit).foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.center)
                } header: { SectionTitle("Custom") }
            }
            .themedBackground()
            .keyboardDoneButton()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Clear") { range = NumberRange(); minText = ""; maxText = "" }.disabled(!range.isSet)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                let n = count(range)
                Button(n == 1 ? "Show 1 recipe" : "Show \(n) recipes") { dismiss() }
                    .buttonStyle(.primary)
                    .padding(.horizontal).padding(.bottom, 8)
                    .accessibilityIdentifier("showRecipes")
            }
            .onChange(of: minText) { if focused { range = typedRange } }
            .onChange(of: maxText) { if focused { range = typedRange } }
            .onAppear {
                minText = range.min.map(Fmt.num) ?? ""
                maxText = range.max.map(Fmt.num) ?? ""
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var typedRange: NumberRange {
        func v(_ s: String) -> Double? { Double(s.filter { $0.isNumber || $0 == "." }) }
        var lo = v(minText), hi = v(maxText)
        if let a = lo, let b = hi, a > b { (lo, hi) = (b, a) }
        return NumberRange(min: lo, max: hi)
    }

    static let caloriePresets: [(label: String, range: NumberRange)] = [
        ("Under 300", NumberRange(max: 300)), ("Under 500", NumberRange(max: 500)), ("Under 700", NumberRange(max: 700)),
        ("300–600", NumberRange(min: 300, max: 600)), ("600+", NumberRange(min: 600)),
    ]
    static let proteinPresets: [(label: String, range: NumberRange)] = [
        ("15 g+", NumberRange(min: 15)), ("20 g+", NumberRange(min: 20)), ("30 g+", NumberRange(min: 30)),
        ("40 g+", NumberRange(min: 40)), ("50 g+", NumberRange(min: 50)),
    ]
}

// MARK: - Nothing found

struct NoRecipesRow: View {
    let filters: RecipeFilters
    var hasText: Bool
    var onMatchAny: () -> Void
    var onClear: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.title2).foregroundStyle(Theme.fern)
                .frame(width: 52, height: 52).background(Theme.mint, in: Circle())
            Text("No recipes match").font(.headline)
            Text(hint).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack(spacing: 16) {
                if filters.matchAll && filters.ingredients.count > 1 {
                    Button("Any of these ingredients", action: onMatchAny).accessibilityIdentifier("matchAny")
                }
                if filters.narrows || hasText {
                    Button("Clear search", action: onClear).accessibilityIdentifier("clearSearch")
                }
            }
            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.fern).buttonStyle(.borderless)
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .accessibilityIdentifier("noRecipes")
    }

    private var hint: String {
        if filters.matchAll && filters.ingredients.count > 1 { return "No recipe has all of them together." }
        if filters.kcal.isSet || filters.protein.isSet { return "Try a wider calorie or protein range." }
        return "Try fewer words, or pick an ingredient instead."
    }
}
