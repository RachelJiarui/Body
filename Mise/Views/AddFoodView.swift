import SwiftUI
import SwiftData

/// One sheet for every way of finding food: type, scan, snap, or ask the AI.
/// In `.log` mode picking a food logs it; in `.ingredient` mode it hands an ingredient back to the meal editor.
struct AddFoodView: View {
    enum Mode {
        case log(day: Date)
        case ingredient((Ingredient) -> Void)
    }
    enum Start { case search, barcode, label, mealPhoto, mealLibrary, quick }

    enum Route: Hashable {
        case editor(FoodDraft)
        case portion(WholeFood, amount: Double, portionLabel: String?, typed: WholeFood.Portion? = nil)
    }

    let mode: Mode
    var start: Start = .search

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    @Environment(ToastCenter.self) private var toast

    @Query(sort: \Food.lastUsed, order: .reverse) private var myFoods: [Food]
    @Query(sort: \Meal.timesMade, order: .reverse) private var meals: [Meal]
    @Query private var kitchen: [FridgeItem]

    @State private var query = ""
    @State private var path: [Route] = []
    @State private var busy: String?
    @State private var errorText: String?
    @State private var showScanner = false
    @State private var photoRequest: PhotoRequest?
    @State private var notFoundBarcode: String?
    @State private var pendingBarcode = ""
    /// Set while a label photo replaces an editor whose database data was old.
    @State private var pendingLabelFor: FoodDraft?
    @State private var didStart = false
    @State private var showAllOnHand = false
    @FocusState private var searchFocused: Bool

    private let db = FoodDatabase.shared

    private var isLog: Bool { if case .log = mode { return true } else { return false } }
    private var day: Date { if case let .log(d) = mode { return d } else { return .now } }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField(isLog ? "2 eggs, 1 cup rice…" : "150 g salmon…",
                                  text: $query)
                            .focused($searchFocused)
                            .accessibilityIdentifier("foodSearch")
                            .submitLabel(.search)
                            .autocorrectionDisabled()
                            .onSubmit { if let p = parsed { pickParsed(p) } }
                        if !query.isEmpty {
                            Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                                .buttonStyle(.borderless)
                        }
                    }
                }

                if query.isEmpty {
                    onHandSection
                    Section { actionGrid }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    recentSections
                } else {
                    resultSections
                }
            }
            .themedBackground()
            .navigationTitle(isLog ? "Log food" : "Add ingredient")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case let .editor(draft):
                    FoodEditorView(draft: draft, purpose: isLog ? .log : .ingredient,
                                   onReadLabel: { d in pendingLabelFor = d; askPhoto(.label) }) { commit($0) }
                case let .portion(food, amount, label, typed):
                    PortionPickerView(food: food, amount: amount,
                                      portion: food.portions.first { $0.l == label }, typed: typed,
                                      actionTitle: isLog ? "Log" : "Add") { label, n in
                        commitWhole(food: food, label: label, nutrients: n)
                    }
                }
            }
        }
        .overlay { if let busy { BusyOverlay(text: busy) } }
        .fullScreenCover(isPresented: $showScanner) {
            BarcodeScannerView { code in Task { await handleBarcode(code) } }
        }
        .fullScreenCover(item: $photoRequest) { req in
            ImagePicker(source: req.source) { img in Task { await handlePhoto(img, task: req.task) } }
                .ignoresSafeArea()
        }
        .alert("Not found", isPresented: Binding(get: { notFoundBarcode != nil }, set: { if !$0 { notFoundBarcode = nil } })) {
            Button("Snap the label") { pendingBarcode = notFoundBarcode ?? ""; askPhoto(.label) }
            Button("Enter manually") { var d = FoodDraft(); d.barcode = notFoundBarcode ?? ""; path.append(.editor(d)) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This barcode isn't in USDA or Open Food Facts. Snap the Nutrition Facts panel and Body will read it.")
        }
        .alert("Something went wrong", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorText ?? "") }
        .onAppear(perform: begin)
    }

    // MARK: Sections

    private var actionGrid: some View {
        HStack(spacing: 10) {
            action("Barcode", "barcode.viewfinder") { showScanner = true }
            action("Label", "doc.text.viewfinder", library: { pendingLabelFor = nil; askPhoto(.label, library: true) }) {
                pendingLabelFor = nil; askPhoto(.label)
            }
            if isLog {
                action("Photo", "camera", library: { askPhoto(.meal, library: true) }) { askPhoto(.meal) }
                action("Quick", "flame") { path.append(.editor(.quick())) }
            } else {
                action("Manual", "square.and.pencil") { path.append(.editor(FoodDraft())) }
            }
        }
        .padding(.vertical, 4)
    }

    /// A quick action. Photo actions open the camera straight away; long-press for the photo library.
    private func action(_ title: String, _ icon: String, library: (() -> Void)? = nil, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 19, weight: .semibold))
                    .frame(width: 48, height: 48)
                    .background(Theme.mint, in: Circle())
                    .foregroundStyle(Theme.fern)
                Text(title).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let library { Button("Choose from library", systemImage: "photo.on.rectangle", action: library) }
        }
    }

    /// Kitchen items still on hand, most urgent first.
    private var onHand: [FridgeItem] { kitchen.filter { $0.level > 0 }.sorted(by: FridgeItem.urgencySort) }

    /// First, so it shows above the keyboard: what you have is what you most likely ate.
    @ViewBuilder private var onHandSection: some View {
        let items = onHand
        if !items.isEmpty {
            let shown = showAllOnHand || items.count <= 6 ? items : Array(items.prefix(5))
            Section {
                ForEach(shown) { onHandRow($0) }
                if shown.count < items.count {
                    Button("All \(items.count) items") { showAllOnHand = true }
                        .font(.subheadline).foregroundStyle(Theme.fern)
                }
            } header: { SectionTitle("On hand", count: items.count) }
        }
    }

    @ViewBuilder private var recentSections: some View {
        let recentFoods = myFoods.filter { $0.useCount > 0 }.prefix(8)
        if isLog, !meals.isEmpty {
            Section {
                ForEach(meals.prefix(5)) { meal in mealRow(meal) }
            } header: { SectionTitle("My meals") }
        }
        if !recentFoods.isEmpty {
            Section {
                ForEach(Array(recentFoods)) { food in foodRow(food) }
            } header: { SectionTitle("Recent") }
        }

    }

    @ViewBuilder private var resultSections: some View {
        let hand = matchingOnHand
        if !hand.isEmpty {
            Section { ForEach(hand) { onHandRow($0) } } header: { SectionTitle("On hand") }
        }
        if let p = parsed {
            Section {
                Button { pickParsed(p) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(p.label) · \(p.food.name)").font(.body.weight(.medium))
                            Text(p.nutrients.summary).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("bestMatch")
            } header: { SectionTitle("Best match") }
        }

        let foods = matchingFoods
        if !foods.isEmpty {
            Section { ForEach(foods) { foodRow($0) } } header: { SectionTitle("My foods") }
        }
        let ms = matchingMeals
        if isLog, !ms.isEmpty {
            Section { ForEach(ms) { mealRow($0) } } header: { SectionTitle("My meals") }
        }
        let parsedName = parsed?.food.n
        let whole = db.search(foodWords, limit: 12).filter { $0.n != parsedName }
        if !whole.isEmpty {
            Section {
                ForEach(whole) { f in
                    Button { openPortion(f) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(f.name)
                                Text("\(f.defaultPortion.l) · \(Int(f.nutrients(grams: f.defaultPortion.g).kcal.rounded())) kcal")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } header: { SectionTitle("USDA") }
        }
        Section {
            Button { Task { await estimateWithAI() } } label: {
                Label("Estimate with AI", systemImage: "sparkles").foregroundStyle(Theme.fern)
            }
            Button { var d = FoodDraft(); d.name = query; path.append(.editor(d)) } label: {
                Label("Enter manually", systemImage: "square.and.pencil").foregroundStyle(.secondary)
            }
        }
    }

    private func foodRow(_ food: Food) -> some View {
        Button {
            path.append(.editor(FoodDraft(food: food)))
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(food.displayName).lineLimit(1)
                        if food.isEstimate { EstimateBadge() }
                    }
                    Text("\(food.servingLabel) · \(food.nutrients.summary)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Opens the check screen (servings, "left after"), never logs straight away.
    private func onHandRow(_ item: FridgeItem) -> some View {
        Button {
            Task { await openItem(item) }
        } label: {
            HStack(spacing: 12) {
                FreshnessDot(item: item)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).lineLimit(2)
                    Text(item.hasNutrition ? "\(item.amountText) · \(item.kcal.whole) kcal per \(item.servingLabel)" : item.amountText)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("onHand.\(item.name)")
    }

    private func mealRow(_ meal: Meal) -> some View {
        Button {
            toast.show(Journal.logMeal(meal, day: day, context: context))
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        if meal.loved { Image(systemName: "heart.fill").font(.caption).foregroundStyle(Theme.fern) }
                        Text(meal.name).lineLimit(1)
                    }
                    Text("\(meal.servingLabel) · \(meal.perServing.summary)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "plus.circle").font(.title3).foregroundStyle(Theme.fern)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Matching

    private var parsed: ParsedFood? {
        let pq = QuantityParser.parse(query)
        guard pq.rest.count >= 2 else { return nil }
        return db.parse(query)
    }

    /// The query without its leading amount ("2 cups spinach" → "spinach").
    private var foodWords: String {
        let rest = QuantityParser.parse(query).rest
        return rest.isEmpty ? query : rest
    }

    private var matchingFoods: [Food] { FoodDatabase.matchSaved(foodWords, in: myFoods) }

    private var matchingOnHand: [FridgeItem] {
        let q = TextNorm.tokens(foodWords)
        guard !q.isEmpty else { return [] }
        return onHand.filter { FoodDatabase.score(query: q, key: TextNorm.tokens($0.name)) >= 30 }.prefix(4).map { $0 }
    }

    private var matchingMeals: [Meal] {
        let q = TextNorm.tokens(query)
        guard !q.isEmpty else { return [] }
        return meals.filter { FoodDatabase.score(query: q, key: TextNorm.tokens($0.name)) >= 30 }.prefix(4).map { $0 }
    }

    // MARK: Actions

    private func begin() {
        guard !didStart else { return }
        didStart = true
        switch start {
        case .search: searchFocused = true
        case .barcode: showScanner = true
        case .label: askPhoto(.label)
        case .mealPhoto: askPhoto(.meal)
        case .mealLibrary: askPhoto(.meal, library: true)
        case .quick: path.append(.editor(.quick()))
        }
    }

    /// Straight to the camera (one tap fewer than asking first); the library when asked for or when there's no camera.
    private func askPhoto(_ task: PhotoTask, library: Bool = false) {
        let useCamera = ImagePicker.cameraAvailable && !library
        photoRequest = PhotoRequest(task: task, source: useCamera ? .camera : .photoLibrary)
    }

    private func openPortion(_ f: WholeFood) {
        let pq = QuantityParser.parse(query)
        path.append(.portion(f, amount: pq.hadAmount && pq.unit == nil ? pq.amount : 1, portionLabel: nil))
    }

    /// Opens the amount screen with what you typed already filled in, like every other result.
    private func pickParsed(_ p: ParsedFood) {
        path.append(.portion(p.food, amount: 1, portionLabel: nil, typed: WholeFood.Portion(l: p.label, g: p.grams)))
    }

    private func commitWhole(food: WholeFood, label: String, nutrients: Nutrients) {
        switch mode {
        case let .log(day):
            toast.show(Journal.log(name: food.name, servingLabel: label, perServing: nutrients, isEstimate: false,
                                   source: FoodSource.wholeFoods.rawValue, day: day, context: context))
        case let .ingredient(onAdd):
            onAdd(Ingredient(name: food.name, amount: label, nutrients: nutrients))
        }
        dismiss()
    }

    private func commit(_ draft: FoodDraft) {
        var d = draft
        d.markCorrection()
        switch mode {
        case let .log(day):
            if let link = d.pantry, let item = context.model(for: link.id) as? FridgeItem, !item.isDeleted {
                toast.show(Journal.logFromPantry(item, draft: d, day: day, context: context))
            } else if d.saveToMyFoods {
                let food = Journal.cache(name: d.name, brand: d.brand, barcode: d.barcode, servingLabel: d.servingLabel,
                                         nutrients: d.perServing, source: d.source.rawValue, isEstimate: d.isEstimate,
                                         dataDate: d.dataDate, correctedAt: d.correctedAt, context: context)
                toast.show(Journal.logFood(food, servings: d.servings, day: day, context: context))
            } else {
                toast.show(Journal.log(name: d.name, servingLabel: d.servingLabel, servings: d.servings, perServing: d.perServing,
                                       isEstimate: d.isEstimate, source: d.source.rawValue, day: day, context: context))
            }
        case let .ingredient(onAdd):
            let amount = d.servings == 1 ? d.servingLabel : "\(Fmt.num(d.servings)) × \(d.servingLabel)"
            onAdd(Ingredient(name: d.name, amount: amount, nutrients: d.total, isEstimate: d.isEstimate))
        }
        dismiss()
    }

    /// Opens a kitchen item in the editor, linked so logging draws it down. Nutrition the app can't find locally
    /// comes from the AI; if that fails the editor opens blank for the label values.
    @MainActor private func openItem(_ item: FridgeItem) async {
        let pre = QuantityParser.parse(query)
        if var d = FoodDraft.forItem(item, foods: myFoods) {
            if pre.hadAmount, pre.unit == nil { d.servings = pre.amount }
            path.append(.editor(d))
            return
        }
        busy = "Looking up \(item.name)…"
        defer { busy = nil }
        var d: FoodDraft
        if let ai = try? await AIService(settings: settings).estimateFood(item.brand.isEmpty ? item.name : "\(item.name) (\(item.brand))") {
            d = FoodDraft(ai: ai, source: .aiText)
        } else {
            d = FoodDraft()
        }
        d.attach(item)
        path.append(.editor(d))
    }

    @MainActor private func estimateWithAI() async {
        let text = query
        busy = "Asking AI…"
        defer { busy = nil }
        do {
            let ai = try await AIService(settings: settings).estimateFood(text)
            path.append(.editor(FoodDraft(ai: ai, source: .aiText)))
        } catch { errorText = error.localizedDescription }
    }

    @MainActor private func handleBarcode(_ code: String) async {
        // Your saved copy (and any correction) wins unless USDA changed the label after it.
        var note: String?
        let cached = myFoods.first(where: { BarcodeService.sameCode($0.barcode, code) })
        if let cached {
            busy = "Checking for newer data…"
            if let newer = await BarcodeService.newerThanSaved(cached, usdaKey: settings.usdaKey) {
                note = KitchenSync.adoptedNote(newer, wasCorrected: cached.correctedAt != nil)
                KitchenSync.adopt(newer, into: cached, context: context)
            }
            busy = nil
        }
        if let note { toast.show(note) }
        // Known products open the check screen: linked to your Food tab item if it's there, so logging draws it down.
        if isLog, let item = onHand.first(where: { BarcodeService.sameCode($0.barcode, code) }), item.hasNutrition,
           let d = FoodDraft.forItem(item, foods: myFoods) {
            path.append(.editor(d))
            return
        }
        if let cached {
            path.append(.editor(FoodDraft(food: cached)))
            return
        }
        busy = "Looking up barcode…"
        let product = await BarcodeService.lookup(code, usdaKey: settings.usdaKey)
        busy = nil
        if let product { path.append(.editor(FoodDraft(product: product))) }
        else { notFoundBarcode = code }
    }

    @MainActor private func handlePhoto(_ image: UIImage, task: PhotoTask) async {
        let service = AIService(settings: settings)
        busy = task == .label ? "Reading the label…" : "Estimating your meal…"
        defer { busy = nil }
        do {
            if task == .label {
                var d = FoodDraft(ai: try await service.readLabel(image), source: .label)
                d.barcode = pendingBarcode
                pendingBarcode = ""
                if let old = pendingLabelFor {
                    // The label replaces old database numbers: keep the name, barcode, amount and kitchen link.
                    pendingLabelFor = nil
                    d.name = old.name; d.brand = old.brand.isEmpty ? d.brand : old.brand; d.barcode = old.barcode
                    d.servings = old.servings; d.pantry = old.pantry; d.saveToMyFoods = old.saveToMyFoods
                    if case .editor = path.last { path.removeLast() }
                }
                path.append(.editor(d))
            } else {
                var d = FoodDraft(ai: try await service.estimateMealPhoto(image, note: query), source: .aiPhoto)
                d.saveToMyFoods = false
                path.append(.editor(d))
            }
        } catch { errorText = error.localizedDescription }
    }
}
