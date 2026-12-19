import AVFoundation
import SwiftData
import UIKit
import XCTest
@testable import Mise

// MARK: - Links

final class RecipeLinkTests: XCTestCase {
    func testPlatformsAndCanonicalLinks() {
        let ig = URL(string: "https://www.instagram.com/reel/DKw2J6TMZd7/?igsh=MWQ1ZGUxMzBkMA==")!
        XCTAssertEqual(RecipePlatform(url: ig), .instagram)
        XCTAssertEqual(RecipeLinks.instagramShortcode(ig), "DKw2J6TMZd7")
        XCTAssertEqual(RecipeLinks.canonical(ig).absoluteString, "https://www.instagram.com/p/DKw2J6TMZd7/",
                       "reel and post links to the same shortcode are one recipe")
        XCTAssertEqual(RecipeLinks.canonical(URL(string: "https://instagram.com/p/DKw2J6TMZd7")!), RecipeLinks.canonical(ig))

        let tt = URL(string: "https://www.tiktok.com/@shezcooks/video/7424055700164316449?is_from_webapp=1&sender_device=pc&_r=1")!
        XCTAssertEqual(RecipePlatform(url: tt), .tiktok)
        XCTAssertEqual(RecipeLinks.tiktokVideoID(tt), "7424055700164316449")
        XCTAssertEqual(RecipeLinks.canonical(tt).absoluteString, "https://www.tiktok.com/@shezcooks/video/7424055700164316449")
        XCTAssertEqual(RecipePlatform(url: URL(string: "https://vm.tiktok.com/ZMabc123/")!), .tiktok)
        XCTAssertNil(RecipeLinks.tiktokVideoID(URL(string: "https://vm.tiktok.com/ZMabc123/")!))

        let web = URL(string: "https://cooking.example.com/garlic-noodles?utm_source=ig&id=7#comments")!
        XCTAssertEqual(RecipePlatform(url: web), .web)
        XCTAssertEqual(RecipeLinks.canonical(web).absoluteString, "https://cooking.example.com/garlic-noodles?id=7")
    }

    func testRecipeLinksInCaptions() {
        let caption = "Full recipe at https://cookblog.example.com/noodles 🔗 merch: https://linktr.ee/me also https://www.tiktok.com/@x/video/1 and https://cookblog.example.com/noodles"
        XCTAssertEqual(RecipeLinks.recipePageCandidates(in: caption).map(\.absoluteString), ["https://cookblog.example.com/noodles"])
        XCTAssertEqual(RecipeInbox.firstLink(in: "Check this out! https://vm.tiktok.com/ZMabc123/ 😋")?.host, "vm.tiktok.com")
        XCTAssertNil(RecipeInbox.firstLink(in: "no links here"))
    }
}

// MARK: - Page parsers (fixtures mirror the real pages' structure, with made-up content)

final class RecipePageParserTests: XCTestCase {
    /// Mobile TikTok page: the post lives under webapp.reflow.video.detail (desktop uses webapp.video-detail).
    let tiktok = #"""
    <html><head><script id="api-domains">{}</script>
    <script id="__UNIVERSAL_DATA_FOR_REHYDRATION__" type="application/json">{"__DEFAULT_SCOPE__":{"webapp.app-context":{"language":"en"},"webapp.reflow.video.detail":{"itemInfo":{"itemStruct":{"id":"7400000000000000001","desc":"Garlic chili noodles 🍜 INGREDIENTS: 200 g noodles / 4 cloves garlic","author":{"uniqueId":"testcook","nickname":"Test Cook"},"video":{"duration":41,"cover":"https://p16.example.com/cover.jpg","originCover":"","playAddr":"https://v16.example.com/video/?mime_type=video_mp4","subtitleInfos":[{"LanguageCodeName":"spa-ES","Url":"https://v16.example.com/sub-es","Format":"webvtt","Source":"MT"},{"LanguageCodeName":"eng-US","Url":"https://v16.example.com/sub-en","Format":"webvtt","Source":"ASR"}]}}}}}}</script></head></html>
    """#

    func testTikTokPage() throws {
        let item = try XCTUnwrap(TikTokPage.parse(html: tiktok))
        XCTAssertEqual(item.caption, "Garlic chili noodles 🍜 INGREDIENTS: 200 g noodles / 4 cloves garlic")
        XCTAssertEqual(item.author, "testcook")
        XCTAssertEqual(item.coverURL?.absoluteString, "https://p16.example.com/cover.jpg", "empty originCover falls through to cover")
        XCTAssertEqual(item.videoURL?.host, "v16.example.com")
        XCTAssertEqual(item.subtitleURL?.absoluteString, "https://v16.example.com/sub-en", "English captions preferred")
        XCTAssertEqual(TikTokPage.parse(html: tiktok, preferredLanguage: "spa")?.subtitleURL?.absoluteString, "https://v16.example.com/sub-es")
        XCTAssertNil(TikTokPage.parse(html: "<html><body>Please log in</body></html>"))
    }

    func testTikTokPhotoPost() throws {
        let html = #"<script id="__UNIVERSAL_DATA_FOR_REHYDRATION__" type="application/json">{"__DEFAULT_SCOPE__":{"webapp.video-detail":{"itemInfo":{"itemStruct":{"desc":"Recipe cards ➡️","author":"cardcook","imagePost":{"images":[{"imageURL":{"urlList":["https://p16.example.com/1.jpg"]}},{"imageURL":{"urlList":["https://p16.example.com/2.jpg"]}}]}}}}}}</script>"#
        let item = try XCTUnwrap(TikTokPage.parse(html: html))
        XCTAssertEqual(item.author, "cardcook")
        XCTAssertEqual(item.slideURLs.count, 2)
        XCTAssertEqual(item.coverURL?.absoluteString, "https://p16.example.com/1.jpg")
        XCTAssertNil(item.videoURL)
    }

    /// Instagram's public embed: the post is a JSON string inside a JS call, so slashes arrive as \\\/ and emoji as \\ud83c.
    let instagram = #"""
    <html><body><div class="Embed"></div><script type="text/javascript">window.__additionalDataLoaded("extra",null);</script><script>requireLazy(["TimeSliceImpl"],function(t){(new s()).handle({"isSidecar":false,"contextJSON":"{\"context\":{\"type\":\"GraphVideo\",\"shortcode\":\"ABCDE12345\",\"copyright_blocked\":false},\"gql_data\":{\"shortcode_media\":{\"__typename\":\"GraphVideo\",\"id\":\"1\",\"shortcode\":\"ABCDE12345\",\"is_video\":true,\"display_url\":\"https:\\\/\\\/scontent.example.com\\\/v\\\/t51\\\/cover.jpg?stp=dst-jpg&_nc_cat=1\",\"video_url\":\"https:\\\/\\\/scontent.example.com\\\/o1\\\/v\\\/t2\\\/video.mp4?efg=abc&_nc_ht=x\",\"video_duration\":41.5,\"owner\":{\"id\":\"9\",\"username\":\"testcook\"},\"edge_media_to_caption\":{\"edges\":[{\"node\":{\"text\":\"Garlic chili noodles \\ud83c\\udf5c\\nIngredients:\\n- 200 g noodles\\n- 4 cloves garlic\\n- 2 tbsp chili oil\\nRecipe: boil, toss, eat!\"}}]}}}}","hostname":"www.instagram.com"});});</script></body></html>
    """#

    func testInstagramEmbed() throws {
        let item = try XCTUnwrap(InstagramEmbed.parse(html: instagram))
        XCTAssertEqual(item.author, "testcook")
        XCTAssertTrue(item.caption.hasPrefix("Garlic chili noodles 🍜\nIngredients:\n- 200 g noodles"), item.caption)
        XCTAssertEqual(item.coverURL?.absoluteString, "https://scontent.example.com/v/t51/cover.jpg?stp=dst-jpg&_nc_cat=1")
        XCTAssertEqual(item.videoURL?.absoluteString, "https://scontent.example.com/o1/v/t2/video.mp4?efg=abc&_nc_ht=x")
    }

    func testInstagramEmbedHTMLCaptionFallback() throws {
        let html = #"<div class="Caption"><a class="CaptionUsername" href="https://www.instagram.com/testcook/">testcook</a><br /><br />Lemon pasta 🍋<br />1 cup cream &amp; 2 lemons<br /><div class="CaptionComments"></div></div>"#
        let item = try XCTUnwrap(InstagramEmbed.parse(html: html))
        XCTAssertEqual(item.author, "testcook")
        XCTAssertEqual(item.caption, "Lemon pasta 🍋\n1 cup cream & 2 lemons")
    }

    func testMetaTagsAndInstagramDescription() {
        let html = #"<meta property="og:title" content="Test Cook on Instagram: &quot;Lemon pasta&quot;" /><meta name="description" content="5M likes, 51K comments - testcook on March 4, 2025: &quot;Lemon pasta with 2 lemons.&quot;. " /><meta property="og:image" content="https://x.example.com/a.jpg?a=1&amp;b=2">"#
        let meta = WebPage.meta(html: html)
        XCTAssertEqual(meta["og:title"], "Test Cook on Instagram: \"Lemon pasta\"")
        XCTAssertEqual(meta["og:image"], "https://x.example.com/a.jpg?a=1&b=2")
        XCTAssertEqual(WebPage.instagramCaption(fromDescription: meta["description"]!), "Lemon pasta with 2 lemons")
    }

    func testRecipeJSONLDWithGraphAndSections() throws {
        let html = #"""
        <script type="application/ld+json">{"@context":"https://schema.org","@graph":[{"@type":"WebPage","name":"x"},{"@type":["Recipe","NewsArticle"],"name":"Garlic &amp; Chili Noodles","recipeYield":["2","2 bowls"],"recipeIngredient":["200 g noodles","4 cloves garlic"],"recipeInstructions":[{"@type":"HowToSection","name":"Sauce","itemListElement":[{"@type":"HowToStep","text":"Fry the garlic."}]},{"@type":"HowToStep","text":"Toss with <b>noodles</b>."}]}]}</script>
        """#
        let text = try XCTUnwrap(RecipeJSONLD.text(html: html))
        XCTAssertEqual(text, "Name: Garlic & Chili Noodles\nYield: 2 / 2 bowls\nIngredients:\n- 200 g noodles\n- 4 cloves garlic\nSteps:\n1. Fry the garlic.\n2. Toss with noodles.")
        XCTAssertNil(RecipeJSONLD.text(html: #"<script type="application/ld+json">{"@type":"Article"}</script>"#))
    }

    func testWebVTT() {
        let vtt = "WEBVTT\n\nNOTE made by ASR\nignore me\n\n1\n00:00:00.160 --> 00:00:03.480\nStart by cooking your onions\n\n2\n00:00:03.481 --> 00:00:06.521\n<c>for 5 minutes.</c>\n\n00:00:06.522 --> 00:00:07.000\nfor 5 minutes.\n"
        XCTAssertEqual(WebVTT.text(vtt), "Start by cooking your onions for 5 minutes.")
    }

    func testCaptionCheckDecidesWhetherToWatch() {
        let full = """
        INGREDIENTS: 1tbsp oil 1 onion 6-7 cloves garlic 2tbsp tomato paste 450ml double cream 1tsp black pepper
        METHOD: 1. Cook the onion. 2. Add garlic. 3. Add cream.
        """
        XCTAssertTrue(CaptionCheck.isComplete(caption: full, transcript: ""))
        XCTAssertFalse(CaptionCheck.isComplete(caption: "Best pasta ever 🍝 recipe in bio! #pasta #fyp", transcript: ""))
        let listOnly = "200 g pasta, 2 tbsp butter, 3 cloves garlic, 50 g parmesan"
        XCTAssertFalse(CaptionCheck.isComplete(caption: listOnly, transcript: ""), "amounts but no steps: watch the video")
        XCTAssertTrue(CaptionCheck.isComplete(caption: listOnly, transcript: String(repeating: "then stir it all together ", count: 10)),
                      "TikTok's spoken captions supply the steps")
    }
}

// MARK: - Video text, evidence, recipe → meal

final class RecipeAssemblyTests: XCTestCase {
    func testOnScreenTextMerging() {
        let frames = [["@testcook", "TikTok", "2 cups"], ["2 cups rice", "TikTok"], ["2 cups rice", "1 tbsp soy sauce"],
                      ["1 TBSP soy sauce!", "Follow"], ["Salt"], ["Salted butter"], ["Bake at 400°F"]]
        XCTAssertEqual(VideoReader.mergeLines(frames), "2 cups rice\n1 tbsp soy sauce\nSalt\nSalted butter\nBake at 400°F")
    }

    func testFrameSampling() {
        XCTAssertEqual(VideoReader.sampleTimes(duration: 4).count, 6, "short clips still get 6 frames")
        XCTAssertEqual(VideoReader.sampleTimes(duration: 60).count, 30)
        XCTAssertEqual(VideoReader.sampleTimes(duration: 600).count, 36, "capped")
        XCTAssertTrue(VideoReader.sampleTimes(duration: 60).allSatisfy { $0 > 0 && $0 < 60 })
        XCTAssertEqual(VideoReader.pick(Array(0..<30), count: 6), [2, 7, 12, 17, 22, 27])
        XCTAssertEqual(VideoReader.pick([1, 2], count: 6), [1, 2])
    }

    func testEvidencePrompt() {
        var ev = RecipeEvidence(source: "TikTok post by @testcook", caption: "Noodles! 200 g noodles", transcript: "Boil the noodles.")
        XCTAssertTrue(ev.prompt.contains("Source: TikTok post by @testcook\n\nCaption:\nNoodles! 200 g noodles\n\nSpoken in the video:\nBoil the noodles."))
        XCTAssertFalse(ev.prompt.contains("Text shown on screen"), "empty sections are left out")
        XCTAssertFalse(ev.isUsable, "a few words aren't enough to try")
        ev.caption += String(repeating: " and garlic", count: 5)
        XCTAssertTrue(ev.isUsable)
        XCTAssertTrue(RecipeEvidence(images: [UIImage()]).isUsable, "frames alone are worth a try")
    }

    func testSavedRecipeFactory() throws {
        let json = #"{"is_recipe":true,"name":" Garlic Eggs ","servings":40,"servings_stated":false,"notes":"Oil amount guessed.","steps":["Fry the eggs.","Add garlic."],"ingredients":[{"name":"eggs","amount":"2 large","amount_stated":true,"key":"egg","kcal":999,"protein_g":0,"fiber_g":0,"sugar_g":0,"sodium_mg":0,"potassium_mg":0},{"name":"chili crisp","amount":"1 tbsp","amount_stated":true,"key":"chili crisp","kcal":90,"protein_g":1,"fiber_g":0,"sugar_g":0,"sodium_mg":200,"potassium_mg":10},{"name":"olive oil","amount":"1 tbsp","amount_stated":false,"key":"olive oil","kcal":119,"protein_g":0,"fiber_g":0,"sugar_g":0,"sodium_mg":0,"potassium_mg":0}]}"#
        let recipe = try JSONDecoder().decode(AIRecipe.self, from: Data(json.utf8))
        let meal = SavedRecipeFactory.make(from: recipe)
        XCTAssertEqual(meal.name, "Garlic Eggs")
        XCTAssertEqual(meal.servings, 24, "clamped")
        XCTAssertTrue(meal.servingsGuessed)
        XCTAssertEqual(meal.recipeNotes, "Oil amount guessed.")
        XCTAssertEqual(meal.steps, "1. Fry the eggs.\n2. Add garlic.")
        XCTAssertEqual(meal.stepList, ["Fry the eggs.", "Add garlic."])
        let ings = meal.ingredients
        XCTAssertEqual(ings[0].nutrients.kcal, 143, accuracy: 1, "stated amounts of table foods use USDA values")
        XCTAssertFalse(ings[0].isEstimate)
        XCTAssertNil(ings[0].amountGuessed)
        XCTAssertEqual(ings[1].nutrients.kcal, 90)
        XCTAssertTrue(ings[1].isEstimate)
        XCTAssertNil(ings[1].amountGuessed)
        XCTAssertEqual(ings[2].amountGuessed, true, "a guessed amount is flagged even for a table food")
        XCTAssertEqual(meal.origin, "Saved recipe")
    }

    func testStepListReadsPlainOrNumberedSteps() {
        let m = Meal(name: "x", steps: "1. Boil.\n\n2) Drain.\nServe hot")
        XCTAssertEqual(m.stepList, ["Boil.", "Drain.", "Serve hot"])
    }

    func testIngredientsSavedBeforeGuessFlagStillLoad() throws {
        let old = #"[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Egg","amount":"2 large","nutrients":{"kcal":143},"isEstimate":false}]"#
        let ings = try JSONDecoder().decode([Ingredient].self, from: Data(old.utf8))
        XCTAssertEqual(ings.count, 1)
        XCTAssertNil(ings[0].amountGuessed)
    }

    func testRecipeSchemaIsStrict() {
        func check(_ node: Any, path: String) {
            guard let obj = node as? [String: Any] else { return }
            if obj["type"] as? String == "object" {
                let props = obj["properties"] as? [String: Any] ?? [:]
                XCTAssertEqual(obj["additionalProperties"] as? Bool, false, path)
                XCTAssertEqual(Set(obj["required"] as? [String] ?? []), Set(props.keys), path)
                for (k, v) in props { check(v, path: path + "." + k) }
            }
            if let items = obj["items"] { check(items, path: path + "[]") }
        }
        check(Schemas.recipe, path: "recipe")
        let low = AIService.image(UIGraphicsImageRenderer(size: CGSize(width: 2000, height: 1000)).image { _ in }, maxSide: 768, detail: "low")
        XCTAssertEqual(low["detail"] as? String, "low")
    }
}

// MARK: - Queue and share inbox

@MainActor
final class RecipeQueueTests: XCTestCase {
    private func context() throws -> ModelContext {
        let schema = Schema([Meal.self, RecipeImport.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        return ModelContext(container)
    }

    func testInboxRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try RecipeInbox.add(.init(link: "https://vm.tiktok.com/a/", date: Date(timeIntervalSince1970: 2)), in: dir)
        try RecipeInbox.add(.init(text: "older", date: Date(timeIntervalSince1970: 1)), in: dir)
        let items = RecipeInbox.takeAll(in: dir)
        XCTAssertEqual(items.map(\.text), ["older", ""])
        XCTAssertTrue(RecipeInbox.takeAll(in: dir).isEmpty, "taking empties the inbox")
    }

    func testSameLinkIsNotSavedTwice() throws {
        let ctx = try context()
        let importer = RecipeImporter()
        var messages: [String] = []
        importer.onMessage = { messages.append($0) }

        let meal = Meal(name: "Creamy Garlic Pasta")
        meal.sourceURL = "https://www.instagram.com/p/DKw2J6TMZd7/"
        ctx.insert(meal)
        XCTAssertNil(importer.enqueue(link: "https://www.instagram.com/reel/DKw2J6TMZd7/?igsh=abc", context: ctx))
        XCTAssertEqual(messages.last, "Already saved: Creamy Garlic Pasta")

        let job = try XCTUnwrap(importer.enqueue(link: "Look https://www.tiktok.com/@a/video/123?_r=1 yum", context: ctx))
        XCTAssertEqual(job.link, "https://www.tiktok.com/@a/video/123?_r=1")
        XCTAssertEqual(job.sourceLabel, "TikTok")
        XCTAssertNil(importer.enqueue(link: "https://www.tiktok.com/@a/video/123", context: ctx))
        XCTAssertEqual(messages.last, "Already reading that one")

        let text = try XCTUnwrap(importer.enqueue(link: "2 eggs, 1 tbsp butter: whisk and scramble", context: ctx))
        XCTAssertEqual(text.link, "")
        XCTAssertEqual(text.note, "2 eggs, 1 tbsp butter: whisk and scramble", "text without a link becomes the note")
        XCTAssertEqual(text.sourceLabel, "Recipe text")
    }
}

// MARK: - Live (network; skipped unless enabled)
//
//   TEST_RUNNER_LIVE_FETCH=1 xcodebuild … test -only-testing:MiseTests/LiveRecipeTests       (pages only, free)
//   + TEST_RUNNER_OPENAI_API_KEY=sk-…                                                        (AI, ~$0.01 total)
// These read public posts, so they also catch TikTok or Instagram changing their pages.

@MainActor
final class LiveRecipeTests: XCTestCase {
    static let tiktokRecipe = URL(string: "https://www.tiktok.com/@shezcooks/video/7424055700164316449")!
    static let instagramReel = URL(string: "https://www.instagram.com/reel/DKw2J6TMZd7/")!

    private func requireFetch() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["LIVE_FETCH"] == nil, "LIVE_FETCH not set")
    }

    private func ai() throws -> AIService {
        let key = ProcessInfo.processInfo.environment["OPENAI_API_KEY"] ?? ""
        try XCTSkipIf(key.isEmpty, "OPENAI_API_KEY not set")
        return AIService(apiKey: key, model: .luna)
    }

    func testTikTokPostWithSpokenCaptions() async throws {
        try requireFetch()
        let post = try await PostFetcher().fetch(Self.tiktokRecipe)
        XCTAssertEqual(post.platform, .tiktok)
        XCTAssertEqual(post.author, "shezcooks")
        XCTAssertEqual(post.url.absoluteString, Self.tiktokRecipe.absoluteString)
        XCTAssertTrue(post.caption.localizedCaseInsensitiveContains("garlic"), post.caption)
        XCTAssertTrue(post.transcript.localizedCaseInsensitiveContains("onion"), "TikTok's speech captions: \(post.transcript)")
        XCTAssertNotNil(post.coverURL)
        let video = try XCTUnwrap(post.videoURL)
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp4")
        try await PostFetcher().download(video, to: dest, referer: post.url)
        defer { try? FileManager.default.removeItem(at: dest) }
        let duration = try await AVURLAsset(url: dest).load(.duration).seconds
        XCTAssertGreaterThan(duration, 10, "the video file plays (cookies from the page fetch were kept)")
    }

    func testInstagramEmbedCaptionAndVideo() async throws {
        try requireFetch()
        let post = try await PostFetcher().fetch(Self.instagramReel)
        XCTAssertEqual(post.platform, .instagram)
        XCTAssertEqual(post.author, "leomessi")
        XCTAssertEqual(post.url.absoluteString, "https://www.instagram.com/p/DKw2J6TMZd7/")
        XCTAssertTrue(post.caption.contains("\n"), "the embed keeps the full caption with line breaks")
        let video = try XCTUnwrap(post.videoURL)
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp4")
        try await PostFetcher().download(video, to: dest, referer: post.url)
        defer { try? FileManager.default.removeItem(at: dest) }
        let duration = try await AVURLAsset(url: dest).load(.duration).seconds
        XCTAssertGreaterThan(duration, 10)
    }

    /// The whole pipeline from a shared TikTok link to a recipe.
    func testImportTikTokRecipe() async throws {
        try requireFetch()
        let service = try ai()
        let meal = try await RecipeImporter().read(RecipeImport(link: Self.tiktokRecipe.absoluteString), ai: service)
        let names = meal.ingredients.map { $0.name.lowercased() }
        XCTAssertTrue(names.contains { $0.contains("garlic") }, "\(names)")
        XCTAssertTrue(names.contains { $0.contains("cream") }, "\(names)")
        XCTAssertGreaterThanOrEqual(meal.ingredients.count, 8, "\(names)")
        XCTAssertGreaterThanOrEqual(meal.stepList.count, 4, meal.steps)
        XCTAssertEqual(meal.sourceURL, Self.tiktokRecipe.absoluteString)
        XCTAssertEqual(meal.sourceAuthor, "shezcooks")
        XCTAssertNotNil(meal.thumbnail)
        XCTAssertGreaterThan(meal.perServing.kcal, 200)
    }

    /// A silent video whose recipe is only on screen: on-device OCR + frames do the work.
    func testRecipeShownOnlyOnScreen() async throws {
        let service = try ai()
        let cards = [["MISO BUTTER SALMON"], ["2 salmon fillets", "1 tbsp white miso"], ["2 tbsp butter, softened", "1 tsp honey"],
                     ["Mix miso, butter + honey"], ["Spread on salmon", "Bake 12 min at 400°F"], ["Serves 2"]]
        let video = try makeVideo(cards: cards)
        defer { try? FileManager.default.removeItem(at: video) }
        let target = RecipeInbox.newVideo(ext: "mp4")
        try FileManager.default.copyItem(at: video, to: target.url)
        defer { RecipeInbox.removeVideo(target.name) }

        VideoReader.useOnDeviceSpeech = false
        let meal = try await RecipeImporter().read(RecipeImport(videoFile: target.name), ai: service)
        let names = meal.ingredients.map { $0.name.lowercased() }
        XCTAssertTrue(names.contains { $0.contains("salmon") }, "\(names)")
        XCTAssertTrue(names.contains { $0.contains("miso") }, "\(names)")
        XCTAssertEqual(meal.servings, 2)
        XCTAssertFalse(meal.servingsGuessed)
        XCTAssertTrue(meal.steps.contains("400"), meal.steps)
        XCTAssertTrue(meal.sourceURL.hasPrefix("video:"))
    }

    /// Speech fallback: OpenAI transcription of a spoken recipe when on-device recognition isn't used.
    func testTranscriptionFallback() async throws {
        let service = try ai()
        let audio = try await speak("Add two tablespoons of olive oil to a hot pan, then three cloves of minced garlic.")
        defer { try? FileManager.default.removeItem(at: audio) }
        VideoReader.useOnDeviceSpeech = false
        let text = await VideoReader.transcript(of: AVURLAsset(url: audio), ai: service)
        XCTAssertTrue(text.localizedCaseInsensitiveContains("garlic"), text)
        XCTAssertTrue(text.localizedCaseInsensitiveContains("olive oil"), text)
    }

    // MARK: Helpers

    /// A 720×1280 H.264 video showing each card for 2 seconds.
    private func makeVideo(cards: [[String]]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp4")
        let size = CGSize(width: 720, height: 1280)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height,
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        var frame: Int64 = 0
        for card in cards {
            let image = UIGraphicsImageRenderer(size: size, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }()).image { ctx in
                UIColor(white: 0.15, alpha: 1).setFill(); ctx.fill(CGRect(origin: .zero, size: size))
                let font = UIFont.systemFont(ofSize: 54, weight: .heavy)
                for (i, line) in card.enumerated() {
                    (line as NSString).draw(at: CGPoint(x: 50, y: 520 + CGFloat(i) * 90), withAttributes: [.font: font, .foregroundColor: UIColor.white])
                }
            }
            for _ in 0..<2 {   // 1 fps, 2 s per card
                while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.01) }
                var buffer: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
                let pb = try XCTUnwrap(buffer)
                CVPixelBufferLockBaseAddress(pb, [])
                let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                    bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)!
                ctx.draw(image.cgImage!, in: CGRect(origin: .zero, size: size))
                CVPixelBufferUnlockBaseAddress(pb, [])
                adaptor.append(pb, withPresentationTime: CMTime(value: frame, timescale: 1))
                frame += 1
            }
        }
        input.markAsFinished()
        let done = expectation(description: "written")
        writer.finishWriting { done.fulfill() }
        wait(for: [done], timeout: 30)
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
        return url
    }

    private let synth = AVSpeechSynthesizer()

    /// Spoken audio rendered on the simulator with the system voice.
    private func speak(_ text: String) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).caf")
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        var file: AVAudioFile?
        var frames: AVAudioFrameCount = 0
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            var finished = false
            synth.write(utterance) { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
                    if !finished { finished = true; c.resume() }
                    return
                }
                if file == nil { file = try? AVAudioFile(forWriting: url, settings: pcm.format.settings) }
                try? file?.write(from: pcm)
                frames += pcm.frameLength
            }
        }
        file = nil
        try XCTSkipIf(frames == 0, "No speech voice on this simulator")
        return url
    }
}

// MARK: - Ranking saved recipes by what's in Food

@MainActor
final class RecipeRankerTests: XCTestCase {
    private var context: ModelContext!

    override func setUp() async throws {
        let container = try ModelContainer(for: Meal.self, FridgeItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        context = ModelContext(container)
    }

    private func recipe(_ name: String, _ ingredients: [String]) -> Meal {
        let m = Meal(name: name, ingredients: ingredients.map { Ingredient(name: $0, amount: "1", nutrients: .zero) })
        m.sourceURL = "https://example.com/\(name)"
        context.insert(m)
        return m
    }

    private func kitchen(_ names: [String]) -> [FridgeItem] {
        names.map { n in
            let item = FridgeItem(name: n, shelfDays: 30)
            context.insert(item)
            return item
        }
    }

    func testMatchingIsStricterThanOneSharedWord() {
        let items = kitchen(["Chicken breast", "Extra virgin olive oil", "Fage 0% Greek Yogurt", "Heavy cream", "Green onions", "Garlic powder"])
        XCTAssertNil(MatchIndex().match("chicken broth", in: items)?.item, "broth isn't the breast you have")
        XCTAssertNil(MatchIndex().match("chicken thighs", in: items)?.item)
        XCTAssertEqual(MatchIndex().match("Boneless skinless chicken breasts", in: items)?.item.name, "Chicken breast")
        XCTAssertEqual(MatchIndex().match("olive oil", in: items)?.item.name, "Extra virgin olive oil")
        XCTAssertEqual(MatchIndex().match("oil", in: items)?.item.name, "Extra virgin olive oil", "any oil will do for 'oil'")
        XCTAssertNil(MatchIndex().match("sesame oil", in: items)?.item)
        XCTAssertEqual(MatchIndex().match("Greek yogurt", in: items)?.item.name, "Fage 0% Greek Yogurt")
        XCTAssertEqual(MatchIndex().match("Double cream", in: items)?.item.name, "Heavy cream", "UK and US names")
        XCTAssertEqual(MatchIndex().match("spring onions", in: items)?.item.name, "Green onions")
        XCTAssertNil(MatchIndex().match("garlic cloves", in: items)?.item, "garlic powder isn't fresh cloves")
    }

    func testStaplesDontCountAndUsedUpItemsArentOnHand() {
        let items = kitchen(["Pasta", "Butter"])
        items[1].setLevel(0)
        let m = recipe("Butter pasta", ["Pasta", "Butter", "Salt", "Black pepper", "Reserved pasta water", "Bell pepper"])
        let r = RecipeRanker.rank([m], kitchen: items)[0]
        XCTAssertEqual(r.have, ["Pasta"])
        XCTAssertEqual(r.missing, ["Butter", "Bell pepper"], "bell pepper isn't a staple; used-up butter isn't on hand")
        XCTAssertEqual(r.total, 3)
    }

    func testOrderMostOnHandThenFewestToBuyThenAging() {
        let items = kitchen(["Eggs", "Spinach", "Olive oil", "Salmon fillet", "Rice"])
        items[1].shelfDays = 1   // spinach: eat soon
        items[3].shelfDays = 1   // salmon: eat soon
        let all = recipe("Spinach eggs", ["eggs", "spinach", "olive oil"])            // 3/3
        let most = recipe("Salmon rice bowl", ["salmon", "rice", "soy sauce", "scallion"]) // 2/4, uses aging salmon
        let half = recipe("Egg fried rice", ["eggs", "rice", "soy sauce", "peas"])      // 2/4, nothing aging
        let few = recipe("Tiramisu", ["mascarpone", "ladyfingers", "espresso", "eggs"])  // 1/4
        let bigger = recipe("Spinach omelette", ["eggs", "spinach", "feta", "olive oil", "salt", "dill"]) // 3/5, aging
        let order = RecipeRanker.rank([few, half, most, all, bigger], kitchen: items).map(\.meal.name)
        XCTAssertEqual(order, ["Spinach eggs", "Spinach omelette", "Salmon rice bowl", "Egg fried rice", "Tiramisu"],
                       "same share and missing count: the one using up aging food first, even against alphabetical order")
        let ranked = RecipeRanker.rank([bigger], kitchen: items)[0]
        XCTAssertEqual(ranked.aging, 1)
        XCTAssertEqual(ranked.missing, ["feta", "dill"])
    }
}
