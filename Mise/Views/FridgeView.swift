import SwiftUI
import SwiftData

struct FridgeView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    @Environment(ToastCenter.self) private var toast
    @Query private var items: [FridgeItem]
    @Query private var savedFoods: [Food]
    @Query(sort: \ShoppingItem.addedAt) private var shopping: [ShoppingItem]
    @State private var spiceText = ""

    @State private var text = ""
    @State private var editing: FridgeItem?
    @State private var showScanner = false
    @State private var photoRequest: PhotoRequest?
    @State private var receiptItems: [ReceiptLine]?
    @State private var scanStatus: String?
    @State private var busy: String?
    @State private var errorText: String?

    private var sorted: [FridgeItem] { items.sorted(by: FridgeItem.urgencySort) }

    var body: some View {
        let urgent = sorted.filter { $0.freshness() != .fresh }
        let fresh = sorted.filter { $0.freshness() == .fresh }
        let fridge = fresh.filter { $0.foodPlace == .fridge }
        let pantry = fresh.filter { $0.foodPlace == .pantry }
        let spices = fresh.filter { $0.foodPlace == .spices }
        NavigationStack {
            ScrollViewReader { proxy in
            List {
                Section { addBar }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                suggestionSections
                Section {
                    NavigationLink {
                        ShoppingListView()
                    } label: {
                        Label("Shopping List", systemImage: "cart")
                    }
                    .badge(shopping.count)
                    .accessibilityIdentifier("shoppingList")
                }
                if items.isEmpty {
                    Section {
                        Label("Empty", systemImage: "basket").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if !urgent.isEmpty {
                    Section { ForEach(urgent) { row($0) } } header: { SectionTitle("Use first", count: urgent.count) }
                }
                if !fridge.isEmpty {
                    Section { ForEach(fridge) { row($0) } } header: { SectionTitle("Fridge", count: fridge.count) }
                }
                if !pantry.isEmpty {
                    Section { ForEach(pantry) { row($0) } } header: { SectionTitle("Pantry", count: pantry.count) }
                }
                spicesSection(spices)
            }
            // Suggestions appear under the add field; keep the field near the top so they aren't under the keyboard.
            .onChange(of: spiceText) { _, t in if t.count == 2 { withAnimation { proxy.scrollTo("spiceInputRow", anchor: .top) } } }
            .listSectionSpacing(14)
            .themedBackground()
            .keyboardDoneButton()
            .navigationTitle("Food")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink { PurchaseHistoryView() } label: { Image(systemName: "clock.arrow.circlepath") }
                        .accessibilityLabel("History")
                        .accessibilityIdentifier("foodHistory")
                }
            }
            .sheet(item: $editing) { item in
                NavigationStack { FridgeItemEditor(item: item) { delete($0) } }
            }
            .sheet(isPresented: Binding(get: { receiptItems != nil }, set: { if !$0 { receiptItems = nil } })) {
                NavigationStack { ReceiptReview(lines: receiptItems ?? []) { add($0) } }
            }
            .fullScreenCover(isPresented: $showScanner, onDismiss: { scanStatus = nil }) {
                BarcodeScannerView(continuous: true, status: scanStatus) { code in Task { await addScanned(code) } }
            }
            .fullScreenCover(item: $photoRequest) { req in
                ImagePicker(source: req.source) { img in Task { await readReceipt(img) } }.ignoresSafeArea()
            }
            .overlay { if let busy { BusyOverlay(text: busy) } }
            .alert("Something went wrong", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorText ?? "") }
            }
        }
    }

    /// The words being typed, when it's a single item (a comma means a quick list: no suggestions).
    private var searchWords: String {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, !t.contains(",") else { return "" }
        let rest = QuantityParser.parse(t).rest
        return rest.isEmpty ? t : rest
    }

    /// Same search as Log food: your saved foods, then the bundled USDA table. Picking one adds it with nutrition.
    @ViewBuilder private var suggestionSections: some View {
        let words = searchWords
        if words.count >= 2 {
            let saved = FoodDatabase.matchSaved(words, in: savedFoods, limit: 4)
            let usda = FoodDatabase.shared.search(words, limit: 6)
            if !saved.isEmpty {
                Section {
                    ForEach(saved) { f in
                        suggestion(f.displayName, "\(f.servingLabel) · \(f.nutrients.kcal.whole) kcal", estimate: f.isEstimate) { addSaved(f) }
                    }
                } header: { SectionTitle("My foods") }
            }
            if !usda.isEmpty {
                Section {
                    ForEach(usda) { w in
                        suggestion(w.name, "\(w.defaultPortion.l) · \(w.nutrients(grams: w.defaultPortion.g).kcal.whole) kcal", estimate: false) { addWhole(w) }
                    }
                } header: { SectionTitle("USDA") }
            }
        }
    }

    private func suggestion(_ title: String, _ detail: String, estimate: Bool, id: String = "addSuggestion",
                            add: @escaping () -> Void) -> some View {
        Button(action: add) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title).lineLimit(2)
                        if estimate { EstimateBadge() }
                    }
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(Theme.fern)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("\(id).\(title)")
    }

    // MARK: Spices & sauces

    /// A normal list like Fridge and Pantry, with the same add field and database suggestions as the rest of the tab
    /// (spices, herbs, sauces and condiments first).
    private func spicesSection(_ spices: [FridgeItem]) -> some View {
        Section {
            ForEach(spices) { row($0) }
            HStack(spacing: 12) {
                Image(systemName: "plus").font(.body.weight(.semibold)).foregroundStyle(Theme.fern).frame(width: 24)
                TextField("Add a spice or sauce", text: $spiceText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit(addTypedSeasoning)
                    .accessibilityIdentifier("spiceInput")
            }
            .id("spiceInputRow")
            let words = spiceText.trimmingCharacters(in: .whitespaces)
            if words.count >= 2 {
                ForEach(FoodDatabase.matchSaved(words, in: savedFoods, limit: 2)) { f in
                    suggestion(f.displayName, "\(f.servingLabel) · \(f.nutrients.summary)", estimate: f.isEstimate, id: "spiceSuggestion") {
                        addSeasoning(named: f.name) { $0.attach(f) }
                    }
                }
                ForEach(FoodDatabase.shared.searchSeasonings(words, limit: 6)) { w in
                    suggestion(w.name, "\(w.defaultPortion.l) · \(w.nutrients(grams: w.defaultPortion.g).summary)", estimate: false,
                               id: "spiceSuggestion") {
                        addSeasoning(named: w.name) { $0.attach(w) }
                    }
                }
            }
        } header: { SectionTitle("Spices & sauces", count: spices.isEmpty ? nil : spices.count) }
    }

    private func addTypedSeasoning() {
        let name = spiceText.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        addSeasoning(named: name.prefix(1).uppercased() + name.dropFirst()) { item in
            if let w = FoodDatabase.shared.seasoningMatch(item.name) { item.attach(w) } else { item.autofillNutrition(foods: savedFoods) }
        }
    }

    private func addSeasoning(named name: String, fill: (FridgeItem) -> Void) {
        let item = addOne(name: name, shelfDays: 365)
        item.fileAsSeasoning()
        if !item.hasNutrition { fill(item) }
        PurchaseHistory.sync(item, context: context)
        try? context.save()
        spiceText = ""
        toast.show("Added \(item.name)")
    }

    private func addSaved(_ f: Food) {
        let item = addOne(name: f.name, shelfDays: ShelfLife.days(for: f.name))
        item.attach(f)
        PurchaseHistory.sync(item, context: context)
        finishAdd(item)
    }

    private func addWhole(_ w: WholeFood) {
        let isNew = !items.contains { $0.name.caseInsensitiveCompare(w.name) == .orderedSame }
        let item = addOne(name: w.name, shelfDays: ShelfLife.days(for: w.name))
        if isNew && w.isSeasoning { item.fileAsSeasoning() }
        item.attach(w)
        PurchaseHistory.sync(item, context: context)
        finishAdd(item)
    }

    /// Restocks an item with that name, or adds a new one; either way a new purchase.
    private func addOne(name: String, shelfDays: Int) -> FridgeItem {
        if let existing = items.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            existing.restock()
            PurchaseHistory.bought(existing, context: context)
            return existing
        }
        let item = FridgeItem(name: name, shelfDays: shelfDays)
        context.insert(item)
        PurchaseHistory.bought(item, context: context)
        return item
    }

    private func finishAdd(_ item: FridgeItem) {
        try? context.save()
        text = ""
        toast.show("Added \(item.name)")
    }

    private var addBar: some View {
        HStack(spacing: 10) {
            HStack {
                TextField("Add food", text: $text)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.done)
                    .onSubmit(addTyped)
                    .accessibilityIdentifier("fridgeInput")
                if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button(action: addTyped) {
                        Image(systemName: "arrow.up.circle.fill").font(.title).foregroundStyle(Theme.fern)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add")
                    .accessibilityIdentifier("fridgeAdd")
                }
            }
            .padding(.leading, 18).padding(.trailing, 8)
            .frame(height: 52)
            .background(Theme.card, in: Capsule())
            CircleButton(icon: "doc.text.viewfinder", label: "Receipt photo", size: 52) {
                photoRequest = PhotoRequest(task: .receipt, source: ImagePicker.cameraAvailable ? .camera : .photoLibrary)
            }
            .contextMenu {
                Button("Choose from library", systemImage: "photo.on.rectangle") {
                    photoRequest = PhotoRequest(task: .receipt, source: .photoLibrary)
                }
            }
            CircleButton(icon: "barcode.viewfinder", label: "Scan item", size: 52) { showScanner = true }
        }
    }

    private func row(_ item: FridgeItem) -> some View {
        HStack(spacing: 12) {
            FreshnessDot(item: item)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).lineLimit(2)
                if item.hasNutrition {
                    Text((item.isEstimate ? "~" : "") + item.nutrients.summary)
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                }
            }
            Spacer()
            if item.tracksAmount { ServingsBadge(item: item) }
        }
        .contentShape(Rectangle())
        .onTapGesture { editing = item }
        .swipeActions(edge: .trailing) {
            Button("Delete", role: .destructive) { delete(item) }
            Button("Used up") { remove(item) }.tint(Theme.pistachio)
            Button("Edit") { editing = item }.tint(.gray)
        }
        .swipeActions(edge: .leading) {
            Button("Restock") { restock(item) }.tint(Theme.fern)
        }
    }

    // MARK: Actions

    private func addTyped() {
        let names = text.split(whereSeparator: { $0 == "," || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !names.isEmpty else { return }
        add(names.map { ReceiptLine(name: $0.prefix(1).uppercased() + $0.dropFirst(), shelfDays: ShelfLife.days(for: $0)) })
        text = ""
    }

    private func add(_ lines: [ReceiptLine]) {
        for line in lines {
            let isNew = !items.contains { $0.name.caseInsensitiveCompare(line.name) == .orderedSame }
            let item = addOne(name: line.name, shelfDays: line.shelfDays)
            item.shelfDays = line.shelfDays
            if isNew, FoodDatabase.shared.seasoningMatch(line.name) != nil { item.fileAsSeasoning() }
            item.autofillNutrition(foods: savedFoods)
            PurchaseHistory.sync(item, context: context)
        }
        try? context.save()
        toast.show("Added \(lines.count) item\(lines.count == 1 ? "" : "s")")
    }

    /// Finished: leaves the Food tab, recorded in history as used up.
    private func remove(_ item: FridgeItem) { takeOut(item, .usedUp, message: "used up") }

    /// A mistake or thrown out: leaves the Food tab, recorded in history as removed.
    private func delete(_ item: FridgeItem) { takeOut(item, .removed, message: "deleted") }

    private func takeOut(_ item: FridgeItem, _ outcome: PurchaseRecord.Outcome, message: String) {
        let snapshot = item.snapshot
        PurchaseHistory.finished(item, outcome, context: context)
        // Finished food goes on the shopping list; deleted food (a mistake, or thrown out) doesn't.
        let listed = outcome == .usedUp ? ShoppingList.add(item, context: context) : nil
        context.delete(item)
        try? context.save()
        toast.show("\(snapshot.name) \(message)" + (listed == nil ? "" : " · on your shopping list")) {
            context.insert(snapshot.make())
            PurchaseHistory.reopen(snapshot.purchaseID, context: context)
            if let listed { context.delete(listed) }
            try? context.save()
        }
    }

    private func restock(_ item: FridgeItem) {
        item.restock()
        PurchaseHistory.bought(item, context: context)
        try? context.save()
    }

    @MainActor private func readReceipt(_ image: UIImage) async {
        busy = "Reading your receipt…"
        defer { busy = nil }
        do {
            let found = try await AIService(settings: settings).parseReceipt(image)
            if found.isEmpty { errorText = "No food items found on that receipt."; return }
            receiptItems = found.map { ReceiptLine(name: $0.name, shelfDays: max(1, $0.shelf_days)) }
        } catch { errorText = error.localizedDescription }
    }

    /// Called for each barcode while the scanner stays open: results show on the scanner; nothing pops up.
    @MainActor private func addScanned(_ code: String) async {
        scanStatus = "Looking up…"
        let saved = savedFoods.first { BarcodeService.sameCode($0.barcode, code) }
        var found: ProductInfo?
        var note: String?
        if let saved {
            // Your saved copy (and any correction) wins unless USDA changed the label after it.
            if let newer = await BarcodeService.newerThanSaved(saved, usdaKey: settings.usdaKey) {
                note = KitchenSync.adoptedNote(newer, wasCorrected: saved.correctedAt != nil)
                KitchenSync.adopt(newer, into: saved, context: context)
            }
            found = ProductInfo(name: saved.name, brand: saved.brand, barcode: saved.barcode, servingLabel: saved.servingLabel,
                                nutrients: saved.nutrients, source: FoodSource(rawValue: saved.source) ?? .manual,
                                dataDate: saved.dataDate)
        } else {
            found = await BarcodeService.lookup(code, usdaKey: settings.usdaKey)
        }
        guard let p = found else {
            scanStatus = "Not found · type it in instead"
            return
        }
        let item: FridgeItem
        if let existing = items.first(where: { BarcodeService.sameCode($0.barcode, p.barcode) }) {
            item = existing
            item.restock()
        } else {
            item = FridgeItem(name: p.name, shelfDays: ShelfLife.days(for: p.name))
            context.insert(item)
        }
        item.apply(product: p)
        item.restock()
        PurchaseHistory.bought(item, context: context)
        // Also saved to My foods, so logging it elsewhere is one tap. An existing copy may hold your corrections: keep it.
        if saved == nil {
            Journal.cache(name: p.name, brand: p.brand, barcode: p.barcode, servingLabel: p.servingLabel, nutrients: p.nutrients,
                          source: p.source.rawValue, isEstimate: false, dataDate: p.dataDate, context: context)
        }
        try? context.save()
        scanStatus = "✓ Added \(item.name)" + (note.map { " · \($0)" } ?? "")
        toast.show(note.map { "Added \(item.name). \($0)" } ?? "Added \(item.name)")
    }
}

struct ReceiptLine: Identifiable, Hashable {
    let id = UUID()
    var name: String
    var shelfDays: Int
    var include = true
}

private struct ReceiptReview: View {
    @State var lines: [ReceiptLine]
    var onAdd: ([ReceiptLine]) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                ForEach($lines) { $line in
                    HStack {
                        Toggle("", isOn: $line.include).labelsHidden()
                        TextField("Item", text: $line.name)
                        Spacer()
                        Stepper("\(line.shelfDays)d", value: $line.shelfDays, in: 1...365)
                            .fixedSize()
                            .font(.caption)
                    }
                }
            } header: {
                SectionTitle("Keeps (days)")
            }
        }
        .themedBackground()
        .keyboardDoneButton()
        .navigationTitle("Receipt")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Add \(lines.filter(\.include).count)") {
                    onAdd(lines.filter(\.include))
                    dismiss()
                }
                .disabled(!lines.contains(where: \.include))
            }
        }
    }
}

private struct FridgeItemEditor: View {
    @Bindable var item: FridgeItem
    var onDelete: (FridgeItem) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings

    @State private var before: (label: String, nutrients: Nutrients)?
    @State private var photoRequest: PhotoRequest?
    @State private var busy: String?
    @State private var errorText: String?
    @State private var deleted = false

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $item.name)
                Picker("Kept in", selection: Binding(get: { item.foodPlace }, set: { item.foodPlace = $0 })) {
                    ForEach(FoodPlace.allCases) { Text($0.label).tag($0) }
                }
                DatePicker("Bought", selection: $item.addedAt, in: ...Date.now, displayedComponents: .date)
                MatchKeyLink(name: item.name, brand: item.brand)
            }
            Section {
                Picker("Freshness", selection: Binding(get: { item.expiry }, set: { item.setExpiry($0) })) {
                    ForEach(ExpiryMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("expiryMode")
                switch item.expiry {
                case .keeps:
                    Stepper("Keeps \(item.shelfDays) days", value: $item.shelfDays, in: 1...365)
                case .date:
                    DatePicker("Expires", selection: Binding(get: { item.expiresOn ?? .now }, set: { item.setExpiresOn($0) }),
                               displayedComponents: .date)
                case .none:
                    EmptyView()
                }
            } header: { SectionTitle("Freshness") }
            Section {
                LabeledContent("Package holds") {
                    HStack(spacing: 4) {
                        TextField("?", value: Binding(get: { item.knowsServings ? item.packageServings : nil },
                                                      set: { item.setPackageServings(max(0, $0 ?? 0)) }),
                                  format: .number.precision(.fractionLength(0...1)))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 90)
                        Text("servings").foregroundStyle(.secondary)
                    }
                }
                if item.knowsServings {
                    Stepper(value: Binding(get: { item.servingsLeft }, set: { item.setServingsLeft($0) }),
                            in: 0.5...max(0.5, item.packageServings), step: 0.5) {
                        LabeledContent("Left", value: "\(Fmt.num(item.servingsLeft)) servings")
                    }
                } else {
                    Picker("Amount left", selection: Binding(get: { item.level }, set: { item.setLevel($0) })) {
                        ForEach((1...4).reversed(), id: \.self) { Text(FridgeItem.levelLabels[$0]).tag($0) }
                    }
                }
            } header: { SectionTitle("Amount") }
            if item.nutritionIsStale {
                StaleDataRow(date: item.dataDate)
            }
            Section {
                LabeledContent("One serving") {
                    TextField("e.g. ½ cup (130 g)", text: $item.servingLabel)
                        .multilineTextAlignment(.trailing)
                }
                numberRow("Calories", value: $item.kcal, unit: "kcal")
                numberRow("Protein", value: $item.protein, unit: "g")
                numberRow("Fiber", value: $item.fiber, unit: "g")
                numberRow("Sugar", value: $item.sugar, unit: "g")
                numberRow("Sodium", value: $item.sodium, unit: "mg")
                numberRow("Potassium", value: $item.potassium, unit: "mg")
                Button {
                    photoRequest = PhotoRequest(task: .label, source: ImagePicker.cameraAvailable ? .camera : .photoLibrary)
                } label: {
                    Label("Read label", systemImage: "doc.text.viewfinder").foregroundStyle(Theme.fern)
                }
                .contextMenu {
                    Button("Choose from library", systemImage: "photo.on.rectangle") {
                        photoRequest = PhotoRequest(task: .label, source: .photoLibrary)
                    }
                }
            } header: {
                HStack(spacing: 6) {
                    SectionTitle("Per serving")
                    if !item.source.isEmpty { Badge(text: DataAge.badge(source: item.source, date: item.dataDate)) }
                    if item.isEstimate { EstimateBadge() }
                }
                .textCase(nil)
            }
            Section {
                HStack(spacing: 12) {
                    FreshnessDot(item: item)
                    Text(item.statusText()).foregroundStyle(.secondary)
                }
            }
            Section {
                Button("Delete item", role: .destructive) {
                    finish()
                    deleted = true
                    onDelete(item)
                    dismiss()
                }
            }
        }
        .themedBackground()
        .keyboardDoneButton()
        .navigationTitle("Edit item")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { finish(); dismiss() } }
        }
        .fullScreenCover(item: $photoRequest) { req in
            ImagePicker(source: req.source) { img in Task { await readLabel(img) } }.ignoresSafeArea()
        }
        .overlay { if let busy { BusyOverlay(text: busy) } }
        .alert("Something went wrong", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorText ?? "") }
        .onAppear { if before == nil { before = (item.servingLabel, item.nutrients) } }
        .onDisappear { finish() }
    }

    private func numberRow(_ title: String, value: Binding<Double>, unit: String) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField("0", value: value, format: .number.precision(.fractionLength(0...1)))
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 90)
                Text(unit).foregroundStyle(.secondary).frame(width: 34, alignment: .leading)
            }
        }
    }

    @MainActor private func readLabel(_ image: UIImage) async {
        busy = "Reading the label…"
        defer { busy = nil }
        do {
            let ai = try await AIService(settings: settings).readLabel(image)
            item.servingLabel = ai.serving_label.isEmpty ? item.servingLabel : ai.serving_label
            item.nutrients = ai.nutrients
            item.isEstimate = ai.is_estimate
            item.source = FoodSource.label.rawValue
        } catch { errorText = error.localizedDescription }
    }

    /// Saves the item; changed nutrition counts as a correction and also updates the copy in My foods,
    /// so the next scan or log of this product uses your numbers instead of the database's.
    private func finish() {
        guard !deleted, !item.isDeleted else { return }
        if let b = before, b.label != item.servingLabel || b.nutrients != item.nutrients, item.hasNutrition {
            if item.source != FoodSource.label.rawValue {
                item.source = FoodSource.manual.rawValue
                item.isEstimate = false
            }
            KitchenSync.saveCorrection(item, context: context)
            before = (item.servingLabel, item.nutrients)
        }
        PurchaseHistory.sync(item, context: context)
        try? context.save()
    }
}

@MainActor
enum KitchenSync {
    /// Writes an item's nutrition to its saved food: the same barcode, else the same name, else a new saved food.
    static func saveCorrection(_ item: FridgeItem, context: ModelContext) {
        let foods = (try? context.fetch(FetchDescriptor<Food>())) ?? []
        let match = foods.first { (!item.barcode.isEmpty && BarcodeService.sameCode($0.barcode, item.barcode)) }
            ?? foods.first { $0.name.caseInsensitiveCompare(item.name) == .orderedSame }
        if let f = match {
            f.servingLabel = item.servingLabel
            f.nutrients = item.nutrients
            f.source = item.source
            f.isEstimate = item.isEstimate
            f.correctedAt = .now
        } else {
            Journal.cache(name: item.name, brand: item.brand, barcode: item.barcode, servingLabel: item.servingLabel,
                          nutrients: item.nutrients, source: item.source, isEstimate: item.isEstimate,
                          correctedAt: .now, context: context)
        }
    }

    /// A newer USDA record replaces a saved food (and your correction), and every item in Food with that barcode.
    static func adopt(_ p: ProductInfo, into food: Food, context: ModelContext) {
        food.servingLabel = p.servingLabel
        food.nutrients = p.nutrients
        food.source = p.source.rawValue
        food.isEstimate = false
        food.dataDate = p.dataDate
        food.correctedAt = nil
        let items = (try? context.fetch(FetchDescriptor<FridgeItem>())) ?? []
        for item in items where !item.barcode.isEmpty && BarcodeService.sameCode(item.barcode, food.barcode) {
            item.apply(product: p)
            PurchaseHistory.sync(item, context: context)
        }
    }

    /// "Newer USDA data (2027) replaced your numbers" / "…replaced the saved data".
    static func adoptedNote(_ p: ProductInfo, wasCorrected: Bool) -> String {
        "Newer USDA data (\(DataAge.year(p.dataDate))) replaced \(wasCorrected ? "your numbers" : "the saved data")"
    }
}

private struct ShoppingListView: View {
    @Environment(\.modelContext) private var context
    @Environment(ToastCenter.self) private var toast
    @Query private var savedFoods: [Food]
    @Query(sort: \ShoppingItem.addedAt) private var shopping: [ShoppingItem]
    @Query(sort: \PurchaseRecord.boughtAt, order: .reverse) private var purchases: [PurchaseRecord]
    @State private var shoppingText = ""

    var body: some View {
        ScrollViewReader { proxy in
            List { shoppingSection }
                .onChange(of: shoppingText) { _, text in
                    if text.count == 2 {
                        withAnimation { proxy.scrollTo("shoppingInputRow", anchor: .top) }
                    }
                }
                .themedBackground()
                .keyboardDoneButton()
                .navigationTitle("Shopping List")
        }
    }

    /// Things to buy: used-up items land here. Tick one when bought and it goes back into your food.
    private var shoppingSection: some View {
        Section {
            ForEach(shopping) { s in
                HStack(spacing: 12) {
                    Button { buy(s) } label: {
                        Image(systemName: "circle").font(.title2).foregroundStyle(Theme.fern)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Bought \(s.name)")
                    .accessibilityIdentifier("buy.\(s.name)")
                    Text(s.brand.isEmpty ? s.name : "\(s.name) (\(s.brand))").lineLimit(2)
                }
                .swipeActions {
                    Button("Delete", role: .destructive) { context.delete(s); try? context.save() }
                }
            }
            HStack(spacing: 12) {
                Image(systemName: "plus").font(.body.weight(.semibold)).foregroundStyle(Theme.fern).frame(width: 24)
                TextField("Add to list", text: $shoppingText)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.done)
                    .onSubmit(addToList)
                    .accessibilityIdentifier("shoppingInput")
            }
            .id("shoppingInputRow")
            ForEach(shoppingSuggestions) { sug in
                Button { pickForList(sug) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: sug.icon).font(.subheadline).foregroundStyle(Theme.fern).frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(sug.name).lineLimit(2)
                            Text(sug.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(Theme.fern)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("listSuggestion.\(sug.name)")
            }
        }
    }

    private struct ListSuggestion: Identifiable {
        var id: String { name.lowercased() }
        let name: String, brand: String, barcode: String, detail: String, icon: String
        var recordID: UUID?
    }

    /// While typing in Add to list: things you've bought before (so buying them again brings back their nutrition),
    /// then your saved foods, then the USDA table: the same database as Log food and Add food.
    private var shoppingSuggestions: [ListSuggestion] {
        let t = shoppingText.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2, !t.contains(",") else { return [] }
        let q = TextNorm.tokens(t)
        var out: [ListSuggestion] = []
        var names: Set<String> = Set(shopping.map { $0.name.lowercased() })
        for r in purchases where out.count < 3 {
            guard !names.contains(r.name.lowercased()),
                  FoodDatabase.score(query: q, key: TextNorm.tokens(r.displayName)) >= 30 else { continue }
            names.insert(r.name.lowercased())
            out.append(ListSuggestion(name: r.name, brand: r.brand, barcode: r.barcode,
                                      detail: "Bought \(r.boughtAt.formatted(.dateTime.month(.abbreviated).day()))",
                                      icon: "clock.arrow.circlepath", recordID: r.id))
        }
        for f in FoodDatabase.matchSaved(t, in: savedFoods, limit: 3) where !names.contains(f.name.lowercased()) {
            names.insert(f.name.lowercased())
            out.append(ListSuggestion(name: f.name, brand: f.brand, barcode: f.barcode,
                                      detail: "\(f.servingLabel) · \(f.nutrients.kcal.whole) kcal", icon: "star"))
        }
        for w in FoodDatabase.shared.search(t, limit: 4) where !names.contains(w.name.lowercased()) {
            names.insert(w.name.lowercased())
            out.append(ListSuggestion(name: w.name, brand: "", barcode: "",
                                      detail: "\(w.defaultPortion.l) · \(w.nutrients(grams: w.defaultPortion.g).kcal.whole) kcal",
                                      icon: "leaf"))
        }
        return out
    }

    private func pickForList(_ s: ListSuggestion) {
        ShoppingList.add(name: s.name, brand: s.brand, barcode: s.barcode, recordID: s.recordID, context: context)
        try? context.save()
        shoppingText = ""
    }

    private func addToList() {
        let names = shoppingText.split(whereSeparator: { $0 == "," || $0 == "\n" }).map { String($0) }
        for n in names {
            let t = n.trimmingCharacters(in: .whitespaces)
            ShoppingList.add(name: t.prefix(1).uppercased() + t.dropFirst(), context: context)
        }
        try? context.save()
        shoppingText = ""
    }

    private func buy(_ s: ShoppingItem) {
        let item = ShoppingList.bought(s, context: context)
        toast.show("\(item.name) added to your food")
    }
}
