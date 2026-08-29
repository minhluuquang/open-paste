import Foundation
import ImageIO
import VisionKit

/// Extracts searchable text from encoded clipboard image data without network access.
public protocol ImageTextRecognizing: Sendable {
    func recognizeText(in imageData: Data) async throws -> String?
}

/// Reuses one VisionKit image analyzer for system-supported on-device text recognition.
public actor VisionKitImageTextRecognizer: ImageTextRecognizing {
    private let analyzer = ImageAnalyzer()

    public init() {}

    public func recognizeText(in imageData: Data) async throws -> String? {
        guard ImageAnalyzer.isSupported else { return nil }
        guard let imageSource = CGImageSourceCreateWithData(imageData as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(imageSource, 0, nil) else {
            throw ImageTextRecognitionError.invalidImageData
        }

        let orientation = Self.imageOrientation(from: imageSource)
        let configuration = ImageAnalyzer.Configuration([.text])
        let analysis = try await analyzer.analyze(
            image,
            orientation: orientation,
            configuration: configuration
        )
        return analysis.transcript
    }

    private static func imageOrientation(from source: CGImageSource) -> CGImagePropertyOrientation {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let rawOrientation = properties[kCGImagePropertyOrientation] as? NSNumber,
              let orientation = CGImagePropertyOrientation(rawValue: rawOrientation.uint32Value) else {
            return .up
        }
        return orientation
    }
}

private enum ImageTextRecognitionError: LocalizedError {
    case invalidImageData

    var errorDescription: String? {
        "OpenPaste image text recognition could not decode the captured image data."
    }
}
