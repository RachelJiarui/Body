import Foundation

// Reads a recipe post from its link, without logins or paid APIs:
// - TikTok: the video page's embedded JSON has the full caption, the cover, the video file and TikTok's own
//   speech-to-text captions (WebVTT), so the spoken recipe comes for free.
// - Instagram: the public embed page (/embed/captioned/) has the full caption, cover and video file.
// - Anything else: Open Graph tags plus schema.org Recipe JSON-LD, which most recipe sites publish.
// Links to recipe sites inside a caption are followed for their JSON-LD too.

enum RecipePlatform: String, Codable {
    case tiktok, instagram, web

    init(url: URL) {
        let host = url.host?.lowercased() ?? ""
        if host == "tiktok.com" || host.hasSuffix(".tiktok.com") { self = .tiktok }
        else if host == "instagram.com" || host.hasSuffix(".instagram.com") || host == "instagr.am" { self = .instagram }
        else { self = .web }
    }

    var label: String {
        switch self {
        case .tiktok: "TikTok"
        case .instagram: "Instagram"
        case .web: "the web"
        }
    }
}

/// Everything that can be read about a post without watching it.
struct PostInfo: Equatable {
    var platform: RecipePlatform
    var url: URL
    var author = ""
    var title = ""
    var caption = ""
    /// Speech in the video, when the platform publishes captions (TikTok).
    var transcript = ""
    var coverURL: URL?
    var videoURL: URL?
    /// Photo-carousel slides (recipe cards are often images).
    var slideURLs: [URL] = []
    /// schema.org Recipe found on the page itself (recipe websites).
    var recipePage = ""
}

enum RecipeLinks {
    static func urls(in text: String) -> [URL] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
            guard let url = m.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
            return url
        }
    }

    /// Instagram post kind ("p", "reel", "tv") and shortcode.
    static func instagramShortcode(_ url: URL) -> String? {
        let parts = url.pathComponents.filter { $0 != "/" }
        guard let i = parts.firstIndex(where: { ["p", "reel", "reels", "tv"].contains($0.lowercased()) }), i + 1 < parts.count else { return nil }
        let code = parts[i + 1]
        return code.range(of: #"^[A-Za-z0-9_-]{5,}$"#, options: .regularExpression) != nil ? code : nil
    }

    static func tiktokVideoID(_ url: URL) -> String? {
        let parts = url.pathComponents.filter { $0 != "/" }
        guard let i = parts.firstIndex(where: { $0 == "video" || $0 == "photo" }), i + 1 < parts.count else { return nil }
        let id = parts[i + 1]
        return id.allSatisfy(\.isNumber) ? id : nil
    }

    /// Stable form used to spot the same post saved twice: no tracking parameters, no fragments.
    static func canonical(_ url: URL) -> URL {
        switch RecipePlatform(url: url) {
        case .instagram:
            if let code = instagramShortcode(url) { return URL(string: "https://www.instagram.com/p/\(code)/")! }
        case .tiktok:
            if let id = tiktokVideoID(url) {
                let user = url.pathComponents.first { $0.hasPrefix("@") }
                return URL(string: "https://www.tiktok.com/\(user.map { "\($0)/" } ?? "")video/\(id)")!
            }
        case .web:
            break
        }
        guard var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        c.fragment = nil
        c.queryItems = c.queryItems?.filter { item in
            let k = item.name.lowercased()
            return !(k.hasPrefix("utm_") || ["igsh", "igshid", "fbclid", "gclid", "si", "_r", "_t", "is_from_webapp", "sender_device"].contains(k))
        }
        if c.queryItems?.isEmpty == true { c.queryItems = nil }
        return c.url ?? url
    }

    /// Links in a caption that might be a recipe page (not social sites or link-in-bio pages).
    static func recipePageCandidates(in caption: String) -> [URL] {
        let skip = ["tiktok.com", "instagram.com", "instagr.am", "youtube.com", "youtu.be", "facebook.com", "linktr.ee",
                    "amazon.com", "amzn.to", "liketk.it", "shopmy.us", "beacons.ai", "stan.store", "x.com", "twitter.com"]
        var seen = Set<String>()
        return urls(in: caption).filter { url in
            let host = url.host?.lowercased() ?? ""
            guard !skip.contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { return false }
            return seen.insert(url.absoluteString).inserted
        }
    }
}

// MARK: - Parsers (pure, unit-tested against real page fixtures)

enum TikTokPage {
    struct Item: Equatable {
        var caption = "", author = ""
        var coverURL: URL?, videoURL: URL?, subtitleURL: URL?
        var slideURLs: [URL] = []
    }

    /// Finds the post in the page's embedded JSON. Searched recursively so layout changes (desktop
    /// `webapp.video-detail`, mobile `webapp.reflow.video.detail`, older `SIGI_STATE`) don't matter.
    static func parse(html: String, preferredLanguage: String = "eng") -> Item? {
        for json in HTML.jsonScripts(html) {
            guard let root = try? JSONSerialization.jsonObject(with: Data(json.utf8)),
                  let item = JSONWalk.first(in: root, where: { d in
                      d["desc"] is String && d["author"] != nil && (d["video"] is [String: Any] || d["imagePost"] is [String: Any])
                  }) else { continue }
            var out = Item()
            out.caption = (item["desc"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if let a = item["author"] as? [String: Any] { out.author = a["uniqueId"] as? String ?? "" }
            else if let a = item["author"] as? String { out.author = a }
            if let v = item["video"] as? [String: Any] {
                out.coverURL = [v["originCover"], v["cover"], v["dynamicCover"]].lazy.compactMap { URL.from($0) }.first
                out.videoURL = [v["playAddr"], v["downloadAddr"]].lazy.compactMap { URL.from($0) }.first
                out.subtitleURL = subtitle(v, item: item, preferred: preferredLanguage)
            }
            if let post = item["imagePost"] as? [String: Any] {
                let images = post["images"] as? [[String: Any]] ?? []
                out.slideURLs = images.prefix(12).compactMap { img in
                    ((img["imageURL"] as? [String: Any])?["urlList"] as? [Any])?.lazy.compactMap { URL.from($0) }.first
                }
                if out.coverURL == nil { out.coverURL = out.slideURLs.first }
            }
            return out
        }
        return nil
    }

    private static func subtitle(_ video: [String: Any], item: [String: Any], preferred: String) -> URL? {
        var options: [(lang: String, url: URL)] = []
        for s in video["subtitleInfos"] as? [[String: Any]] ?? [] {
            if let url = URL.from(s["Url"]), (s["Format"] as? String ?? "webvtt").lowercased().contains("vtt") {
                options.append(((s["LanguageCodeName"] as? String ?? "").lowercased(), url))
            }
        }
        let cla = (video["claInfo"] ?? item["claInfo"]) as? [String: Any]
        for c in cla?["captionInfos"] as? [[String: Any]] ?? [] {
            if let url = URL.from(c["url"]) { options.append(((c["language"] as? String ?? "").lowercased(), url)) }
        }
        return (options.first { $0.lang.hasPrefix(preferred) } ?? options.first)?.url
    }
}

enum InstagramEmbed {
    struct Item: Equatable {
        var caption = "", author = ""
        var coverURL: URL?, videoURL: URL?
        var slideURLs: [URL] = []
    }

    static func parse(html: String) -> Item? {
        if let media = contextMedia(html) {
            var out = Item()
            let edges = (media["edge_media_to_caption"] as? [String: Any])?["edges"] as? [[String: Any]] ?? []
            out.caption = ((edges.first?["node"] as? [String: Any])?["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            out.author = (media["owner"] as? [String: Any])?["username"] as? String ?? ""
            out.coverURL = URL.from(media["display_url"])
            out.videoURL = URL.from(media["video_url"])
            let children = ((media["edge_sidecar_to_children"] as? [String: Any])?["edges"] as? [[String: Any]] ?? []).compactMap { $0["node"] as? [String: Any] }
            if out.videoURL == nil { out.videoURL = children.lazy.compactMap { URL.from($0["video_url"]) }.first }
            out.slideURLs = children.filter { ($0["is_video"] as? Bool) != true }.prefix(12).compactMap { URL.from($0["display_url"]) }
            if !out.caption.isEmpty || out.videoURL != nil { return out }
        }
        // Older layout: caption only, as HTML.
        guard let block = HTML.firstMatch(#"<div class="Caption">(.*?)<div class="CaptionComments">"#, in: html) else { return nil }
        let author = HTML.firstMatch(#"<a class="CaptionUsername"[^>]*>(.*?)</a>"#, in: block).map(HTML.text) ?? ""
        let body = block.replacingOccurrences(of: #"<a class="CaptionUsername"[^>]*>.*?</a>"#, with: "", options: .regularExpression)
        let caption = HTML.text(body)
        guard !caption.isEmpty else { return nil }
        return Item(caption: caption, author: author)
    }

    /// The embed page carries the post as a JSON string in `"contextJSON":"…"`; decode the string, then its JSON.
    private static func contextMedia(_ html: String) -> [String: Any]? {
        guard let start = html.range(of: #""contextJSON":""#) else { return nil }
        var i = start.upperBound
        var escaped = false
        while i < html.endIndex {
            let ch = html[i]
            if escaped { escaped = false } else if ch == "\\" { escaped = true } else if ch == "\"" { break }
            i = html.index(after: i)
        }
        guard i < html.endIndex else { return nil }
        let literal = "\"" + html[start.upperBound..<i] + "\""
        guard let inner = try? JSONSerialization.jsonObject(with: Data(literal.utf8), options: .fragmentsAllowed) as? String,
              let root = try? JSONSerialization.jsonObject(with: Data(inner.utf8)) as? [String: Any] else { return nil }
        return (root["gql_data"] as? [String: Any])?["shortcode_media"] as? [String: Any]
    }
}

enum WebPage {
    /// Open Graph / Twitter / description meta tags, keyed by property or name.
    static func meta(html: String) -> [String: String] {
        var out: [String: String] = [:]
        for tag in HTML.allMatches(#"<meta\s[^>]*>"#, in: html, group: 0) {
            guard let key = HTML.attribute("property", in: tag) ?? HTML.attribute("name", in: tag),
                  let value = HTML.attribute("content", in: tag) else { continue }
            let k = key.lowercased()
            if out[k] == nil { out[k] = HTML.decodeEntities(value) }
        }
        return out
    }

    /// Instagram's description meta reads `5M likes, 51K comments - user on March 4, 2025: "caption".`
    static func instagramCaption(fromDescription d: String) -> String {
        guard let colon = d.range(of: ": \""), d.hasSuffix("\".") || d.hasSuffix("\". ") || d.hasSuffix("\"") else { return d }
        var body = String(d[colon.upperBound...]).trimmingCharacters(in: .whitespaces)
        while body.hasSuffix(".") || body.hasSuffix("\"") { body.removeLast() }
        return body
    }
}

/// schema.org Recipe → plain text for the model.
enum RecipeJSONLD {
    static func text(html: String) -> String? {
        for block in HTML.allMatches(#"<script[^>]*type=["']application/ld\+json["'][^>]*>(.*?)</script>"#, in: html) {
            guard let root = try? JSONSerialization.jsonObject(with: Data(block.utf8), options: .fragmentsAllowed),
                  let recipe = JSONWalk.first(in: root, where: isRecipe) else { continue }
            return format(recipe)
        }
        return nil
    }

    private static func isRecipe(_ d: [String: Any]) -> Bool {
        if let t = d["@type"] as? String { return t == "Recipe" }
        if let t = d["@type"] as? [String] { return t.contains("Recipe") }
        return false
    }

    static func format(_ r: [String: Any]) -> String {
        var lines: [String] = []
        if let name = r["name"] as? String { lines.append("Name: \(HTML.decodeEntities(name))") }
        let yield: String? = {
            switch r["recipeYield"] {
            case let s as String: s
            case let n as NSNumber: n.stringValue
            case let a as [Any]: a.map { "\($0)" }.joined(separator: " / ")
            default: nil
            }
        }()
        if let yield { lines.append("Yield: \(yield)") }
        let ingredients = (r["recipeIngredient"] ?? r["ingredients"]) as? [String] ?? []
        if !ingredients.isEmpty {
            lines.append("Ingredients:")
            lines += ingredients.map { "- " + HTML.decodeEntities($0).trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        let steps = instructions(r["recipeInstructions"])
        if !steps.isEmpty {
            lines.append("Steps:")
            lines += steps.enumerated().map { "\($0.offset + 1). \($0.element)" }
        }
        return lines.joined(separator: "\n")
    }

    private static func instructions(_ node: Any?) -> [String] {
        switch node {
        case let s as String:
            return HTML.text(s).split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        case let list as [Any]:
            return list.flatMap { instructions($0) }
        case let d as [String: Any]:
            if let items = d["itemListElement"] { return instructions(items) }
            if let text = (d["text"] ?? d["name"]) as? String { return [HTML.text(text)].filter { !$0.isEmpty } }
            return []
        default:
            return []
        }
    }
}

enum WebVTT {
    /// Spoken text only: no header, cue ids, timings, notes, styling tags, or back-to-back repeats.
    static func text(_ vtt: String) -> String {
        var out: [String] = []
        var skippingBlock = false
        for raw in vtt.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { skippingBlock = false; continue }
            if skippingBlock { continue }
            if line.hasPrefix("WEBVTT") || line.contains("-->") || line.allSatisfy(\.isNumber) { continue }
            if line.hasPrefix("NOTE") || line.hasPrefix("STYLE") || line.hasPrefix("REGION") { skippingBlock = true; continue }
            let clean = HTML.decodeEntities(line.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression))
                .trimmingCharacters(in: .whitespaces)
            if !clean.isEmpty && clean != out.last { out.append(clean) }
        }
        return out.joined(separator: " ")
    }
}

/// Decides whether the caption already holds a whole recipe, so the video needn't be downloaded.
enum CaptionCheck {
    private static let quantity = try! NSRegularExpression(
        pattern: #"(\d+(\s*[./-]\s*\d+)?|[½¼¾⅓⅔⅛])\s*(g|kg|ml|l|oz|lbs?|cups?|c\.|tbsps?|tsps?|tablespoons?|teaspoons?|cloves?|pounds?|ounces?|grams?|pinch(es)?|cans?|large|medium|small|slices?|sticks?|bunch(es)?|eggs?)\b"#,
        options: [.caseInsensitive])
    private static let numberedLine = try! NSRegularExpression(pattern: #"(^|\n)\s*(\d{1,2}[.)]|step\s*\d)"#, options: [.caseInsensitive])

    static func quantities(_ text: String) -> Int {
        quantity.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
    }

    static func hasSteps(_ text: String) -> Bool {
        let lower = text.lowercased()
        if ["instructions", "method:", "directions", "steps:", "how to make", "to make:"].contains(where: lower.contains) { return true }
        return numberedLine.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text)) >= 3
    }

    /// True when amounts for several ingredients and some steps are already in text form.
    static func isComplete(caption: String, transcript: String) -> Bool {
        quantities(caption) >= 4 && (hasSteps(caption) || transcript.count > 200)
    }
}

// MARK: - Fetching

struct PostFetcher {
    var session: URLSession = .shared

    /// The phone's own browser identity: the pages below serve their full content to mobile Safari.
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    enum FetchError: LocalizedError {
        case unreadable(RecipePlatform)
        var errorDescription: String? {
            switch self {
            case .unreadable(let p): "Couldn't open this \(p == .web ? "page" : "\(p.label) post"). It may be private or removed."
            }
        }
    }

    func fetch(_ link: URL) async throws -> PostInfo {
        switch RecipePlatform(url: link) {
        case .tiktok: try await tiktok(link)
        case .instagram: try await instagram(link)
        case .web: try await web(link)
        }
    }

    private func tiktok(_ link: URL) async throws -> PostInfo {
        // Short links (vm./vt.tiktok.com, /t/…) redirect to the full video URL; the page also sets the cookies
        // the video file needs, which URLSession keeps in the shared cookie store.
        let (data, final) = try await get(link)
        let html = String(decoding: data, as: UTF8.self)
        var info = PostInfo(platform: .tiktok, url: RecipeLinks.canonical(final))
        if let item = TikTokPage.parse(html: html, preferredLanguage: Self.languagePrefix) {
            info.caption = item.caption
            info.author = item.author
            info.coverURL = item.coverURL
            info.videoURL = item.videoURL
            info.slideURLs = item.slideURLs
            if let sub = item.subtitleURL, let (vtt, _) = try? await get(sub, referer: final) {
                info.transcript = WebVTT.text(String(decoding: vtt, as: UTF8.self))
            }
            if !item.author.isEmpty, let id = RecipeLinks.tiktokVideoID(final) {
                info.url = URL(string: "https://www.tiktok.com/@\(item.author)/video/\(id)") ?? info.url
            }
        } else {
            let meta = WebPage.meta(html: html)
            info.caption = meta["og:description"] ?? meta["description"] ?? ""
            info.title = meta["og:title"] ?? ""
            info.coverURL = URL(string: meta["og:image"] ?? "")
        }
        guard !info.caption.isEmpty || info.videoURL != nil || !info.slideURLs.isEmpty else { throw FetchError.unreadable(.tiktok) }
        return info
    }

    private func instagram(_ link: URL) async throws -> PostInfo {
        var resolved = link
        if RecipeLinks.instagramShortcode(link) == nil {   // /share/… links redirect to the post
            resolved = try await get(link).1
        }
        guard let code = RecipeLinks.instagramShortcode(resolved) else { throw FetchError.unreadable(.instagram) }
        var info = PostInfo(platform: .instagram, url: RecipeLinks.canonical(resolved))
        let embedURL = URL(string: "https://www.instagram.com/p/\(code)/embed/captioned/")!
        if let (data, _) = try? await get(embedURL), let item = InstagramEmbed.parse(html: String(decoding: data, as: UTF8.self)) {
            info.caption = item.caption
            info.author = item.author
            info.coverURL = item.coverURL
            info.videoURL = item.videoURL
            info.slideURLs = item.slideURLs
        }
        if info.caption.isEmpty {   // fall back to the post page's meta description (may be shortened)
            let (data, _) = try await get(info.url)
            let meta = WebPage.meta(html: String(decoding: data, as: UTF8.self))
            if let d = meta["og:description"] ?? meta["description"] { info.caption = WebPage.instagramCaption(fromDescription: d) }
            if info.coverURL == nil { info.coverURL = URL(string: meta["og:image"] ?? "") }
            if info.videoURL == nil { info.videoURL = URL(string: meta["og:video"] ?? meta["og:video:secure_url"] ?? "") }
        }
        guard !info.caption.isEmpty || info.videoURL != nil else { throw FetchError.unreadable(.instagram) }
        return info
    }

    private func web(_ link: URL) async throws -> PostInfo {
        let (data, final) = try await get(link)
        let html = String(decoding: data, as: UTF8.self)
        let meta = WebPage.meta(html: html)
        var info = PostInfo(platform: .web, url: RecipeLinks.canonical(final))
        info.title = meta["og:title"] ?? HTML.firstMatch(#"<title[^>]*>(.*?)</title>"#, in: html).map(HTML.text) ?? ""
        info.caption = meta["og:description"] ?? meta["description"] ?? ""
        info.coverURL = URL(string: meta["og:image"] ?? "")
        info.videoURL = URL(string: meta["og:video:secure_url"] ?? meta["og:video"] ?? "").flatMap { $0.pathExtension.lowercased() == "mp4" ? $0 : nil }
        info.recipePage = RecipeJSONLD.text(html: html) ?? ""
        info.author = meta["og:site_name"] ?? final.host ?? ""
        guard !info.caption.isEmpty || !info.recipePage.isEmpty || !info.title.isEmpty else { throw FetchError.unreadable(.web) }
        return info
    }

    /// schema.org recipes from up to two recipe-site links in the caption ("full recipe at …").
    func linkedRecipes(in caption: String) async -> String {
        var pages: [String] = []
        for url in RecipeLinks.recipePageCandidates(in: caption).prefix(2) {
            guard let (data, final) = try? await get(url, timeout: 10),
                  let text = RecipeJSONLD.text(html: String(decoding: data, as: UTF8.self)) else { continue }
            pages.append("From \(final.host ?? url.absoluteString):\n\(text)")
        }
        return pages.joined(separator: "\n\n")
    }

    /// Downloads the post's video into `dest`, refusing anything over `maxBytes`.
    func download(_ url: URL, to dest: URL, referer: URL?, maxBytes: Int64 = 120_000_000) async throws {
        var req = URLRequest(url: url, timeoutInterval: 60)
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        if let referer { req.setValue(referer.absoluteString, forHTTPHeaderField: "Referer") }
        let (tmp, resp) = try await session.download(for: req)
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }
        let size = (try? FileManager.default.attributesOfItem(atPath: tmp.path)[.size] as? Int64) ?? 0
        guard size > 10_000, size <= maxBytes else { throw URLError(.dataLengthExceedsMaximum) }
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmp, to: dest)
    }

    func get(_ url: URL, referer: URL? = nil, timeout: TimeInterval = 20) async throws -> (Data, URL) {
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml,application/json;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        req.setValue(Locale.preferredLanguages.first ?? "en-US", forHTTPHeaderField: "Accept-Language")
        if let referer { req.setValue(referer.absoluteString, forHTTPHeaderField: "Referer") }
        let (data, resp) = try await session.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw URLError(.badServerResponse) }
        return (data, resp.url ?? url)
    }

    static var languagePrefix: String {
        // TikTok labels captions like "eng-US"; map the phone's language to its 3-letter prefix where it differs.
        let code = Locale.current.language.languageCode?.identifier ?? "en"
        return ["en": "eng", "es": "spa", "fr": "fra", "de": "deu", "it": "ita", "pt": "por", "ja": "jpn", "ko": "kor", "zh": "cmn"][code] ?? code
    }
}

// MARK: - Small HTML / JSON helpers

enum HTML {
    static func firstMatch(_ pattern: String, in s: String, group: Int = 1) -> String? {
        allMatches(pattern, in: s, group: group, limit: 1).first
    }

    static func allMatches(_ pattern: String, in s: String, group: Int = 1, limit: Int = .max) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }
        var out: [String] = []
        for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            guard out.count < limit, let r = Range(m.range(at: group), in: s) else { continue }
            out.append(String(s[r]))
        }
        return out
    }

    static func attribute(_ name: String, in tag: String) -> String? {
        firstMatch(#"\b"# + name + #"\s*=\s*"([^"]*)""#, in: tag) ?? firstMatch(#"\b"# + name + #"\s*=\s*'([^']*)'"#, in: tag)
    }

    /// Contents of `<script>` blocks that hold JSON (TikTok's rehydration data and similar).
    static func jsonScripts(_ html: String) -> [String] {
        allMatches(#"<script[^>]*(?:type="application/json"|id="__UNIVERSAL_DATA_FOR_REHYDRATION__"|id="SIGI_STATE")[^>]*>(.*?)</script>"#, in: html)
            .sorted { $0.count > $1.count }
    }

    /// Visible text: `<br>` and block ends become newlines, tags removed, entities decoded.
    static func text(_ fragment: String) -> String {
        var s = fragment.replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"</(p|div|li|h\d)>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        return decodeEntities(s).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        let named = ["&amp;": "&", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&lt;": "<", "&gt;": ">", "&nbsp;": " "]
        var out = s
        for (k, v) in named where k != "&amp;" { out = out.replacingOccurrences(of: k, with: v) }
        if let re = try? NSRegularExpression(pattern: #"&#(x?)([0-9a-fA-F]+);"#) {
            for m in re.matches(in: out, range: NSRange(out.startIndex..., in: out)).reversed() {
                guard let whole = Range(m.range, in: out), let hexR = Range(m.range(at: 1), in: out), let numR = Range(m.range(at: 2), in: out),
                      let code = UInt32(out[numR], radix: out[hexR].isEmpty ? 10 : 16), let scalar = Unicode.Scalar(code) else { continue }
                out.replaceSubrange(whole, with: String(Character(scalar)))
            }
        }
        return out.replacingOccurrences(of: "&amp;", with: "&")
    }
}

enum JSONWalk {
    /// Depth-first search for the first dictionary matching `test`.
    static func first(in node: Any, where test: ([String: Any]) -> Bool) -> [String: Any]? {
        if let d = node as? [String: Any] {
            if test(d) { return d }
            for v in d.values { if let hit = first(in: v, where: test) { return hit } }
        } else if let a = node as? [Any] {
            for v in a { if let hit = first(in: v, where: test) { return hit } }
        }
        return nil
    }
}

extension URL {
    /// A URL from a JSON string value (nil for empty strings or non-strings).
    static func from(_ value: Any?) -> URL? {
        guard let s = value as? String, !s.isEmpty, s.hasPrefix("http") else { return nil }
        return URL(string: s)
    }
}
