import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Section in the Meals tab

/// Recipes saved from TikTok, Instagram or the web, plus any still being read.
struct SavedRecipesSection: View {
    let recipes: [Meal]
    @Binding var fixing: RecipeImport?
    var ideasBusy = false
    var onPasteLink: () -> Void
    var onSuggestIdeas: (([String]) -> Void)?

    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    @Query(sort: \RecipeImport.createdAt) private var imports: [RecipeImport]
    @Query private var kitchen: [FridgeItem]
    @Query private var cache: [MatchKey]
    @Query private var never: [NeverMatch]
    /// Order by what's in Food instead of newest first. Remembered between launches.
    @AppStorage("savedRecipes.byKitchen") private var byKitchen = false
    @State private var showingIdeasPicker = false

    private var ranked: [RecipeRanker.Match] {
        RecipeRanker.rank(recipes, kitchen: kitchen, index: MatchIndex(cache: cache, never: never))
    }

    var body: some View {
        Section {
            ForEach(imports) { job in importRow(job) }
            if recipes.isEmpty && imports.isEmpty {
                Button(action: onPasteLink) {
                    Label("Paste a TikTok or Instagram link", systemImage: "link")
                        .font(.body.weight(.medium)).foregroundStyle(Theme.fern)
                }
                .accessibilityIdentifier("savedRecipesEmpty")
            }
            if !recipes.isEmpty {
                Picker("Order", selection: Binding(get: { byKitchen }, set: { v in withAnimation(.snappy) { byKitchen = v } })) {
                    Text("Newest").tag(false)
                    Label("What I have", systemImage: "refrigerator").tag(true)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("recipeOrder")
                .accessibilityHint("What I have orders recipes by how many of their ingredients are in Food")
            }
            if byKitchen {
                let list = ranked
                ForEach(list) { m in
                    NavigationLink(value: m.meal) { recipeRow(m.meal, match: m) }
                }
                .onDelete { idx in delete(idx.map { list[$0].meal }) }
            } else {
                ForEach(recipes) { meal in
                    NavigationLink(value: meal) { recipeRow(meal, match: nil) }
                }
                .onDelete { idx in delete(idx.map { recipes[$0] }) }
            }
        } header: {
            HStack(spacing: 8) {
                SectionTitle("Saved Recipes", count: recipes.isEmpty ? nil : recipes.count)
                if let onSuggestIdeas {
                    Button {
                        showingIdeasPicker = true
                    } label: {
                        HStack(spacing: 4) {
                            if ideasBusy {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "sparkles")
                            }
                            Text("New ideas")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.fern)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Theme.mint, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .textCase(nil)
                    .disabled(ideasBusy)
                    .accessibilityIdentifier("newIdeasButton")
                    .popover(isPresented: $showingIdeasPicker, arrowEdge: .top) {
                        IdeasIngredientPopover(
                            kitchen: kitchen.filter { $0.foodPlace != .spices && $0.level > 0 }.sorted(by: FridgeItem.urgencySort)
                        ) { picked in
                            showingIdeasPicker = false
                            onSuggestIdeas(picked)
                        }
                        .presentationCompactAdaptation(.popover)
                    }
                }
            }
        }
    }

    private func delete(_ meals: [Meal]) {
        for m in meals { context.delete(m) }
        try? context.save()
    }

    private func recipeRow(_ meal: Meal, match: RecipeRanker.Match?) -> some View {
        HStack(spacing: 12) {
            RecipeThumbnail(data: meal.thumbnail, platform: meal.platform, size: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(meal.name).lineLimit(2)
                let serving = meal.perServing
                let prefix = meal.hasEstimates ? "~" : ""
                Text("\(prefix)\(serving.kcal.whole) kcal · \(Fmt.macro(serving.protein)) g protein per serving")
                    .font(.subheadline).fontDesign(.rounded).monospacedDigit()
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let match {
                    kitchenLine(match)
                } else {
                    Text(recipeSubtitle(meal)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 4)
        }
    }

    /// "Have 5 of 7 · need cream, basil", or a fern "Have everything".
    @ViewBuilder
    private func kitchenLine(_ m: RecipeRanker.Match) -> some View {
        if m.total > 0 && m.missing.isEmpty {
            Label("Have everything", systemImage: "refrigerator.fill")
                .font(.caption.weight(.semibold)).foregroundStyle(Theme.fern)
        } else {
            (Text("Have \(m.have.count) of \(m.total)").fontWeight(.semibold).foregroundStyle(m.have.isEmpty ? Color.secondary : Theme.fern)
             + Text(m.missing.isEmpty ? "" : " · need " + m.missing.map { $0.lowercased() }.joined(separator: ", ")).foregroundStyle(.secondary))
                .font(.caption).lineLimit(2)
        }
    }

    private func recipeSubtitle(_ meal: Meal) -> String {
        var parts: [String] = []
        if meal.platform == .web, !meal.sourceAuthor.isEmpty { parts.append(meal.sourceAuthor) }
        parts.append("\(meal.ingredients.count) ingredients")
        parts.append("serves \(meal.servingsGuessed ? "~" : "")\(meal.servings)")
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @ViewBuilder
    private func importRow(_ job: RecipeImport) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Theme.mint)
                if job.status == .failed {
                    Image(systemName: "exclamationmark").font(.headline).foregroundStyle(Theme.fern)
                } else {
                    ProgressView()
                }
            }
            .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 4) {
                Text(job.sourceLabel).font(.body.weight(.medium))
                Text(job.status == .failed ? job.errorText : (job.stage.isEmpty ? "Waiting…" : job.stage))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if job.status == .failed {
                    HStack(spacing: 14) {
                        Button("Retry") { RecipeImporter.shared.retry(job, context: context, settings: settings) }
                        if job.needsMore { Button("Add video or text") { fixing = job } }
                    }
                    .font(.caption.weight(.semibold)).buttonStyle(.borderless).foregroundStyle(Theme.fern)
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .accessibilityIdentifier("recipeImport")
        .swipeActions { Button("Delete", role: .destructive) { RecipeImporter.shared.discard(job, context: context) } }
    }
}

struct RecipeThumbnail: View {
    let data: Data?
    let platform: RecipePlatform?
    var size: CGFloat = 48

    var body: some View {
        Group {
            if let data, let img = UIImage(data: data) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                ZStack {
                    Theme.mint
                    Image(systemName: platform == .web ? "globe" : "play.rectangle.fill").foregroundStyle(Theme.fern)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.2))
    }
}

// MARK: - Save from link / video

/// New import, or (with `job`) more material for one that couldn't find a recipe.
struct SaveRecipeSheet: View {
    var job: RecipeImport?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    @State private var link = ""
    @State private var note = ""
    @State private var pick: PhotosPickerItem?
    @State private var videoFile = ""
    @State private var loadingVideo = false
    @State private var loaded = false

    private var linkURL: URL? { RecipeInbox.firstLink(in: link) }
    private var canSave: Bool {
        !loadingVideo && (linkURL != nil || !videoFile.isEmpty || note.filter(\.isLetter).count >= 20)
    }

    var body: some View {
        Form {
            Section {
                HStack {
                    TextField("TikTok or Instagram link", text: $link)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("recipeLink")
                    PasteButton(payloadType: String.self) { strings in
                        if let s = strings.first { link = RecipeInbox.firstLink(in: s)?.absoluteString ?? s }
                    }
                    .labelStyle(.iconOnly).buttonBorderShape(.capsule).tint(Theme.fern)
                }
                if !settings.hasAIKey {
                    Label("Add your OpenAI key in Me → gear first", systemImage: "key").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                PhotosPicker(selection: $pick, matching: .videos) {
                    HStack {
                        Label(videoFile.isEmpty ? "Add the video" : "Video added", systemImage: videoFile.isEmpty ? "video.badge.plus" : "checkmark.circle.fill")
                        Spacer()
                        if loadingVideo { ProgressView() }
                    }
                }
                TextField("Recipe text or notes", text: $note, axis: .vertical).lineLimit(3...8)
            } header: {
                SectionTitle("Optional")
            }
        }
        .themedBackground()
        .keyboardDoneButton()
        .navigationTitle(job == nil ? "Save recipe" : "Add video or text")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { cleanUp(); dismiss() } }
        }
        .safeAreaInset(edge: .bottom) {
            Button(job == nil ? "Save recipe" : "Try again", action: save)
                .buttonStyle(.primary).disabled(!canSave)
                .padding(.horizontal).padding(.bottom, 8)
                .accessibilityIdentifier("saveRecipe")
        }
        .onChange(of: pick) { _, item in
            guard let item else { return }
            loadingVideo = true
            Task {
                defer { loadingVideo = false }
                if let movie = try? await item.loadTransferable(type: MovieFile.self) {
                    if !videoFile.isEmpty && videoFile != job?.videoFile { RecipeInbox.removeVideo(videoFile) }
                    videoFile = movie.name
                }
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let job { link = job.link; note = job.note; videoFile = job.videoFile }
        }
    }

    private func save() {
        let importer = RecipeImporter.shared
        if let job {
            if job.videoFile != videoFile { RecipeInbox.removeVideo(job.videoFile) }
            job.link = linkURL?.absoluteString ?? ""
            job.note = note
            job.videoFile = videoFile
            importer.retry(job, context: context, settings: settings)
        } else if let new = importer.enqueue(link: link, note: note, videoFile: videoFile, context: context) {
            Task { await importer.run(new, context: context, settings: settings) }
        }
        dismiss()
    }

    /// A video picked but never saved shouldn't linger in the inbox.
    private func cleanUp() {
        if !videoFile.isEmpty && videoFile != job?.videoFile { RecipeInbox.removeVideo(videoFile) }
    }
}

/// A picked video, copied into the recipe inbox (the picker's file is temporary).
struct MovieFile: Transferable {
    let name: String
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(RecipeInbox.directory.appendingPathComponent(movie.name))
        } importing: { received in
            let ext = received.file.pathExtension
            let target = RecipeInbox.newVideo(ext: ext)
            try FileManager.default.copyItem(at: received.file, to: target.url)
            return MovieFile(name: target.name)
        }
    }
}

// MARK: - On a recipe's page

/// Thumbnail and a link back to the original video.
struct RecipeSourceCard: View {
    let meal: Meal

    var body: some View {
        if let url = URL(string: meal.sourceURL), url.host != nil {
            Link(destination: url) { card(action: true) }.buttonStyle(.plain).accessibilityIdentifier("recipeSourceLink")
        } else {
            card(action: false)
        }
    }

    private func card(action: Bool) -> some View {
        HStack(spacing: 14) {
            RecipeThumbnail(data: meal.thumbnail, platform: meal.platform, size: 64)
            Text(action ? "Watch on \(meal.platform == .web ? (URL(string: meal.sourceURL)?.host ?? "the web") : meal.platform?.label ?? "the web")" : "From a saved video")
                .font(.body.weight(.semibold)).foregroundStyle(action ? Theme.fern : .primary)
            Spacer()
            if action { Image(systemName: "arrow.up.right").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.fern) }
        }
    }
}

// MARK: - New ideas ingredient picker popover

private struct IdeasIngredientPopover: View {
    let kitchen: [FridgeItem]
    var onSuggest: ([String]) -> Void

    @State private var selected: [String] = []
    @State private var customFoods: [String] = []
    @State private var input = ""

    private var trimmedInput: String { input.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var buttonTitle: String {
        let count = selected.count + (trimmedInput.isEmpty || isSelected(trimmedInput) ? 0 : 1)
        return count == 0 ? "Suggest meals" : "Suggest with \(count) selected"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ingredients to use")
                .font(.headline)

            HStack(spacing: 8) {
                TextField("Add another food…", text: $input)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.done)
                    .onSubmit { addCustom() }
                Button(action: addCustom) {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                        .foregroundStyle(trimmedInput.isEmpty ? Color.secondary : Theme.fern)
                }
                .buttonStyle(.plain)
                .disabled(trimmedInput.isEmpty)
                .accessibilityLabel("Add food")
            }

            if kitchen.isEmpty && customFoods.isEmpty {
                Text("Type any foods above, or tap Suggest to use your profile.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    FlowLayout(spacing: 6) {
                        ForEach(customFoods, id: \.self) { food in
                            Chip(text: food, systemImage: "xmark", selected: true) {
                                removeCustom(food)
                            }
                        }
                        ForEach(kitchen) { item in
                            Chip(text: item.name, selected: isSelected(item.name)) {
                                toggle(item.name)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 220)
            }

            Button {
                var all = selected
                if !trimmedInput.isEmpty && !isSelected(trimmedInput) {
                    all.append(trimmedInput)
                }
                onSuggest(all)
            } label: {
                Label(buttonTitle, systemImage: "sparkles")
            }
            .buttonStyle(.primary)
        }
        .padding(16)
        .frame(minWidth: 300, maxWidth: 340)
    }

    private func isSelected(_ name: String) -> Bool {
        selected.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
    }

    private func toggle(_ name: String) {
        if let idx = selected.firstIndex(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            selected.remove(at: idx)
        } else {
            selected.append(name)
        }
    }

    private func addCustom() {
        let name = trimmedInput
        guard !name.isEmpty else { return }
        input = ""
        if let existing = kitchen.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            if !isSelected(existing.name) { selected.append(existing.name) }
            return
        }
        if !customFoods.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            customFoods.append(name)
        }
        if !isSelected(name) {
            selected.append(name)
        }
    }

    private func removeCustom(_ name: String) {
        customFoods.removeAll { $0.caseInsensitiveCompare(name) == .orderedSame }
        selected.removeAll { $0.caseInsensitiveCompare(name) == .orderedSame }
    }
}
