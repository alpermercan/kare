import Vision
import CoreGraphics

/// Görüntüdeki yazıyı bu Mac'te okur; ağ kullanmaz.
enum OCR {
    private static let queue = DispatchQueue(label: "ocr", qos: .utility)

    static func read(_ image: CGImage) async -> String {
        await withCheckedContinuation { done in
            queue.async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.recognitionLanguages = ["tr-TR", "en-US"]
                request.usesLanguageCorrection = true
                try? VNImageRequestHandler(cgImage: image).perform([request])
                done.resume(returning: layout(request.results ?? []))
            }
        }
    }

    /// Parçaları okuma sırasına dizer: aynı satırdakiler yan yana, satırlar alt alta.
    private static func layout(_ found: [VNRecognizedTextObservation]) -> String {
        var rows: [[(CGRect, String)]] = []
        for o in found.sorted(by: { $0.boundingBox.midY > $1.boundingBox.midY }) {
            guard let s = o.topCandidates(1).first?.string else { continue }
            let box = o.boundingBox
            if let last = rows.last?.first?.0, abs(last.midY - box.midY) < min(last.height, box.height) * 0.5 {
                rows[rows.count - 1].append((box, s))
            } else {
                rows.append([(box, s)])
            }
        }
        return rows.map { $0.sorted { $0.0.minX < $1.0.minX }.map(\.1).joined(separator: " ") }
            .joined(separator: "\n")
    }
}
