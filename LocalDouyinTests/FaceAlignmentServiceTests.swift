import CoreGraphics
import XCTest
@testable import LocalDouyin

final class FaceAlignmentServiceTests: XCTestCase {
    func testAlignedChipMapsLandmarksNearTemplate() throws {
        let side = 400
        guard let source = Self.syntheticFaceImage(side: side) else {
            throw XCTSkip("无法创建测试图像")
        }

        let landmarks = FaceAlignmentService.LandmarkPoints(
            leftEye: CGPoint(x: 140, y: 160),
            rightEye: CGPoint(x: 260, y: 160),
            nose: CGPoint(x: 200, y: 220),
            leftMouth: CGPoint(x: 160, y: 290),
            rightMouth: CGPoint(x: 240, y: 290)
        )

        guard let aligned = FaceAlignmentService.alignedFaceImage(from: source, landmarks: landmarks) else {
            XCTFail("对齐失败")
            return
        }

        XCTAssertEqual(aligned.width, FaceEmbeddingSchema.arcFaceInputSize)
        XCTAssertEqual(aligned.height, FaceEmbeddingSchema.arcFaceInputSize)

        let centerVariance = Self.luminanceVariance(of: aligned, region: CGRect(x: 30, y: 30, width: 52, height: 52))
        let cornerVariance = Self.luminanceVariance(of: aligned, region: CGRect(x: 0, y: 0, width: 20, height: 20))
        XCTAssertGreaterThan(centerVariance, cornerVariance * 0.5)
        XCTAssertGreaterThan(centerVariance, 100)
    }

    func testPortraitFallbackChipContainsFaceRegion() throws {
        let side = 640
        guard let source = Self.syntheticFaceImage(side: side) else {
            throw XCTSkip("无法创建测试图像")
        }

        let box = NormalizedRect(x: 0.25, y: 0.2, width: 0.5, height: 0.55)
        guard let chip = FaceAlignmentService.resolveAlignedChip(
            from: source,
            boundingBox: box,
            landmarks: nil
        ) else {
            XCTFail("fallback chip 失败")
            return
        }

        XCTAssertEqual(chip.width, FaceEmbeddingSchema.arcFaceInputSize)
        let variance = Self.luminanceVariance(of: chip, region: CGRect(x: 20, y: 20, width: 72, height: 72))
        XCTAssertGreaterThan(variance, 50)
    }

    private static func syntheticFaceImage(side: Int) -> CGImage? {
        guard let context = CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        context.setFillColor(CGColor(gray: 0.15, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))

        let face = CGRect(x: CGFloat(side) * 0.2, y: CGFloat(side) * 0.15, width: CGFloat(side) * 0.6, height: CGFloat(side) * 0.7)
        context.setFillColor(CGColor(red: 0.92, green: 0.78, blue: 0.66, alpha: 1))
        context.fillEllipse(in: face)

        context.setFillColor(.black)
        context.fillEllipse(in: CGRect(x: face.minX + face.width * 0.22, y: face.minY + face.height * 0.28, width: 26, height: 18))
        context.fillEllipse(in: CGRect(x: face.minX + face.width * 0.58, y: face.minY + face.height * 0.28, width: 26, height: 18))
        context.fillEllipse(in: CGRect(x: face.midX - 8, y: face.midY - 4, width: 16, height: 22))
        context.fillEllipse(in: CGRect(x: face.midX - 34, y: face.maxY - face.height * 0.22, width: 22, height: 12))
        context.fillEllipse(in: CGRect(x: face.midX + 12, y: face.maxY - face.height * 0.22, width: 22, height: 12))

        return context.makeImage()
    }

    private static func luminanceVariance(of image: CGImage, region: CGRect) -> Float {
        let sample = 32
        guard let context = CGContext(
            data: nil,
            width: sample,
            height: sample,
            bitsPerComponent: 8,
            bytesPerRow: sample * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return 0
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: sample, height: sample))
        guard let data = context.data else { return 0 }
        let bytes = data.bindMemory(to: UInt8.self, capacity: sample * sample * 4)

        let scaleX = CGFloat(sample) / CGFloat(image.width)
        let scaleY = CGFloat(sample) / CGFloat(image.height)
        let mapped = CGRect(
            x: region.minX * scaleX,
            y: region.minY * scaleY,
            width: region.width * scaleX,
            height: region.height * scaleY
        )

        var sum: Float = 0
        var sumSq: Float = 0
        var count: Float = 0
        let x0 = max(0, Int(mapped.minX))
        let y0 = max(0, Int(mapped.minY))
        let x1 = min(sample, Int(mapped.maxX))
        let y1 = min(sample, Int(mapped.maxY))
        for y in y0..<y1 {
            for x in x0..<x1 {
                let offset = (y * sample + x) * 4
                let luminance = 0.299 * Float(bytes[offset])
                    + 0.587 * Float(bytes[offset + 1])
                    + 0.114 * Float(bytes[offset + 2])
                sum += luminance
                sumSq += luminance * luminance
                count += 1
            }
        }
        guard count > 0 else { return 0 }
        let mean = sum / count
        return max(0, sumSq / count - mean * mean)
    }
}
