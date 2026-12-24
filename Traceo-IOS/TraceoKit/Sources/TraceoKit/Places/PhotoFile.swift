import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum PhotoFile {
    /// Taille gardée par le serveur : inutile d'envoyer plus.
    static let side = 2048

    /// Photo prête à l'envoi : redressée, réduite, en JPEG (le serveur refuse le HEIC), sans aucune
    /// métadonnée. L'endroit où elle a été prise ne quitte donc pas l'appareil. `nil` : illisible.
    public static func prepare(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let result = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(result, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? result as Data : nil
    }
}
