import UIKit
import UniformTypeIdentifiers

/// "Share → Body" from TikTok, Instagram, Safari or Photos. Saves the link (and any video) to the shared inbox and
/// closes; the app reads the recipe the next time it's opened. No network, no keys, nothing slow in here.
final class ShareViewController: UIViewController {
    private let label = UILabel()
    private let icon = UIImageView()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.black.withAlphaComponent(0.25)
        let card = UIView()
        card.backgroundColor = .systemBackground
        card.layer.cornerRadius = 22
        card.translatesAutoresizingMaskIntoConstraints = false
        icon.image = UIImage(systemName: "fork.knife.circle.fill")
        icon.tintColor = UIColor(red: 0x3E / 255, green: 0x9F / 255, blue: 0x6B / 255, alpha: 1)
        icon.contentMode = .scaleAspectFit
        label.text = "Saving…"
        label.font = .preferredFont(forTextStyle: .headline)
        label.textAlignment = .center
        label.numberOfLines = 0
        let stack = UIStackView(arrangedSubviews: [icon, label])
        stack.axis = .vertical
        stack.spacing = 12
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        view.addSubview(card)
        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            card.widthAnchor.constraint(equalToConstant: 260),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -20),
            icon.heightAnchor.constraint(equalToConstant: 44),
            icon.widthAnchor.constraint(equalToConstant: 44),
        ])
        Task { await collect() }
    }

    private func collect() async {
        var pending = RecipeInbox.Pending()
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        for item in items {
            if let text = item.attributedContentText?.string, !text.isEmpty { pending.text += text + "\n" }
            for provider in item.attachments ?? [] {
                if pending.videoFile.isEmpty, provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier),
                   let name = await copyMovie(provider) {
                    pending.videoFile = name
                } else if pending.link.isEmpty, provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                          let url = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL, !url.isFileURL {
                    pending.link = url.absoluteString
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                          let text = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String {
                    pending.text += text + "\n"
                }
            }
        }
        if pending.link.isEmpty, let url = RecipeInbox.firstLink(in: pending.text) { pending.link = url.absoluteString }
        pending.text = pending.text.trimmingCharacters(in: .whitespacesAndNewlines)

        let message: String?
        if pending.link.isEmpty && pending.videoFile.isEmpty {
            message = "No link or video to save."
        } else {
            do {
                try RecipeInbox.add(pending)
                message = nil
            } catch {
                message = "Couldn't save. Try again, or paste the link in Body."
            }
        }
        icon.image = UIImage(systemName: message == nil ? "checkmark.circle.fill" : "xmark.circle.fill")
        label.text = message ?? "Saved. Open Body to see the recipe."
        try? await Task.sleep(for: .seconds(message == nil ? 1.2 : 1.8))
        extensionContext?.completeRequest(returningItems: nil)
    }

    /// The provider's file is deleted when the callback returns, so copy it into the inbox inside it.
    private func copyMovie(_ provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { c in
            _ = provider.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { url, _ in
                guard let url else { return c.resume(returning: nil) }
                let target = RecipeInbox.newVideo(ext: url.pathExtension)
                do {
                    try FileManager.default.copyItem(at: url, to: target.url)
                    c.resume(returning: target.name)
                } catch {
                    c.resume(returning: nil)
                }
            }
        }
    }
}
