import CoreGraphics
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// 将视频帧 / 缩略图转为无 Alpha 通道的 RGB，再编码 JPEG，避免 ImageIO 的 AlphaLast 警告。
enum OpaqueJPEGEncoder {
    static func jpegData(from cgImage: CGImage, compressionQuality: CGFloat) -> Data? {
        guard let rgb = rasterizeOpaqueRGB(from: cgImage) else { return nil }
        return encodeJPEG(from: rgb, compressionQuality: compressionQuality)
    }

    static func jpegData(from image: UIImage, compressionQuality: CGFloat) -> Data? {
        if let cgImage = image.cgImage {
            return jpegData(from: cgImage, compressionQuality: compressionQuality)
        }

        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = image.scale
        let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
        let rendered = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
        guard let cgImage = rendered.cgImage else { return nil }
        return jpegData(from: cgImage, compressionQuality: compressionQuality)
    }

    static func scaledOpaqueRGBImage(from image: CGImage, maxEdge: Int) -> CGImage? {
        let longEdge = max(image.width, image.height)
        guard longEdge > 0 else { return nil }

        if longEdge <= maxEdge {
            return rasterizeOpaqueRGB(from: image)
        }

        let scale = CGFloat(maxEdge) / CGFloat(longEdge)
        let newWidth = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let newHeight = max(1, Int((CGFloat(image.height) * scale).rounded()))

        guard let context = rgbContext(width: newWidth, height: newHeight) else {
            return nil
        }

        context.interpolationQuality = .high
        context.draw(
            image,
            in: CGRect(x: 0, y: 0, width: newWidth, height: newHeight)
        )
        return context.makeImage()
    }

    /// 始终 rasterize 为 32-bit RGBX（`noneSkipLast`）。iOS 不支持 24-bit `kCGImageAlphaNone` 的 bitmap context。
    static func rasterizeOpaqueRGB(from image: CGImage) -> CGImage? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }

        guard let context = rgbContext(width: width, height: height) else {
            return nil
        }

        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private static func rgbContext(width: Int, height: Int) -> CGContext? {
        CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )
    }

    private static func encodeJPEG(from cgImage: CGImage, compressionQuality: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }

        let quality = CGFloat(max(0, min(1, compressionQuality)))
        let properties = [
            kCGImageDestinationLossyCompressionQuality: quality
        ] as CFDictionary

        CGImageDestinationAddImage(destination, cgImage, properties)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
