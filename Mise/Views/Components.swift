import SwiftUI
import UIKit
import VisionKit

// MARK: - Theme

/// Three greens, each with one job:
/// fern = actions, progress and selection · pistachio = needs attention (eat soon, running low, streak) · mint = quiet surfaces and tracks.
enum Theme {
    static let fern = Color(light: 0x3E9F6B, dark: 0x5CBF87)
    static let pistachio = Color(light: 0xA3CC6E, dark: 0xB2D982)
    static let mint = Color(light: 0xE4F2E7, dark: 0x1E3326)
    static let background = Color(light: 0xF6F8F5, dark: 0x000000)
    /// Text and icons on a fern fill: white in light mode, deep green in dark mode (where fern is lighter).
    static let onFern = Color(light: 0xFFFFFF, dark: 0x0C2416)
    static let card = Color(.secondarySystemGroupedBackground)
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        func ui(_ hex: UInt32) -> UIColor {
            UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        self.init(UIColor { $0.userInterfaceStyle == .dark ? ui(dark) : ui(light) })
    }
}

extension View {
    /// Soft green-tinted page behind white cards.
    func themedBackground() -> some View {
        scrollContentBackground(.hidden).background(Theme.background)
    }
}

extension View {
    /// Adds a "Done" button above the keyboard (number pads have no return key) and lets a drag dismiss it.
    func keyboardDoneButton() -> some View {
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
                .fontWeight(.semibold)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

extension Double {
    /// 1746.4 → "1,746"
    var whole: String { Int(rounded()).formatted() }
}

// MARK: - Shapes

/// Progress ring on a mint track, with optional content in the middle.
struct Ring<Center: View>: View {
    let progress: Double
    var lineWidth: CGFloat = 10
    var color: Color = Theme.fern
    @ViewBuilder var center: () -> Center

    var body: some View {
        ZStack {
            Circle().stroke(Theme.mint, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: progress.isFinite ? min(1, max(0, progress)) : 0)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            center()
        }
        .padding(lineWidth / 2)
        .animation(.spring(duration: 0.5), value: progress)
    }
}

extension Ring where Center == EmptyView {
    init(progress: Double, lineWidth: CGFloat = 10, color: Color = Theme.fern) {
        self.init(progress: progress, lineWidth: lineWidth, color: color) { EmptyView() }
    }
}

/// Sugar, sodium and potassium as tiny rings (% of daily value). Sugar and sodium are limits: past 100% their ring
/// turns pistachio.
struct MicroRings: View {
    let n: Nutrients

    var body: some View {
        HStack {
            item("Sug", "Sugar", n.sugarPct, limit: true)
            item("Na", "Sodium", n.sodiumPct, limit: true)
            item("K", "Potassium", n.potassiumPct, limit: false)
        }
    }

    private func item(_ symbol: String, _ name: String, _ pct: Double, limit: Bool) -> some View {
        HStack(spacing: 7) {
            Ring(progress: pct / 100, lineWidth: 3.5, color: limit && pct > 100 ? Theme.pistachio : Theme.fern) {
                Text(symbol).font(.system(size: 10, weight: .bold, design: .rounded)).foregroundStyle(.secondary)
            }
            .frame(width: 30, height: 30)
            Text(Fmt.pct(min(pct, 999))).font(.footnote.weight(.medium)).monospacedDigit().foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name) \(Fmt.pct(pct)) of daily \(limit ? "limit" : "value")")
    }
}

/// kcal · protein · fiber as three soft tiles, with micronutrient rings underneath.
struct NutritionTiles: View {
    let n: Nutrients

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                tile(n.kcal.whole, "kcal")
                tile(Fmt.macro(n.protein), "g protein")
                tile(Fmt.macro(n.fiber), "g fiber")
            }
            MicroRings(n: n)
        }
        .padding(.vertical, 6)
    }

    private func tile(_ value: String, _ unit: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title3.weight(.bold)).fontDesign(.rounded).monospacedDigit()
            Text(unit).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 10)
        .background(Theme.mint, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}

/// Icon in a circle; filled fern for the main action, mint otherwise.
struct CircleButton: View {
    let icon: String
    let label: String
    var filled = false
    var size: CGFloat = 44
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size * 0.38, weight: .semibold))
                .frame(width: size, height: size)
                .background(filled ? Theme.fern : Theme.mint, in: Circle())
                .foregroundStyle(filled ? Theme.onFern : Theme.fern)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Full-width fern capsule for the one main action on a screen.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity).frame(height: 52)
            .background(Theme.fern.opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.35), in: Capsule())
            .foregroundStyle(Theme.onFern)
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var primary: PrimaryButtonStyle { PrimaryButtonStyle() }
}

/// Small section heading in sentence case.
struct SectionTitle: View {
    let text: String
    var count: Int?
    init(_ text: String, count: Int? = nil) { self.text = text; self.count = count }

    var body: some View {
        HStack(spacing: 6) {
            Text(text)
            if let count { Text("\(count)").foregroundStyle(.tertiary) }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.secondary)
        .textCase(nil)
    }
}

struct Badge: View {
    let text: String
    var color: Color = .secondary

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(color.opacity(0.14), in: Capsule())
            .foregroundStyle(color)
            .lineLimit(1)
    }
}

struct EstimateBadge: View {
    var body: some View { Badge(text: "~est") }
}

struct Chip: View {
    let text: String
    var systemImage: String?
    var selected = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(text).lineLimit(1)
                if let systemImage { Image(systemName: systemImage).font(.caption2.weight(.bold)).foregroundStyle(selected ? Theme.onFern : .secondary) }
            }
            .font(.subheadline)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(selected ? Theme.fern : Theme.mint, in: Capsule())
            .foregroundStyle(selected ? Theme.onFern : .primary)
        }
        .buttonStyle(.plain)
    }
}

/// How much is left, at a glance: servings as a big number when the package size is known ("6 / servings left"),
/// else the share of the package ("½ / left"). Mint normally; pistachio for the last serving or quarter.
struct ServingsBadge: View {
    let item: FridgeItem

    private var low: Bool { item.knowsServings ? item.servingsLeft <= 1 : item.level <= 1 }

    private var value: String {
        if item.knowsServings { return Fmt.num(item.servingsLeft) }
        return ["0", "¼", "½", "¾", "Full"][max(0, min(4, item.level))]
    }

    private var caption: String {
        if item.knowsServings { return abs(item.servingsLeft - 1) < 0.05 ? "serving" : "servings" }
        return item.level >= 4 ? "package" : "left"
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(value)
                .font(.title3.weight(.bold)).fontDesign(.rounded).monospacedDigit()
                .minimumScaleFactor(0.6).lineLimit(1)
            Text(caption).font(.caption2.weight(.medium))
                .opacity(0.8)
        }
        .foregroundStyle(low ? Color.black.opacity(0.7) : Theme.fern)
        .frame(minWidth: 62, minHeight: 46)
        .padding(.horizontal, 4)
        .background(low ? Theme.pistachio : Theme.mint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel(item.knowsServings ? "\(Fmt.num(item.servingsLeft)) \(caption) left" : item.levelLabel)
        .accessibilityIdentifier("amountLeft")
    }
}

/// Days left as a number in a circle: mint = fresh, pistachio = eat soon, grey "!" = past prime, mint "–" = no date.
struct FreshnessDot: View {
    let item: FridgeItem

    var body: some View {
        let f = item.freshness()
        ZStack {
            Circle().fill(f == .fresh ? Theme.mint : f == .soon ? Theme.pistachio : Color.primary.opacity(0.07))
            if !item.tracksFreshness {
                Image(systemName: "minus").font(.footnote.weight(.bold)).foregroundStyle(Theme.fern)
            } else if f == .past {
                Image(systemName: "exclamationmark").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
            } else {
                Text("\(item.daysLeft())").font(.subheadline.weight(.bold)).fontDesign(.rounded).monospacedDigit()
                    .foregroundStyle(f == .fresh ? Theme.fern : Color.black.opacity(0.7))
            }
        }
        .frame(width: 34, height: 34)
        .accessibilityElement()
        .accessibilityLabel(item.statusText())
    }
}

/// Wrapping row of chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxX: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += rowH + spacing; rowH = 0 }
            x += s.width + spacing
            rowH = max(rowH, s.height)
            maxX = max(maxX, x - spacing)
        }
        return CGSize(width: min(maxX, width), height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX, x + s.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}

/// Editable list of short strings shown as removable chips (liked foods, pantry).
struct ChipEditor: View {
    @Binding var items: [String]
    var placeholder: String
    var suggestions: [String] = []
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !items.isEmpty {
                FlowLayout {
                    ForEach(items, id: \.self) { item in
                        Chip(text: item, systemImage: "xmark") { items.removeAll { $0 == item } }
                    }
                }
            }
            HStack {
                TextField(placeholder, text: $text)
                    .textInputAutocapitalization(.never)
                    .onSubmit(add)
                if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button(action: add) { Image(systemName: "plus.circle.fill").font(.title2) }.buttonStyle(.borderless)
                }
            }
            let open = suggestions.filter { !items.contains($0) }.prefix(8)
            if !open.isEmpty {
                FlowLayout {
                    ForEach(Array(open), id: \.self) { s in
                        Button { items.append(s) } label: {
                            Text("+ " + s).font(.footnote).foregroundStyle(.secondary)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .overlay(Capsule().strokeBorder(Theme.mint, lineWidth: 1.5))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func add() {
        for part in text.split(separator: ",") {
            let v = part.trimmingCharacters(in: .whitespaces).lowercased()
            if !v.isEmpty, !items.contains(v) { items.append(v) }
        }
        text = ""
    }
}

// MARK: - Toast with undo

@Observable
final class ToastCenter {
    var message: String?
    var undo: (() -> Void)?
    private var token = 0

    func show(_ message: String, undo: (() -> Void)? = nil) {
        self.message = message
        self.undo = undo
        token += 1
        let mine = token
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            if self.token == mine { withAnimation { self.message = nil; self.undo = nil } }
        }
    }

    /// Foods a log just used up, shown as an alert (after a moment, so a closing sheet doesn't swallow it).
    struct UsedUp: Identifiable {
        let id = UUID()
        let names: [String]
        let undo: () -> Void
    }
    var usedUp: UsedUp?

    func show(_ outcome: Journal.Outcome) {
        show(outcome.message, undo: outcome.undo)
        guard !outcome.usedUp.isEmpty else { return }
        let alert = UsedUp(names: outcome.usedUp, undo: outcome.undo)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            self.usedUp = alert
        }
    }

    /// "Eggs", "Eggs and Spinach", "Eggs, Spinach and Rice".
    static func list(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names.last!
    }
}

struct ToastOverlay: View {
    @Environment(ToastCenter.self) private var toast

    var body: some View {
        VStack {
            Spacer()
            if let msg = toast.message {
                HStack(spacing: 12) {
                    Text(msg).font(.subheadline).lineLimit(2)
                    if let undo = toast.undo {
                        Button("Undo") {
                            undo()
                            withAnimation { toast.message = nil; toast.undo = nil }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.pistachio)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 11)
                .background(.black.opacity(0.85), in: Capsule())
                .foregroundStyle(.white)
                .padding(.bottom, 58)
                .padding(.horizontal, 20)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.3), value: toast.message)
    }
}

struct BusyOverlay: View {
    let text: String

    var body: some View {
        ZStack {
            Color.black.opacity(0.25).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView().controlSize(.large)
                Text(text).font(.subheadline)
            }
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
    }
}

// MARK: - Camera / photo library

struct ImagePicker: UIViewControllerRepresentable {
    var source: UIImagePickerController.SourceType
    var onPick: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    static var cameraAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let vc = UIImagePickerController()
        vc.sourceType = UIImagePickerController.isSourceTypeAvailable(source) ? source : .photoLibrary
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: ImagePicker
        init(_ parent: ImagePicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage { parent.onPick(img) }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}

/// Identifies which photo task the picker is for.
enum PhotoTask: String, Identifiable {
    case label, meal, receipt
    var id: String { rawValue }
}

/// Lets a sheet choose camera vs library for a photo task.
struct PhotoRequest: Identifiable {
    let task: PhotoTask
    let source: UIImagePickerController.SourceType
    var id: String { task.rawValue + "\(source.rawValue)" }
}

// MARK: - Barcode scanner

/// Barcode scanner. `continuous` keeps it open so groceries can be scanned one after another (the Food tab);
/// `status` is shown on top ("Added Organic Eggs").
struct BarcodeScannerView: View {
    var continuous = false
    var status: String?
    var onCode: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var manual = ""

    private var scannerAvailable: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if scannerAvailable {
                    DataScannerRepresentable(continuous: continuous) { code in finish(code) }
                        .ignoresSafeArea(edges: .bottom)
                        .overlay(alignment: .top) {
                            Text(status ?? (continuous ? "Scan items one after another" : "Point at a barcode"))
                                .accessibilityIdentifier("scanStatus")
                                .font(.subheadline.weight(.medium))
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(.ultraThinMaterial, in: Capsule())
                                .padding(.top, 12)
                        }
                } else {
                    ContentUnavailableView("Camera scanning unavailable", systemImage: "barcode.viewfinder",
                                           description: Text("Type the numbers under the barcode instead."))
                }
                HStack {
                    TextField("Or type barcode digits", text: $manual)
                        .keyboardType(.numberPad)
                        .textFieldStyle(.roundedBorder)
                    Button("Look up") { finish(manual) }
                        .buttonStyle(.borderedProminent)
                        .disabled(manual.filter(\.isNumber).count < 8)
                }
                .padding()
                .background(.bar)
            }
            .keyboardDoneButton()
            .navigationTitle("Scan barcode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if continuous {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                } else {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                }
            }
        }
    }

    private func finish(_ code: String) {
        let digits = code.filter(\.isNumber)
        guard !digits.isEmpty else { return }
        if continuous { manual = "" } else { dismiss() }
        onCode(digits)
    }
}

private struct DataScannerRepresentable: UIViewControllerRepresentable {
    var continuous = false
    var onCode: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(recognizedDataTypes: [.barcode()], qualityLevel: .balanced,
                                           isHighFrameRateTrackingEnabled: false, isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        try? vc.startScanning()
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {
        if !vc.isScanning { try? vc.startScanning() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(continuous: continuous, onCode: onCode) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let continuous: Bool
        let onCode: (String) -> Void
        var done = false
        /// In continuous mode each product counts once per session, however often it passes the camera.
        var seen: Set<String> = []
        init(continuous: Bool, onCode: @escaping (String) -> Void) { self.continuous = continuous; self.onCode = onCode }

        func dataScanner(_ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !done else { return }
            for item in addedItems {
                if case let .barcode(b) = item, let value = b.payloadStringValue, !value.isEmpty {
                    if continuous {
                        guard seen.insert(value).inserted else { continue }
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        onCode(value)
                        continue
                    }
                    done = true
                    scanner.stopScanning()
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    onCode(value)
                    return
                }
            }
        }
    }
}


/// "Data from 2017 · check your label", with a Read label button when the screen can take a photo.
struct StaleDataRow: View {
    let date: Date?
    var readLabel: (() -> Void)?

    var body: some View {
        Section {
            Label("Data from \(DataAge.year(date)) · check your label", systemImage: "exclamationmark.circle.fill")
                .font(.subheadline)
                .labelStyle(TintedIconLabelStyle(tint: Theme.pistachio))
                .accessibilityIdentifier("staleData")
            if let readLabel {
                Button(action: readLabel) {
                    Label("Read label", systemImage: "doc.text.viewfinder").foregroundStyle(Theme.fern)
                }
            }
        }
    }
}
