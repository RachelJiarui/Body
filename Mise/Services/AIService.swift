import Foundation
import UIKit

// MARK: - Result types (decoded from structured JSON output)

struct AIFood: Decodable, Equatable {
    var name: String
    var brand: String
    var serving_label: String
    var kcal: Double
    var protein_g: Double
    var fiber_g: Double
    var sugar_g: Double
    var sodium_mg: Double
    var potassium_mg: Double
    var is_estimate: Bool

    var nutrients: Nutrients {
        Nutrients(kcal: kcal, protein: protein_g, fiber: fiber_g, sugar: sugar_g, sodium: sodium_mg, potassium: potassium_mg)
    }
}

struct AIReceipt: Decodable {
    struct Item: Decodable { var name: String; var shelf_days: Int }
    var items: [Item]
}

struct AIMealIdeas: Decodable {
    struct Ing: Decodable {
        var name: String
        var amount: String
        var kcal: Double, protein_g: Double, fiber_g: Double, sugar_g: Double, sodium_mg: Double, potassium_mg: Double
        var nutrients: Nutrients {
            Nutrients(kcal: kcal, protein: protein_g, fiber: fiber_g, sugar: sugar_g, sodium: sodium_mg, potassium: potassium_mg)
        }
    }
    struct Idea: Decodable, Identifiable {
        var name: String
        var why: String
        var servings: Int
        var ingredients: [Ing]
        var steps: [String]
        var id: String { name }
    }
    var meals: [Idea]
}

/// A recipe read from a cooking video's caption, speech, on-screen text and frames.
struct AIRecipe: Decodable {
    struct Ing: Decodable {
        var name: String
        var amount: String
        var amount_stated: Bool
        var key: String
        var kcal: Double, protein_g: Double, fiber_g: Double, sugar_g: Double, sodium_mg: Double, potassium_mg: Double
        var nutrients: Nutrients {
            Nutrients(kcal: kcal, protein: protein_g, fiber: fiber_g, sugar: sugar_g, sodium: sodium_mg, potassium: potassium_mg)
        }
    }
    var is_recipe: Bool
    var name: String
    var servings: Int
    var servings_stated: Bool
    var ingredients: [Ing]
    var steps: [String]
    var notes: String
}

enum AIError: LocalizedError {
    case missingKey, http(Int, String), refusal, truncated, badResponse

    var errorDescription: String? {
        switch self {
        case .missingKey: "Add your OpenAI API key in Me → AI & data to use photo and AI lookups."
        case .http(401, _): "Your OpenAI API key was rejected. Check it in Me → AI & data."
        case let .http(429, msg) where msg.localizedCaseInsensitiveContains("quota"):
            "Your OpenAI account is out of credits. Add billing at platform.openai.com."
        case let .http(code, msg): "OpenAI error \(code): \(msg)"
        case .refusal: "The AI declined this request. Try a different photo or description."
        case .truncated: "The answer was cut off. Please try again."
        case .badResponse: "Couldn't read the AI's answer. Please try again."
        }
    }
}

// MARK: - Client (OpenAI Responses API over raw HTTP)

struct AIService {
    var apiKey: String
    var model: AIModel

    static let endpoint = URL(string: "https://api.openai.com/v1/responses")!

    // MARK: Tasks

    func estimateFood(_ text: String) async throws -> AIFood {
        try await call(instructions: Prompts.estimate, content: [Self.text("Food eaten: \(text)")], schema: ("food", Schemas.food), maxTokens: 4000)
    }

    func readLabel(_ image: UIImage) async throws -> AIFood {
        try await call(instructions: Prompts.label, content: [Self.image(image), Self.text("Read this nutrition label.")],
                       schema: ("food", Schemas.food), maxTokens: 4000)
    }

    func estimateMealPhoto(_ image: UIImage, note: String) async throws -> AIFood {
        let extra = note.isEmpty ? "" : " Extra context from me: \(note)"
        return try await call(instructions: Prompts.mealPhoto, content: [Self.image(image), Self.text("Estimate this meal.\(extra)")],
                              schema: ("food", Schemas.food), maxTokens: 4000)
    }

    func parseReceipt(_ image: UIImage) async throws -> [AIReceipt.Item] {
        let r: AIReceipt = try await call(instructions: Prompts.receipt, content: [Self.image(image), Self.text("List the food items on this receipt.")],
                                          schema: ("receipt", Schemas.receipt), maxTokens: 6000)
        return r.items
    }

    func suggestMeals(context: String) async throws -> [AIMealIdeas.Idea] {
        let r: AIMealIdeas = try await call(instructions: Prompts.ideas, content: [Self.text(context)], schema: ("meal_ideas", Schemas.ideas),
                                            maxTokens: 12000, effort: "medium")
        return r.meals
    }

    func extractRecipe(evidence: String, images: [UIImage]) async throws -> AIRecipe {
        let content = [Self.text(evidence)] + images.prefix(8).map { Self.image($0, maxSide: 768, detail: "low") }
        return try await call(instructions: Prompts.recipe, content: content, schema: ("recipe", Schemas.recipe), maxTokens: 12000)
    }

    static let transcribeEndpoint = URL(string: "https://api.openai.com/v1/audio/transcriptions")!
    static let transcribeModel = "gpt-4o-mini-transcribe"

    /// Speech-to-text fallback for when the phone's on-device recognizer is unavailable (~$0.003 per minute).
    func transcribe(audio: URL) async throws -> String {
        guard !apiKey.isEmpty else { throw AIError.missingKey }
        let boundary = "body-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("model", Self.transcribeModel)
        field("response_format", "json")
        field("prompt", "A home cooking video. Ingredients, amounts, temperatures and steps.")
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.m4a\"\r\nContent-Type: audio/mp4\r\n\r\n".utf8))
        body.append(try Data(contentsOf: audio))
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var req = URLRequest(url: Self.transcribeEndpoint, timeoutInterval: 120)
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "content-type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "authorization")
        let (data, resp) = try await URLSession.shared.upload(for: req, from: body)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw AIError.http(status, Self.errorMessage(data)) }
        let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let text = root?["text"] as? String else { throw AIError.badResponse }
        return text
    }

    // MARK: Plumbing

    private func call<T: Decodable>(instructions: String, content: [[String: Any]], schema: (name: String, json: [String: Any]),
                                    maxTokens: Int, effort: String = "low") async throws -> T {
        guard !apiKey.isEmpty else { throw AIError.missingKey }
        let body = Self.body(model: model, instructions: instructions, content: content, schemaName: schema.name, schema: schema.json,
                             maxTokens: maxTokens, effort: effort)
        var req = URLRequest(url: Self.endpoint, timeoutInterval: 120)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw AIError.http(status, Self.errorMessage(data)) }
        let json = try Self.outputText(data)
        do { return try JSONDecoder().decode(T.self, from: Data(json.utf8)) } catch { throw AIError.badResponse }
    }

    /// Structured output (strict JSON schema), low reasoning effort, and `store: false` so responses aren't kept for later retrieval.
    static func body(model: AIModel, instructions: String, content: [[String: Any]], schemaName: String, schema: [String: Any],
                     maxTokens: Int, effort: String) -> [String: Any] {
        [
            "model": model.rawValue,
            "instructions": instructions,
            "input": [["role": "user", "content": content]],
            "text": ["format": ["type": "json_schema", "name": schemaName, "schema": schema, "strict": true]],
            "reasoning": ["effort": effort],
            "max_output_tokens": maxTokens,
            "store": false,
        ]
    }

    /// Returns the JSON text of the assistant message, after checking whether the response finished.
    static func outputText(_ data: Data) throws -> String {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw AIError.badResponse }
        if root["status"] as? String == "incomplete" {
            let reason = (root["incomplete_details"] as? [String: Any])?["reason"] as? String
            throw reason == "content_filter" ? AIError.refusal : AIError.truncated
        }
        let items = root["output"] as? [[String: Any]] ?? []
        for item in items.reversed() where item["type"] as? String == "message" {
            let parts = item["content"] as? [[String: Any]] ?? []
            if parts.contains(where: { $0["type"] as? String == "refusal" }) { throw AIError.refusal }
            if let text = parts.last(where: { $0["type"] as? String == "output_text" })?["text"] as? String { return text }
        }
        throw AIError.badResponse
    }

    static func errorMessage(_ data: Data) -> String {
        let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return ((root?["error"] as? [String: Any])?["message"] as? String) ?? "Request failed"
    }

    static func text(_ s: String) -> [String: Any] { ["type": "input_text", "text": s] }

    static func image(_ img: UIImage, maxSide: CGFloat = 1568, detail: String = "high") -> [String: Any] {
        let data = img.downscaled(maxSide: maxSide).jpegData(compressionQuality: 0.8) ?? Data()
        return ["type": "input_image", "image_url": "data:image/jpeg;base64,\(data.base64EncodedString())", "detail": detail]
    }
}

extension AIService {
    init(settings: AppSettings) {
        self.init(apiKey: settings.openAIKey.trimmingCharacters(in: .whitespacesAndNewlines), model: settings.aiModel)
    }
}

// MARK: - Prompts & schemas

private enum Prompts {
    static let units = "Sugar (total sugars) is in grams; sodium and potassium are in milligrams. Never leave a number out: if it is not printed or known, give your best estimate."

    static let estimate = """
    You estimate nutrition for a personal food log. Return values for the whole amount the user describes, as one serving. \
    Use USDA FoodData Central values for whole foods and typical US label or restaurant values for packaged or restaurant food. \
    \(units) name is a short, clean food name; brand is the brand or restaurant if one is mentioned, else an empty string. \
    serving_label describes the amount (e.g. "1 small bag (1 oz)"). Set is_estimate to true.
    """

    static let label = """
    Read the Nutrition Facts panel in the photo and report one serving exactly as printed. serving_label is the printed \
    serving size, e.g. "2/3 cup (55 g)". If sodium or potassium appear only as %DV, convert with FDA daily values: \
    sodium 2300 mg, potassium 4700 mg. Use Total Sugars (not Added Sugars) for sugar. \(units) name is the product name if visible, else a short description; \
    brand is the brand if visible, else an empty string. Set is_estimate to false when calories, protein and fiber were read \
    from the panel. If the photo shows the front of a package rather than the panel, estimate typical values and set is_estimate to true.
    """

    static let mealPhoto = """
    Identify the meal in the photo and estimate nutrition for the entire portion shown. name is a short dish name \
    (e.g. "Chicken burrito bowl"); brand is the restaurant if obvious, else an empty string. serving_label describes the \
    portion (e.g. "1 bowl, about 500 g"). \(units) Set is_estimate to true.
    """

    static let receipt = """
    Extract the grocery food items from this receipt photo. Expand store abbreviations into plain names \
    (e.g. "ORG BLUEBRY 6OZ" becomes "Blueberries"). Skip non-food items, bags, deposits, taxes, discounts and totals, and merge \
    duplicates. shelf_days is roughly how many days the item keeps at home from today: fish 2, raw chicken 2, berries 5, \
    leafy greens 5, milk 7, bread 6, yogurt 12, eggs 28, hard cheese 28, onions and potatoes 30, rice, pasta and canned goods 180.
    """

    static let ideas = """
    You suggest home-cooked meals for one person's personal food app. Suggest exactly 3 different, real, genuinely delicious \
    meals that people actually love eating—classic or well-loved dishes with cohesive flavors, never weird fridge-cleanout \
    mashups or forced AI-sounding recipes. \
    If the person listed key ingredients they want to use, build each meal around a major subset of those listed ingredients \
    that naturally belong together (do not cram clashing ingredients into one dish just to use them all). \
    Be liberal with supporting and pantry ingredients: the person only lists major ingredients they want to use and often \
    omits everyday staples they already have (such as eggs, flour, milk, butter, oil, garlic, onions, scallions, lemon, \
    rice, pasta, bread, broth, herbs, or basic condiments). Include whatever supporting ingredients make each dish genuinely \
    taste great. \
    When no key ingredients are listed, prioritize food on hand that is past prime or needs eating soon. \
    Lean on foods the person likes, build authentic flavor combinations using seasonings and sauces they have, fit their \
    weight goal and daily targets, and keep cooking practical for a weeknight (around 30 minutes or less). \
    Do not repeat their saved meals. For each meal give servings (1 or 2), every ingredient with an amount for the whole \
    recipe (e.g. "2 large", "150 g", "1 tbsp") and its nutrition for that amount (sugar in g, sodium and potassium in mg, \
    USDA values), 2 to 5 short steps, and one short sentence in why saying what it uses or why it fits.
    """

    static let recipe = """
    You turn a cooking video from Instagram or TikTok into a recipe for a personal recipe box. The evidence may include the post \
    caption, what is said in the video, text shown on screen, frames from the video, photo slides, a linked recipe page, and notes \
    from me. Combine all of it; speech-to-text and on-screen text can have recognition errors, so fix obvious mistakes. Prefer \
    amounts that are stated anywhere. If an ingredient's amount is never stated, give a typical amount for this recipe and set \
    amount_stated to false. Include every ingredient that is used, including oil, salt and garnishes, once each. amount is for the \
    whole recipe (e.g. "2 tbsp", "450 ml", "6-7 cloves"; "to taste" only for salt and pepper). name is a short plain ingredient \
    name without the amount or emoji. servings is how many servings the recipe makes; if not stated, estimate it from the amounts \
    and set servings_stated to false. steps are short imperative sentences in cooking order, written from the evidence (no step \
    numbers, no emoji; keep times and temperatures). key is the plain shopping-list name used to match the ingredient against \
    my kitchen: lowercase, singular, no brand, amount, percentage or preparation (e.g. "5% beef mince" → "ground beef", "mild \
    cheddar, grated" → "cheddar cheese", "spring onions" → "scallion", "extra virgin olive oil" → "olive oil"). name is a short dish name without emoji or hashtags. For each ingredient give \
    nutrition for its whole amount using USDA values. \(units) notes is one short sentence on what you had to guess, or an empty \
    string. Ignore song lyrics, sponsorships, hashtags and calls to follow. If the evidence is not a recipe or names fewer than \
    two ingredients, set is_recipe to false and leave the other fields empty.
    """
}

enum Schemas {
    static let number: [String: Any] = ["type": "number"]
    static let string: [String: Any] = ["type": "string"]

    static let food: [String: Any] = [
        "type": "object",
        "properties": [
            "name": string, "brand": string, "serving_label": string,
            "kcal": number, "protein_g": number, "fiber_g": number,
            "sugar_g": number, "sodium_mg": number, "potassium_mg": number,
            "is_estimate": ["type": "boolean"],
        ],
        "required": ["name", "brand", "serving_label", "kcal", "protein_g", "fiber_g", "sugar_g", "sodium_mg", "potassium_mg", "is_estimate"],
        "additionalProperties": false,
    ]

    static let receipt: [String: Any] = [
        "type": "object",
        "properties": [
            "items": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": ["name": string, "shelf_days": ["type": "integer"]],
                    "required": ["name", "shelf_days"],
                    "additionalProperties": false,
                ],
            ],
        ],
        "required": ["items"],
        "additionalProperties": false,
    ]

    static let ideas: [String: Any] = [
        "type": "object",
        "properties": [
            "meals": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": [
                        "name": string, "why": string, "servings": ["type": "integer"],
                        "ingredients": [
                            "type": "array",
                            "items": [
                                "type": "object",
                                "properties": [
                                    "name": string, "amount": string, "kcal": number, "protein_g": number, "fiber_g": number,
                                    "sugar_g": number, "sodium_mg": number, "potassium_mg": number,
                                ],
                                "required": ["name", "amount", "kcal", "protein_g", "fiber_g", "sugar_g", "sodium_mg", "potassium_mg"],
                                "additionalProperties": false,
                            ],
                        ],
                        "steps": ["type": "array", "items": string],
                    ],
                    "required": ["name", "why", "servings", "ingredients", "steps"],
                    "additionalProperties": false,
                ],
            ],
        ],
        "required": ["meals"],
        "additionalProperties": false,
    ]
}

extension Schemas {
    static let recipe: [String: Any] = [
        "type": "object",
        "properties": [
            "is_recipe": ["type": "boolean"], "name": string, "servings": ["type": "integer"], "servings_stated": ["type": "boolean"],
            "ingredients": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": [
                        "name": string, "amount": string, "amount_stated": ["type": "boolean"], "key": string, "kcal": number,
                        "protein_g": number, "fiber_g": number, "sugar_g": number, "sodium_mg": number, "potassium_mg": number,
                    ],
                    "required": ["name", "amount", "amount_stated", "key", "kcal", "protein_g", "fiber_g", "sugar_g", "sodium_mg", "potassium_mg"],
                    "additionalProperties": false,
                ],
            ],
            "steps": ["type": "array", "items": string],
            "notes": string,
        ],
        "required": ["is_recipe", "name", "servings", "servings_stated", "ingredients", "steps", "notes"],
        "additionalProperties": false,
    ]
}

extension UIImage {
    func downscaled(maxSide: CGFloat) -> UIImage {
        let longest = max(size.width, size.height)
        guard longest > maxSide else { return self }
        let scale = maxSide / longest
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in draw(in: CGRect(origin: .zero, size: target)) }
    }
}
