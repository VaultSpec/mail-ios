import CoreGraphics
import ImageIO
import Foundation
import UniformTypeIdentifiers
// The Mail icon (web/public/landing/mail.svg) full-bleed at 1024: iOS rounds the corners itself.
let size = 1024, s = CGFloat(size) / 108
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
ctx.translateBy(x: 0, y: CGFloat(size)); ctx.scaleBy(x: 1, y: -1)
ctx.setFillColor(CGColor(srgbRed: 0xA3/255, green: 0x24/255, blue: 0x2B/255, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
// Bars on a layer, envelope cut out of them
ctx.beginTransparencyLayer(auxiliaryInfo: nil)
ctx.setFillColor(CGColor(gray: 1, alpha: 1))
let bars: [(CGFloat, CGFloat)] = [(21,34),(27,42),(33,52),(39,62),(45,72),(51,78),(57,78),(63,72),(69,62),(75,52),(81,42),(87,34)]
for (cx, h) in bars { ctx.addPath(CGPath(roundedRect: CGRect(x: (cx-2)*s, y: (54-h/2)*s, width: 4*s, height: h*s), cornerWidth: 2*s, cornerHeight: 2*s, transform: nil)) }
ctx.fillPath()
ctx.setBlendMode(.clear); ctx.setLineWidth(4.5*s); ctx.setLineCap(.round); ctx.setLineJoin(.round)
ctx.addPath(CGPath(roundedRect: CGRect(x: 31*s, y: 38*s, width: 46*s, height: 32*s), cornerWidth: 4*s, cornerHeight: 4*s, transform: nil))
ctx.move(to: CGPoint(x: 33*s, y: 41*s)); ctx.addLine(to: CGPoint(x: 54*s, y: 57*s)); ctx.addLine(to: CGPoint(x: 75*s, y: 41*s))
ctx.strokePath()
ctx.endTransparencyLayer()
let img = ctx.makeImage()!
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, img, nil); CGImageDestinationFinalize(dest)
