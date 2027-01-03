import Foundation
import CoreGraphics
import CoreText

/// Tuỳ chọn cắt nâng cao của một lớp nét. Mặc định = tắt hết, G-code y như lớp thường.
struct CutOptions: Codable, Equatable {
    var kerf = 0.0              // mm – bề rộng vết cắt; bù nửa bề rộng ra phía bỏ đi để hình đúng kích thước
    var tabs = 0                // số cầu nối mỗi hình khép kín
    var tabWidth = 0.5          // mm
    var tabPower = 0.0          // % công suất khi qua cầu nối (0 = không đốt)
    var tabInner = false        // để cầu nối cả ở lỗ bên trong
    var dashOn = 0.0, dashOff = 0.0   // mm – cắt đường chấm; dashOff = 0 là tắt
    var overcut = 0.0           // mm – chạy lố qua điểm đầu để chắc chắn đứt
    var leadIn = 0.0            // mm – vào dao từ phía bỏ đi, vết bắt đầu không nằm trên mép
    var scanAngle = 0.0         // độ – hướng quét khi khắc mảng
    var crossHatch = false      // khắc mảng thêm lượt vuông góc

    var dashed: Bool { dashOff > 0.01 && dashOn > 0.01 }
    var changesPath: Bool { kerf > 0 || tabs > 0 || dashed || overcut > 0 || leadIn > 0 }
    /// Nét chạy ra ngoài hình tối đa chừng này mm.
    var margin: Double { max(leadIn, kerf / 2) }
}

/// Nhân bản thiết kế thành lưới lúc chạy (bản gốc vẫn là một).
struct ArraySpec: Codable, Equatable {
    var cols = 1, rows = 1
    var gapX = 3.0, gapY = 3.0  // mm giữa hai bản
    var stagger = false         // hàng lẻ lệch nửa bước
    var isOn: Bool { cols > 1 || rows > 1 }
}

/// Chữ đã tạo trong app: giữ lại để sửa được và để đánh số từng bản sao.
struct TextSpec: Codable, Equatable {
    var text = "", font = "Helvetica-Bold"
    var height = 10.0           // mm – chiều cao chữ hoa
    var align = 1               // 0 trái, 1 giữa, 2 phải
    var start = 1               // số của bản đầu tiên khi chữ có {n}
    var xf = CGAffineTransform.identity   // toạ độ chữ → toạ độ tài liệu

    var isSerial: Bool { text.contains("{n") }

    /// {n} = số thứ tự, {nnn} = đủ 3 chữ số (007), {ngay} = ngày hôm nay.
    func resolved(_ index: Int) -> String {
        var s = text
        while let r = s.range(of: "\\{n+\\}", options: .regularExpression) {
            let digits = s.distance(from: r.lowerBound, to: r.upperBound) - 2
            let n = String(start + index)
            s.replaceSubrange(r, with: String(repeating: "0", count: max(0, digits - n.count)) + n)
        }
        let f = DateFormatter(); f.dateFormat = "dd/MM/yyyy"
        return s.replacingOccurrences(of: "{ngay}", with: f.string(from: Date()))
    }

    func polylines(_ index: Int = 0) -> [[CGPoint]] {
        Geometry.text(resolved(index), font: font, capHeight: height, align: align).map { $0.map { $0.applying(xf) } }
    }
}

/// Các phép trên đường gấp khúc (mm).
enum Geometry {
    static func isClosed(_ p: [CGPoint]) -> Bool { p.count > 3 && hypot(p[0].x - p[p.count - 1].x, p[0].y - p[p.count - 1].y) < 0.05 }
    static func length(_ p: [CGPoint]) -> Double { zip(p, p.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) } }
    static func box(_ polys: [[CGPoint]]) -> CGRect? {
        var x0 = Double.infinity, y0 = x0, x1 = -x0, y1 = -x0
        for p in polys { for q in p { x0 = min(x0, q.x); x1 = max(x1, q.x); y0 = min(y0, q.y); y1 = max(y1, q.y) } }
        return x0 <= x1 ? CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0) : nil
    }
    static func area(_ p: [CGPoint]) -> Double { zip(p, p.dropFirst()).reduce(0) { $0 + ($1.0.x * $1.1.y - $1.1.x * $1.0.y) } / 2 }

    static func contains(_ p: [CGPoint], _ q: CGPoint) -> Bool {
        var inside = false
        for (a, b) in zip(p, p.dropFirst()) where (a.y > q.y) != (b.y > q.y) {
            if q.x < (b.x - a.x) * (q.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
        }
        return inside
    }

    /// Mỗi hình nằm trong bao nhiêu hình khép kín khác (chẵn = viền ngoài, lẻ = lỗ).
    static func depths(_ polys: [[CGPoint]]) -> [Int] {
        let boxes = polys.map { box([$0]) ?? .null }, closed = polys.map(isClosed)
        return polys.indices.map { i in
            guard let q = polys[i].first else { return 0 }
            return polys.indices.reduce(0) { n, j in
                n + (j != i && closed[j] && boxes[j].insetBy(dx: -1e-6, dy: -1e-6).contains(boxes[i]) && boxes[j] != boxes[i] && contains(polys[j], q) ? 1 : 0)
            }
        }
    }

    /// Nới (d > 0) hoặc thu (d < 0) một hình khép kín. Cạnh ngắn hơn độ thu tự biến mất; hình biến mất hẳn thì trả nil.
    static func offset(_ poly: [CGPoint], by d: Double) -> [CGPoint]? {
        var p: [CGPoint] = []
        for q in poly where p.last.map({ hypot($0.x - q.x, $0.y - q.y) > 1e-4 }) ?? true { p.append(q) }
        if p.count > 1, hypot(p[0].x - p[p.count - 1].x, p[0].y - p[p.count - 1].y) < 0.05 { p.removeLast() }
        guard p.count >= 3, abs(d) > 1e-9 else { return p.count >= 3 ? poly : nil }
        let sign = area(p + [p[0]]) > 0 ? 1.0 : -1.0
        struct Edge { var q: CGPoint, n: CGVector }        // điểm trên đường đã dời, pháp tuyến ra ngoài
        func normal(_ a: CGPoint, _ b: CGPoint) -> CGVector {
            let l = hypot(b.x - a.x, b.y - a.y); return CGVector(dx: sign * (b.y - a.y) / l, dy: -sign * (b.x - a.x) / l)
        }
        var e: [Edge] = []
        for i in p.indices {
            let a = p[i], b = p[(i + 1) % p.count], c = p[(i + 2) % p.count]
            let n = normal(a, b), m = normal(b, c)
            e.append(Edge(q: CGPoint(x: a.x + n.dx * d, y: a.y + n.dy * d), n: n))
            // góc rất nhọn: vát thêm một cạnh để mũi không vọt ra xa
            let dot = n.dx * m.dx + n.dy * m.dy, turn = (n.dx * m.dy - n.dy * m.dx) * sign * d
            if dot < -0.3, turn > 0 {
                var k = CGVector(dx: n.dx + m.dx, dy: n.dy + m.dy), l = hypot(k.dx, k.dy)
                if l < 1e-6 { k = CGVector(dx: -n.dy * sign, dy: n.dx * sign); l = 1 }
                k = CGVector(dx: k.dx / l, dy: k.dy / l)
                e.append(Edge(q: CGPoint(x: b.x + k.dx * d, y: b.y + k.dy * d), n: k))
            }
        }
        func meet(_ a: Edge, _ b: Edge) -> CGPoint {
            let det = a.n.dx * b.n.dy - a.n.dy * b.n.dx
            if abs(det) < 1e-4 {                         // gần song song: chiếu điểm của cạnh sau lên đường trước
                let k = (a.q.x - b.q.x) * a.n.dx + (a.q.y - b.q.y) * a.n.dy
                return CGPoint(x: b.q.x + k / 2 * a.n.dx, y: b.q.y + k / 2 * a.n.dy)
            }
            let u = a.q.x * a.n.dx + a.q.y * a.n.dy, v = b.q.x * b.n.dx + b.q.y * b.n.dy
            return CGPoint(x: (u * b.n.dy - v * a.n.dy) / det, y: (v * a.n.dx - u * b.n.dx) / det)
        }
        while e.count >= 3 {
            let v = e.indices.map { meet(e[($0 + e.count - 1) % e.count], e[$0]) }     // đầu cạnh i
            var worst = -1e-9, at = -1
            for i in e.indices {
                let a = v[i], b = v[(i + 1) % v.count]
                // chiều của cạnh gốc = pháp tuyến quay 90°
                let run = ((b.x - a.x) * -e[i].n.dy + (b.y - a.y) * e[i].n.dx) * sign
                if run < worst { worst = run; at = i }
            }
            if at < 0 {
                let out = v + [v[0]]
                return area(out) * sign > 0 && abs(area(out)) > 1e-4 ? out : nil
            }
            e.remove(at: at)
        }
        return nil
    }

    /// Bù vết cắt: viền ngoài nới ra, lỗ thu vào nửa bề rộng. Nét hở giữ nguyên.
    static func kerf(_ polys: [[CGPoint]], width: Double) -> [[CGPoint]] {
        guard width > 0 else { return polys }
        return zip(polys, depths(polys)).map { p, d in isClosed(p) ? offset(p, by: width / 2 * (d % 2 == 0 ? 1 : -1)) ?? p : p }
    }

    // MARK: Đường từ CGPath

    static func flatten(_ path: CGPath, tol: Double = 0.02) -> [[CGPoint]] {
        var out: [[CGPoint]] = [], cur: [CGPoint] = []
        func flush() { if cur.count > 1 { out.append(cur) }; cur = [] }
        path.applyWithBlock { e in
            let p = e.pointee.points
            switch e.pointee.type {
            case .moveToPoint: flush(); cur = [p[0]]
            case .addLineToPoint: cur.append(p[0])
            case .addQuadCurveToPoint:
                guard let a = cur.last else { break }
                let b = CGPoint(x: a.x + 2 / 3 * (p[0].x - a.x), y: a.y + 2 / 3 * (p[0].y - a.y))
                let c = CGPoint(x: p[1].x + 2 / 3 * (p[0].x - p[1].x), y: p[1].y + 2 / 3 * (p[0].y - p[1].y))
                cur += VectorImport.cubic(a, b, c, p[1], tol: tol)
            case .addCurveToPoint:
                guard let a = cur.last else { break }
                cur += VectorImport.cubic(a, p[0], p[1], p[2], tol: tol)
            case .closeSubpath:
                if let f = cur.first, let l = cur.last {
                    if hypot(f.x - l.x, f.y - l.y) > 1e-6 { cur.append(f) } else { cur[cur.count - 1] = f }
                    flush(); cur = [f]
                }
            @unknown default: break
            }
        }
        flush()
        return out
    }

    private static func region(_ polys: [[CGPoint]]) -> CGPath {
        let p = CGMutablePath()
        for q in polys where isClosed(q) { p.addLines(between: q); p.closeSubpath() }
        return p
    }

    /// Đường song song cách viền ngoài `d` mm (d < 0 = vào trong). Góc ngoài bo tròn khi nới ra, giữ nhọn khi thu vào.
    static func parallel(_ polys: [[CGPoint]], by d: Double) -> [[CGPoint]] {
        let outer = zip(polys, depths(polys)).filter { isClosed($0.0) && $0.1 == 0 }.map(\.0)
        return outer.flatMap { p -> [[CGPoint]] in
            let r = region([p])
            let band = r.copy(strokingWithWidth: abs(d) * 2, lineCap: .round, lineJoin: .round, miterLimit: 4)
            let res = d < 0 ? r.subtracting(band, using: .winding) : r.union(band, using: .winding)
            return flatten(res).filter { isClosed($0) && abs(area($0)) > 0.5 }
                .map { GCodeBuilder.simplify($0, tolerance: 0.01) }
        }
    }

    /// Chữ → đường viền kín, mm, Y đi xuống, gốc ở giữa khối chữ.
    static func text(_ s: String, font name: String, capHeight: Double, align: Int) -> [[CGPoint]] {
        let probe = CTFontCreateWithName(name as CFString, 100, nil)
        let size = 100 * capHeight / max(1, Double(CTFontGetCapHeight(probe)))
        let font = CTFontCreateWithName(name as CFString, size, nil)
        var lines: [(polys: [[CGPoint]], w: Double)] = []
        for (row, t) in s.components(separatedBy: "\n").enumerated() {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: t, attributes: [kCTFontAttributeName as NSAttributedString.Key: font]))
            let w = CTLineGetTypographicBounds(line, nil, nil, nil), y = Double(row) * size * 1.25
            var polys: [[CGPoint]] = []
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                let n = CTRunGetGlyphCount(run)
                var g = [CGGlyph](repeating: 0, count: n), pos = [CGPoint](repeating: .zero, count: n)
                CTRunGetGlyphs(run, CFRange(), &g); CTRunGetPositions(run, CFRange(), &pos)
                let f = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName as String] as! CTFont
                for i in 0..<n {
                    guard let path = CTFontCreatePathForGlyph(f, g[i], nil) else { continue }
                    polys += flatten(path, tol: 0.01).map { $0.map { CGPoint(x: $0.x + pos[i].x, y: y - $0.y - pos[i].y) } }
                }
            }
            lines.append((polys, w))
        }
        let wide = lines.map(\.w).max() ?? 0
        let all = lines.flatMap { l in l.polys.map { $0.map { CGPoint(x: $0.x + (wide - l.w) * Double(align) / 2, y: $0.y) } } }
        guard let b = box(all) else { return [] }
        return all.map { $0.map { CGPoint(x: $0.x - b.midX, y: $0.y - b.midY) } }
    }

    static func rectangle(_ w: Double, _ h: Double, radius: Double) -> [CGPoint] {
        let r = max(0, min(radius, min(w, h) / 2)), R = CGRect(x: -w / 2, y: -h / 2, width: w, height: h)
        return flatten(r > 0.01 ? CGPath(roundedRect: R, cornerWidth: r, cornerHeight: r, transform: nil) : CGPath(rect: R, transform: nil)).first ?? []
    }
    static func ellipse(_ w: Double, _ h: Double) -> [CGPoint] {
        flatten(CGPath(ellipseIn: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), transform: nil)).first ?? []
    }

    // MARK: Dọn và đo

    /// Bỏ các đoạn vẽ đè lên nhau (cùng hai đầu, sai số 0.02 mm). Trả về nét mới và số mm đã bỏ.
    static func removeDuplicates(_ polys: [[CGPoint]]) -> ([[CGPoint]], Double) {
        struct Key: Hashable { var a, b, c, d: Int }
        func k(_ v: Double) -> Int { Int((v / 0.02).rounded()) }
        var seen = Set<Key>(), out: [[CGPoint]] = [], removed = 0.0
        for p in polys {
            var cur: [CGPoint] = []
            for (a, b) in zip(p, p.dropFirst()) {
                let u = (k(a.x), k(a.y)), v = (k(b.x), k(b.y))
                if u == v { if cur.isEmpty { cur = [a] }; cur.append(b); continue }
                let key = u < v ? Key(a: u.0, b: u.1, c: v.0, d: v.1) : Key(a: v.0, b: v.1, c: u.0, d: u.1)
                if seen.insert(key).inserted {
                    if cur.isEmpty { cur = [a] }
                    cur.append(b)
                } else {
                    removed += hypot(b.x - a.x, b.y - a.y)
                    if cur.count > 1 { out.append(cur) }
                    cur = []
                }
            }
            if cur.count > 1 { out.append(cur) }
        }
        return (removed > 0 ? out : polys, removed)
    }

    /// Bao lồi (để chạy khung sát hình).
    static func hull(_ pts: [CGPoint]) -> [CGPoint] {
        let p = pts.sorted { $0.x < $1.x || ($0.x == $1.x && $0.y < $1.y) }
        guard p.count > 2 else { return p }
        func half(_ q: [CGPoint]) -> [CGPoint] {
            var h: [CGPoint] = []
            for c in q {
                while h.count > 1, case let a = h[h.count - 2], case let b = h[h.count - 1],
                      (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) <= 0 { h.removeLast() }
                h.append(c)
            }
            return Array(h.dropLast())
        }
        return half(p) + half(p.reversed())
    }

    // MARK: Dò nét ảnh

    /// Ảnh → viền các vùng tối hơn `threshold` (0…1). Trả về đường kín theo mm trong khung `rect`.
    static func trace(_ item: RasterItem, threshold: Double, minArea: Double, smooth: Double) -> [[CGPoint]] {
        let k = min(1, 1600 / Double(max(item.image.width, item.image.height)))
        let w = max(2, Int(Double(item.image.width) * k)), h = max(2, Int(Double(item.image.height) * k)), W = w + 2, H = h + 2
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return [] }
        ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        ctx.draw(item.image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let px = ctx.data?.bindMemory(to: UInt8.self, capacity: w * h) else { return [] }
        // viền trắng 1 điểm quanh ảnh để vùng chạm mép vẫn khép kín
        var g = [Double](repeating: 1, count: W * H)
        for y in 0..<h { for x in 0..<w { g[(y + 1) * W + x + 1] = Double(px[y * w + x]) / 255 } }
        let t = min(0.995, max(0.005, threshold)) + 1e-7
        // mỗi cạnh lưới có nhiều nhất một giao điểm: id cạnh ngang = 2i, dọc = 2i+1
        func point(_ id: Int) -> CGPoint {
            let i = id / 2, j = id % 2 == 0 ? i + 1 : i + W, f = (t - g[i]) / (g[j] - g[i])
            return id % 2 == 0 ? CGPoint(x: Double(i % W) + f, y: Double(i / W)) : CGPoint(x: Double(i % W), y: Double(i / W) + f)
        }
        var next: [Int: Int] = [:]           // đi với vùng tối ở bên trái
        for y in 0..<(H - 1) { for x in 0..<(W - 1) {
            let i = y * W + x
            let c = (g[i] < t ? 1 : 0) | (g[i + 1] < t ? 2 : 0) | (g[i + W + 1] < t ? 4 : 0) | (g[i + W] < t ? 8 : 0)
            guard c != 0, c != 15 else { continue }
            let T = 2 * i, R = 2 * (i + 1) + 1, B = 2 * (i + W), L = 2 * i + 1
            switch c {
            case 1: next[T] = L
            case 2: next[R] = T
            case 3: next[R] = L
            case 4: next[B] = R
            case 5: next[T] = L; next[B] = R
            case 6: next[B] = T
            case 7: next[B] = L
            case 8: next[L] = B
            case 9: next[T] = B
            case 10: next[R] = T; next[L] = B
            case 11: next[R] = B
            case 12: next[L] = R
            case 13: next[T] = R
            case 14: next[L] = T
            default: break
            }
        } }
        let sx = item.rect.width / Double(w), sy = item.rect.height / Double(h)
        var out: [[CGPoint]] = []
        for start in next.keys.sorted() where next[start] != nil {
            var ids = [start], cur = start
            while let n = next.removeValue(forKey: cur) { ids.append(n); cur = n; if n == start { break } }
            guard cur == start, ids.count > 4 else { continue }
            var p = ids.map { id -> CGPoint in
                let q = point(id)
                return CGPoint(x: item.rect.minX + (q.x - 0.5) * sx, y: item.rect.minY + (q.y - 0.5) * sy)
            }
            guard abs(area(p)) >= minArea else { continue }
            p = GCodeBuilder.simplify(p, tolerance: max(0.01, smooth))
            if p.count > 3 { out.append(p) }
        }
        return out
    }

    /// Chữ số kiểu 7 đoạn để ghi nhãn bảng thử (toạ độ máy, Y đi lên).
    static func digits(_ s: String, at o: CGPoint, height h: Double) -> [[CGPoint]] {
        let seg: [Character: String] = ["0": "abcdef", "1": "bc", "2": "abged", "3": "abgcd", "4": "fgbc", "5": "afgcd", "6": "afgedc", "7": "abc", "8": "abcdefg", "9": "abcdfg"]
        let w = h * 0.5, ends: [Character: (Double, Double, Double, Double)] =
            ["a": (0, 2, 1, 2), "b": (1, 2, 1, 1), "c": (1, 1, 1, 0), "d": (1, 0, 0, 0), "e": (0, 0, 0, 1), "f": (0, 1, 0, 2), "g": (0, 1, 1, 1)]
        return s.enumerated().flatMap { i, c in
            (seg[c] ?? "").compactMap { ends[$0] }.map { e in
                let x = o.x + Double(i) * w * 1.6
                return [CGPoint(x: x + e.0 * w, y: o.y + e.1 * h / 2), CGPoint(x: x + e.2 * w, y: o.y + e.3 * h / 2)]
            }
        }
    }
}
