import CoreGraphics
import Foundation
import TishkaCore
import Vision

/// Text and codes read off a picture with Apple's Vision, on this Mac.
enum ScreenReader {
    /// The lines of text in `image`, in reading order.
    /// - Parameter preferred: the user's languages, most wanted first.
    static func text(in image: CGImage, preferred: [String] = Locale.preferredLanguages) async throws -> [String] {
        try await offMain {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            let languages = languages(preferred: preferred, supported: (try? request.supportedRecognitionLanguages()) ?? [])
            if !languages.isEmpty { request.recognitionLanguages = languages }
            try VNImageRequestHandler(cgImage: image).perform([request])
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.filter { !$0.isEmpty }
        }
    }

    /// What every QR code and barcode in `image` says, each once.
    static func codes(in image: CGImage) async throws -> [String] {
        try await offMain {
            let request = VNDetectBarcodesRequest()
            try VNImageRequestHandler(cgImage: image).perform([request])
            var seen: Set<String> = []
            return (request.results ?? []).compactMap(\.payloadStringValue).filter { !$0.isEmpty && seen.insert($0).inserted }
        }
    }

    /// The languages to read in: the user's own that Vision knows, then English, which is on nearly
    /// every screen. "ru-KZ" is read as Vision's "ru-RU".
    static func languages(preferred: [String], supported: [String]) -> [String] {
        func language(_ identifier: String) -> Substring { identifier.split(separator: "-").first ?? "" }
        var picked: [String] = []
        for wanted in preferred + ["en-US"] {
            guard let match = supported.first(where: { $0 == wanted }) ?? supported.first(where: { language($0) == language(wanted) }) else { continue }
            if !picked.contains(match) { picked.append(match) }
        }
        return picked
    }
}
