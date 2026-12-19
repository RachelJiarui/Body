import Foundation
import Observation
import Security

enum GoalMode: String, CaseIterable, Identifiable {
    case lose, maintain, gain
    var id: String { rawValue }

    var label: String {
        switch self {
        case .lose: "Lose"
        case .maintain: "Maintain"
        case .gain: "Gain"
        }
    }

    /// Starting daily targets; the user can edit them afterwards.
    var preset: (kcal: Int, protein: Int, fiber: Int) {
        switch self {
        case .lose: (1750, 125, 30)
        case .maintain: (2050, 120, 30)
        case .gain: (2300, 145, 32)
        }
    }

    var note: String {
        switch self {
        case .lose: "Meal ideas favor high-protein, high-fiber dishes around 550 kcal or less."
        case .maintain: "Meal ideas stay balanced around your usual foods."
        case .gain: "Meal ideas favor heartier, protein-rich dishes."
        }
    }
}

/// OpenAI models that read images and support strict structured outputs.
enum AIModel: String, CaseIterable, Identifiable {
    case luna = "gpt-6-luna"
    case terra = "gpt-6.1-terra"
    case sol = "gpt-6.2-sol"
    var id: String { rawValue }

    var label: String {
        switch self {
        case .luna: "GPT-6 Luna · cheapest, ~$0.0005/photo"
        case .terra: "GPT-6.1 Terra · ~$0.005/photo"
        case .sol: "GPT-6.2 Sol · most capable, ~$0.01/photo"
        }
    }
}

/// User preferences backed by UserDefaults. The OpenAI API key lives in the Keychain.
@Observable
final class AppSettings {
    static let shared = AppSettings()
    private let d: UserDefaults

    var goalMode: GoalMode { didSet { d.set(goalMode.rawValue, forKey: "goalMode") } }
    var kcalTarget: Int { didSet { d.set(kcalTarget, forKey: "kcalTarget") } }
    var proteinTarget: Int { didSet { d.set(proteinTarget, forKey: "proteinTarget") } }
    var fiberTarget: Int { didSet { d.set(fiberTarget, forKey: "fiberTarget") } }
    var targetWeight: Double { didSet { d.set(targetWeight, forKey: "targetWeight") } }
    var likedFoods: [LikedFood] { didSet { d.set(try? JSONEncoder().encode(likedFoods), forKey: "likedFoods.v2") } }
    var pantry: [String] { didSet { d.set(pantry, forKey: "pantry") } }
    var reminderEnabled: Bool { didSet { d.set(reminderEnabled, forKey: "reminderEnabled") } }
    /// Minutes after midnight.
    var reminderMinutes: Int { didSet { d.set(reminderMinutes, forKey: "reminderMinutes") } }
    var aiModel: AIModel { didSet { d.set(aiModel.rawValue, forKey: "aiModel") } }
    var usdaKey: String { didSet { d.set(usdaKey, forKey: "usdaKey") } }
    var openAIKey: String { didSet { Keychain.set(openAIKey, for: "openai-api-key") } }

    init(defaults: UserDefaults = .standard) {
        d = defaults
        let mode = GoalMode(rawValue: defaults.string(forKey: "goalMode") ?? "") ?? .maintain
        goalMode = mode
        kcalTarget = defaults.object(forKey: "kcalTarget") as? Int ?? mode.preset.kcal
        proteinTarget = defaults.object(forKey: "proteinTarget") as? Int ?? mode.preset.protein
        fiberTarget = defaults.object(forKey: "fiberTarget") as? Int ?? mode.preset.fiber
        targetWeight = defaults.object(forKey: "targetWeight") as? Double ?? 0
        if let data = defaults.data(forKey: "likedFoods.v2"), let list = try? JSONDecoder().decode([LikedFood].self, from: data) {
            likedFoods = list
        } else {
            likedFoods = LikedFoods.migrate(defaults.stringArray(forKey: "likedFoods") ?? [])
        }
        pantry = defaults.stringArray(forKey: "pantry") ?? ["olive oil", "garlic", "soy sauce", "salt", "black pepper"]
        reminderEnabled = defaults.object(forKey: "reminderEnabled") as? Bool ?? false
        reminderMinutes = defaults.object(forKey: "reminderMinutes") as? Int ?? 20 * 60
        aiModel = AIModel(rawValue: defaults.string(forKey: "aiModel") ?? "") ?? .luna
        usdaKey = defaults.string(forKey: "usdaKey") ?? ""
        openAIKey = Keychain.get("openai-api-key") ?? ""
    }

    var hasAIKey: Bool { !openAIKey.trimmingCharacters(in: .whitespaces).isEmpty }

    func applyPreset(_ mode: GoalMode) {
        goalMode = mode
        kcalTarget = mode.preset.kcal
        proteinTarget = mode.preset.protein
        fiberTarget = mode.preset.fiber
    }

    var reminderTime: Date {
        get { Calendar.current.date(bySettingHour: reminderMinutes / 60, minute: reminderMinutes % 60, second: 0, of: .now) ?? .now }
        set {
            let c = Calendar.current.dateComponents([.hour, .minute], from: newValue)
            reminderMinutes = (c.hour ?? 20) * 60 + (c.minute ?? 0)
        }
    }
}

/// Minimal generic-password Keychain wrapper.
enum Keychain {
    private static let service = "mise"

    static func set(_ value: String, for account: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
