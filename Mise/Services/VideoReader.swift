import AVFoundation
import Speech
import UIKit
import Vision

/// What the phone can read out of a recipe video by itself (free and on device): text shown on screen (Vision OCR),
/// what is said (Apple speech recognition, with OpenAI transcription as the fallback), and a few frames for the model.
struct VideoEvidence {
    var onScreenText = ""
    var transcript = ""
    var frames: [UIImage] = []
}

enum VideoReader {
    /// How many frames go to the model (low detail, ~a few hundred tokens each).
    static let framesForModel = 6
    /// Tests turn this off: the speech permission prompt would block an unattended run (OpenAI is used instead).
    nonisolated(unsafe) static var useOnDeviceSpeech = true

    static func read(video url: URL, needTranscript: Bool, ai: AIService?, stage: @MainActor (String) -> Void) async -> VideoEvidence {
        let asset = AVURLAsset(url: url)
        var out = VideoEvidence()
        await stage("Reading on-screen text…")
        let images = await frames(of: asset)
        out.onScreenText = await onScreenText(images)
        out.frames = pick(images, count: framesForModel).map { UIImage(cgImage: $0) }
        if needTranscript {
            await stage("Listening…")
            out.transcript = await transcript(of: asset, ai: ai)
        }
        return out
    }

    /// Text in still images (photo-carousel recipe cards).
    static func text(in images: [UIImage]) async -> String {
        await onScreenText(images.compactMap(\.cgImage))
    }

    // MARK: Frames

    /// One frame every ~2 s (6 to 36 frames), so captions that flash by are still caught.
    static func sampleTimes(duration: Double) -> [Double] {
        guard duration > 0 else { return [0] }
        let count = min(36, max(6, Int(duration / 2)))
        let step = duration / Double(count)
        return (0..<count).map { (Double($0) + 0.5) * step }
    }

    private static func frames(of asset: AVURLAsset) async -> [CGImage] {
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1280, height: 1280)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        var images: [CGImage] = []
        for t in sampleTimes(duration: duration.isFinite ? duration : 0) {
            if let (image, _) = try? await generator.image(at: CMTime(seconds: t, preferredTimescale: 600)) { images.append(image) }
        }
        return images
    }

    static func pick<T>(_ items: [T], count: Int) -> [T] {
        guard items.count > count, count > 0 else { return items }
        return (0..<count).map { items[Int((Double($0) + 0.5) * Double(items.count) / Double(count))] }
    }

    // MARK: On-screen text

    private static func onScreenText(_ images: [CGImage]) async -> String {
        await Task.detached(priority: .userInitiated) {
            var perFrame: [[String]] = []
            for image in images {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.automaticallyDetectsLanguage = true
                try? VNImageRequestHandler(cgImage: image).perform([request])
                let lines = (request.results ?? []).compactMap { obs -> String? in
                    guard let top = obs.topCandidates(1).first, top.confidence >= 0.4 else { return nil }
                    return top.string
                }
                perFrame.append(lines)
            }
            return mergeLines(perFrame)
        }.value
    }

    /// Joins OCR lines from consecutive frames: drops repeats, app watermarks and handles, and keeps the
    /// longest version of a caption that types itself out ("2 cups" then "2 cups flour").
    static func mergeLines(_ frames: [[String]], maxChars: Int = 5000) -> String {
        var kept: [String] = []
        var keys: [String] = []
        for lines in frames {
            for raw in lines {
                let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                let key = normalize(line)
                guard key.count >= 2, !isWatermark(line, key: key) else { continue }
                if keys.contains(key) { continue }
                // Same caption typing itself out: grows word by word ("salt" and "salted butter" stay apart).
                if let i = keys.lastIndex(where: { key.hasPrefix($0 + " ") || $0.hasPrefix(key + " ") }) {
                    if key.count > keys[i].count { keys[i] = key; kept[i] = line }
                    continue
                }
                keys.append(key)
                kept.append(line)
            }
        }
        var out = ""
        for line in kept {
            guard out.count + line.count < maxChars else { break }
            out += (out.isEmpty ? "" : "\n") + line
        }
        return out
    }

    private static func normalize(_ s: String) -> String {
        s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == " " }
            .map(String.init).joined().split(separator: " ").joined(separator: " ")
    }

    private static func isWatermark(_ line: String, key: String) -> Bool {
        if ["tiktok", "instagram", "reels", "original audio", "follow", "like", "share", "comment"].contains(key) { return true }
        if key.hasPrefix("tiktok ") || key.hasSuffix(" tiktok") { return true }
        let t = line.trimmingCharacters(in: .whitespaces)
        return t.hasPrefix("@") && !t.contains(" ")
    }

    // MARK: Speech

    static func transcript(of asset: AVURLAsset, ai: AIService?) async -> String {
        guard let audio = try? await exportAudio(asset) else { return "" }
        defer { try? FileManager.default.removeItem(at: audio) }
        do {
            guard useOnDeviceSpeech else { throw SpeechError.unavailable }
            return try await onDeviceTranscript(audio)
        } catch SpeechError.noSpeech {
            return ""   // music-only video: nothing to send anywhere
        } catch {
            guard let ai, !ai.apiKey.isEmpty else { return "" }
            return (try? await ai.transcribe(audio: audio)) ?? ""
        }
    }

    /// Audio track as .m4a (first 10 minutes), or nil if the video is silent.
    static func exportAudio(_ asset: AVURLAsset) async throws -> URL? {
        guard !(try await asset.loadTracks(withMediaType: .audio)).isEmpty,
              let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { return nil }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).m4a")
        session.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: 600, preferredTimescale: 600))
        if #available(iOS 18, *) {
            try await session.export(to: out, as: .m4a)
        } else {
            session.outputURL = out
            session.outputFileType = .m4a
            await session.export()
            guard session.status == .completed else { throw session.error ?? URLError(.cannotCreateFile) }
        }
        return out
    }

    enum SpeechError: Error { case unavailable, noSpeech }

    /// Apple's on-device recognizer: free, private, no length limit. Server recognition is skipped (1-minute cap).
    private static func onDeviceTranscript(_ audio: URL) async throws -> String {
        let status = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
        guard status == .authorized,
              let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else { throw SpeechError.unavailable }
        let request = SFSpeechURLRecognitionRequest(url: audio)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        request.taskHint = .dictation

        let once = Once()
        return try await withCheckedThrowingContinuation { (c: CheckedContinuation<String, Error>) in
            let task = recognizer.recognitionTask(with: request) { result, error in
                if let result, result.isFinal {
                    once.run { c.resume(returning: result.bestTranscription.formattedString) }
                } else if let error {
                    // 1110 = "No speech detected"
                    let noSpeech = (error as NSError).code == 1110
                    once.run { noSpeech ? c.resume(throwing: SpeechError.noSpeech) : c.resume(throwing: error) }
                }
            }
            Task {
                try? await Task.sleep(for: .seconds(120))
                task.cancel()
                once.run { c.resume(throwing: SpeechError.unavailable) }
            }
        }
    }

    /// Runs its block at most once, from any thread.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func run(_ block: () -> Void) {
            lock.lock()
            defer { lock.unlock() }
            guard !done else { return }
            done = true
            block()
        }
    }
}
