// Tạo AppIcon.icns từ một hình vuông nền trắng + huy hiệu chữ H (dấu riêng cho các app của Hưng).
//   swift Tools/icon/tao-icon.swift hinh.png AppIcon.icns
import AppKit

let args = CommandLine.arguments
guard args.count == 3, let src = NSImage(contentsOfFile: args[1])?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    print("Dùng: swift tao-icon.swift hinh.png AppIcon.icns"); exit(1)
}
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(colorSpace: rgb, components: [r, g, b, a])! }

func render(_ px: Int) -> CGImage {
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.interpolationQuality = .high
    let k = CGFloat(px) / 1024; c.scaleBy(x: k, y: k)
    let small = px <= 32
    // khung bo góc theo lưới icon macOS (824 trong 1024)
    let box = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: box, cornerWidth: 185, cornerHeight: 185, transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -10 * k), blur: 24 * k, color: color(0, 0, 0, 0.3))
    c.addPath(shape); c.setFillColor(color(1, 1, 1)); c.fillPath()
    c.restoreGState()
    c.saveGState()
    c.addPath(shape); c.clip()
    // hình máy: phóng nhẹ để bớt lề trắng, dời để chừa góc dưới phải cho chữ H
    let s: CGFloat = small ? 1000 : 940
    c.draw(src, in: CGRect(x: 512 - s / 2 - 10, y: 512 - s / 2 + 20, width: s, height: s))
    c.restoreGState()
    c.addPath(shape); c.setStrokeColor(color(0, 0, 0, 0.12)); c.setLineWidth(3); c.strokePath()

    // huy hiệu H; cỡ nhỏ thì to hơn để vẫn đọc được
    let d: CGFloat = small ? 500 : 310, m: CGFloat = small ? 100 : 136
    let badge = CGRect(x: 1024 - m - d, y: m, width: d, height: d)
    let bp = CGPath(roundedRect: badge, cornerWidth: d * 0.27, cornerHeight: d * 0.27, transform: nil)
    c.saveGState()
    if !small { c.setShadow(offset: CGSize(width: 0, height: -6 * k), blur: 18 * k, color: color(0.1, 0.05, 0.3, 0.4)) }
    c.addPath(bp); c.setFillColor(color(0.16, 0.13, 0.42)); c.fillPath()
    c.restoreGState()
    // chữ H vẽ bằng khối để nét đều ở mọi cỡ
    let hw = d * 0.52, hh = d * 0.58, t = d * 0.145
    let x = badge.midX - hw / 2, y = badge.midY - hh / 2
    c.setFillColor(color(1, 1, 1))
    c.fill([CGRect(x: x, y: y, width: t, height: hh), CGRect(x: x + hw - t, y: y, width: t, height: hh)])
    if !small { c.setFillColor(color(1, 0.27, 0.22)) }     // gạch ngang đỏ như tia laser; cỡ nhỏ để trắng cho dễ đọc
    c.fill(CGRect(x: x + t, y: badge.midY - t / 2, width: hw - 2 * t, height: t))
    return c.makeImage()!
}

let set = FileManager.default.temporaryDirectory.appendingPathComponent("H-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for pt in [16, 32, 128, 256, 512] {
    for f in [1, 2] {
        let rep = NSBitmapImageRep(cgImage: render(pt * f))
        try rep.representation(using: .png, properties: [:])!.write(to: set.appendingPathComponent("icon_\(pt)x\(pt)\(f == 2 ? "@2x" : "").png"))
    }
}
let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", args[2]]
try p.run(); p.waitUntilExit()
try? FileManager.default.removeItem(at: set)
exit(p.terminationStatus)
