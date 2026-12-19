import SwiftUI
import SwiftData

struct TodayView: View {
    @State private var day = Calendar.current.startOfDay(for: .now)
    @State private var sheet: AddFoodView.Start?

    var body: some View {
        NavigationStack {
            DayLogView(day: $day, onAdd: { sheet = $0 })
                .id(day)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .sheet(item: $sheet) { start in
                    AddFoodView(mode: .log(day: day), start: start)
                }
        }
    }

    private var title: String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "Today" }
        if cal.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide))
    }
}

extension AddFoodView.Start: Identifiable {
    var id: String { "\(self)" }
}

private struct DayLogView: View {
    @Binding var day: Date
    var onAdd: (AddFoodView.Start) -> Void

    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    @Environment(ToastCenter.self) private var toast
    @Query private var entries: [LogEntry]
    @Query private var recent: [LogEntry]
    @State private var editing: LogEntry?

    init(day: Binding<Date>, onAdd: @escaping (AddFoodView.Start) -> Void) {
        _day = day
        self.onAdd = onAdd
        let start = Calendar.current.startOfDay(for: day.wrappedValue)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start)!
        _entries = Query(filter: #Predicate<LogEntry> { $0.date >= start && $0.date < end }, sort: \LogEntry.date, order: .reverse)
        let since = Calendar.current.date(byAdding: .day, value: -120, to: Calendar.current.startOfDay(for: .now))!
        _recent = Query(filter: #Predicate<LogEntry> { $0.date >= since }, sort: \LogEntry.date, order: .reverse)
    }

    private var totals: Nutrients { entries.map(\.total).sum }
    private var loggedDays: Set<Date> { Set(recent.map { Calendar.current.startOfDay(for: $0.date) }) }

    var body: some View {
        List {
            Section { weekStrip }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8))
            Section { summary }
            Section { addBar }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
            Section {
                if entries.isEmpty {
                    Label("Nothing logged", systemImage: "fork.knife")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    ForEach(entries) { entryRow($0) }
                        .onDelete { idx in
                            for i in idx { context.delete(entries[i]) }
                            try? context.save()
                            Reminders.refresh(context: context)
                        }
                }
            }
        }
        .listSectionSpacing(14)
        .themedBackground()
        .sensoryFeedback(.success, trigger: entries.count)
        .toolbar {
            if streak > 0 {
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 3) {
                        Image(systemName: "flame.fill").foregroundStyle(Theme.pistachio)
                        Text("\(streak)").font(.subheadline.weight(.bold)).fontDesign(.rounded).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(streak)-day streak")
                }
            }
        }
        .sheet(item: $editing) { entry in
            NavigationStack { EntryEditor(entry: entry) }
        }
    }

    // MARK: Week strip (habit + day picker)

    private var weekStrip: some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let logged = loggedDays
        let week = (0..<7).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
        return HStack(spacing: 0) {
            ForEach(week, id: \.self) { d in
                let done = logged.contains(d)
                let selected = d == cal.startOfDay(for: day)
                Button { day = d } label: {
                    VStack(spacing: 7) {
                        Text(d.formatted(.dateTime.weekday(.narrow)))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(selected ? Theme.fern : .secondary)
                        Text(d.formatted(.dateTime.day()))
                            .font(.footnote.weight(.semibold)).fontDesign(.rounded)
                            .foregroundStyle(done ? Theme.onFern : .secondary)
                            .frame(width: 32, height: 32)
                            .background(done ? Theme.fern : Theme.mint, in: Circle())
                            .padding(3)
                            .overlay(Circle().strokeBorder(selected ? Theme.fern : .clear, lineWidth: 1.5))
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(d.formatted(date: .complete, time: .omitted) + (done ? ", logged" : ""))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private var streak: Int {
        let cal = Calendar.current
        let logged = loggedDays
        let today = cal.startOfDay(for: .now)
        var n = 0
        var d = logged.contains(today) ? today : cal.date(byAdding: .day, value: -1, to: today)!
        while logged.contains(d) {
            n += 1
            d = cal.date(byAdding: .day, value: -1, to: d)!
        }
        return n
    }

    // MARK: Summary

    private var summary: some View {
        let target = Double(settings.kcalTarget)
        let left = target - totals.kcal
        return VStack(spacing: 18) {
            HStack(spacing: 22) {
                Ring(progress: totals.kcal / target, lineWidth: 13) {
                    VStack(spacing: 0) {
                        Text(abs(left).whole).font(.title2.weight(.bold)).fontDesign(.rounded).monospacedDigit()
                        Text(left >= 0 ? "kcal left" : "kcal over").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 128, height: 128)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(totals.kcal.whole) of \(settings.kcalTarget) calories")
                VStack(alignment: .leading, spacing: 16) {
                    macro("Protein", totals.protein, settings.proteinTarget)
                    macro("Fiber", totals.fiber, settings.fiberTarget)
                }
                Spacer(minLength: 0)
            }
            MicroRings(n: totals)
        }
        .padding(.vertical, 10)
    }

    private func macro(_ name: String, _ value: Double, _ target: Int) -> some View {
        HStack(spacing: 12) {
            Ring(progress: value / Double(max(1, target)), lineWidth: 6).frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 1) {
                (Text(Fmt.macro(value)).font(.headline).fontDesign(.rounded)
                 + Text(" / \(target) g").font(.caption).foregroundColor(.secondary))
                    .monospacedDigit()
                Text(name).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Add

    private var addBar: some View {
        HStack(spacing: 10) {
            Button { onAdd(.search) } label: {
                Label("Log food", systemImage: "plus")
            }
            .buttonStyle(.primary)
            .accessibilityIdentifier("addFood")
            CircleButton(icon: "barcode.viewfinder", label: "Scan barcode", size: 52) { onAdd(.barcode) }
            CircleButton(icon: "camera", label: "Photo of meal", size: 52) { onAdd(.mealPhoto) }
                .contextMenu { Button("Choose from library", systemImage: "photo.on.rectangle") { onAdd(.mealLibrary) } }
        }
    }

    // MARK: Entry row

    private func entryRow(_ e: LogEntry) -> some View {
        Button { editing = e } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.name).lineLimit(1)
                    Text(e.amountText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text((e.isEstimate ? "~" : "") + e.total.kcal.whole)
                    .font(.body.weight(.semibold)).fontDesign(.rounded).monospacedDigit()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(e.name), \(e.amountText), \(e.isEstimate ? "about " : "")\(e.total.kcal.whole) calories")
    }
}

/// Edit a logged entry: servings, values, or the time it was eaten.
private struct EntryEditor: View {
    @Bindable var entry: LogEntry
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var date: Date = .now

    var body: some View {
        FoodEditorView(draft: draft, purpose: .editEntry) { d in
            entry.name = d.name
            entry.servingLabel = d.servingLabel
            entry.servings = d.servings
            entry.perServing = d.perServing
            entry.isEstimate = d.isEstimate
            entry.date = date
            try? context.save()
            dismiss()
        }
        .safeAreaInset(edge: .top) {
            DatePicker("Eaten at", selection: $date)
                .padding(.horizontal).padding(.vertical, 8)
                .background(.bar)
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .destructiveAction) {
                Button(role: .destructive) {
                    context.delete(entry)
                    try? context.save()
                    Reminders.refresh(context: context)
                    dismiss()
                } label: { Image(systemName: "trash") }
            }
        }
        .onAppear { date = entry.date }
    }

    private var draft: FoodDraft {
        var d = FoodDraft()
        d.name = entry.name
        d.servingLabel = entry.servingLabel
        d.servings = entry.servings
        d.perServing = entry.perServing
        d.isEstimate = entry.isEstimate
        d.source = FoodSource(rawValue: entry.source) ?? .manual
        d.saveToMyFoods = false
        return d
    }
}
