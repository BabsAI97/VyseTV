// Makes every platform's icon, banner and wordmark from branding/rabbit_ears_icon.png.
//
//     swift tool/branding/make_icons.swift          (macOS, run from the repository's root)
//
// The images are committed, so this is only run again when the logo changes.
import AppKit

let navy = NSColor(srgbRed: 0x0b / 255.0, green: 0x1a / 255.0, blue: 0x33 / 255.0, alpha: 1)
let deep = NSColor(srgbRed: 0x04 / 255.0, green: 0x0c / 255.0, blue: 0x1f / 255.0, alpha: 1)
let ink = NSColor(srgbRed: 0xf4 / 255.0, green: 0xf5 / 255.0, blue: 0xfb / 255.0, alpha: 1)
let accent = NSColor(srgbRed: 0x2f / 255.0, green: 0x7c / 255.0, blue: 0xf6 / 255.0, alpha: 1)

guard let art = NSImage(contentsOfFile: "branding/rabbit_ears_icon.png")?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fatalError("branding/rabbit_ears_icon.png is missing: run this from the repository's root")
}

/// A w by h PNG drawn by [draw]. [opaque] leaves out the alpha channel (the App Stores ask for that).
func png(_ w: Int, _ h: Int, opaque: Bool, _ draw: (CGContext, CGFloat, CGFloat) -> Void) -> Data {
    let info = opaque ? CGImageAlphaInfo.noneSkipLast.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)!
    ctx.interpolationQuality = .high
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    draw(ctx, CGFloat(w), CGFloat(h))
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

func save(_ path: String, _ data: Data) {
    let url = URL(fileURLWithPath: path)
    try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! data.write(to: url)
    print(path)
}

/// The logo to the edges: for the launchers that cut their own shape.
func square(_ s: Int, opaque: Bool = true) -> Data {
    png(s, s, opaque: opaque) { c, w, h in c.draw(art, in: CGRect(x: 0, y: 0, width: w, height: h)) }
}

func rounded(_ c: CGContext, _ rect: CGRect) {
    c.saveGState()
    c.addPath(CGPath(roundedRect: rect, cornerWidth: rect.width * 0.225, cornerHeight: rect.width * 0.225, transform: nil))
    c.clip()
    c.draw(art, in: rect)
    c.restoreGState()
}

/// A rounded tile on nothing, [inset] being the empty margin as a share of the side.
func tile(_ s: Int, inset: CGFloat = 0) -> Data {
    png(s, s, opaque: false) { c, w, h in rounded(c, CGRect(x: w * inset, y: h * inset, width: w * (1 - 2 * inset), height: h * (1 - 2 * inset))) }
}

/// The navy behind banners: lit a little from the middle.
func background(_ c: CGContext, _ w: CGFloat, _ h: CGFloat) {
    let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [navy.cgColor, deep.cgColor] as CFArray, locations: [0, 1])!
    c.drawRadialGradient(g, startCenter: CGPoint(x: w / 2, y: h / 2), startRadius: 0,
                         endCenter: CGPoint(x: w / 2, y: h / 2), endRadius: max(w, h) * 0.65, options: [.drawsAfterEndLocation])
}

/// The tile and the name side by side, centred.
func banner(_ w: Int, _ h: Int, opaque: Bool = true, behind: Bool = true, share: CGFloat = 0.6) -> Data {
    png(w, h, opaque: opaque) { c, fw, fh in
        if behind { background(c, fw, fh) }
        var side = fh * share
        func words(_ size: CGFloat) -> NSAttributedString {
            let font = NSFont.systemFont(ofSize: size, weight: .heavy)
            let s = NSMutableAttributedString(string: "Rabbit Ears", attributes: [.font: font, .foregroundColor: ink])
            s.addAttribute(.foregroundColor, value: accent, range: NSRange(location: 7, length: 4))
            return s
        }
        var text = words(side * 0.42)
        var gap = side * 0.18
        let total = side + gap + text.size().width
        if total > fw * 0.9 {
            let k = fw * 0.9 / total
            side *= k
            gap *= k
            text = words(side * 0.42)
        }
        let x = (fw - side - gap - text.size().width) / 2
        rounded(c, CGRect(x: x, y: (fh - side) / 2, width: side, height: side))
        text.draw(at: CGPoint(x: x + side + gap, y: (fh - text.size().height) / 2))
    }
}

/// One .ico holding PNGs of each size.
func ico(_ sizes: [Int]) -> Data {
    let images = sizes.map { tile($0) }
    var out = Data()
    func u16(_ v: Int) { out.append(UInt8(v & 255)); out.append(UInt8((v >> 8) & 255)) }
    func u32(_ v: Int) { u16(v & 0xffff); u16(v >> 16) }
    u16(0); u16(1); u16(sizes.count)
    var offset = 6 + 16 * sizes.count
    for (s, d) in zip(sizes, images) {
        out.append(UInt8(s & 255)); out.append(UInt8(s & 255)); out.append(0); out.append(0)
        u16(1); u16(32); u32(d.count); u32(offset)
        offset += d.count
    }
    images.forEach { out.append($0) }
    return out
}

func size(of path: String) -> (Int, Int) {
    let rep = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: path)))!
    return (rep.pixelsWide, rep.pixelsHigh)
}

func files(_ dir: String, _ keep: (String) -> Bool) -> [String] {
    try! FileManager.default.contentsOfDirectory(atPath: dir).filter(keep).map { "\(dir)/\($0)" }
}

// In the app
save("assets/brand/rabbit_ears.png", tile(512))

// LG webOS (LG's sizes: 80 and 130)
save("webos/meta/icon.png", square(80))
save("webos/meta/largeIcon.png", square(130))

// Samsung Tizen, Linux, Windows
save("tizen/shared/res/ic_launcher.png", square(512))
save("linux/packaging/vysetv.png", tile(256))
save("windows/runner/resources/app_icon.ico", ico([16, 32, 48, 64, 128, 256]))

// Android
for (density, s) in [("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)] {
    save("android/app/src/main/res/mipmap-\(density)/ic_launcher.png", tile(s))
}
save("android/app/src/main/res/drawable-xhdpi/tv_banner.png", banner(320, 180, share: 0.5))

// iOS: each file keeps the size it had
for path in files("ios/Runner/Assets.xcassets/AppIcon.appiconset", { $0.hasSuffix(".png") }) {
    save(path, square(size(of: path).0))
}

// macOS draws no shape of its own
for path in files("macos/Runner/Assets.xcassets/AppIcon.appiconset", { $0.hasSuffix(".png") }) {
    save(path, tile(size(of: path).0, inset: 0.1))
}

// Web
save("web/favicon.png", tile(16))
for s in [192, 512] {
    save("web/icons/Icon-\(s).png", square(s))
    // maskable: the logo inside the safe circle
    save("web/icons/Icon-maskable-\(s).png", png(s, s, opaque: true) { c, w, h in
        c.setFillColor(deep.cgColor)
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        rounded(c, CGRect(x: w * 0.1, y: h * 0.1, width: w * 0.8, height: h * 0.8))
    })
}

// Apple TV: an icon is two layers the system tilts (background behind, tile in front)
let atv = "tvos/Runner/Assets.xcassets/AppIcon.brandassets"
for stack in ["App Icon - App Store.imagestack", "App Icon.imagestack"] {
    for path in files("\(atv)/\(stack)/Back.imagestacklayer/Content.imageset", { $0.hasSuffix(".png") }) {
        let (w, h) = size(of: path)
        save(path, png(w, h, opaque: true) { c, fw, fh in background(c, fw, fh) })
    }
    for path in files("\(atv)/\(stack)/Front.imagestacklayer/Content.imageset", { $0.hasSuffix(".png") }) {
        let (w, h) = size(of: path)
        save(path, png(w, h, opaque: false) { c, fw, fh in
            let side = fh * 0.8
            rounded(c, CGRect(x: (fw - side) / 2, y: (fh - side) / 2, width: side, height: side))
        })
    }
}
for set in ["Top Shelf Image.imageset", "Top Shelf Image Wide.imageset"] {
    for path in files("\(atv)/\(set)", { $0.hasSuffix(".png") }) {
        let (w, h) = size(of: path)
        save(path, banner(w, h, share: 0.5))
    }
}

// Repository artwork
save("branding/rabbit_ears_wordmark.png", banner(1000, 240, opaque: false, behind: false, share: 0.8))
