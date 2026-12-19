import SwiftUI
import SwiftData
import Charts
import UniformTypeIdentifiers

struct MeView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    @Environment(ToastCenter.self) private var toast
    @Query(sort: \WeightEntry.date) private var weights: [WeightEntry]
    @Query private var recentEntries: [LogEntry]

    @State private var weightText = ""

    init() {
        let since = Calendar.current.date(byAdding: .day, value: -7, to: Calendar.current.startOfDay(for: .now))!
        _recentEntries = Query(filter: #Predicate<LogEntry> { $0.date >= since })
    }

    var body: some View {
        @Bindable var s = settings
        NavigationStack {
            Form {
                weightSection
                targetsSection($s)
                LikedFoodsSection()
            }
            .listSectionSpacing(14)
            .themedBackground()
            .navigationTitle("Me")
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink { SettingsView() } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Settings")
                }
            }
        }
    }

    // MARK: Weight

    private var weightSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    if let latest = weights.last {
                        (Text(Fmt.num(latest.pounds)).font(.system(size: 40, weight: .bold, design: .rounded))
                         + Text(" lb").font(.title3.weight(.medium)).foregroundColor(.secondary))
                            .monospacedDigit()
                    } else {
                        Text("No weigh-ins").font(.title3.weight(.medium)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let trend = weeklyTrend { trendChip(trend) }
                }
                if weights.count > 1 { weightChart }
                if let today = todaysWeight {
                    Label("Today · \(Fmt.num(today.pounds)) lb", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.medium))
                        .labelStyle(TintedIconLabelStyle(tint: Theme.fern))
                        .accessibilityIdentifier("weightLogged")
                } else {
                    HStack(spacing: 10) {
                        TextField("Today's weight", text: $weightText)
                            .keyboardType(.decimalPad)
                            .padding(.horizontal, 16).frame(height: 44)
                            .background(Theme.mint, in: Capsule())
                            .accessibilityIdentifier("weightInput")
                        CircleButton(icon: "plus", label: "Log weight", filled: true) { logWeight() }
                            .disabled(parsedWeight == nil)
                            .opacity(parsedWeight == nil ? 0.4 : 1)
                    }
                }
            }
            .padding(.vertical, 6)
            if !weights.isEmpty {
                NavigationLink("History") { WeightHistory() }
            }
        } header: { SectionTitle("Weight") }
    }

    private func trendChip(_ trend: Double) -> some View {
        let toward = settings.targetWeight > 0 && weights.last.map { (settings.targetWeight - $0.pounds) * trend > 0 } == true
        return HStack(spacing: 4) {
            Image(systemName: trend < 0 ? "arrow.down.right" : "arrow.up.right")
            Text("\(String(format: "%.1f", abs(trend)))/wk").monospacedDigit()
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(toward ? Theme.mint : Color.primary.opacity(0.06), in: Capsule())
        .foregroundStyle(toward ? Theme.fern : .secondary)
        .accessibilityLabel("\(trend < 0 ? "Down" : "Up") \(String(format: "%.1f", abs(trend))) pounds a week")
    }

    private var weightChart: some View {
        let recent = weights.suffix(30)
        let values = recent.map(\.pounds) + (settings.targetWeight > 0 ? [settings.targetWeight] : [])
        let lo = (values.min() ?? 0) - 1, hi = (values.max() ?? 0) + 1
        return Chart {
            ForEach(Array(recent)) { w in
                LineMark(x: .value("Date", w.date), y: .value("lb", w.pounds))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(Color.primary)
                PointMark(x: .value("Date", w.date), y: .value("lb", w.pounds))
                    .foregroundStyle(Color.primary)
                    .symbolSize(24)
            }
            if settings.targetWeight > 0 {
                RuleMark(y: .value("Goal", settings.targetWeight))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(Theme.fern)
                    .annotation(position: .top, alignment: .trailing) {
                        Text("Goal").font(.caption2).foregroundStyle(Theme.fern)
                    }
            }
        }
        .chartYScale(domain: lo...hi)
        .frame(height: 150)
        .padding(.vertical, 4)
    }

    /// Least-squares slope over the last 28 days, in lb per week.
    private var weeklyTrend: Double? {
        let cutoff = Calendar.current.date(byAdding: .day, value: -28, to: .now)!
        let pts = weights.filter { $0.date >= cutoff }
        guard pts.count >= 2, let t0 = pts.first?.date else { return nil }
        let xs = pts.map { $0.date.timeIntervalSince(t0) / 86400 }, ys = pts.map(\.pounds)
        let mx = xs.reduce(0, +) / Double(xs.count), my = ys.reduce(0, +) / Double(ys.count)
        let den = zip(xs, xs).map { ($0 - mx) * ($1 - mx) }.reduce(0, +)
        guard den > 0 else { return nil }
        let slope = zip(xs, ys).map { ($0 - mx) * ($1 - my) }.reduce(0, +) / den
        return slope * 7
    }

    private var todaysWeight: WeightEntry? {
        weights.last.flatMap { Calendar.current.isDateInToday($0.date) ? $0 : nil }
    }

    private var parsedWeight: Double? {
        Double(weightText.replacingOccurrences(of: ",", with: ".")).flatMap { (40...700).contains($0) ? $0 : nil }
    }

    private func logWeight() {
        guard let lb = parsedWeight, WeightLog.record(lb, context: context) != nil else { return }
        weightText = ""
        toast.show("Logged \(Fmt.num(lb)) lb")
    }

    // MARK: Targets

    private func targetsSection(_ s: Bindable<AppSettings>) -> some View {
        Section {
            Picker("Goal", selection: Binding(get: { settings.goalMode }, set: { settings.applyPreset($0) })) {
                ForEach(GoalMode.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .listRowSeparator(.hidden)
            target("Calories", value: s.kcalTarget, unit: "kcal", range: 1000...4500, step: 50, avg: weekAverage?.kcal)
            target("Protein", value: s.proteinTarget, unit: "g", range: 30...300, step: 5, avg: weekAverage?.protein)
            target("Fiber", value: s.fiberTarget, unit: "g", range: 10...70, step: 1, avg: weekAverage?.fiber)
            LabeledContent("Goal weight") {
                TextField("lb", value: s.targetWeight, format: .number.precision(.fractionLength(0...1)))
                    .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 90)
                    .fontDesign(.rounded)
            }
        } header: {
            SectionTitle("Daily targets")
        } footer: {
            if weekAverage != nil { Text("Small number: your 7-day average.") }
        }
    }

    private func target(_ name: String, value: Binding<Int>, unit: String, range: ClosedRange<Int>, step: Int, avg: Double?) -> some View {
        Stepper(value: value, in: range, step: step) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(name)
                Spacer()
                if let avg { Text(avg.whole).font(.caption).foregroundStyle(.tertiary).monospacedDigit() }
                Text("\(value.wrappedValue.formatted()) \(unit)").fontDesign(.rounded).monospacedDigit().foregroundStyle(Theme.fern)
            }
        }
    }

    /// Average per logged day over the past 7 days (today excluded).
    private var weekAverage: Nutrients? {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let past = recentEntries.filter { $0.date < today }
        let days = Set(past.map { cal.startOfDay(for: $0.date) }).count
        guard days > 0 else { return nil }
        return past.map(\.total).sum * (1.0 / Double(days))
    }
}

// MARK: - Foods I like

private struct LikedFoodsSection: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ToastCenter.self) private var toast
    @State private var text = ""
    @State private var showDefinition = false

    private var preview: LikedFood? { LikedFoods.resolve(text) }

    var body: some View {
        Section {
            ForEach(LikedFoods.sorted(settings.likedFoods)) { food in
                HStack(spacing: 8) {
                    Text(food.name).lineLimit(1)
                    if food.superfood { SuperfoodStar() }
                    Spacer()
                    Menu {
                        Picker("Group", selection: groupBinding(food)) {
                            ForEach(FoodGroup.allCases) { Text($0.label).tag($0) }
                        }
                    } label: { GroupTag(group: food.group) }
                }
                .accessibilityElement(children: .combine)
            }
            .onDelete { idx in
                let shown = LikedFoods.sorted(settings.likedFoods)
                let keys = Set(idx.map { shown[$0].key })
                settings.likedFoods.removeAll { keys.contains($0.key) }
            }

            HStack {
                TextField("Add a food", text: $text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit(add)
                    .accessibilityIdentifier("likedInput")
            }
            if let p = preview {
                Button(action: add) {
                    HStack(spacing: 8) {
                        Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(Theme.fern)
                        Text(p.name).foregroundStyle(.primary)
                        if p.superfood { SuperfoodStar() }
                        Spacer()
                        GroupTag(group: p.group)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("likedAdd")
            }
        } header: {
            HStack {
                SectionTitle("Foods I like", count: settings.likedFoods.isEmpty ? nil : settings.likedFoods.count)
                Spacer()
                Button { showDefinition = true } label: {
                    HStack(spacing: 3) { SuperfoodStar(); Text("Superfood") }
                        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                .textCase(nil)
                .accessibilityLabel("What counts as a superfood")
            }
        }
        .alert("Superfood ★", isPresented: $showDefinition) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("A whole, minimally processed food from a family that research consistently links to better long-term health, and that packs a lot of fiber, protein, vitamins, minerals or omega‑3 into its calories:\n\nLeafy greens · Cruciferous vegetables · Berries · Beans & lentils · Oily fish · Nuts & seeds")
        }
    }

    private func add() {
        switch LikedFoods.add(text, to: &settings.likedFoods) {
        case .added: text = ""
        case let .duplicate(f): text = ""; toast.show("\(f.name) is already on your list")
        case .empty: break
        }
    }

    private func groupBinding(_ food: LikedFood) -> Binding<FoodGroup> {
        Binding(get: { food.group }, set: { g in
            if let i = settings.likedFoods.firstIndex(where: { $0.key == food.key }) { settings.likedFoods[i].group = g }
        })
    }
}

struct GroupTag: View {
    let group: FoodGroup
    var body: some View {
        Text(group.label)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(Theme.mint, in: Capsule())
            .foregroundStyle(Theme.fern)
    }
}

struct SuperfoodStar: View {
    var body: some View {
        Image(systemName: "star.fill").font(.caption).foregroundStyle(Theme.pistachio)
            .accessibilityLabel("Superfood")
    }
}

// MARK: - Settings (keys, reminder, data)

/// A saved key shows masked ("API key ••••ab12"); tap it to replace it. With no key: a hidden field and Save key.
private struct KeyRow: View {
    let placeholder: String
    let saved: String
    var createURL: URL?
    var onSave: (String) -> Void

    @State private var draft = ""
    @State private var editing = false

    var body: some View {
        if !saved.isEmpty && !editing {
            Button { draft = ""; editing = true } label: {
                LabeledContent("API key", value: "••••" + saved.suffix(4)).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Double-tap to replace the key")
        } else {
            SecureField(placeholder, text: $draft)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Save key") {
                onSave(draft.trimmingCharacters(in: .whitespacesAndNewlines))
                draft = ""; editing = false
            }
            .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            if let createURL { Link("Create a key", destination: createURL) }
        }
    }
}

private struct SettingsView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    @Environment(ToastCenter.self) private var toast

    var body: some View {
        @Bindable var s = settings
        Form {
            Section {
                KeyRow(placeholder: "API key (sk-…)", saved: settings.hasAIKey ? settings.openAIKey : "",
                       createURL: URL(string: "https://platform.openai.com/api-keys")) {
                    settings.openAIKey = $0
                    toast.show("Key saved")
                }
                Picker("Model", selection: $s.aiModel) {
                    ForEach(AIModel.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.navigationLink)
            } header: { SectionTitle("OpenAI") }

            Section {
                KeyRow(placeholder: "API key (optional)", saved: settings.usdaKey) {
                    settings.usdaKey = $0
                    toast.show("Key saved")
                }
            } header: { SectionTitle("USDA barcodes") }

            Section {
                Toggle("Daily reminder", isOn: Binding(get: { settings.reminderEnabled }, set: { on in
                    Task { @MainActor in
                        settings.reminderEnabled = on ? await Reminders.requestPermission() : false
                        Reminders.refresh(context: context)
                        if on && !settings.reminderEnabled { toast.show("Allow notifications for Body in Settings") }
                    }
                }))
                if settings.reminderEnabled {
                    DatePicker("Time", selection: Binding(get: { settings.reminderTime }, set: {
                        settings.reminderTime = $0
                        Reminders.refresh(context: context)
                    }), displayedComponents: .hourAndMinute)
                }
            } header: { SectionTitle("Reminder") }

            Section {
                NavigationLink("Saved foods") { MyFoodsView() }
                NavigationLink("Matching keys") { MatchingKeysView() }
                ShareLink(item: CSVDocument(container: context.container), preview: SharePreview("Body export")) {
                    Label("Export CSV", systemImage: "square.and.arrow.up")
                }
            } header: { SectionTitle("Data") }
        }
        .themedBackground()
        .keyboardDoneButton()
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Weight history

private struct WeightHistory: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \WeightEntry.date, order: .reverse) private var weights: [WeightEntry]

    var body: some View {
        List {
            ForEach(weights) { w in
                LabeledContent(w.date.formatted(date: .abbreviated, time: .omitted), value: "\(Fmt.num(w.pounds)) lb")
            }
            .onDelete { idx in
                for i in idx { context.delete(weights[i]) }
                try? context.save()
            }
        }
        .themedBackground()
        .navigationTitle("Weight history")
    }
}

// MARK: - Saved foods (personal cache)

private struct MyFoodsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Food.name) private var foods: [Food]
    @State private var editing: Food?

    var body: some View {
        List {
            if foods.isEmpty {
                Text("Foods you scan, snap or look up are saved here.").foregroundStyle(.secondary)
            }
            ForEach(foods) { f in
                Button { editing = f } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(f.displayName).foregroundStyle(.primary)
                            if f.isEstimate { EstimateBadge() }
                        }
                        Text("\(f.servingLabel) · \(f.nutrients.summary) · \(f.source)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete { idx in
                for i in idx { context.delete(foods[i]) }
                try? context.save()
            }
        }
        .themedBackground()
        .navigationTitle("Saved foods")
        .sheet(item: $editing) { food in
            NavigationStack {
                FoodEditorView(draft: FoodDraft(food: food), purpose: .editEntry) { d in
                    food.name = d.name; food.brand = d.brand; food.servingLabel = d.servingLabel
                    food.nutrients = d.perServing; food.isEstimate = d.isEstimate
                    try? context.save()
                    editing = nil
                }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editing = nil } } }
            }
        }
    }
}

// MARK: - CSV export

/// Builds the CSV only when the share sheet asks for it.
struct CSVDocument: Transferable {
    let container: ModelContainer

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .commaSeparatedText) { doc in
            SentTransferredFile(await MainActor.run { CSVExport.file(context: doc.container.mainContext) })
        }
    }
}

@MainActor
enum CSVExport {
    static func file(context: ModelContext) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("body-export.csv")
        var csv = "type,date,name,amount,kcal,protein_g,fiber_g,sugar_g,sodium_mg,potassium_mg,estimate,source\n"
        let iso = ISO8601DateFormatter()
        let entries = (try? context.fetch(FetchDescriptor<LogEntry>(sortBy: [SortDescriptor(\.date)]))) ?? []
        for e in entries {
            let t = e.total
            csv += ["food", iso.string(from: e.date), q(e.name), q(e.amountText), Fmt.num(t.kcal), Fmt.num(t.protein), Fmt.num(t.fiber),
                    Fmt.num(t.sugar), Fmt.num(t.sodium), Fmt.num(t.potassium), e.isEstimate ? "yes" : "no", q(e.source)].joined(separator: ",") + "\n"
        }
        let weights = (try? context.fetch(FetchDescriptor<WeightEntry>(sortBy: [SortDescriptor(\.date)]))) ?? []
        for w in weights {
            csv += "weight,\(iso.string(from: w.date)),,\(Fmt.num(w.pounds)) lb,,,,,,,,\n"
        }
        try? csv.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private static func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
}
