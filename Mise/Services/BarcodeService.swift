import Foundation

struct ProductInfo: Equatable {
    var name: String
    var brand: String
    var barcode: String
    var servingLabel: String
    var nutrients: Nutrients
    var source: FoodSource
    /// Servings in the whole package (package weight ÷ serving weight); 0 when the source doesn't say.
    var packageServings: Double = 0
    /// When the label data was last changed at the source (USDA `modifiedDate`, Open Food Facts `last_modified_t`).
    var dataDate: Date?
}

/// How old database nutrition is. Recipes and labels change, so old records get a "check the label" nudge.
enum DataAge {
    static let staleYears = 2

    static func isDatabase(_ source: String) -> Bool {
        source == FoodSource.usdaBranded.rawValue || source == FoodSource.openFoodFacts.rawValue
    }

    /// Database data last changed more than two years ago. Label photos and your own numbers are never stale.
    static func isStale(_ date: Date?, source: String, now: Date = .now) -> Bool {
        guard isDatabase(source), let date,
              let cutoff = Calendar.current.date(byAdding: .year, value: -staleYears, to: now) else { return false }
        return date < cutoff
    }

    /// "Open Food Facts · 2020", or just the source when there is no date or it isn't a database.
    static func badge(source: String, date: Date?) -> String {
        guard isDatabase(source), let date else { return source }
        return "\(source) · \(Calendar.current.component(.year, from: date))"
    }

    static func year(_ date: Date?) -> String { date.map { String(Calendar.current.component(.year, from: $0)) } ?? "" }
}

/// Barcode → exact label nutrition. Free sources only: USDA FoodData Central (Branded) and Open Food Facts.
enum BarcodeService {
    static let userAgent = "Body/1.0 (personal iOS food log)"

    /// Asks USDA and Open Food Facts at the same time and keeps the more recently updated record. A failure on
    /// either side (USDA's shared DEMO_KEY allows only a few requests an hour) just leaves the other.
    static func lookup(_ rawCode: String, usdaKey: String) async -> ProductInfo? {
        let code = rawCode.filter(\.isNumber)
        guard !code.isEmpty else { return nil }
        let key = usdaKey.trimmingCharacters(in: .whitespaces)
        async let u = try? usda(code, key: key.isEmpty ? "DEMO_KEY" : key)
        async let o = try? openFoodFacts(code)
        let (fromUSDA, fromOFF) = await (u, o)
        return newer(fromUSDA ?? nil, fromOFF ?? nil, preferFirst: !key.isEmpty)
    }

    /// The record with the later `dataDate`. With equal or missing dates, USDA wins when you have a personal key
    /// (official US labels), else Open Food Facts (the previous default).
    static func newer(_ usda: ProductInfo?, _ off: ProductInfo?, preferFirst: Bool) -> ProductInfo? {
        guard let a = usda else { return off }
        guard let b = off else { return a }
        switch (a.dataDate, b.dataDate) {
        case let (x?, y?) where x != y: return x > y ? a : b
        case (_?, nil): return a
        case (nil, _?): return b
        default: return preferFirst ? a : b
        }
    }

    /// For a product you've already saved: USDA's record, only when it changed after your copy did (your
    /// correction, else the record you saved, else when you saved it). Nil keeps your copy, also when offline or
    /// rate-limited. Only USDA can replace a correction: its dates are manufacturer label updates, while Open Food
    /// Facts' date moves with any volunteer edit.
    static func newerThanSaved(_ saved: Food, usdaKey: String) async -> ProductInfo? {
        let key = usdaKey.trimmingCharacters(in: .whitespaces)
        guard let p = try? await usda(saved.barcode.filter(\.isNumber), key: key.isEmpty ? "DEMO_KEY" : key, timeout: 6) else { return nil }
        return supersedes(p, saved) ? p : nil
    }

    /// The date your saved copy is good as of, and whether a fresh record is newer than it.
    static func asOf(_ saved: Food) -> Date { saved.correctedAt ?? saved.dataDate ?? saved.createdAt }

    static func supersedes(_ fresh: ProductInfo?, _ saved: Food) -> Bool {
        guard let date = fresh?.dataDate else { return false }
        return date > asOf(saved)
    }

    /// True when two codes name the same product, ignoring non-digits and leading zeros (UPC-A vs EAN-13).
    static func sameCode(_ a: String, _ b: String) -> Bool {
        func core(_ s: String) -> String { String(s.filter(\.isNumber).drop(while: { $0 == "0" })) }
        let x = core(a)
        return !x.isEmpty && x == core(b)
    }

    /// The same product can be stored as UPC-A (12), EAN-13 or GTIN-14 digits.
    static func upcVariants(_ code: String) -> [String] {
        let core = String(code.drop(while: { $0 == "0" }))
        var out: [String] = []
        for len in [12, 13, 14] where core.count <= len {
            out.append(String(repeating: "0", count: len - core.count) + core)
        }
        if !out.contains(code) { out.insert(code, at: 0) }
        return out
    }

    // MARK: USDA

    static func usda(_ code: String, key: String, timeout: TimeInterval = 15) async throws -> ProductInfo? {
        let query = upcVariants(code).map { "gtinUpc:\($0)" }.joined(separator: " OR ")
        var comps = URLComponents(string: "https://api.nal.usda.gov/fdc/v1/foods/search")!
        comps.queryItems = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "dataType", value: "Branded"),
            URLQueryItem(name: "pageSize", value: "10"),
            URLQueryItem(name: "api_key", value: key),
        ]
        var req = URLRequest(url: comps.url!, timeoutInterval: timeout)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return parseUSDA(data, code: code)
    }

    static func parseUSDA(_ data: Data, code: String) -> ProductInfo? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let foods = root["foods"] as? [[String: Any]] else { return nil }
        // A product updated by its maker gets a new record with the same GTIN: keep the most recently published one.
        let matches = foods.filter { sameCode($0["gtinUpc"] as? String ?? "", code) }
        func stamp(_ f: [String: Any]) -> String {
            (f["publishedDate"] as? String ?? "") + "|" + (f["modifiedDate"] as? String ?? "")
        }
        guard let f = matches.max(by: { stamp($0) < stamp($1) }) else { return nil }

        var per100 = Nutrients()
        var kcalAlt: Double?
        for n in f["foodNutrients"] as? [[String: Any]] ?? [] {
            guard let id = num(n["nutrientId"]), let v = num(n["value"]) else { continue }
            switch Int(id) {
            case 1008: per100.kcal = v
            case 2047, 2048: kcalAlt = kcalAlt ?? v
            case 1003: per100.protein = v
            case 1079: per100.fiber = v
            case 2000, 1063: per100.sugar = per100.sugar > 0 ? per100.sugar : v
            case 1093: per100.sodium = v
            case 1092: per100.potassium = v
            default: break
            }
        }
        if per100.kcal == 0, let k = kcalAlt { per100.kcal = k }

        // Branded search results are per 100 g/ml; scale to the printed serving.
        let size = num(f["servingSize"]) ?? 0
        let unitRaw = (f["servingSizeUnit"] as? String ?? "g").lowercased()
        let unit = ["grm": "g", "mlt": "ml"][unitRaw] ?? unitRaw
        let household = (f["householdServingFullText"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        let nutrients: Nutrients
        let label: String
        if size > 0 {
            nutrients = per100 * (size / 100)
            label = household.isEmpty ? "\(Fmt.num(size)) \(unit)" : "\(household) (\(Fmt.num(size)) \(unit))"
        } else {
            nutrients = per100
            label = "100 \(unit)"
        }
        let rawName = f["description"] as? String ?? "Product"
        let brand = [f["brandName"], f["brandOwner"]].compactMap { $0 as? String }.first { !$0.isEmpty } ?? ""
        // packageWeight looks like "16 oz/454 g"; the metric part divided by the serving gives servings per package.
        let packageGrams = metricAmount(f["packageWeight"] as? String ?? "")
        let pkg = packageServings(packageGrams, serving: size > 0 ? (unit == "g" || unit == "ml" ? size : 0) : 100)
        let dated = (f["modifiedDate"] as? String).flatMap(day) ?? (f["publishedDate"] as? String).flatMap(day)
        return ProductInfo(name: tidy(rawName), brand: tidy(brand), barcode: code, servingLabel: label,
                           nutrients: nutrients, source: .usdaBranded, packageServings: pkg, dataDate: dated)
    }

    // MARK: Open Food Facts

    static func openFoodFacts(_ code: String) async throws -> ProductInfo? {
        let url = URL(string: "https://world.openfoodfacts.org/api/v2/product/\(code).json?fields=product_name,brands,serving_size,serving_quantity,product_quantity,last_modified_t,nutriments")!
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return parseOFF(data, code: code)
    }

    static func parseOFF(_ data: Data, code: String) -> ProductInfo? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (num(root["status"]) ?? 0) == 1,
              let p = root["product"] as? [String: Any],
              let n = p["nutriments"] as? [String: Any] else { return nil }

        let servingQty = num(p["serving_quantity"]) ?? 0
        let useServing = servingQty > 0 && num(n["energy-kcal_serving"]) != nil
        let suffix = useServing ? "_serving" : "_100g"
        func v(_ key: String) -> Double { num(n[key + suffix]) ?? 0 }

        var kcal = v("energy-kcal")
        if kcal == 0, let kj = num(n["energy" + suffix]) { kcal = kj / 4.184 }
        // OFF reports sodium and potassium in grams; convert to mg. Sugar stays in grams.
        let nutrients = Nutrients(kcal: kcal, protein: v("proteins"), fiber: v("fiber"),
                                  sugar: v("sugars"), sodium: v("sodium") * 1000, potassium: v("potassium") * 1000)
        guard nutrients.kcal > 0 || nutrients.protein > 0 else { return nil }

        let name = (p["product_name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Product \(code)"
        let brand = (p["brands"] as? String ?? "").split(separator: ",").first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
        let label = useServing ? ((p["serving_size"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "\(Fmt.num(servingQty)) g") : "100 g"
        let pkg = packageServings(num(p["product_quantity"]) ?? 0, serving: useServing ? servingQty : 100)
        let dated = num(p["last_modified_t"]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
        return ProductInfo(name: tidy(name), brand: brand, barcode: code, servingLabel: label,
                           nutrients: nutrients, source: .openFoodFacts, packageServings: pkg, dataDate: dated)
    }

    // MARK: Helpers

    /// "2017-07-14" → that day (UTC). USDA dates may also come as "7/14/2017".
    static func day(_ s: String) -> Date? {
        for format in ["yyyy-MM-dd", "M/d/yyyy"] {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = format
            if let d = f.date(from: s) { return d }
        }
        return nil
    }

    /// Whole package ÷ one serving, rounded to the nearest half; 0 when unknown or smaller than one serving.
    static func packageServings(_ packageAmount: Double, serving: Double) -> Double {
        guard packageAmount > 0, serving > 0 else { return 0 }
        let n = (packageAmount / serving * 2).rounded() / 2
        return n >= 1 ? n : 0
    }

    /// "16 oz/454 g" → 454, "1 L" → 1000, "12 OZ" → 0 (no metric amount).
    static func metricAmount(_ s: String) -> Double {
        let pattern = #"(\d+(?:\.\d+)?)\s*(kg|g|ml|l)\b"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let nr = Range(m.range(at: 1), in: s), let ur = Range(m.range(at: 2), in: s),
              let v = Double(s[nr]) else { return 0 }
        switch s[ur].lowercased() {
        case "kg", "l": return v * 1000
        default: return v
        }
    }

    static func num(_ any: Any?) -> Double? {
        switch any {
        case let n as NSNumber: return n.doubleValue
        case let s as String: return Double(s.trimmingCharacters(in: .whitespaces))
        default: return nil
        }
    }

    /// "FAGE TOTAL 0% GREEK YOGURT" → "Fage Total 0% Greek Yogurt".
    static func tidy(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        let letters = t.filter(\.isLetter)
        guard !letters.isEmpty, letters == letters.uppercased() else { return t }
        return t.capitalized
    }
}
