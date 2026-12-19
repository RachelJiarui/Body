import SwiftData
import SwiftUI

// MARK: - The key dropdown

/// Pick the matching key for a name. Type to filter; the list is your cache's keys, then the USDA food families.
/// Picking one is a correction ("Set by you") that the recipe import and the rules never overwrite.
struct MatchKeyPicker: View {
    let name: String
    var brand: String = ""

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var cache: [MatchKey]
    @State private var filter = ""

    private var row: MatchKey? { cache.first { $0.name == FoodKeys.tidy(name) } }
    private var current: String { row?.key ?? FoodKeys.ruleKey(name, brand: brand) }
    private var typed: String { FoodKeys.tidy(filter) }

    private func matches(_ key: String) -> Bool {
        guard !typed.isEmpty else { return true }
        let words = key.split(separator: " ")
        return typed.split(separator: " ").allSatisfy { t in words.contains { $0.hasPrefix(t) } }
    }

    private var yours: [String] { Array(Set(cache.map(\.key))).filter(matches).sorted() }
    private var database: [String] {
        let mine = Set(cache.map(\.key))
        return Families.shared.all.filter { !mine.contains($0) && matches($0) }
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    Text(current).font(.headline).accessibilityIdentifier("currentKey")
                    Text(row?.source.label ?? MatchKey.Source.rules.label).font(.caption).foregroundStyle(.secondary)
                }
                if row?.source == .you {
                    Button("Back to automatic") { MatchCache.reset(name, context: context); dismiss() }
                        .accessibilityIdentifier("resetKey")
                }
            }
            if canAdd && yours.isEmpty && database.isEmpty { addSection }
            if !yours.isEmpty {
                Section { ForEach(yours, id: \.self) { keyRow($0) } } header: { SectionTitle("Your keys") }
            }
            if !database.isEmpty {
                Section { ForEach(database, id: \.self) { keyRow($0) } } header: { SectionTitle("Food database") }
            }
            if canAdd && !(yours.isEmpty && database.isEmpty) { addSection }
        }
        .themedBackground()
        .searchable(text: $filter, placement: .navigationBarDrawer(displayMode: .always), prompt: "Type to filter keys")
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .navigationTitle("Matching key")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var canAdd: Bool { !typed.isEmpty && !yours.contains(typed) && !database.contains(typed) }

    private var addSection: some View {
        Section {
            Button { pick(typed) } label: { Label("Use “\(typed)”", systemImage: "plus") }
                .accessibilityIdentifier("newKey")
        }
    }

    private func keyRow(_ key: String) -> some View {
        Button { pick(key) } label: {
            HStack {
                Text(key).foregroundStyle(.primary)
                Spacer()
                if key == current { Image(systemName: "checkmark").foregroundStyle(Theme.fern) }
            }
        }
        .accessibilityIdentifier("key.\(key)")
    }

    private func pick(_ key: String) {
        MatchCache.set(name, key: key, context: context)
        dismiss()
    }
}

/// "Matching key  ground beef ›" row for a form; opens the dropdown.
struct MatchKeyLink: View {
    let name: String
    var brand: String = ""
    @Query private var cache: [MatchKey]

    private var row: MatchKey? { cache.first { $0.name == FoodKeys.tidy(name) } }

    var body: some View {
        NavigationLink { MatchKeyPicker(name: name, brand: brand) } label: {
            VStack(alignment: .leading, spacing: 2) {
                LabeledContent("Matching key", value: row?.key ?? FoodKeys.ruleKey(name, brand: brand))
                Text(row?.source.label ?? MatchKey.Source.rules.label).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier("matchKeyLink")
    }
}

// MARK: - Highlighted ingredient

/// An ingredient with whether you have it: ✓ have, ≈ similar, ○ not in Food. The original text is always shown as is;
/// the Food item it matched appears underneath when its name differs.
struct MatchedIngredientRow: View {
    let ing: Ingredient
    let match: (item: FridgeItem, relation: KeyRelation)?
    let staple: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            icon.frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(ing.name).lineLimit(2)
                    Text((ing.amountGuessed == true ? "~" : "") + ing.amount).foregroundStyle(.secondary).lineLimit(1)
                }
                if let match, FoodKeys.tidy(match.item.name) != FoodKeys.tidy(ing.name) {
                    Text((match.relation == .have ? "You have: " : "Similar: ") + match.item.name)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Text((ing.isEstimate ? "~" : "") + ing.nutrients.kcal.whole).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(staple ? "Staple" : match?.relation == .have ? "You have it" : match?.relation == .similar ? "You have something similar" : "Not in Food")
    }

    @ViewBuilder private var icon: some View {
        if staple {
            Image(systemName: "circle.dashed").foregroundStyle(.tertiary)
        } else if let match {
            if match.relation == .have {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.fern)
            } else {
                Text("≈").font(.subheadline.weight(.bold)).foregroundStyle(Theme.fern)
                    .frame(width: 20, height: 20).background(Theme.pistachio.opacity(0.35), in: Circle())
            }
        } else {
            Image(systemName: "circle").foregroundStyle(.tertiary)
        }
    }
}

// MARK: - Tapping an ingredient

/// What an ingredient matches and why, with the key dropdown, "I have this…" and "Not the same".
struct IngredientMatchSheet: View {
    let ing: Ingredient

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var kitchen: [FridgeItem]
    @Query private var cache: [MatchKey]
    @Query private var never: [NeverMatch]

    private var index: MatchIndex { MatchIndex(cache: cache, never: never) }
    private var match: (item: FridgeItem, relation: KeyRelation)? { index.match(ing.name, in: kitchen) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(ing.name).font(.headline)
                        Text(ing.amount).foregroundStyle(.secondary)
                    }
                    MatchKeyLink(name: ing.name)
                }
                Section {
                    if let match {
                        HStack(spacing: 10) {
                            if match.relation == .have {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.fern)
                            } else {
                                Text("≈").font(.headline).foregroundStyle(Theme.fern)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(match.item.name)
                                Text("\(match.relation == .have ? "Matches" : "Similar") · key: \(index.key(for: match.item))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityIdentifier("matchedItem")
                        Button("Not the same as \(match.item.name)", role: .destructive) {
                            MatchCache.neverMatch(ingredient: ing.name, item: match.item.name, context: context)
                        }
                        .accessibilityIdentifier("notTheSame")
                    } else {
                        Text("Nothing in your Food matches").foregroundStyle(.secondary)
                    }
                    NavigationLink { HaveThisPicker(ing: ing, kitchen: kitchen.filter { $0.level > 0 }) } label: {
                        Label("I have this…", systemImage: "refrigerator")
                    }
                    .accessibilityIdentifier("iHaveThis")
                } header: { SectionTitle("In your Food") }
            }
            .themedBackground()
            .navigationTitle("Ingredient")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// "I have this…": choose the Food item; the ingredient takes that item's key.
private struct HaveThisPicker: View {
    let ing: Ingredient
    let kitchen: [FridgeItem]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var cache: [MatchKey]
    @Query private var never: [NeverMatch]
    @State private var filter = ""

    private var items: [FridgeItem] {
        let t = FoodKeys.tidy(filter)
        return kitchen.filter { t.isEmpty || FoodKeys.tidy($0.name).contains(t) }.sorted { $0.name < $1.name }
    }

    var body: some View {
        List(items) { item in
            Button {
                let index = MatchIndex(cache: cache, never: never)
                MatchCache.set(ing.name, key: index.key(for: item), context: context)
                // Saying you have it undoes an earlier "not the same" for this pair.
                for n in never where n.ingredient == FoodKeys.tidy(ing.name) && n.item == FoodKeys.tidy(item.name) { context.delete(n) }
                try? context.save()
                dismiss()
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).foregroundStyle(.primary)
                    Text(item.foodPlace.label).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .themedBackground()
        .searchable(text: $filter, prompt: "Find in Food")
        .navigationTitle("I have this")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Me → gear → Matching keys

/// The whole personal cache: every name and its key, plus pairs marked "not the same".
struct MatchingKeysView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \MatchKey.name) private var cache: [MatchKey]
    @Query(sort: \NeverMatch.createdAt) private var never: [NeverMatch]
    @State private var filter = ""

    private var rows: [MatchKey] {
        let t = FoodKeys.tidy(filter)
        return t.isEmpty ? cache : cache.filter { $0.name.contains(t) || $0.key.contains(t) }
    }

    var body: some View {
        List {
            Section {
                ForEach(rows) { row in
                    NavigationLink { MatchKeyPicker(name: row.name) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(row.name).lineLimit(2)
                            HStack(spacing: 6) {
                                Text("→ \(row.key)").font(.subheadline).foregroundStyle(Theme.fern)
                                if row.source != .rules { Badge(text: row.source == .you ? "You" : "Import", color: Theme.fern) }
                            }
                        }
                    }
                    .swipeActions {
                        if row.source != .rules {
                            Button("Reset") { MatchCache.reset(row.name, context: context) }.tint(Theme.pistachio)
                        }
                    }
                }
            } header: { SectionTitle("Names → keys", count: rows.count) }
            if !never.isEmpty {
                Section {
                    ForEach(never) { n in
                        Text("\(n.ingredient)  ≠  \(n.item)").font(.subheadline)
                    }
                    .onDelete { idx in
                        for i in idx { context.delete(never[i]) }
                        try? context.save()
                    }
                } header: { SectionTitle("Not the same") }
            }
        }
        .themedBackground()
        .searchable(text: $filter, prompt: "Find a name or key")
        .navigationTitle("Matching keys")
        .navigationBarTitleDisplayMode(.inline)
        .task { MatchCache.sync(context: context) }
    }
}
