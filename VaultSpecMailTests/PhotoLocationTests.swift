import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import VaultSpecMail

/// Photos attached from the library lose where they were taken; the picture and its orientation stay.
struct PhotoLocationTests {
    private func jpegWithLocation() throws -> Data {
        let ctx = try #require(CGContext(data: nil, width: 8, height: 6, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.setFillColor(CGColor(red: 0.8, green: 0.1, blue: 0.1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 6))
        let image = try #require(ctx.makeImage())
        let out = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil))
        let props: [CFString: Any] = [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 12.97, kCGImagePropertyGPSLatitudeRef: "N",
                                            kCGImagePropertyGPSLongitude: 77.59, kCGImagePropertyGPSLongitudeRef: "E"],
        ]
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))
        return out as Data
    }

    private func properties(_ data: Data) throws -> [CFString: Any] {
        let src = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        return try #require(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any])
    }

    @Test func locationIsRemovedAndOrientationKept() throws {
        let original = try jpegWithLocation()
        #expect(try properties(original)[kCGImagePropertyGPSDictionary] != nil)
        let clean = try #require(ComposeView.withoutLocation(original))
        let props = try properties(clean)
        #expect(props[kCGImagePropertyGPSDictionary] == nil)
        #expect(props[kCGImagePropertyOrientation] as? Int == 6)
        #expect(props[kCGImagePropertyPixelWidth] as? Int == 8)
    }

    @Test func noLocationComesBackUnchanged() throws {
        let original = try jpegWithLocation()
        let clean = try #require(ComposeView.withoutLocation(original))
        #expect(ComposeView.withoutLocation(clean) == clean)
    }

    @Test func notAnImageIsLeftAlone() {
        #expect(ComposeView.withoutLocation(Data("not a picture".utf8)) == nil)
    }
}
