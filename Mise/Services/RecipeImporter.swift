import Foundation
import SwiftData
import UIKit

/// Text and pictures gathered about one recipe, composed into a single prompt.
struct RecipeEvidence {
    var source = ""
    var title = ""
    var caption = ""
    var transcript = ""
    var onScreenText = ""
    var linkedPages = ""
    var myNotes = ""
    var images: [UIImage] = []

    /// Enough to try: some real text, or pictures to look at.
    var isUsable: Bool { letters >= 40 || !images.isEmpty }

    private var letters: Int {
        [title, caption, transcript, onScreenText, linkedPages, myNotes].joined().filter(\.isLetter).count
    }

    var prompt: String {
        func section(_ heading: String, _ body: String, limit: Int) -> String? {
            let t = body.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : "\(heading):\n\(String(t.prefix(limit)))"
        }
        return [
            source.isEmpty ? nil : "Source: \(source)",
            section("Title", title, limit: 300),
            section("Caption", caption, limit: 6000),
            section("Spoken in the video", transcript, limit: 9000),
            section("Text shown on screen", onScreenText, limit: 5000),
            section("Linked recipe page", linkedPages, limit: 8000),
            section("Notes from me", myNotes, limit: 6000),
            images.isEmpty ? nil : "Attached: \(images.count) frame\(images.count == 1 ? "" : "s") from the video or post.",
        ].compactMap { $0 }.joined(separator: "\n\n")
    }
}

/// Runs recipe imports: shared links/videos → evidence → one structured OpenAI call → a saved Meal.
/// Cheapest path first: caption, TikTok's own captions and recipe-site JSON-LD are free; the video is downloaded and
/// read on device (OCR + speech) only when the caption isn't a whole recipe. One gpt-6-luna call is ~$0.001.
@MainActor
@Observable
final class RecipeImporter {
    static let shared = RecipeImporter()

    /// Shown as a toast by RootView.
    var onMessage: ((String) -> Void)?
    private var running: Set<PersistentIdentifier> = []

    // MARK: Queueing

    /// Adds a job unless the same link is already saved or waiting. Returns nil (and says why) for duplicates.
    @discardableResult
    func enqueue(link: String, note: String = "", videoFile: String = "", context: ModelContext) -> RecipeImport? {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = RecipeInbox.firstLink(in: trimmed)
        if let url, videoFile.isEmpty, note.isEmpty {
            let key = RecipeLinks.canonical(url).absoluteString
            if let meal = Self.savedRecipe(matching: key, context: context) {
                onMessage?("Already saved: \(meal.name)")
                return nil
            }
            let jobs = (try? context.fetch(FetchDescriptor<RecipeImport>())) ?? []
            if jobs.contains(where: { URL(string: $0.link).map { RecipeLinks.canonical($0).absoluteString } == key }) {
                onMessage?("Already reading that one")
                return nil
            }
        }
        let job = RecipeImport(link: url?.absoluteString ?? "", note: url == nil ? trimmed + note : note, videoFile: videoFile)
        context.insert(job)
        try? context.save()
        return job
    }

    /// Moves everything the share extension dropped into the inbox into the queue.
    func drainInbox(context: ModelContext) {
        for item in RecipeInbox.takeAll() {
            let link = RecipeInbox.firstLink(in: item.link + " " + item.text)?.absoluteString ?? ""
            // Shared text that's only the link adds nothing; anything more (a caption) is kept as a note.
            let extra = item.text.replacingOccurrences(of: link, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            let note = extra.filter(\.isLetter).count >= 20 ? extra : ""
            if enqueue(link: link, note: note, videoFile: item.videoFile, context: context) == nil {
                RecipeInbox.removeVideo(item.videoFile)
            }
        }
    }

    /// Drains the inbox and runs every waiting job. Jobs left "working" by a killed app are picked up again.
    func resume(context: ModelContext, settings: AppSettings) {
        drainInbox(context: context)
        let jobs = (try? context.fetch(FetchDescriptor<RecipeImport>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
        let missingKey = AIError.missingKey.localizedDescription
        for job in jobs where !running.contains(job.persistentModelID) {
            if job.status == .failed {
                // Shared before the key was added: try again by itself once it's there.
                guard job.errorText == missingKey, settings.hasAIKey else { continue }
                job.status = .queued
            }
            Task { await run(job, context: context, settings: settings) }
        }
    }

    func retry(_ job: RecipeImport, context: ModelContext, settings: AppSettings) {
        job.status = .queued
        job.errorText = ""
        job.needsMore = false
        try? context.save()
        Task { await run(job, context: context, settings: settings) }
    }

    func discard(_ job: RecipeImport, context: ModelContext) {
        RecipeInbox.removeVideo(job.videoFile)
        context.delete(job)
        try? context.save()
    }

    // MARK: Running

    func run(_ job: RecipeImport, context: ModelContext, settings: AppSettings) async {
        let id = job.persistentModelID
        guard !running.contains(id) else { return }
        running.insert(id)
        let bg = UIApplication.shared.beginBackgroundTask(withName: "Read recipe")
        defer {
            running.remove(id)
            UIApplication.shared.endBackgroundTask(bg)
        }
        job.status = .working
        job.errorText = ""
        try? context.save()

        do {
            let meal = try await read(job, ai: AIService(settings: settings))
            if let existing = Self.savedRecipe(matching: meal.sourceURL, context: context), !meal.sourceURL.isEmpty {
                onMessage?("Already saved: \(existing.name)")
            } else {
                context.insert(meal)
                // The import's matching keys go into the personal cache (a key you set yourself is never replaced).
                for ing in meal.ingredients {
                    if let k = ing.aiKey { MatchCache.learn(ing.name, key: FoodKeys.canonical(k), source: .ai, context: context) }
                }
                onMessage?("Saved \(meal.name) to Saved Recipes")
            }
            RecipeInbox.removeVideo(job.videoFile)
            context.delete(job)
        } catch let e as ImportError {
            job.status = .failed
            job.errorText = e.localizedDescription
            job.needsMore = e.needsMore
        } catch {
            job.status = .failed
            job.errorText = Self.describe(error)
        }
        job.stage = ""
        try? context.save()
    }

    enum ImportError: LocalizedError {
        case nothingToRead, notARecipe(couldUseVideo: Bool)
        var errorDescription: String? {
            switch self {
            case .nothingToRead: "Nothing to read here. Add the video or paste the recipe text."
            case .notARecipe(true): "No recipe in the post's text. Add the video (save it from the app first) or paste the recipe."
            case .notARecipe(false): "This doesn't look like a recipe."
            }
        }
        var needsMore: Bool {
            if case .notARecipe(false) = self { return false }
            return true
        }
    }

    /// Everything except saving: evidence → recipe. Internal so live tests can run it with their own key.
    func read(_ job: RecipeImport, ai: AIService) async throws -> Meal {
        guard !ai.apiKey.isEmpty else { throw AIError.missingKey }
        let fetcher = PostFetcher()
        var ev = RecipeEvidence(myNotes: job.note)
        var post: PostInfo?
        var cover: UIImage?
        let stage: @MainActor (String) -> Void = { job.stage = $0 }

        // 1. The post itself: caption, platform captions, cover, recipe-site data. Free.
        if let link = URL(string: job.link), link.host != nil {
            stage("Reading the post…")
            do {
                let p = try await fetcher.fetch(link)
                post = p
                ev.source = p.platform == .web ? "Web page (\(p.author))" : "\(p.platform.label) post" + (p.author.isEmpty ? "" : " by @\(p.author)")
                ev.title = p.title
                ev.caption = p.caption
                ev.transcript = p.transcript

                let linked = p.caption.isEmpty ? "" : await fetcher.linkedRecipes(in: p.caption)
                ev.linkedPages = [p.recipePage, linked].filter { !$0.isEmpty }.joined(separator: "\n\n")
                if let c = p.coverURL, let (data, _) = try? await fetcher.get(c, timeout: 10) { cover = UIImage(data: data) }
            } catch {
                // A blocked or private post can still be read from an attached video or pasted text.
                if job.videoFile.isEmpty && job.note.isEmpty { throw error }
            }
        }

        // 2. The video: only when the text isn't already a whole recipe. Read on device.
        let complete = !ev.linkedPages.isEmpty || CaptionCheck.isComplete(caption: ev.caption, transcript: ev.transcript)
        var videoURL = RecipeInbox.videoURL(job.videoFile)
        var downloaded: URL?
        defer { if let downloaded { try? FileManager.default.removeItem(at: downloaded) } }
        if videoURL == nil, !complete, let remote = post?.videoURL {
            stage("Downloading video…")
            let dest = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp4")
            if (try? await fetcher.download(remote, to: dest, referer: post?.url)) != nil {
                downloaded = dest
                videoURL = dest
            }
        }
        if let videoURL, !complete || !job.videoFile.isEmpty {
            let v = await VideoReader.read(video: videoURL, needTranscript: ev.transcript.isEmpty, ai: ai, stage: stage)
            ev.onScreenText = v.onScreenText
            if ev.transcript.isEmpty { ev.transcript = v.transcript }
            ev.images = v.frames
        } else if let slides = post?.slideURLs, !slides.isEmpty, !complete {
            stage("Reading the slides…")
            var images: [UIImage] = []
            for url in slides.prefix(10) {
                if let (data, _) = try? await fetcher.get(url, timeout: 10), let img = UIImage(data: data) { images.append(img) }
            }
            ev.onScreenText = await VideoReader.text(in: images)
            ev.images = VideoReader.pick(images, count: VideoReader.framesForModel)
        }
        if ev.images.isEmpty, let cover { ev.images = [cover] }

        guard ev.isUsable else { throw ImportError.nothingToRead }

        // 3. One structured call turns it all into a recipe.
        stage("Writing the recipe…")
        let recipe = try await ai.extractRecipe(evidence: ev.prompt, images: ev.images)
        guard recipe.is_recipe, recipe.ingredients.count >= 2 else {
            let hadVideo = videoURL != nil
            throw ImportError.notARecipe(couldUseVideo: !hadVideo)
        }
        let meal = SavedRecipeFactory.make(from: recipe)
        if let post {
            meal.sourceURL = post.url.absoluteString
            meal.sourcePlatform = post.platform.rawValue
            meal.sourceAuthor = post.author
        } else if let url = URL(string: job.link), url.host != nil {
            meal.sourceURL = RecipeLinks.canonical(url).absoluteString
            meal.sourcePlatform = RecipePlatform(url: url).rawValue
        } else {
            meal.sourceURL = "video:\(UUID().uuidString)"   // no link: still a saved recipe
        }
        let thumb = cover ?? ev.images.first
        meal.thumbnail = thumb?.downscaled(maxSide: 360).jpegData(compressionQuality: 0.75)
        return meal
    }

    static func savedRecipe(matching url: String, context: ModelContext) -> Meal? {
        guard !url.isEmpty else { return nil }
        var fetch = FetchDescriptor<Meal>(predicate: #Predicate { $0.sourceURL == url })
        fetch.fetchLimit = 1
        return try? context.fetch(fetch).first
    }

    static func describe(_ error: Error) -> String {
        if let e = error as? URLError {
            switch e.code {
            case .notConnectedToInternet, .networkConnectionLost, .timedOut: return "You're offline. It'll work once you're connected: tap Retry."
            default: return "Couldn't open the post. It may be private or removed. Try adding the video instead."
            }
        }
        return error.localizedDescription
    }
}

/// AI recipe → Meal, preferring exact USDA values for ingredients the local table recognizes.
enum SavedRecipeFactory {
    static func make(from r: AIRecipe, db: FoodDatabase = .shared) -> Meal {
        let ingredients = r.ingredients.map { ing -> Ingredient in
            let guessed = !ing.amount_stated
            let key = ing.key.trimmingCharacters(in: .whitespacesAndNewlines)
            if ing.amount_stated, let parsed = db.parse("\(ing.amount) \(ing.name)") {
                return Ingredient(name: ing.name, amount: ing.amount, nutrients: parsed.nutrients, amountGuessed: nil,
                                  aiKey: key.isEmpty ? nil : key)
            }
            return Ingredient(name: ing.name, amount: ing.amount, nutrients: ing.nutrients, isEstimate: true,
                              amountGuessed: guessed ? true : nil, aiKey: key.isEmpty ? nil : key)
        }
        let steps = r.steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        let meal = Meal(name: r.name.trimmingCharacters(in: .whitespacesAndNewlines), servings: min(24, max(1, r.servings)),
                        ingredients: ingredients, steps: steps, origin: "Saved recipe")
        meal.servingsGuessed = !r.servings_stated
        meal.recipeNotes = r.notes
        return meal
    }
}
