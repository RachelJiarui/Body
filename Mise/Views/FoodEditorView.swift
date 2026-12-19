import SwiftUI
import SwiftData

/// An editable food before it is logged, saved or added to a meal.
struct FoodDraft: Hashable {
    var name = ""
    var brand = ""
    var barcode = ""
    var servingLabel = "1 serving"
    var servings: Double = 1
    var perServing = Nutrients()
    var isEstimate = false
    var source: FoodSource = .manual
    var saveToMyFoods = true
    /// Set when the draft was opened from a kitchen item: logging draws that item down by `servings`.
    var pantry: PantryLink?
    /// When the database last changed this product's label data.
    var dataDate: Date?
    /// When these numbers were last corrected by you (carried from the saved food).
    var correctedAt: Date?
    /// The serving and numbers the draft opened with: anything different on save is your correction.
    var baseLabel = ""
    var baseNutrients = Nutrients()

    var isStale: Bool { DataAge.isStale(dataDate, source: source.rawValue) }

    /// True when you changed the serving or numbers from what the draft opened with (a label photo counts).
    var isEdited: Bool { servingLabel != baseLabel || perServing != baseNutrients }

    mutating func markBaseline() { baseLabel = servingLabel; baseNutrients = perServing }

    /// Before saving: changed numbers for a barcode product are your correction, dated now, and no longer the
    /// database's (so no "old data" nudge on them).
    mutating func markCorrection(now: Date = .now) {
        guard !barcode.isEmpty, isEdited else { return }
        correctedAt = now
        if DataAge.isDatabase(source.rawValue) { source = .manual; isEstimate = false }
        markBaseline()
    }

    init() {}

    init(ai: AIFood, source: FoodSource) {
        name = ai.name
        brand = ai.brand
        servingLabel = ai.serving_label.isEmpty ? "1 serving" : ai.serving_label
        perServing = ai.nutrients
        isEstimate = ai.is_estimate || source != .label
        self.source = source
    }

    init(product p: ProductInfo) {
        name = p.name; brand = p.brand; barcode = p.barcode
        servingLabel = p.servingLabel; perServing = p.nutrients; source = p.source
        dataDate = p.dataDate
        markBaseline()
    }

    init(food f: Food) {
        name = f.name; brand = f.brand; barcode = f.barcode
        servingLabel = f.servingLabel; perServing = f.nutrients
        isEstimate = f.isEstimate; source = FoodSource(rawValue: f.source) ?? .manual
        dataDate = f.dataDate
        correctedAt = f.correctedAt
        saveToMyFoods = true
        markBaseline()
    }

    static func quick() -> FoodDraft {
        var d = FoodDraft()
        d.servingLabel = "1 meal"
        d.isEstimate = true
        d.source = .quick
        d.saveToMyFoods = false
        return d
    }

    var total: Nutrients { perServing * servings }
}

struct FoodEditorView: View {
    enum Purpose { case log, ingredient, editEntry }

    @State var draft: FoodDraft
    var purpose: Purpose = .log
    /// Offered when the database data is old: read the package's label instead.
    var onReadLabel: ((FoodDraft) -> Void)?
    var onDone: (FoodDraft) -> Void

    @FocusState private var focusKcal: Bool

    var body: some View {
        Form {
            Section {
                TextField("Food name", text: $draft.name)
                    .font(.headline)
                if purpose != .ingredient {
                    TextField("Brand or restaurant (optional)", text: $draft.brand)
                }
            } header: {
                HStack(spacing: 6) {
                    Badge(text: DataAge.badge(source: draft.source.rawValue, date: draft.dataDate))
                    if draft.isEstimate { EstimateBadge() }
                }
                .textCase(nil)
            }

            if draft.isStale {
                StaleDataRow(date: draft.dataDate, readLabel: onReadLabel == nil ? nil : { onReadLabel?(draft) })
            }

            Section {
                LabeledContent("One serving") {
                    TextField("e.g. 1 cup (240 g)", text: $draft.servingLabel)
                        .multilineTextAlignment(.trailing)
                }
                Stepper(value: $draft.servings, in: 0.25...20, step: 0.25) {
                    LabeledContent("Servings", value: Fmt.num(draft.servings))
                }
                HStack {
                    ForEach([0.5, 1, 1.5, 2], id: \.self) { v in
                        Chip(text: v == 0.5 ? "½" : v == 1.5 ? "1½" : Fmt.num(v), selected: draft.servings == v) { draft.servings = v }
                    }
                }
            } header: { SectionTitle("Amount") }

            if purpose == .log, let link = draft.pantry {
                Section {
                    LabeledContent("Package holds") {
                        HStack(spacing: 4) {
                            TextField("?", value: Binding(get: { link.packageServings > 0 ? link.packageServings : nil },
                                                          set: { draft.pantry?.packageServings = max(0, $0 ?? 0) }),
                                      format: .number.precision(.fractionLength(0...1)))
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(maxWidth: 90)
                                .accessibilityIdentifier("packageServings")
                            Text("servings").foregroundStyle(.secondary)
                        }
                    }
                    LabeledContent("Left after") {
                        Text(link.afterText(eating: draft.servings)).accessibilityIdentifier("leftAfter")
                    }
                } header: { SectionTitle("From your food") }
            }

            Section {
                numberRow("Calories", value: $draft.perServing.kcal, unit: "kcal").focused($focusKcal)
                numberRow("Protein", value: $draft.perServing.protein, unit: "g")
                numberRow("Fiber", value: $draft.perServing.fiber, unit: "g")
                numberRow("Sugar", value: $draft.perServing.sugar, unit: "g")
                numberRow("Sodium", value: $draft.perServing.sodium, unit: "mg")
                numberRow("Potassium", value: $draft.perServing.potassium, unit: "mg")
            } header: {
                SectionTitle("Per serving")
            }

            Section {
                Toggle("Estimate", isOn: $draft.isEstimate)
                if purpose == .log {
                    Toggle("Save for one tap", isOn: $draft.saveToMyFoods)
                }
            }
        }
        .themedBackground()
        .keyboardDoneButton()
        .navigationTitle(purpose == .editEntry ? "Edit" : "Check & log")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button {
                var d = draft
                d.name = d.name.trimmingCharacters(in: .whitespaces)
                if d.name.isEmpty { d.name = d.source == .quick ? "Meal out" : "Food" }
                onDone(d)
            } label: {
                Text(buttonTitle)
            }
            .buttonStyle(.primary)
            .padding(.horizontal).padding(.bottom, 8)
            .disabled(draft.perServing.kcal <= 0 && draft.perServing.protein <= 0)
        }
        .onAppear { if draft.source == .quick { focusKcal = true } }
    }

    private var buttonTitle: String {
        switch purpose {
        case .log: "Log \(Int(draft.total.kcal.rounded())) kcal"
        case .ingredient: "Add ingredient"
        case .editEntry: "Save"
        }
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
}

/// Picks an amount of a bundled USDA whole food.
struct PortionPickerView: View {
    let food: WholeFood
    @State var amount: Double
    @State var portion: WholeFood.Portion
    /// USDA's measures, plus what you typed ("150 g", "2 egg") first when it isn't one of them.
    let portions: [WholeFood.Portion]
    var actionTitle: String
    var onDone: (_ label: String, _ nutrients: Nutrients) -> Void

    init(food: WholeFood, amount: Double = 1, portion: WholeFood.Portion? = nil, typed: WholeFood.Portion? = nil,
         actionTitle: String, onDone: @escaping (_ label: String, _ nutrients: Nutrients) -> Void) {
        self.food = food
        var list = food.portions
        if let typed, !list.contains(where: { $0.l == typed.l }) { list.insert(typed, at: 0) }
        portions = list
        _amount = State(initialValue: amount)
        _portion = State(initialValue: typed.flatMap { t in list.first { $0.l == t.l } } ?? portion ?? food.defaultPortion)
        self.actionTitle = actionTitle
        self.onDone = onDone
    }

    private var grams: Double { amount * portion.g }
    private var nutrients: Nutrients { food.nutrients(grams: grams) }
    private var label: String { FoodDatabase.scaledLabel(portion.l, by: amount) }

    var body: some View {
        Form {
            Section {
                Stepper(value: $amount, in: 0.25...50, step: amount < 2 ? 0.25 : 1) {
                    LabeledContent("Amount", value: Fmt.num(amount))
                }
                Picker("Unit", selection: $portion) {
                    ForEach(portions, id: \.self) { p in Text(p.l).tag(p) }
                }
            } header: {
                Text(food.name).font(.headline).textCase(nil).foregroundStyle(.primary)
            } footer: {
                Text("≈ \(Fmt.num(grams)) g · USDA")
            }
            Section { NutritionTiles(n: nutrients) }
        }
        .themedBackground()
        .navigationTitle("How much?")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button { onDone(label, nutrients) } label: {
                Text("\(actionTitle) · \(nutrients.kcal.whole) kcal")
            }
            .buttonStyle(.primary)
            .padding(.horizontal).padding(.bottom, 8)
        }
    }
}
