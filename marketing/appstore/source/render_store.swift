// App Store screenshots for VaultSpec Mail: real captures from the sample mailbox, in the Security envelope look.
//
// Paper (#fbfbf8) and navy ink (#16213a), an IBM Plex Sans headline and a lighter line under it, the capture in
// a slim device frame. The dark shot uses the app's dark background (#0d1322).
//
// Captures go in marketing/appstore/raw (simulator, -demo, status bar 9:41):
//   iphone-<name>.png 1320×2868 (iPhone 17 Pro Max), ipad-<name>.png 2064×2752 (iPad Pro 13-inch)
// Run from the repo: swift marketing/appstore/source/render_store.swift
import AppKit
import CoreText

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    .appendingPathComponent("../../..").standardized
let raw = root.appendingPathComponent("marketing/appstore/raw")
let out = root.appendingPathComponent("marketing/appstore")
let fonts = root.appendingPathComponent("VaultSpecMail/Resources/fonts")

for f in ["IBMPlexSans-Variable.ttf"] {
    CTFontManagerRegisterFontsForURL(fonts.appendingPathComponent(f) as CFURL, .process, nil)
}

func rgb(_ hex: Int, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}

/// A variable font at a weight (the wght axis, 100–900).
func font(_ family: String, _ size: CGFloat, _ weight: CGFloat) -> CTFont {
    let base = CTFontCreateWithName(family as CFString, size, nil)
    let wght = 0x7767_6874 // 'wght'
    return CTFontCreateCopyWithAttributes(base, size, nil,
        CTFontDescriptorCreateWithAttributes([kCTFontVariationAttribute: [wght: weight]] as CFDictionary))
}

struct Shot { let stem, headline, line: String; let dark: Bool }
let shots = [
    Shot(stem: "list", headline: "Your inbox,\nsealed for you alone.", line: "Opened and sorted only on your devices, never on a server.", dark: false),
    Shot(stem: "reader", headline: "It always says\nwhy it’s here.", line: "Primary, Work, Newsletters and more, sorted on the device.", dark: false),
    Shot(stem: "compose", headline: "Write to anyone.", line: "End-to-end encrypted to VaultSpec addresses. Signed and sent over TLS to everyone else.", dark: false),
    Shot(stem: "drawer", headline: "Every section\nin one place.", line: "Make your own sections and rules. They follow you to every device.", dark: false),
    Shot(stem: "dark", headline: "Easy on the eyes\nat night.", line: "Light, dark, or the same as your device.", dark: true),
]

/// Draws text top-down in a box; returns the height used.
@discardableResult
func draw(_ text: String, font: CTFont, color: CGColor, in ctx: CGContext, x: CGFloat, top: CGFloat, width: CGFloat, canvasH: CGFloat, lineGap: CGFloat) -> CGFloat {
    let para = NSMutableParagraphStyle()
    para.lineSpacing = lineGap
    let s = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: para])
    let setter = CTFramesetterCreateWithAttributedString(s)
    let size = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(), nil, CGSize(width: width, height: .greatestFiniteMagnitude), nil)
    let path = CGPath(rect: CGRect(x: x, y: canvasH - top - size.height, width: width, height: size.height), transform: nil)
    CTFrameDraw(CTFramesetterCreateFrame(setter, CFRange(), path, nil), ctx)
    return size.height
}

@discardableResult
func render(kind: String, shot: Shot, index: Int) -> Bool {
    let src = raw.appendingPathComponent("\(kind)-\(shot.stem).png")
    guard let img = NSImage(contentsOf: src)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        print("skipped \(src.lastPathComponent) (no capture)"); return false
    }
    let phone = kind == "iphone"
    let (W, H): (CGFloat, CGFloat) = phone ? (1320, 2868) : (2064, 2752)
    let ctx = CGContext(data: nil, width: Int(W), height: Int(H), bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let bg = shot.dark ? rgb(0x0D1322) : rgb(0xFBFBF8)
    let ink = shot.dark ? rgb(0xEEF1F7) : rgb(0x16213A)
    let muted = shot.dark ? rgb(0xA0AAC0) : rgb(0x56607A)
    ctx.setFillColor(bg)
    ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))

    let pad = W * (phone ? 0.08 : 0.09)
    var y = H * 0.05
    // The seal tile and the app's name
    let tile = W * 0.022
    ctx.setFillColor(rgb(0xA3242B))
    ctx.addPath(CGPath(roundedRect: CGRect(x: pad, y: H - y - tile, width: tile, height: tile), cornerWidth: tile * 0.24, cornerHeight: tile * 0.24, transform: nil))
    ctx.fillPath()
    draw("VaultSpec Mail", font: font("IBM Plex Sans", W * (phone ? 0.03 : 0.022), 600), color: muted, in: ctx,
         x: pad + tile * 1.5, top: y - tile * 0.2, width: W, canvasH: H, lineGap: 0)
    y += tile + W * (phone ? 0.045 : 0.032)
    y += draw(shot.headline, font: font("IBM Plex Sans", W * (phone ? 0.08 : 0.056), 600), color: ink, in: ctx,
              x: pad, top: y, width: W - 2 * pad, canvasH: H, lineGap: W * 0.006)
    y += W * (phone ? 0.03 : 0.02)
    y += draw(shot.line, font: font("IBM Plex Sans", W * (phone ? 0.037 : 0.026), 400), color: muted, in: ctx,
              x: pad, top: y, width: W - 2 * pad, canvasH: H, lineGap: W * 0.008)
    y += W * (phone ? 0.07 : 0.05)

    // The device: the capture in a slim bezel, running off the bottom edge a little
    let sw = CGFloat(img.width), sh = CGFloat(img.height)
    let bezel = sw * (phone ? 0.022 : 0.016)
    let radius = sw * (phone ? 0.13 : 0.035)
    let devW = sw + 2 * bezel, devH = sh + 2 * bezel
    let room = H - y + H * 0.07
    let scale = min(W * (phone ? 0.84 : 0.82) / devW, room / devH)
    let dw = devW * scale, dh = devH * scale
    let dx = (W - dw) / 2, dyTop = y
    let rect = CGRect(x: dx, y: H - dyTop - dh, width: dw, height: dh)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -W * 0.012), blur: W * 0.05, color: rgb(0x0A0E1E, shot.dark ? 0.6 : 0.22))
    ctx.setFillColor(shot.dark ? rgb(0x3C4254) : rgb(0x1C202C))
    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: (radius + bezel) * scale, cornerHeight: (radius + bezel) * scale, transform: nil))
    ctx.fillPath()
    ctx.restoreGState()

    let screen = rect.insetBy(dx: bezel * scale, dy: bezel * scale)
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: screen, cornerWidth: radius * scale, cornerHeight: radius * scale, transform: nil))
    ctx.clip()
    ctx.interpolationQuality = .high
    ctx.draw(img, in: screen)
    ctx.restoreGState()

    let dest = out.appendingPathComponent(String(format: "%@-%02d-%@.png", kind, index, shot.stem))
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: dest)
    print("wrote marketing/appstore/\(dest.lastPathComponent)")
    return true
}

for kind in ["iphone", "ipad"] {
    var n = 1
    for s in shots where render(kind: kind, shot: s, index: n) { n += 1 }
}
