#!/usr/bin/env swift
// 白背景に紫の頑丈な南京錠（太いシャックル＋角のあるボディ＋鍵穴）を描いたアイコンを生成する。
//   実行: swift make-icon.swift   →  AppIcon.icns と AppIcon.iconset/ を出力
import AppKit

let purpleBottom = NSColor(srgbRed: 0.36, green: 0.20, blue: 0.70, alpha: 1)

func renderIcon(pixels: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: pixels, height: pixels)

    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext

    let s = CGFloat(pixels)
    let inset = s * 0.08
    let rect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.225
    let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

    // 白背景（シンボルは紫）
    NSColor.white.setFill()
    path.fill()

    let cx = s / 2

    // ── ボディ（南京錠の本体）: 幅広・低めの角丸矩形。頑丈さを出すため太めにとる
    let bodyWidth = s * 0.56
    let bodyHeight = s * 0.40
    let bodyBottom = s * 0.19
    let bodyTop = bodyBottom + bodyHeight
    let bodyRect = CGRect(x: cx - bodyWidth / 2, y: bodyBottom, width: bodyWidth, height: bodyHeight)
    let bodyPath = CGPath(roundedRect: bodyRect, cornerWidth: s * 0.05, cornerHeight: s * 0.05, transform: nil)

    // ── シャックル（U字の掛け金）: 太いストロークの半円アーチ＋両脚
    // 脚はボディの上端より少し内側まで差し込み、継ぎ目を隠す。
    let shackleCenterY = bodyTop + s * 0.02
    let shackleRadius = s * 0.155
    let shackleWidth = s * 0.095
    let shackle = CGMutablePath()
    shackle.move(to: CGPoint(x: cx - shackleRadius, y: bodyTop - s * 0.06))
    shackle.addLine(to: CGPoint(x: cx - shackleRadius, y: shackleCenterY))
    shackle.addArc(center: CGPoint(x: cx, y: shackleCenterY), radius: shackleRadius,
                   startAngle: .pi, endAngle: 0, clockwise: true)
    shackle.addLine(to: CGPoint(x: cx + shackleRadius, y: bodyTop - s * 0.06))

    cg.setStrokeColor(purpleBottom.cgColor)
    cg.setLineWidth(shackleWidth)
    cg.setLineCap(.butt)
    cg.setLineJoin(.miter)
    cg.addPath(shackle)
    cg.strokePath()

    // ボディを塗る（シャックルの脚の下端を覆う）
    cg.setFillColor(purpleBottom.cgColor)
    cg.addPath(bodyPath)
    cg.fillPath()

    // ── 鍵穴: ボディ内に白で抜く（円＋下向きのスロット）
    let holeCenter = CGPoint(x: cx, y: bodyBottom + bodyHeight * 0.58)
    let holeRadius = s * 0.058
    let slotWidth = s * 0.056
    let slotHeight = s * 0.13
    let keyhole = CGMutablePath()
    keyhole.addEllipse(in: CGRect(x: holeCenter.x - holeRadius, y: holeCenter.y - holeRadius,
                                  width: holeRadius * 2, height: holeRadius * 2))
    keyhole.addRect(CGRect(x: holeCenter.x - slotWidth / 2, y: holeCenter.y - slotHeight,
                           width: slotWidth, height: slotHeight))
    cg.setFillColor(NSColor.white.cgColor)
    cg.addPath(keyhole)
    cg.fillPath()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func savePNG(_ rep: NSBitmapImageRep, to path: String) {
    let data = rep.representation(using: .png, properties: [:])!
    try! data.write(to: URL(fileURLWithPath: path))
}

let fm = FileManager.default
let iconset = "AppIcon.iconset"
try? fm.removeItem(atPath: iconset)
try! fm.createDirectory(atPath: iconset, withIntermediateDirectories: true)

let specs: [(Int, Bool)] = [
    (16, false), (16, true),
    (32, false), (32, true),
    (128, false), (128, true),
    (256, false), (256, true),
    (512, false), (512, true),
]
for (size, retina) in specs {
    let pixels = retina ? size * 2 : size
    let suffix = retina ? "@2x" : ""
    let name = "\(iconset)/icon_\(size)x\(size)\(suffix).png"
    savePNG(renderIcon(pixels: pixels), to: name)
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconset, "-o", "AppIcon.icns"]
try! proc.run()
proc.waitUntilExit()
print(proc.terminationStatus == 0 ? "✅ AppIcon.icns を生成しました" : "❌ iconutil 失敗")
