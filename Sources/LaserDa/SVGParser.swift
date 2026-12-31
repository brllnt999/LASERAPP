import Foundation
import CoreGraphics
import ImageIO

/// Ma trận affine 2D (giống SVG matrix(a b c d e f)).
struct Affine {
    var a = 1.0, b = 0.0, c = 0.0, d = 1.0, e = 0.0, f = 0.0
    static let identity = Affine()
    func apply(_ p: CGPoint) -> CGPoint {
        CGPoint(x: a * p.x + c * p.y + e, y: b * p.x + d * p.y + f)
    }
    /// self × m (áp m trước, rồi tới self)
    func concat(_ m: Affine) -> Affine {
        Affine(a: a * m.a + c * m.b, b: b * m.a + d * m.b,
               c: a * m.c + c * m.d, d: b * m.c + d * m.d,
               e: a * m.e + c * m.f + e, f: b * m.e + d * m.f + f)
    }
    var scaleFactor: Double { sqrt(abs(a * d - b * c)) }
}

/// Một nhóm đường vector cùng màu nét (đơn vị mm, trục Y hướng xuống như SVG).
struct VectorShape {
    var color: String
    var polylines: [[CGPoint]]
    var filled = false        // chỉ có mảng tô, không có nét viền (file PDF, EPS…)
}

/// Ảnh nhúng trong SVG (để khắc), vị trí/kích thước theo mm.
struct RasterItem {
    var image: CGImage
    var rect: CGRect
}

struct SVGDocument {
    var widthMM: Double
    var heightMM: Double
    var shapes: [VectorShape]
    var rasters: [RasterItem]
    var skippedText: Int
    var notes: [String] = []  // điều người dùng cần biết khi mở file
}

enum SVGError: LocalizedError {
    case unreadable
    var errorDescription: String? { "Không đọc được file SVG" }
}

final class SVGParser: NSObject, XMLParserDelegate {
    private struct Ctx { var t: Affine; var stroke: String?; var fill: String?; var hidden: Bool }
    private var stack: [Ctx] = [Ctx(t: .identity, stroke: nil, fill: nil, hidden: false)]
    private var rootScale = Affine.identity
    private var widthMM = 0.0, heightMM = 0.0
    private var byColor: [String: [[CGPoint]]] = [:]
    private var colorOrder: [String] = []
    private var rasters: [RasterItem] = []
    private var skippedText = 0
    private var inDefs = 0
    private var skippedUse = 0
    private var css: [String: [String: String]] = [:], cssText: String?   // lớp CSS (Illustrator xuất SVG kiểu này)
    private let tol: Double   // sai số làm phẳng đường cong (mm)

    init(tolerance: Double = 0.05) { tol = tolerance }

    static func parse(url: URL) throws -> SVGDocument {
        guard let data = try? Data(contentsOf: url) else { throw SVGError.unreadable }
        return try parse(data: data)
    }

    static func parse(data: Data) throws -> SVGDocument {
        let p = SVGParser()
        let xml = XMLParser(data: data)
        xml.delegate = p
        guard xml.parse() else { throw SVGError.unreadable }
        let shapes = p.colorOrder.map { VectorShape(color: $0, polylines: p.byColor[$0] ?? []) }
        return SVGDocument(widthMM: p.widthMM, heightMM: p.heightMM, shapes: shapes,
                           rasters: p.rasters, skippedText: p.skippedText,
                           notes: p.skippedUse > 0 ? ["Bỏ qua \(p.skippedUse) hình nhân bản (use) – tách bản sao trước khi xuất SVG."] : [])
    }

    // MARK: XMLParserDelegate

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes a: [String: String] = [:]) {
        let el = name.split(separator: ":").last.map(String.init) ?? name
        let parent = stack.last!
        var ctx = parent
        if el == "style" { cssText = "" }
        var style: [String: String] = [:]
        if !css.isEmpty { for c in (a["class"] ?? "").split(separator: " ") { style.merge(css[String(c)] ?? [:]) { $1 } } }
        style.merge(Self.parseStyle(a["style"])) { $1 }
        if let s = style["stroke"] ?? a["stroke"] { ctx.stroke = s }
        if let f = style["fill"] ?? a["fill"] { ctx.fill = f }
        if (style["display"] ?? a["display"]) == "none" || (style["visibility"] ?? a["visibility"]) == "hidden" {
            ctx.hidden = true
        }
        if let tr = a["transform"] { ctx.t = parent.t.concat(Self.parseTransform(tr)) }

        if el == "svg" && stack.count == 1 {
            setupRoot(a)
            ctx.t = rootScale
            stack.append(ctx)
            return
        }
        stack.append(ctx)
        if el == "defs" || el == "clipPath" || el == "mask" || el == "pattern" || el == "marker" || el == "symbol" {
            inDefs += 1
        }
        guard inDefs == 0, !ctx.hidden else { return }

        switch el {
        case "path": if let d = a["d"] { add(Self.flattenPath(d, tol: tol / max(ctx.t.scaleFactor, 1e-6)), ctx) }
        case "rect": add(rectPoly(a), ctx)
        case "circle":
            let r = num(a["r"]); add([ellipse(cx: num(a["cx"]), cy: num(a["cy"]), rx: r, ry: r)], ctx)
        case "ellipse":
            add([ellipse(cx: num(a["cx"]), cy: num(a["cy"]), rx: num(a["rx"]), ry: num(a["ry"]))], ctx)
        case "line":
            add([[CGPoint(x: num(a["x1"]), y: num(a["y1"])), CGPoint(x: num(a["x2"]), y: num(a["y2"]))]], ctx)
        case "polyline", "polygon":
            let n = Self.numbers(a["points"] ?? "")
            var pts: [CGPoint] = []
            var i = 0
            while i + 1 < n.count { pts.append(CGPoint(x: n[i], y: n[i + 1])); i += 2 }
            if el == "polygon", let f = pts.first { pts.append(f) }
            add([pts], ctx)
        case "image": addImage(a, ctx)
        case "text": skippedText += 1
        case "use": skippedUse += 1
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName qName: String?) {
        let el = name.split(separator: ":").last.map(String.init) ?? name
        if el == "defs" || el == "clipPath" || el == "mask" || el == "pattern" || el == "marker" || el == "symbol" {
            inDefs = max(0, inDefs - 1)
        }
        if stack.count > 1 { stack.removeLast() }
        if el == "style", let t = cssText { readCSS(t); cssText = nil }
    }

    func parser(_ parser: XMLParser, foundCharacters s: String) { cssText?.append(s) }
    func parser(_ parser: XMLParser, foundCDATA d: Data) { cssText?.append(String(decoding: d, as: UTF8.self)) }

    /// Chỉ đọc bộ chọn theo lớp: `.a { … }`, `.a, .b { … }`.
    private func readCSS(_ t: String) {
        let clean = t.replacingOccurrences(of: "/\\*[\\s\\S]*?\\*/", with: "", options: .regularExpression)
        for rule in clean.split(separator: "}") {
            let p = rule.split(separator: "{", maxSplits: 1)
            guard p.count == 2 else { continue }
            for sel in p[0].split(separator: ",") {
                let s = sel.trimmingCharacters(in: .whitespacesAndNewlines)
                guard s.hasPrefix("."), !s.contains(" ") else { continue }
                css[String(s.dropFirst()), default: [:]].merge(Self.parseStyle(String(p[1]))) { $1 }
            }
        }
    }

    // MARK: Gốc toạ độ / đơn vị

    private func setupRoot(_ a: [String: String]) {
        let vb = Self.numbers(a["viewBox"] ?? "")
        let w = Self.lengthMM(a["width"]), h = Self.lengthMM(a["height"])
        if vb.count == 4, vb[2] > 0, vb[3] > 0 {
            widthMM = w ?? vb[2] * 25.4 / 96
            heightMM = h ?? vb[3] * 25.4 / 96
            let sx = widthMM / vb[2], sy = heightMM / vb[3]
            rootScale = Affine(a: sx, b: 0, c: 0, d: sy, e: -vb[0] * sx, f: -vb[1] * sy)
        } else {
            // không có viewBox: đơn vị người dùng = px 96 dpi
            let k = 25.4 / 96
            widthMM = w ?? 0; heightMM = h ?? 0
            rootScale = Affine(a: k, b: 0, c: 0, d: k, e: 0, f: 0)
        }
    }

    static func lengthMM(_ s: String?) -> Double? {
        guard let s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        let units: [(String, Double)] = [("mm", 1), ("cm", 10), ("in", 25.4), ("pt", 25.4 / 72), ("pc", 25.4 / 6), ("px", 25.4 / 96)]
        for (u, k) in units where s.hasSuffix(u) {
            return Double(s.dropLast(u.count)).map { $0 * k }
        }
        if s.hasSuffix("%") { return nil }
        return Double(s).map { $0 * 25.4 / 96 }
    }

    // MARK: Thêm hình

    private func colorKey(_ ctx: Ctx) -> String {
        if let s = ctx.stroke, s != "none" { return VectorImport.snap(Self.normalizeColor(s)) }
        if let f = ctx.fill, f != "none" { return VectorImport.snap(Self.normalizeColor(f)) }
        return "#000000"
    }

    private func add(_ polys: [[CGPoint]], _ ctx: Ctx) {
        let mapped = polys.filter { $0.count >= 2 }.map { $0.map { ctx.t.apply($0) } }
        guard !mapped.isEmpty else { return }
        let key = colorKey(ctx)
        if byColor[key] == nil { byColor[key] = []; colorOrder.append(key) }
        byColor[key]! += mapped
    }

    private func num(_ s: String?) -> Double { Double(s?.trimmingCharacters(in: .whitespaces) ?? "") ?? 0 }

    private func rectPoly(_ a: [String: String]) -> [[CGPoint]] {
        let x = num(a["x"]), y = num(a["y"]), w = num(a["width"]), h = num(a["height"])
        guard w > 0, h > 0 else { return [] }
        var rx = a["rx"] != nil ? num(a["rx"]) : num(a["ry"])
        var ry = a["ry"] != nil ? num(a["ry"]) : rx
        rx = min(rx, w / 2); ry = min(ry, h / 2)
        if rx <= 0 || ry <= 0 {
            return [[CGPoint(x: x, y: y), CGPoint(x: x + w, y: y), CGPoint(x: x + w, y: y + h),
                     CGPoint(x: x, y: y + h), CGPoint(x: x, y: y)]]
        }
        var pts: [CGPoint] = []
        func corner(_ cx: Double, _ cy: Double, _ a0: Double) {
            for i in 0...8 {
                let t = (a0 + Double(i) * 90.0 / 8) * .pi / 180
                pts.append(CGPoint(x: cx + rx * cos(t), y: cy + ry * sin(t)))
            }
        }
        corner(x + w - rx, y + ry, 270); corner(x + w - rx, y + h - ry, 0)
        corner(x + rx, y + h - ry, 90); corner(x + rx, y + ry, 180)
        pts.append(pts[0])
        return [pts]
    }

    private func ellipse(cx: Double, cy: Double, rx: Double, ry: Double) -> [CGPoint] {
        guard rx > 0, ry > 0 else { return [] }
        let n = max(24, Int(2 * .pi * max(rx, ry) / 0.5))
        return (0...n).map { i in
            let t = Double(i) / Double(n) * 2 * .pi
            return CGPoint(x: cx + rx * cos(t), y: cy + ry * sin(t))
        }
    }

    private func addImage(_ a: [String: String], _ ctx: Ctx) {
        guard let href = a["href"] ?? a["xlink:href"], href.hasPrefix("data:"),
              let comma = href.firstIndex(of: ",") else { return }
        let b64 = String(href[href.index(after: comma)...])
        guard let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
              let src = CGImageSourceCreateWithData(data as CFData, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return }
        let x = num(a["x"]), y = num(a["y"])
        var w = num(a["width"]), h = num(a["height"])
        if w == 0 { w = Double(img.width) }; if h == 0 { h = Double(img.height) }
        let p0 = ctx.t.apply(CGPoint(x: x, y: y)), p1 = ctx.t.apply(CGPoint(x: x + w, y: y + h))
        let r = CGRect(x: min(p0.x, p1.x), y: min(p0.y, p1.y), width: abs(p1.x - p0.x), height: abs(p1.y - p0.y))
        // ảnh bị lật gương bởi transform → lật lại ảnh
        let flipped = ctx.t.a < 0
        rasters.append(RasterItem(image: flipped ? (Self.mirror(img) ?? img) : img, rect: r))
    }

    private static func mirror(_ img: CGImage) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: CGFloat(img.width), y: 0); ctx.scaleBy(x: -1, y: 1)
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return ctx.makeImage()
    }

    // MARK: Style / màu / transform

    static func parseStyle(_ s: String?) -> [String: String] {
        var out: [String: String] = [:]
        for part in (s ?? "").split(separator: ";") {
            let kv = part.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if kv.count == 2 { out[kv[0]] = kv[1] }
        }
        return out
    }

    static func normalizeColor(_ s: String) -> String {
        let named: [String: String] = ["red": "#FF0000", "blue": "#0000FF", "black": "#000000", "green": "#008000",
                                       "lime": "#00FF00", "white": "#FFFFFF", "yellow": "#FFFF00", "orange": "#FFA500"]
        let t = s.trimmingCharacters(in: .whitespaces).lowercased()
        if let n = named[t] { return n }
        if t.hasPrefix("#") {
            var hex = String(t.dropFirst())
            if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
            return "#" + hex.uppercased()
        }
        if t.hasPrefix("rgb(") {
            let n = numbers(String(t.dropFirst(4).dropLast()))
            if n.count >= 3 { return String(format: "#%02X%02X%02X", Int(n[0]), Int(n[1]), Int(n[2])) }
        }
        return t.uppercased()
    }

    static func parseTransform(_ s: String) -> Affine {
        var m = Affine.identity
        let scanner = s as NSString
        let re = try! NSRegularExpression(pattern: "(matrix|translate|scale|rotate|skewX|skewY)\\s*\\(([^)]*)\\)")
        for r in re.matches(in: s, range: NSRange(location: 0, length: scanner.length)) {
            let kind = scanner.substring(with: r.range(at: 1))
            let v = numbers(scanner.substring(with: r.range(at: 2)))
            var t = Affine.identity
            switch kind {
            case "matrix" where v.count == 6: t = Affine(a: v[0], b: v[1], c: v[2], d: v[3], e: v[4], f: v[5])
            case "translate": t = Affine(a: 1, b: 0, c: 0, d: 1, e: v.first ?? 0, f: v.count > 1 ? v[1] : 0)
            case "scale": let sx = v.first ?? 1; t = Affine(a: sx, b: 0, c: 0, d: v.count > 1 ? v[1] : sx, e: 0, f: 0)
            case "rotate":
                let ang = (v.first ?? 0) * .pi / 180
                let r0 = Affine(a: cos(ang), b: sin(ang), c: -sin(ang), d: cos(ang), e: 0, f: 0)
                if v.count == 3 {
                    t = Affine(a: 1, b: 0, c: 0, d: 1, e: v[1], f: v[2]).concat(r0)
                        .concat(Affine(a: 1, b: 0, c: 0, d: 1, e: -v[1], f: -v[2]))
                } else { t = r0 }
            case "skewX": t = Affine(a: 1, b: 0, c: tan((v.first ?? 0) * .pi / 180), d: 1, e: 0, f: 0)
            case "skewY": t = Affine(a: 1, b: tan((v.first ?? 0) * .pi / 180), c: 0, d: 1, e: 0, f: 0)
            default: break
            }
            m = m.concat(t)
        }
        return m
    }

    static func numbers(_ s: String) -> [Double] {
        let re = try! NSRegularExpression(pattern: "[-+]?(?:\\d+\\.?\\d*|\\.\\d+)(?:[eE][-+]?\\d+)?")
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length))
            .compactMap { Double(ns.substring(with: $0.range)) }
    }

    // MARK: Path "d" → đa tuyến

    static func flattenPath(_ d: String, tol: Double) -> [[CGPoint]] {
        // tách lệnh & số
        let re = try! NSRegularExpression(pattern: "[MmLlHhVvCcSsQqTtAaZz]|[-+]?(?:\\d+\\.?\\d*|\\.\\d+)(?:[eE][-+]?\\d+)?")
        let ns = d as NSString
        let toks = re.matches(in: d, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
        var i = 0
        var out: [[CGPoint]] = []
        var cur: [CGPoint] = []
        var p = CGPoint.zero, start = CGPoint.zero
        var lastCtrl: CGPoint? = nil
        var lastCmd: Character = " "
        var cmd: Character = " "

        func isCmd(_ t: String) -> Bool { t.count == 1 && t.first!.isLetter }
        func nextNum() -> Double? {
            guard i < toks.count, !isCmd(toks[i]) else { return nil }
            defer { i += 1 }
            return Double(toks[i])
        }
        func flush() { if cur.count >= 2 { out.append(cur) }; cur = [] }
        func lineTo(_ q: CGPoint) { if cur.isEmpty { cur = [p] }; cur.append(q); p = q }
        func steps(_ len: Double) -> Int { max(4, min(400, Int(len / max(tol * 8, 0.05)))) }

        while i < toks.count {
            if isCmd(toks[i]) { cmd = Character(toks[i]); i += 1 }
            let rel = cmd.isLowercase
            let o = rel ? p : .zero
            switch cmd.uppercased().first! {
            case "M":
                guard let x = nextNum(), let y = nextNum() else { i += 1; continue }
                flush(); p = CGPoint(x: o.x + x, y: o.y + y); start = p; cur = [p]
                cmd = rel ? "l" : "L"          // cặp số tiếp theo = lineto
                lastCtrl = nil
            case "L":
                guard let x = nextNum(), let y = nextNum() else { i += 1; continue }
                lineTo(CGPoint(x: o.x + x, y: o.y + y)); lastCtrl = nil
            case "H":
                guard let x = nextNum() else { i += 1; continue }
                lineTo(CGPoint(x: (rel ? p.x : 0) + x, y: p.y)); lastCtrl = nil
            case "V":
                guard let y = nextNum() else { i += 1; continue }
                lineTo(CGPoint(x: p.x, y: (rel ? p.y : 0) + y)); lastCtrl = nil
            case "C", "S":
                var c1: CGPoint
                if cmd.uppercased() == "C" {
                    guard let x1 = nextNum(), let y1 = nextNum() else { i += 1; continue }
                    c1 = CGPoint(x: o.x + x1, y: o.y + y1)
                } else {
                    if let lc = lastCtrl, "CcSs".contains(lastCmd) { c1 = CGPoint(x: 2 * p.x - lc.x, y: 2 * p.y - lc.y) }
                    else { c1 = p }
                }
                guard let x2 = nextNum(), let y2 = nextNum(), let x = nextNum(), let y = nextNum() else { i += 1; continue }
                let c2 = CGPoint(x: o.x + x2, y: o.y + y2), e = CGPoint(x: o.x + x, y: o.y + y)
                let p0 = p
                let n = steps(hypot(c1.x - p0.x, c1.y - p0.y) + hypot(c2.x - c1.x, c2.y - c1.y) + hypot(e.x - c2.x, e.y - c2.y))
                for k in 1...n {
                    let t = Double(k) / Double(n), u = 1 - t
                    lineTo(CGPoint(x: u*u*u*p0.x + 3*u*u*t*c1.x + 3*u*t*t*c2.x + t*t*t*e.x,
                                   y: u*u*u*p0.y + 3*u*u*t*c1.y + 3*u*t*t*c2.y + t*t*t*e.y))
                }
                lastCtrl = c2
            case "Q", "T":
                var c: CGPoint
                if cmd.uppercased() == "Q" {
                    guard let x1 = nextNum(), let y1 = nextNum() else { i += 1; continue }
                    c = CGPoint(x: o.x + x1, y: o.y + y1)
                } else {
                    if let lc = lastCtrl, "QqTt".contains(lastCmd) { c = CGPoint(x: 2 * p.x - lc.x, y: 2 * p.y - lc.y) }
                    else { c = p }
                }
                guard let x = nextNum(), let y = nextNum() else { i += 1; continue }
                let e = CGPoint(x: o.x + x, y: o.y + y), p0 = p
                let n = steps(hypot(c.x - p0.x, c.y - p0.y) + hypot(e.x - c.x, e.y - c.y))
                for k in 1...n {
                    let t = Double(k) / Double(n), u = 1 - t
                    lineTo(CGPoint(x: u*u*p0.x + 2*u*t*c.x + t*t*e.x, y: u*u*p0.y + 2*u*t*c.y + t*t*e.y))
                }
                lastCtrl = c
            case "A":
                guard let rx0 = nextNum(), let ry0 = nextNum(), let rot = nextNum(),
                      let large = nextNum(), let sweep = nextNum(), let x = nextNum(), let y = nextNum()
                else { i += 1; continue }
                let e = CGPoint(x: o.x + x, y: o.y + y)
                for q in arc(from: p, to: e, rx: abs(rx0), ry: abs(ry0), phiDeg: rot, large: large != 0, sweep: sweep != 0, tol: tol) {
                    lineTo(q)
                }
                lastCtrl = nil
            case "Z":
                if !cur.isEmpty { lineTo(start) }
                flush(); p = start; cur = []; lastCtrl = nil
            default:
                i += 1
            }
            lastCmd = cmd
        }
        flush()
        return out
    }

    /// Cung elip SVG (dạng điểm đầu/cuối) → các điểm.
    static func arc(from p0: CGPoint, to p1: CGPoint, rx: Double, ry: Double, phiDeg: Double,
                    large: Bool, sweep: Bool, tol: Double) -> [CGPoint] {
        if rx == 0 || ry == 0 || (p0.x == p1.x && p0.y == p1.y) { return [p1] }
        let phi = phiDeg * .pi / 180, cp = cos(phi), sp = sin(phi)
        let dx = (p0.x - p1.x) / 2, dy = (p0.y - p1.y) / 2
        let x1 = cp * dx + sp * dy, y1 = -sp * dx + cp * dy
        var rx = rx, ry = ry
        let lam = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lam > 1 { rx *= sqrt(lam); ry *= sqrt(lam) }
        let num = rx*rx*ry*ry - rx*rx*y1*y1 - ry*ry*x1*x1
        let den = rx*rx*y1*y1 + ry*ry*x1*x1
        var coef = sqrt(max(0, num / den))
        if large == sweep { coef = -coef }
        let cx1 = coef * rx * y1 / ry, cy1 = -coef * ry * x1 / rx
        let cx = cp * cx1 - sp * cy1 + (p0.x + p1.x) / 2
        let cy = sp * cx1 + cp * cy1 + (p0.y + p1.y) / 2
        func ang(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
            let a = atan2(ux * vy - uy * vx, ux * vx + uy * vy); return a
        }
        let th1 = ang(1, 0, (x1 - cx1) / rx, (y1 - cy1) / ry)
        var dth = ang((x1 - cx1) / rx, (y1 - cy1) / ry, (-x1 - cx1) / rx, (-y1 - cy1) / ry)
        if !sweep && dth > 0 { dth -= 2 * .pi } else if sweep && dth < 0 { dth += 2 * .pi }
        let n = max(4, min(720, Int(abs(dth) * max(rx, ry) / max(tol * 8, 0.05))))
        return (1...n).map { k in
            let t = th1 + dth * Double(k) / Double(n)
            let ex = rx * cos(t), ey = ry * sin(t)
            return CGPoint(x: cp * ex - sp * ey + cx, y: sp * ex + cp * ey + cy)
        }
    }
}
