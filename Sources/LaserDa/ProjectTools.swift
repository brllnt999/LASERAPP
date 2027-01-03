import Foundation
import CoreGraphics

/// Công cụ nâng cao của dự án: nhân bản, biến đổi, thêm chữ / hình, đường song song, dò nét, căn 2 điểm.
extension ProjectModel {
    // MARK: Nhân bản

    /// Khung bao nội dung (mm, toạ độ tài liệu), không tính lớp Không chạy nếu còn lớp khác.
    static func content(_ layers: [LaserLayer]) -> CGRect? {
        func box(_ ls: [LaserLayer]) -> CGRect? {
            let v = ls.compactMap { L -> CGRect? in
                let a = Geometry.box(L.polylines)
                guard let r = L.raster?.rect else { return a }
                return a.map { $0.union(r) } ?? r
            }
            return v.dropFirst().reduce(v.first) { $0?.union($1) }
        }
        return box(layers.filter { $0.op != .guide }) ?? box(layers)
    }

    /// Trải thiết kế thành lưới. Bản gốc ở góc dưới-trái nên gốc X0 Y0 không đổi; số thứ tự {n} tăng từ trái sang phải, trên xuống dưới.
    nonisolated static func arranged(_ layers: [LaserLayer], height: Double, array A: ArraySpec, content: CGRect?) -> (layers: [LaserLayer], height: Double) {
        guard A.isOn, let c = content else { return (layers, height) }
        let px = c.width + A.gapX, py = c.height + A.gapY
        let moves = (0..<max(1, A.rows)).flatMap { r in (0..<max(1, A.cols)).map { k in
            CGVector(dx: Double(k) * px + (A.stagger && (A.rows - 1 - r) % 2 == 1 ? px / 2 : 0), dy: Double(r) * py)
        } }
        var out: [LaserLayer] = []
        for L in layers {
            var N = L
            N.polylines = moves.enumerated().flatMap { i, v in
                (L.text?.isSerial == true ? L.text!.polylines(i) : L.polylines).map { $0.map { CGPoint(x: $0.x + v.dx, y: $0.y + v.dy) } }
            }
            guard let R = L.raster else { out.append(N); continue }
            for v in moves { N.raster = RasterItem(image: R.image, rect: R.rect.offsetBy(dx: v.dx, dy: v.dy)); out.append(N); N.polylines = [] }
        }
        return (out, height + Double(max(1, A.rows) - 1) * py)
    }

    /// Số bản nhiều nhất xếp vừa tấm vật liệu w × h mm.
    func fillSheet(_ w: Double, _ h: Double) {
        guard let c = Self.content(layers), c.width > 0, c.height > 0 else { return }
        let py = c.height + array.gapY
        array.rows = min(100, max(1, Int((h + array.gapY + 1e-6) / py)))
        let half = array.stagger && array.rows > 1 ? (c.width + array.gapX) / 2 : 0
        array.cols = min(100, max(1, Int((w - half + array.gapX + 1e-6) / (c.width + array.gapX))))
    }

    // MARK: Biến đổi

    /// Áp phép xoay / lật / dời lên các lớp.
    static func transform(_ ls: [LaserLayer], _ t: CGAffineTransform) -> [LaserLayer] {
        let mirrored = t.a * t.d - t.b * t.c < 0
        return ls.map { L in
            var L = L
            L.polylines = L.polylines.map { $0.map { $0.applying(t) } }
            if let x = L.text?.xf { L.text?.xf = x.concatenating(t) }
            if let r = L.raster { L.raster = transform(r, t) }
            if mirrored {          // lật mặt da: lỗ xiên cũng đổi chiều
                switch L.stitchShape {
                case .slantRight: L.stitchShape = .slantLeft
                case .slantLeft: L.stitchShape = .slantRight
                case .diamondRight: L.stitchShape = .diamondLeft
                case .diamondLeft: L.stitchShape = .diamondRight
                default: break
                }
                L.cut.scanAngle = -L.cut.scanAngle
            }
            return L
        }
    }

    private static func transform(_ r: RasterItem, _ t: CGAffineTransform) -> RasterItem {
        let box = r.rect.applying(t)
        if t.b == 0, t.c == 0, t.a == 1, t.d == 1 { return RasterItem(image: r.image, rect: box) }
        let k = Double(r.image.width) / r.rect.width, ky = Double(r.image.height) / r.rect.height, q = max(k, ky)
        let w = max(1, Int((box.width * q).rounded())), h = max(1, Int((box.height * q).rounded()))
        guard w * h < 80_000_000, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return r }
        ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        // điểm ảnh (Y lên) ← mm (Y xuống)
        ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: Double(w) / box.width, y: -Double(h) / box.height)
        ctx.translateBy(x: -box.minX, y: -box.minY)
        ctx.concatenate(t)
        ctx.translateBy(x: r.rect.minX, y: r.rect.maxY); ctx.scaleBy(x: 1, y: -1)
        ctx.draw(r.image, in: CGRect(origin: .zero, size: r.rect.size))
        return ctx.makeImage().map { RasterItem(image: $0, rect: box) } ?? r
    }

    /// Xoay cả thiết kế (độ, ngược chiều kim đồng hồ khi nhìn trên bàn), giữ góc dưới-trái tại chỗ.
    func rotateDesign(_ degrees: Double) { change(CGAffineTransform(rotationAngle: -degrees * .pi / 180)) }
    func mirrorDesign(horizontal: Bool) { change(CGAffineTransform(scaleX: horizontal ? -1 : 1, y: horizontal ? 1 : -1)) }

    private func change(_ t: CGAffineTransform) {
        let page = CGRect(x: 0, y: 0, width: docWidth, height: docHeight)
        // trang vuông góc sau khi xoay thì giữ nguyên lề trang, không thì lấy sát hình
        var t = t
        for v in [\CGAffineTransform.a, \.b, \.c, \.d] where abs(t[keyPath: v] - t[keyPath: v].rounded()) < 1e-9 { t[keyPath: v].round() }
        let square = [t.a, t.b, t.c, t.d].allSatisfy { $0 == $0.rounded() }
        var out = Self.transform(layers, t)
        guard let c = square ? page.applying(t) : Self.content(out) else { return }
        out = Self.transform(out, CGAffineTransform(translationX: -c.minX, y: -c.minY))
        align = nil
        docWidth = c.width; docHeight = c.height; layers = out
    }

    /// Dời một lớp.
    func moveLayer(_ id: UUID, dx: Double, dy: Double) {
        guard let i = layers.firstIndex(where: { $0.id == id }), dx != 0 || dy != 0 else { return }
        layers[i] = Self.transform([layers[i]], CGAffineTransform(translationX: dx, y: dy))[0]
    }

    /// Đặt thiết kế sao cho điểm neo (0…1, tính từ góc dưới-trái) nằm đúng X0 Y0.
    func anchor(_ ax: Double, _ ay: Double) {
        guard let b = job.bounds else { return }
        func r(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }
        offsetX = r(offsetX - b.minX - ax * b.width); offsetY = r(offsetY - b.minY - ay * b.height)
    }

    // MARK: Thêm hình

    /// Thêm một lớp mới (toạ độ tài liệu). Chưa có file thì hình này thành thiết kế.
    func add(_ polys: [[CGPoint]], name: String, op: LaserOp, text: TextSpec? = nil) {
        guard let b = Geometry.box(polys) else { return }
        let colors: [LaserOp: String] = [.cut: "#FF0000", .stitch: "#FF00FF", .score: "#0000FF", .guide: "#00E000"]
        var L = LaserLayer(name: name, color: colors[op] ?? "#000000", kind: .line, power: 20, speed: 2000, passes: 1, polylines: polys)
        L.text = text
        Self.applyStandard(currentPreset ?? MaterialPreset.builtIn[0], op, to: &L)
        L.enabled = L.enabled && op != .guide
        L.order = op.order; L.airAssist = op == .cut || op == .stitch || op == .score
        if layers.isEmpty {
            L = Self.transform([L], CGAffineTransform(translationX: -b.minX, y: -b.minY))[0]
            docWidth = b.width; docHeight = b.height; fileName = "Thiết kế mới"
        }
        layers.append(L)
    }

    /// Tâm vùng thiết kế, nơi đặt hình / chữ mới.
    var designCenter: CGPoint { Self.content(layers).map { CGPoint(x: $0.midX, y: $0.midY) } ?? .zero }

    func addText(_ s: TextSpec, op: LaserOp) {
        var s = s
        s.xf = CGAffineTransform(translationX: designCenter.x, y: designCenter.y)
        let p = s.polylines()
        guard !p.isEmpty else { notice = "Phông chữ này không có nét cho nội dung đã nhập."; return }
        add(p, name: "Chữ: " + s.text.replacingOccurrences(of: "\n", with: " ").prefix(20), op: op, text: s)
    }

    func updateText(_ id: UUID, _ s: TextSpec) {
        guard let i = layers.firstIndex(where: { $0.id == id }) else { return }
        let p = s.polylines()
        guard !p.isEmpty else { return }
        var L = layers[i]; L.text = s; L.polylines = p
        layers[i] = L
    }

    /// Đường song song với viền ngoài của các lớp cắt (vd. đường khâu cách mép 4 mm).
    func addParallel(_ distance: Double, inside: Bool, op: LaserOp) {
        let src = layers.filter { $0.kind == .line && $0.enabled && $0.op == .cut }
        let polys = PathOptimizer.join(src.flatMap(\.polylines))
        let out = Geometry.parallel(polys, by: inside ? -distance : distance)
        guard !out.isEmpty else {
            notice = src.isEmpty ? "Cần một lớp Cắt đứt có hình khép kín để lấy viền." : "Không tạo được đường: viền không khép kín hoặc khoảng cách quá lớn."
            return
        }
        add(out, name: String(format: op == .stitch ? "Đường khâu cách mép %g mm" : "Đường cách mép %g mm", distance), op: op)
    }

    func removeDuplicateLines() {
        var all = layers, total = 0.0
        for i in all.indices where all[i].kind == .line && all[i].text == nil {
            let r = Geometry.removeDuplicates(all[i].polylines)
            if r.1 > 0 { all[i].polylines = PathOptimizer.join(r.0); total += r.1 }
        }
        if total > 0 { layers = all }
        notice = total > 0 ? String(format: "Đã bỏ %.0f mm nét vẽ trùng lên nhau.", total) : "Không có nét nào bị vẽ trùng."
    }

    // MARK: In rồi cắt

    /// Hai dấu căn trong thiết kế: lớp Không chạy (xanh lá) có đúng 2 hình rời nhau → lấy tâm mỗi hình.
    var marks: [CGPoint]? {
        let boxes = layers.filter { $0.op == .guide }.flatMap(\.polylines).compactMap { Geometry.box([$0]) }
        var groups: [CGRect] = []
        for b in boxes {                                   // dấu cộng = 2 nét chồng nhau → gộp
            var b = b.insetBy(dx: -0.05, dy: -0.05)
            while let i = groups.firstIndex(where: { $0.intersects(b) }) { b = b.union(groups.remove(at: i)) }
            groups.append(b)
        }
        guard groups.count == 2 else { return nil }
        return groups.map { CGPoint(x: $0.midX, y: $0.midY) }.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
    }

    /// Phép dời + xoay đưa 2 dấu trong thiết kế trùng 2 dấu đo được. Trả về cả sai lệch khoảng cách (%).
    nonisolated static func alignment(_ p: [CGPoint], _ q: [CGPoint], scale: Bool) -> (t: CGAffineTransform, angle: Double, stretch: Double)? {
        let dp = hypot(p[1].x - p[0].x, p[1].y - p[0].y), dq = hypot(q[1].x - q[0].x, q[1].y - q[0].y)
        guard dp > 5, dq > 5 else { return nil }
        var a = atan2(q[1].y - q[0].y, q[1].x - q[0].x) - atan2(p[1].y - p[0].y, p[1].x - p[0].x)
        a = atan2(sin(a), cos(a))
        let k = scale ? dq / dp : 1
        let t = CGAffineTransform(translationX: -(p[0].x + p[1].x) / 2, y: -(p[0].y + p[1].y) / 2)
            .concatenating(CGAffineTransform(rotationAngle: a)).concatenating(CGAffineTransform(scaleX: k, y: k))
            .concatenating(CGAffineTransform(translationX: (q[0].x + q[1].x) / 2, y: (q[0].y + q[1].y) / 2))
        return (t, a * 180 / .pi, (dq / dp - 1) * 100)
    }

    /// Dấu căn theo toạ độ làm việc (chưa căn).
    var marksOnBed: [CGPoint]? {
        var b = builder; b.align = nil; b.docHeight = docHeight
        return marks.map { $0.map(b.m) }
    }
}
