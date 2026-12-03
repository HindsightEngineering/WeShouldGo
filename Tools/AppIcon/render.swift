import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// We Should Go app icon: a smiling suitcase on a sunny sky, with a paper plane looping overhead.
enum Variant { case light, dark, tinted }

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

func draw(_ variant: Variant, size: Int) -> CGImage {
    let s = CGFloat(size)
    let space = variant == .tinted ? CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)! : CGColorSpace(name: CGColorSpace.sRGB)!
    let info = variant == .tinted ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue
    let ctx: CGContext
    if variant == .tinted {
        ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)!
    } else {
        ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)!
    }
    // Work in a 1024 top-left coordinate space.
    ctx.translateBy(x: 0, y: s)
    ctx.scaleBy(x: s / 1024, y: -s / 1024)

    // Sky
    if variant == .light {
        let sky = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [color(0x6FCBFF), color(0xB9E6FF), color(0xFFE3A3)] as CFArray, locations: [0, 0.55, 1])!
        ctx.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: 1024), options: [])
    } else if variant == .dark {
        // Dark appearance: transparent background so the system background shows through.
    } else {
        ctx.setFillColor(color(0x000000))
        ctx.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
    }

    func fill(_ path: CGPath, _ c: CGColor) { ctx.addPath(path); ctx.setFillColor(c); ctx.fillPath() }
    func tone(_ light: UInt32, dark: UInt32? = nil, gray: CGFloat) -> CGColor {
        switch variant {
        case .light: color(light)
        case .dark: color(dark ?? light)
        case .tinted: CGColor(gray: gray, alpha: 1)
        }
    }

    // Sun
    fill(CGPath(ellipseIn: CGRect(x: 700, y: 110, width: 210, height: 210), transform: nil), tone(0xFFD45C, dark: 0xFFC94A, gray: 0.55))
    // Clouds
    for (x, y, w) in [(110.0, 210.0, 230.0), (660.0, 360.0, 180.0)] {
        let cloud = CGMutablePath()
        cloud.addEllipse(in: CGRect(x: x, y: y, width: w * 0.55, height: w * 0.4))
        cloud.addEllipse(in: CGRect(x: x + w * 0.3, y: y - w * 0.15, width: w * 0.5, height: w * 0.5))
        cloud.addEllipse(in: CGRect(x: x + w * 0.55, y: y + w * 0.02, width: w * 0.45, height: w * 0.36))
        fill(cloud, tone(0xFFFFFF, dark: 0x8FA3C7, gray: 0.35))
    }

    // Dotted flight path looping from the suitcase to the plane
    ctx.saveGState()
    let trail = CGMutablePath()
    trail.move(to: CGPoint(x: 520, y: 420))
    trail.addCurve(to: CGPoint(x: 300, y: 330), control1: CGPoint(x: 520, y: 300), control2: CGPoint(x: 380, y: 420))
    trail.addCurve(to: CGPoint(x: 330, y: 160), control1: CGPoint(x: 200, y: 250), control2: CGPoint(x: 250, y: 150))
    ctx.addPath(trail)
    ctx.setStrokeColor(tone(0xFFFFFF, dark: 0xE6ECFF, gray: 0.8))
    ctx.setLineWidth(16)
    ctx.setLineCap(.round)
    ctx.setLineDash(phase: 0, lengths: [2, 34])
    ctx.strokePath()
    ctx.restoreGState()

    // Paper plane
    let plane = CGMutablePath()
    plane.move(to: CGPoint(x: 330, y: 160))
    plane.addLine(to: CGPoint(x: 520, y: 90))
    plane.addLine(to: CGPoint(x: 430, y: 250))
    plane.closeSubpath()
    fill(plane, tone(0xFFFFFF, dark: 0xF4F6FF, gray: 0.95))
    let fold = CGMutablePath()
    fold.move(to: CGPoint(x: 520, y: 90))
    fold.addLine(to: CGPoint(x: 400, y: 200))
    fold.addLine(to: CGPoint(x: 430, y: 250))
    fold.closeSubpath()
    fill(fold, tone(0xCFE6FF, dark: 0xB9C6E8, gray: 0.75))

    // Suitcase handle
    let handle = CGPath(roundedRect: CGRect(x: 412, y: 400, width: 200, height: 120), cornerWidth: 50, cornerHeight: 50, transform: nil)
    ctx.addPath(handle)
    ctx.setStrokeColor(tone(0x3B3A5A, dark: 0x2A2945, gray: 0.25))
    ctx.setLineWidth(42)
    ctx.strokePath()

    // Suitcase body
    let body = CGPath(roundedRect: CGRect(x: 232, y: 470, width: 560, height: 420), cornerWidth: 100, cornerHeight: 100, transform: nil)
    fill(body, tone(0xFF6B6B, dark: 0xFF6B6B, gray: 0.7))
    // Straps
    ctx.saveGState()
    ctx.addPath(body)
    ctx.clip()
    for x in [330.0, 650.0] {
        fill(CGPath(rect: CGRect(x: x, y: 470, width: 44, height: 420), transform: nil), tone(0xE24E5C, gray: 0.6))
    }
    ctx.restoreGState()

    // Face
    let ink = tone(0x3B3A5A, dark: 0x22213A, gray: 0.15)
    for x in [445.0, 579.0] {
        fill(CGPath(ellipseIn: CGRect(x: x - 26, y: 610, width: 52, height: 62), transform: nil), ink)
        fill(CGPath(ellipseIn: CGRect(x: x - 10, y: 620, width: 18, height: 20), transform: nil), tone(0xFFFFFF, gray: 1))
    }
    for x in [395.0, 629.0] {
        fill(CGPath(ellipseIn: CGRect(x: x - 34, y: 690, width: 68, height: 40), transform: nil), tone(0xFF9AA8, gray: 0.85))
    }
    let smile = CGMutablePath()
    smile.move(to: CGPoint(x: 462, y: 712))
    smile.addQuadCurve(to: CGPoint(x: 562, y: 712), control: CGPoint(x: 512, y: 772))
    ctx.addPath(smile)
    ctx.setStrokeColor(ink)
    ctx.setLineWidth(18)
    ctx.setLineCap(.round)
    ctx.strokePath()

    // Stickers: a star and a heart
    let star = CGMutablePath()
    let center = CGPoint(x: 712, y: 800)
    for i in 0..<10 {
        let r: CGFloat = i % 2 == 0 ? 46 : 20
        let angle = CGFloat(i) * .pi / 5 - .pi / 2
        let p = CGPoint(x: center.x + r * cos(angle), y: center.y + r * sin(angle))
        i == 0 ? star.move(to: p) : star.addLine(to: p)
    }
    star.closeSubpath()
    fill(star, tone(0xFFD45C, gray: 0.9))
    let heart = CGMutablePath()
    heart.move(to: CGPoint(x: 300, y: 838))
    heart.addCurve(to: CGPoint(x: 300, y: 790), control1: CGPoint(x: 252, y: 808), control2: CGPoint(x: 262, y: 770))
    heart.addCurve(to: CGPoint(x: 300, y: 838), control1: CGPoint(x: 338, y: 770), control2: CGPoint(x: 348, y: 808))
    fill(heart, tone(0xFFFFFF, gray: 0.95))

    return ctx.makeImage()!
}

func write(_ image: CGImage, to path: String, gray: Bool = false) {
    var output = image
    if gray, let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!, bitmapInfo: CGImageAlphaInfo.none.rawValue) {
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        output = ctx.makeImage()!
    }
    let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, output, nil)
    CGImageDestinationFinalize(dest)
}

let out = CommandLine.arguments[1]
write(draw(.light, size: 1024), to: "\(out)/AppIcon-1024.png")
write(draw(.dark, size: 1024), to: "\(out)/AppIcon-1024-dark.png")
write(draw(.tinted, size: 1024), to: "\(out)/AppIcon-1024-tinted.png", gray: true)
for size in [16, 32, 64, 128, 256, 512, 1024] {
    write(draw(.light, size: size), to: "\(out)/AppIcon-mac-\(size).png")
}
