import SwiftUI
import SwiftData

/// Every food ever added to the Food tab, newest first, grouped by month. Swipe right to add one again.
struct PurchaseHistoryView: View {
    @Environment(\.modelContext) private var context
    @Environment(ToastCenter.self) private var toast
    @Query(sort: \PurchaseRecord.boughtAt, order: .reverse) private var records: [PurchaseRecord]
    @State private var search = ""

    private struct Month: Identifiable {
        let id: String
        var records: [PurchaseRecord]
    }

    private var months: [Month] {
        let q = TextNorm.tokens(search)
        var out: [Month] = []
        for r in records {
            if !q.isEmpty, FoodDatabase.score(query: q, key: TextNorm.tokens(r.displayName)) < 30 { continue }
            let title = r.boughtAt.formatted(.dateTime.month(.wide).year())
            if out.last?.id == title { out[out.count - 1].records.append(r) } else { out.append(Month(id: title, records: [r])) }
        }
        return out
    }

    var body: some View {
        let groups = months
        List {
            if records.isEmpty {
                Label("Nothing added yet", systemImage: "clock").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(groups) { month in
                Section {
                    ForEach(month.records) { row($0) }
                } header: { SectionTitle(month.id, count: month.records.count) }
            }
        }
        .listSectionSpacing(14)
        .themedBackground()
        .searchable(text: $search, prompt: "Search history")
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ r: PurchaseRecord) -> some View {
        HStack(spacing: 12) {
            Image(systemName: r.place == FoodPlace.spices.rawValue ? "leaf" : r.place == FoodPlace.pantry.rawValue ? "cabinet" : "refrigerator")
                .font(.subheadline).foregroundStyle(Theme.fern)
                .frame(width: 34, height: 34)
                .background(Theme.mint, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(r.displayName).lineLimit(1)
                Text(detail(r)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if r.status == .onHand {
                Text("On hand").font(.caption.weight(.medium)).foregroundStyle(Theme.fern)
            }
        }
        .accessibilityElement(children: .combine)
        .swipeActions(edge: .leading) {
            Button("Add again") {
                let item = PurchaseHistory.addAgain(r, context: context)
                toast.show("Added \(item.name)")
            }
            .tint(Theme.fern)
        }
        .swipeActions(edge: .trailing) {
            Button("Delete", role: .destructive) {
                context.delete(r)
                try? context.save()
            }
        }
    }

    /// "Dec 3 · Used up Dec 9 · 150 kcal per 1 cup"
    private func detail(_ r: PurchaseRecord) -> String {
        var parts = [r.boughtAt.formatted(.dateTime.month(.abbreviated).day())]
        if let end = r.finishedAt, r.status != .onHand {
            parts.append("\(r.status.rawValue) \(end.formatted(.dateTime.month(.abbreviated).day()))")
        }
        if !r.servingLabel.isEmpty { parts.append("\(r.kcal.whole) kcal per \(r.servingLabel)") }
        return parts.joined(separator: " · ")
    }
}
