import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// CoreImage-backed QR code generation and image decoding.
public enum BridgeQRCode {
    public static func generateCGImage(from string: String, scale: CGFloat = 8) -> CGImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.setValue(Data(string.utf8), forKey: "inputMessage")
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return context.createCGImage(scaled, from: scaled.extent)
    }

    #if os(macOS)
    public static func generateNSImage(from string: String, size: NSSize = NSSize(width: 240, height: 240)) -> NSImage? {
        guard let cgImage = generateCGImage(from: string) else { return nil }
        return NSImage(cgImage: cgImage, size: size)
    }
    #endif

    public static func decode(cgImage: CGImage) -> String? {
        let ciImage = CIImage(cgImage: cgImage)
        let context = CIContext()
        let detector = CIDetector(
            ofType: CIDetectorTypeQRCode,
            context: context,
            options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        )
        let features = detector?.features(in: ciImage) ?? []
        for feature in features {
            if let qr = feature as? CIQRCodeFeature, let value = qr.messageString {
                return value
            }
        }
        return nil
    }

    #if os(iOS)
    public static func decode(image: UIImage) -> String? {
        guard let cgImage = image.cgImage else { return nil }
        return decode(cgImage: cgImage)
    }
    #endif
}
