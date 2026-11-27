// Renders the SimpleTeX app icon at 1024×1024 with a transparent background.
// Usage: swift make_icon.swift <latin-modern-font.otf> <output.png>
import AppKit
import CoreText

let args = CommandLine.arguments
let fontURL = URL(fileURLWithPath: args[1])
let output = URL(fileURLWithPath: args[2])

let size: CGFloat = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

// macOS icon grid: 824×824 body centred in 1024, superellipse ("squircle") outline.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
func squircle(_ r: CGRect, n: CGFloat = 5) -> CGPath {
    let path = CGMutablePath()
    let cx = r.midX, cy = r.midY, a = r.width / 2, b = r.height / 2
    let steps = 720
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = cx + a * (c < 0 ? -1 : 1) * pow(abs(c), 2 / n)
        let y = cy + b * (s < 0 ? -1 : 1) * pow(abs(s), 2 / n)
        i == 0 ? path.move(to: CGPoint(x: x, y: y)) : path.addLine(to: CGPoint(x: x, y: y))
    }
    path.closeSubpath()
    return path
}
let shape = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

// Soft drop shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: rgb(0x000000, 0.35))
ctx.addPath(shape)
ctx.setFillColor(rgb(0x18205A))
ctx.fillPath()
ctx.restoreGState()

// Body: deep ink gradient
ctx.saveGState()
ctx.addPath(shape)
ctx.clip()
let gradient = CGGradient(colorsSpace: space, colors: [rgb(0x3346A8), rgb(0x1F2B78), rgb(0x121A4A)] as CFArray,
                          locations: [0, 0.55, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
// Gentle top light
let glow = CGGradient(colorsSpace: space, colors: [rgb(0xFFFFFF, 0.16), rgb(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 980), startRadius: 0,
                       endCenter: CGPoint(x: 512, y: 980), endRadius: 620, options: [])
ctx.restoreGState()

// Hairline inner border for definition on dark backgrounds
ctx.saveGState()
ctx.addPath(shape)
ctx.setStrokeColor(rgb(0xFFFFFF, 0.10))
ctx.setLineWidth(3)
ctx.strokePath()
ctx.restoreGState()

// TeX wordmark in Latin Modern: T\kern-.1667em\lower.5ex\hbox{E}\kern-.125em X
let descriptors = CTFontManagerCreateFontDescriptorsFromURL(fontURL as CFURL) as! [CTFontDescriptor]
let pointSize: CGFloat = 292
let font = CTFontCreateWithFontDescriptor(descriptors[0], pointSize, nil)
let em = pointSize
let ex = CTFontGetXHeight(font)
let capHeight = CTFontGetCapHeight(font)

func line(_ s: String, color: CGColor) -> CTLine {
    let attrs: [NSAttributedString.Key: Any] = [.init(kCTFontAttributeName as String): font,
                                                .init(kCTForegroundColorAttributeName as String): color]
    return CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attrs))
}
func width(_ l: CTLine) -> CGFloat { CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil)) }

let paper = rgb(0xF6F3EA)
let t = line("T", color: paper), e = line("E", color: paper), x = line("X", color: paper)
let positions: [(CTLine, CGFloat, CGFloat)] = {
    var cursorX: CGFloat = 0
    var result: [(CTLine, CGFloat, CGFloat)] = []
    result.append((t, cursorX, 0)); cursorX += width(t) - 0.1667 * em
    result.append((e, cursorX, -0.5 * ex)); cursorX += width(e) - 0.095 * em
    result.append((x, cursorX, 0))
    return result
}()
let wordWidth = positions.last!.1 + width(x)

// Text cursor after the wordmark
let caretGap: CGFloat = 24, caretWidth: CGFloat = 22
let caretHeight = capHeight * 1.18
let groupWidth = wordWidth + caretGap + caretWidth
let originX = (size - groupWidth) / 2 + 6
let baseline = (size - capHeight) / 2 + 18   // optical centre, slightly high to balance the lowered E

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 10, color: rgb(0x000000, 0.35))
ctx.beginTransparencyLayer(auxiliaryInfo: nil)   // one shadow for the whole wordmark
for (l, dx, dy) in positions {
    ctx.textPosition = CGPoint(x: originX + dx, y: baseline + dy)
    CTLineDraw(l, ctx)
}
ctx.endTransparencyLayer()
ctx.restoreGState()

let caretRect = CGRect(x: originX + wordWidth + caretGap, y: baseline - 0.5 * ex - 6, width: caretWidth,
                       height: caretHeight + 0.5 * ex)
let caret = CGPath(roundedRect: caretRect, cornerWidth: caretWidth / 2, cornerHeight: caretWidth / 2, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 24, color: rgb(0x5AC8FA, 0.75))
ctx.addPath(caret)
let caretGradient = CGGradient(colorsSpace: space, colors: [rgb(0x7FD8FF), rgb(0x3D9BFF)] as CFArray, locations: [0, 1])!
ctx.clip()
ctx.drawLinearGradient(caretGradient, start: CGPoint(x: 0, y: caretRect.maxY), end: CGPoint(x: 0, y: caretRect.minY), options: [])
ctx.restoreGState()

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: output)
print("wrote \(output.path)")
