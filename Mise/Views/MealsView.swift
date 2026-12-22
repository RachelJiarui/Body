import SwiftUI
import SwiftData

struct MealsView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    @Environment(ToastCenter.self) private var toast
    @Query(sort: \Meal.name) private var meals: [Meal]
    @Query private var fridge: [FridgeItem]
    @Query private var cache: [MatchKey]
    @Query private var never: [NeverMatch]

    @State private var ideas: [AIMealIdeas.Idea] = []
    @State private var busy = false
    @State private var errorText: String?
    @State private var newMeal = false
    @State private var savingRecipe = false
    @State private var fixingImport: RecipeImport?
    @State private var searchText = ""
    @State private var filters = RecipeFilters()
    @State private var filterSheet: RecipeFilterSheet?

    private var engine: RecipeSearch {
        RecipeSearch(meals: meals, kitchen: fridge, index: MatchIndex(cache: cache, never: never))
    }
    private var hasText: Bool { !searchText.trimmingCharacters(in: .whitespaces).isEmpty }
    private var searching: Bool { hasText || filters.narrows }

    var body: some View {
        let engine = self.engine
        let hits = engine.run(text: searchText, filters: filters)
        return NavigationStack {
            List {
                if !meals.isEmpty {
                    Section {
                        RecipeFilterBar(filters: $filters) { filterSheet = $0 }
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }

                if searching {
                    results(hits, engine: engine)
                } else {
                    browse(hits)
                }
            }
            .listSectionSpacing(14)
            .themedBackground()
            .navigationTitle("Meals")
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Recipe, ingredient or “30g protein”")
            .textInputAutocapitalization(.never)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("New meal", systemImage: "fork.knife") { newMeal = true }
                        Button("Save recipe from link", systemImage: "link") { savingRecipe = true }
                    } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add")
                }
            }
            .navigationDestination(for: Meal.self) { MealDetailView(meal: $0) }
            .navigationDestination(for: String.self) { name in
                if let idea = ideas.first(where: { $0.name == name }) { IdeaDetailView(idea: idea) }
            }
            .sheet(isPresented: $newMeal) { NavigationStack { MealEditorView(meal: nil) } }
            .sheet(isPresented: $savingRecipe) { NavigationStack { SaveRecipeSheet(job: nil) } }
            .sheet(item: $fixingImport) { job in NavigationStack { SaveRecipeSheet(job: job) } }
            .sheet(item: $filterSheet) { which in filterSheetView(which, engine: engine) }
            .alert("Something went wrong", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorText ?? "") }
        }
    }

    // MARK: Browsing (nothing typed or filtered)

    @ViewBuilder
    private func browse(_ hits: [RecipeSearch.Hit]) -> some View {
        if busy || !ideas.isEmpty {
            Section {
                if busy {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Finding meal ideas…").foregroundStyle(.secondary)
                    }
                }
                ForEach(ideas) { idea in
                    NavigationLink(value: idea.name) {
                        mealLine(idea.name, kcal: ideaPerServing(idea).kcal, loved: false, estimate: false)
                    }
                }
            } header: { SectionTitle("Ideas") }
        }

        SavedRecipesSection(
            hits: hits.filter(\.meal.isSavedRecipe),
            fixing: $fixingImport,
            ideasBusy: busy,
            onPasteLink: { savingRecipe = true },
            onSuggestIdeas: { picked in Task { await suggest(focus: picked) } }
        )

        let mine = hits.filter { !$0.meal.isSavedRecipe }
        Section {
            if mine.isEmpty {
                Label("Tap + to save a meal", systemImage: "fork.knife").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(mine) { hit in
                NavigationLink(value: hit.meal) {
                    mealLine(hit.meal.name, kcal: hit.meal.perServing.kcal, loved: hit.meal.loved, estimate: hit.meal.hasEstimates)
                }
                .swipeActions { mealSwipes(hit.meal) }
            }
            .onDelete { idx in
                for i in idx { context.delete(mine[i].meal) }
                try? context.save()
            }
        } header: { SectionTitle("My meals", count: mine.isEmpty ? nil : mine.count) }
    }

    // MARK: Searching

    @ViewBuilder
    private func results(_ hits: [RecipeSearch.Hit], engine: RecipeSearch) -> some View {
        let suggestions = hasText ? engine.ingredientSuggestions(for: searchText).filter { !filters.has($0.pick) } : []
        if !suggestions.isEmpty {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Text("Only with").font(.caption).foregroundStyle(.secondary)
                        ForEach(suggestions, id: \.pick.id) { s in
                            Chip(text: "\(s.pick.name.lowercased()) · \(s.count)", systemImage: "plus") { adopt(s.pick) }
                                .accessibilityIdentifier("suggest.\(s.pick.name.lowercased())")
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
            .listRowBackground(Color.clear)
        }

        Section {
            if hits.isEmpty {
                NoRecipesRow(filters: filters, hasText: hasText,
                             onMatchAny: { withAnimation(.snappy) { filters.matchAll = false } },
                             onClear: { withAnimation(.snappy) { searchText = ""; filters = RecipeFilters(sort: filters.sort) } })
            }
            ForEach(hits) { hit in
                NavigationLink(value: hit.meal) { RecipeRow(hit: hit, showMatches: true) }
                    .swipeActions { mealSwipes(hit.meal) }
            }
        } header: {
            SectionTitle(resultsTitle(hits.count))
                .accessibilityIdentifier("resultsHeader")
        }
    }

    /// "3 recipes · ≤ 500 kcal · ≥ 30 g protein": numbers read from the search box are said back.
    private func resultsTitle(_ n: Int) -> String {
        let understood = RecipeQueryParser.parse(searchText).understood
        return ([n == 1 ? "1 recipe" : "\(n) recipes"] + understood).joined(separator: " · ")
    }

    /// A typed food becomes an ingredient filter; numbers typed in the box move to the calorie and protein filters.
    private func adopt(_ pick: IngredientPick) {
        let parsed = RecipeQueryParser.parse(searchText)
        let pickWords = TextNorm.tokens(pick.name + " " + engine.index.key(for: pick.name))
        let rest = parsed.terms.filter { t in !pickWords.contains { $0 == t || $0.hasPrefix(t) } }
        withAnimation(.snappy) {
            filters.kcal = filters.kcal.intersect(parsed.kcal)
            filters.protein = filters.protein.intersect(parsed.protein)
            if !filters.has(pick) { filters.ingredients.append(pick) }
            searchText = rest.joined(separator: " ")
        }
    }

    @ViewBuilder
    private func mealSwipes(_ meal: Meal) -> some View {
        Button("Ate it") { toast.show(Journal.logMeal(meal, day: .now, context: context)) }.tint(Theme.fern)
        Button { meal.loved.toggle() } label: { Image(systemName: meal.loved ? "heart.slash" : "heart") }.tint(Theme.pistachio)
    }

    @ViewBuilder
    private func filterSheetView(_ which: RecipeFilterSheet, engine: RecipeSearch) -> some View {
        switch which {
        case .ingredients:
            IngredientFilterSheet(filters: $filters, search: engine, text: searchText)
        case .calories:
            NutrientRangeSheet(title: "Calories", unit: "kcal", presets: NutrientRangeSheet.caloriePresets, range: $filters.kcal) { r in
                var f = filters; f.kcal = r
                return engine.count(text: searchText, filters: f)
            }
        case .protein:
            NutrientRangeSheet(title: "Protein", unit: "g", presets: NutrientRangeSheet.proteinPresets, range: $filters.protein) { r in
                var f = filters; f.protein = r
                return engine.count(text: searchText, filters: f)
            }
        }
    }

    private func mealLine(_ name: String, kcal: Double, loved: Bool, estimate: Bool) -> some View {
        HStack(spacing: 8) {
            if loved { Image(systemName: "heart.fill").font(.caption).foregroundStyle(Theme.fern) }
            Text(name).lineLimit(1)
            Spacer()
            Text((estimate ? "~" : "") + kcal.whole).foregroundStyle(.secondary).fontDesign(.rounded).monospacedDigit()
        }
    }

    private func ideaPerServing(_ idea: AIMealIdeas.Idea) -> Nutrients {
        idea.ingredients.map(\.nutrients).sum * (1.0 / Double(max(1, idea.servings)))
    }

    @MainActor private func suggest(focus: [String] = []) async {
        busy = true
        defer { busy = false }
        do {
            let ctx = MealRanker.ideasContext(fridge: fridge, settings: settings, meals: meals, focusIngredients: focus)
            ideas = try await AIService(settings: settings).suggestMeals(context: ctx)
        } catch { errorText = error.localizedDescription }
    }
}

// MARK: - Meal detail

struct MealDetailView: View {
    @Bindable var meal: Meal
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(ToastCenter.self) private var toast
    @State private var editing = false
    @State private var inspecting: Ingredient?
    @Query private var kitchen: [FridgeItem]
    @Query private var cache: [MatchKey]
    @Query private var never: [NeverMatch]

    private var index: MatchIndex { MatchIndex(cache: cache, never: never) }

    var body: some View {
        List {
            if meal.isSavedRecipe {
                Section { RecipeSourceCard(meal: meal) }
            }
            Section {
                NutritionTiles(n: meal.perServing)
            } header: {
                SectionTitle(meal.servings == 1 ? "Per meal" : "Per serving · makes \(meal.servingsGuessed ? "~" : "")\(meal.servings)")
            }
            Section {
                let idx = index
                let rows = meal.ingredients.map { ing in
                    (ing: ing, staple: FoodKeys.isStaple(key: idx.key(for: ing.name)), match: idx.match(ing.name, in: kitchen))
                }
                ForEach(rows, id: \.ing.id) { r in
                    Button { inspecting = r.ing } label: {
                        MatchedIngredientRow(ing: r.ing, match: r.staple ? nil : r.match, staple: r.staple)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("ingredient.\(r.ing.name)")
                    .contextMenu {
                        if let m = r.match, !r.staple {
                            Button("Not the same as \(m.item.name)", systemImage: "xmark.circle") {
                                MatchCache.neverMatch(ingredient: r.ing.name, item: m.item.name, context: context)
                            }
                        }
                        Button("Matching key…", systemImage: "key") { inspecting = r.ing }
                    }
                }
            } header: {
                let countable = meal.ingredients.filter { !FoodKeys.isStaple(key: index.key(for: $0.name)) }
                let have = countable.filter { index.match($0.name, in: kitchen) != nil }.count
                SectionTitle("Ingredients \(meal.ingredients.count) · have \(have)")
            }
            if meal.isSavedRecipe && !meal.stepList.isEmpty {
                Section { NumberedSteps(steps: meal.stepList) } header: { SectionTitle("Steps") }
            } else if !meal.steps.isEmpty {
                Section { Text(meal.steps).font(.callout) } header: { SectionTitle("Recipe") }
            }
            if !meal.recipeNotes.isEmpty {
                Section {
                    Label(meal.recipeNotes, systemImage: "info.circle").font(.footnote).foregroundStyle(.secondary)
                }
            }
            if meal.timesMade > 0 {
                Section {
                    Label("\(meal.timesMade)×" + (meal.lastMadeAt.map { " · last \($0.formatted(.relative(presentation: .named)))" } ?? ""),
                          systemImage: "checkmark.circle")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .themedBackground()
        .navigationTitle(meal.name)
        .safeAreaInset(edge: .bottom) {
            Button {
                toast.show(Journal.logMeal(meal, day: .now, context: context))
                dismiss()
            } label: {
                Label("Ate it", systemImage: "plus")
            }
            .buttonStyle(.primary)
            .padding(.horizontal).padding(.bottom, 8)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { meal.loved.toggle() } label: { Image(systemName: meal.loved ? "heart.fill" : "heart") }
                    .accessibilityLabel(meal.loved ? "Unlove" : "Love")
                Button("Edit") { editing = true }
            }
        }
        .sheet(isPresented: $editing) { NavigationStack { MealEditorView(meal: meal) } }
        .sheet(item: $inspecting) { IngredientMatchSheet(ing: $0) }
    }
}

func ingredientLine(_ ing: Ingredient) -> some View {
    HStack {
        Text(ing.name).lineLimit(1)
        Text((ing.amountGuessed == true ? "~" : "") + ing.amount).foregroundStyle(.secondary).lineLimit(1)
        Spacer()
        Text((ing.isEstimate ? "~" : "") + ing.nutrients.kcal.whole).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
    }
}

/// Steps with fern number badges.
struct NumberedSteps: View {
    let steps: [String]
    var body: some View {
        ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(i + 1)").font(.caption.weight(.bold)).foregroundStyle(Theme.fern)
                    .frame(width: 22, height: 22).background(Theme.mint, in: Circle())
                Text(step).font(.callout)
            }
        }
    }
}

/// Label whose icon takes its own tint while the text keeps the foreground style.
struct TintedIconLabelStyle: LabelStyle {
    let tint: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.foregroundStyle(tint)
            configuration.title
        }
    }
}

// MARK: - AI idea detail

private struct IdeaDetailView: View {
    let idea: AIMealIdeas.Idea
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(ToastCenter.self) private var toast
    @Query private var meals: [Meal]

    private var meal: Meal { MealFactory.make(from: idea) }

    var body: some View {
        List {
            Section {
                NutritionTiles(n: meal.perServing)
                Label(idea.why, systemImage: "leaf.fill").font(.subheadline)
                    .labelStyle(TintedIconLabelStyle(tint: Theme.pistachio))
            } header: {
                SectionTitle(idea.servings == 1 ? "Per meal" : "Per serving · makes \(idea.servings)")
            }
            Section {
                ForEach(meal.ingredients) { ing in ingredientLine(ing) }
            } header: { SectionTitle("Ingredients") }
            Section { NumberedSteps(steps: idea.steps) } header: { SectionTitle("Steps") }
        }
        .themedBackground()
        .navigationTitle(idea.name)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 10) {
                CircleButton(icon: "heart", label: "Save", size: 52) { save(loved: true) }
                Button {
                    let m = save(loved: false)
                    toast.show(Journal.logMeal(m, day: .now, context: context))
                    dismiss()
                } label: {
                    Label("Ate it", systemImage: "plus")
                }
                .buttonStyle(.primary)
            }
            .padding(.horizontal).padding(.bottom, 8)
        }
    }

    @discardableResult
    private func save(loved: Bool) -> Meal {
        if let existing = meals.first(where: { $0.name == idea.name }) {
            if loved { existing.loved = true; toast.show("Already saved") }
            return existing
        }
        let m = meal
        m.loved = loved
        context.insert(m)
        try? context.save()
        if loved { toast.show("Saved \(m.name) to My meals") }
        return m
    }
}

/// Turns an AI idea into a meal, preferring exact USDA values for ingredients the local table recognizes.
enum MealFactory {
    static func make(from idea: AIMealIdeas.Idea, db: FoodDatabase = .shared) -> Meal {
        let ingredients = idea.ingredients.map { ing -> Ingredient in
            if let parsed = db.parse("\(ing.amount) \(ing.name)") {
                return Ingredient(name: ing.name, amount: ing.amount, nutrients: parsed.nutrients)
            }
            return Ingredient(name: ing.name, amount: ing.amount, nutrients: ing.nutrients, isEstimate: true)
        }
        let steps = idea.steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        return Meal(name: idea.name, servings: idea.servings, ingredients: ingredients, steps: steps, origin: "AI idea")
    }
}

// MARK: - Meal editor

struct MealEditorView: View {
    var meal: Meal?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var servings = 1
    @State private var ingredients: [Ingredient] = []
    @State private var steps = ""
    @State private var picking = false
    @State private var loaded = false

    private var total: Nutrients { ingredients.map(\.nutrients).sum }

    var body: some View {
        Form {
            Section {
                TextField("Meal name", text: $name)
                Stepper("Makes \(servings) serving\(servings == 1 ? "" : "s")", value: $servings, in: 1...24)
            }
            Section {
                ForEach(ingredients) { ing in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(ing.name)
                            Text(ing.amount).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(Int(ing.nutrients.kcal.rounded())) kcal").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .onDelete { ingredients.remove(atOffsets: $0) }
                Button { picking = true } label: { Label("Add ingredient", systemImage: "plus") }
            } header: {
                SectionTitle("Ingredients")
            }
            if !ingredients.isEmpty {
                Section { NutritionTiles(n: total * (1.0 / Double(servings))) } header: { SectionTitle("Per serving") }
            }
            Section {
                TextEditor(text: $steps).frame(minHeight: 90)
            } header: { SectionTitle("Recipe notes") }
            if meal != nil {
                Section {
                    Button("Delete meal", role: .destructive) {
                        if let meal { context.delete(meal); try? context.save() }
                        dismiss()
                    }
                }
            }
        }
        .themedBackground()
        .keyboardDoneButton()
        .navigationTitle(meal == nil ? "New meal" : "Edit meal")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || ingredients.isEmpty)
            }
        }
        .sheet(isPresented: $picking) {
            AddFoodView(mode: .ingredient { ingredients.append($0) })
        }
        .onAppear {
            guard !loaded, let meal else { return }
            loaded = true
            name = meal.name; servings = meal.servings; ingredients = meal.ingredients; steps = meal.steps
        }
    }

    private func save() {
        let n = name.trimmingCharacters(in: .whitespaces)
        if let meal {
            meal.name = n; meal.servings = servings; meal.ingredients = ingredients; meal.steps = steps
        } else {
            context.insert(Meal(name: n, servings: servings, ingredients: ingredients, steps: steps, loved: true))
        }
        try? context.save()
        dismiss()
    }
}
