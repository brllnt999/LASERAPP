import Foundation
import CoreGraphics

enum LayerKind: String, Codable { case line = "Nét (Line)", image = "Khắc ảnh (Image)" }
enum DitherMode: String, Codable, CaseIterable, Identifiable {
    case floyd = "Floyd–Steinberg", jarvis = "Jarvis", threshold = "Ngưỡng (đen/trắng)"
    case grayscale = "Thang xám (đổi công suất)"
    var id: String { rawValue }
}

/// Một lớp gia công: nhóm nét cùng màu, hoặc một ảnh khắc.
struct LaserLayer: Identifiable {
    var id = UUID()
    var name: String
    var color: String
    var kind: LayerKind
    var enabled = true
    var power: Double          // % (thang xám: công suất ở chỗ đen nhất)
    var minPower: Double = 5   // % – chỉ dùng cho thang xám: công suất ở chỗ nhạt nhất
    /// Thang xám: công suất (%) ở 5 mức độ đậm của ảnh – rất nhạt, nhạt, giữa, đậm, đen.
    /// Giữa các mức nội suy thẳng. Chỉnh theo dải thử trên vật liệu thật để tông ảnh ra đúng.
    var grayCurve: [Double] = [5, 11, 17, 24, 30]

    static let grayCurveLabels = ["Rất nhạt", "Nhạt", "Giữa", "Đậm", "Đen"]

    /// Công suất (%) cho mức đậm t (0 = gần trắng, 1 = đen) theo bảng 5 mức.
    func grayPower(_ t: Double) -> Double {
        let c = grayCurve.count >= 2 ? grayCurve : [minPower, power]
        let x = max(0, min(1, t)) * Double(c.count - 1)
        let i = min(c.count - 2, Int(x))
        return c[i] + (c[i + 1] - c[i]) * (x - Double(i))
    }

    /// Bảng 5 mức nối thẳng từ `lo` tới `hi`.
    static func linearCurve(_ lo: Double, _ hi: Double) -> [Double] {
        (0..<5).map { (lo + (hi - lo) * Double($0) / 4).rounded() }
    }
    var speed: Double          // mm/phút
    var passes: Int
    var polylines: [[CGPoint]] = []     // mm, toạ độ tài liệu (Y xuống)
    var raster: RasterItem? = nil
    var dpi: Double = 254
    var dither: DitherMode = .jarvis
    var order: Int = 0
    var airAssist: Bool = true          // bật khí thổi (M8/M7) khi chạy lớp này

    /// Thông số mặc định theo màu (quy ước file của mình: đỏ = cắt, xanh dương = hằn, đen = nét khắc, xanh lá = căn chỉnh).
    static func defaults(for color: String) -> (name: String, power: Double, speed: Double, passes: Int, enabled: Bool, order: Int) {
        switch color.uppercased() {
        case "#FF0000", "#E00000": return ("Cắt", 95, 900, 1, true, 30)
        case "#0000FF", "#0050FF": return ("Hằn / đường may", 18, 3000, 1, true, 20)
        case "#000000", "#333333": return ("Khắc nét", 20, 2000, 1, true, 15)
        case "#00E000", "#00A040", "#008000", "#00FF00": return ("Căn chỉnh (tắt)", 5, 4000, 1, false, 5)
        default: return ("Nét \(color)", 20, 2000, 1, true, 18)
        }
    }
}

/// Thông số lưu sẵn cho một loại vật liệu.
struct MaterialPreset: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var cutPower: Double, cutSpeed: Double, cutPasses: Int
    var scorePower: Double, scoreSpeed: Double
    var linePower: Double, lineSpeed: Double
    var imagePower: Double, imageSpeed: Double, imageDPI: Double

    static let builtIn: [MaterialPreset] = [
        MaterialPreset(name: "Da bò lạng 0.6–0.8 mm", cutPower: 95, cutSpeed: 900, cutPasses: 1,
                       scorePower: 18, scoreSpeed: 3000, linePower: 20, lineSpeed: 2000,
                       imagePower: 30, imageSpeed: 3500, imageDPI: 254),
        MaterialPreset(name: "Da 1.0–1.2 mm", cutPower: 100, cutSpeed: 550, cutPasses: 2,
                       scorePower: 20, scoreSpeed: 3000, linePower: 22, lineSpeed: 2000,
                       imagePower: 32, imageSpeed: 3500, imageDPI: 254),
        MaterialPreset(name: "Da 1.5–2.0 mm", cutPower: 100, cutSpeed: 350, cutPasses: 3,
                       scorePower: 22, scoreSpeed: 2500, linePower: 25, lineSpeed: 1800,
                       imagePower: 35, imageSpeed: 3000, imageDPI: 254),
        MaterialPreset(name: "Bìa cứng (cắt thử)", cutPower: 80, cutSpeed: 800, cutPasses: 1,
                       scorePower: 10, scoreSpeed: 3000, linePower: 12, lineSpeed: 2500,
                       imagePower: 20, imageSpeed: 4000, imageDPI: 254),
        // ---- Giấy (số khởi điểm cho laser diode 10 W – luôn chạy bảng thử trước) ----
        MaterialPreset(name: "Giấy kraft / giấy màu 0.2 mm", cutPower: 60, cutSpeed: 2500, cutPasses: 1,
                       scorePower: 8, scoreSpeed: 4000, linePower: 12, lineSpeed: 4000,
                       imagePower: 15, imageSpeed: 5000, imageDPI: 254),
        MaterialPreset(name: "Giấy bìa / carton 1–2 mm", cutPower: 100, cutSpeed: 700, cutPasses: 1,
                       scorePower: 12, scoreSpeed: 3500, linePower: 18, lineSpeed: 3000,
                       imagePower: 22, imageSpeed: 4500, imageDPI: 254),
        // ---- Gỗ ----
        MaterialPreset(name: "Gỗ basswood (bồ đề) 3 mm", cutPower: 100, cutSpeed: 300, cutPasses: 2,
                       scorePower: 25, scoreSpeed: 3000, linePower: 40, lineSpeed: 3000,
                       imagePower: 35, imageSpeed: 3500, imageDPI: 254),
        MaterialPreset(name: "Ván ép (plywood) 3 mm", cutPower: 100, cutSpeed: 280, cutPasses: 3,
                       scorePower: 25, scoreSpeed: 3000, linePower: 40, lineSpeed: 3000,
                       imagePower: 35, imageSpeed: 3500, imageDPI: 254),
        MaterialPreset(name: "MDF 3 mm", cutPower: 100, cutSpeed: 220, cutPasses: 3,
                       scorePower: 25, scoreSpeed: 3000, linePower: 35, lineSpeed: 3000,
                       imagePower: 30, imageSpeed: 3500, imageDPI: 254),
        MaterialPreset(name: "Gỗ thông / gỗ tự nhiên (chỉ khắc)", cutPower: 100, cutSpeed: 250, cutPasses: 3,
                       scorePower: 25, scoreSpeed: 3000, linePower: 40, lineSpeed: 3000,
                       imagePower: 35, imageSpeed: 3000, imageDPI: 254),
        // ---- Kim loại: CHỈ KHẮC BỀ MẶT, diode 10 W không cắt được kim loại ----
        MaterialPreset(name: "Nhôm anod hoá (chỉ khắc, không cắt)", cutPower: 0, cutSpeed: 1000, cutPasses: 1,
                       scorePower: 0, scoreSpeed: 1000, linePower: 90, lineSpeed: 1500,
                       imagePower: 90, imageSpeed: 1500, imageDPI: 318),
        MaterialPreset(name: "Inox + thuốc đánh dấu (chỉ khắc)", cutPower: 0, cutSpeed: 1000, cutPasses: 1,
                       scorePower: 0, scoreSpeed: 1000, linePower: 100, lineSpeed: 600,
                       imagePower: 100, imageSpeed: 800, imageDPI: 318),
    ]
}

/// Sinh G-code GRBL từ các lớp.
struct GCodeBuilder {
    var docHeight: Double          // mm – để lật trục Y (SVG xuống → máy lên)
    var offsetX: Double = 0        // vị trí góc dưới-trái thiết kế trên bàn máy
    var offsetY: Double = 0
    var sMax: Double = 1000        // $30 của S10
    var overscan: Double = 2.0     // mm chạy đà khi khắc ảnh
    var airOn: String = "M8"       // lệnh bật khí thổi (M8, hoặc M7 tuỳ bo mạch)
    var airEnabled = true          // máy có bộ khí thổi tự động

    func m(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + offsetX, y: docHeight - p.y + offsetY) }
    private func s(_ pct: Double) -> Int { Int((max(0, min(100, pct)) / 100 * sMax).rounded()) }
    private func f(_ v: Double) -> String { String(format: "%.3f", v) }

    func build(_ layers: [LaserLayer]) -> [String] {
        var g = ["; LASERAPP – G-code cho GRBL", "G21", "G90", "M5 S0"]
        for L in layers.filter({ $0.enabled }).sorted(by: { $0.order < $1.order }) {
            g.append("; --- \(L.name) (\(Int(L.power))% / \(Int(L.speed)) mm/min x\(L.passes))")
            let air = airEnabled && L.airAssist
            g.append(air ? airOn : "M9")
            switch L.kind {
            case .line: g += vector(L)
            case .image: g += raster(L)
            }
        }
        g += ["M5 S0", "M9", "G0 X\(f(offsetX)) Y\(f(offsetY))"]
        return g
    }

    // MARK: Vector

    /// Sai lệch tối đa khi gộp các đoạn gần thẳng hàng (mm) – nhỏ hơn cỡ chấm laser (~0.08 mm).
    var simplifyTolerance: Double = 0.02

    private func vector(_ L: LaserLayer) -> [String] {
        var out: [String] = []
        // cắt hình bên trong trước, viền ngoài sau (theo diện tích khung bao tăng dần)
        let polys = L.polylines.filter { $0.count >= 2 }.sorted { area($0) < area($1) }
            .map { Self.simplify($0, tolerance: simplifyTolerance) }
        let sv = s(L.power)
        out.append("M4 S0")
        for _ in 0..<max(1, L.passes) {
            for poly in polys {
                let p0 = m(poly[0])
                out.append("G0 X\(f(p0.x)) Y\(f(p0.y))")
                var first = true
                for p in poly.dropFirst() {
                    let q = m(p)
                    if first {
                        out.append("G1 X\(f(q.x)) Y\(f(q.y)) S\(sv) F\(Int(L.speed))"); first = false
                    } else {
                        out.append("G1 X\(f(q.x)) Y\(f(q.y))")
                    }
                }
            }
        }
        out.append("M5 S0")
        return out
    }

    /// Gộp các đoạn ngắn gần thẳng hàng (Douglas–Peucker): giữ hình dạng trong sai số `tolerance`,
    /// bỏ các điểm thừa do SVG chia đường cong quá mịn → ít dòng G-code hơn, máy chạy mượt hơn.
    static func simplify(_ pts: [CGPoint], tolerance: Double) -> [CGPoint] {
        guard pts.count > 2, tolerance > 0 else { return pts }
        var keep = [Bool](repeating: false, count: pts.count)
        keep[0] = true; keep[pts.count - 1] = true
        var stack = [(0, pts.count - 1)]
        while let (a, b) = stack.popLast() {
            guard b > a + 1 else { continue }
            let p = pts[a], q = pts[b]
            let dx = q.x - p.x, dy = q.y - p.y
            let len = hypot(dx, dy)
            var maxD = -1.0, idx = a
            for i in (a + 1)..<b {
                let r = pts[i]
                let d = len < 1e-9 ? hypot(r.x - p.x, r.y - p.y) : abs(dy * r.x - dx * r.y + q.x * p.y - q.y * p.x) / len
                if d > maxD { maxD = d; idx = i }
            }
            if maxD > tolerance { keep[idx] = true; stack.append((a, idx)); stack.append((idx, b)) }
        }
        return pts.indices.filter { keep[$0] }.map { pts[$0] }
    }

    private func area(_ p: [CGPoint]) -> Double {
        let xs = p.map(\.x), ys = p.map(\.y)
        return (xs.max()! - xs.min()!) * (ys.max()! - ys.min()!)
    }

    // MARK: Ảnh

    private func raster(_ L: LaserLayer) -> [String] {
        guard let R = L.raster, let lv = Self.dither(R.image, rect: R.rect, dpi: L.dpi, mode: L.dither) else { return [] }
        let (w, h, level) = lv
        let step = 25.4 / L.dpi
        let sHi = s(L.power)
        let sLo = min(sHi, s(L.minPower))
        _ = sLo
        // thang xám: làm tròn công suất theo 0.2 % – đủ mịn để giữ chi tiết, vẫn gộp được các điểm giống nhau
        let quant = max(1, Int(sMax / 500))
        // bảng tra sẵn 256 mức đậm → giá trị S (0 = không đốt)
        let table: [Int] = (0...255).map { v in
            guard v > 0 else { return 0 }
            if L.dither != .grayscale { return sHi }
            let raw = L.grayPower(Double(v) / 255) / 100 * sMax
            guard raw > 0 else { return 0 }
            return max(quant, Int((raw / Double(quant)).rounded()) * quant)
        }
        func sValue(_ v: UInt8) -> Int { table[Int(v)] }
        var out = ["M4 S0", "G1 F\(Int(L.speed))"]
        var dir = true
        for _ in 0..<max(1, L.passes) {
            for r in 0..<h {
                // các đoạn liên tiếp cùng công suất trong hàng: (bắt đầu, kết thúc, S)
                var runs: [(Int, Int, Int)] = []
                var c = 0
                while c < w {
                    let sv = sValue(level[r * w + c])
                    if sv > 0 {
                        let s0 = c
                        while c < w && sValue(level[r * w + c]) == sv { c += 1 }
                        runs.append((s0, c, sv))
                    } else { c += 1 }
                }
                if runs.isEmpty { continue }
                let yDoc = R.rect.minY + (Double(r) + 0.5) * step
                let y = docHeight - yDoc + offsetY
                let x0 = R.rect.minX + offsetX
                if !dir { runs = runs.reversed().map { ($0.1, $0.0, $0.2) } }
                let startX = x0 + Double(runs[0].0) * step + (dir ? -overscan : overscan)
                out.append("G0 X\(f(startX)) Y\(f(y))")
                var lastEnd: Int? = nil
                for (a, b, sv) in runs {
                    if a != lastEnd { out.append("G1 X\(f(x0 + Double(a) * step)) S0") }
                    out.append("G1 X\(f(x0 + Double(b) * step)) S\(sv)")
                    lastEnd = b
                }
                let endX = x0 + Double(runs.last!.1) * step + (dir ? overscan : -overscan)
                out.append("G1 X\(f(endX)) S0")
                dir.toggle()
            }
        }
        out.append("M5 S0")
        return out
    }

    /// Ảnh → lưới mức đốt theo dpi khắc: 0 = không đốt, 255 = đốt mạnh nhất.
    /// Dither (Jarvis, Floyd, ngưỡng): chỉ có 0 hoặc 255. Thang xám: 0…255 theo độ đậm của ảnh.
    static func dither(_ img: CGImage, rect: CGRect, dpi: Double, mode: DitherMode) -> (Int, Int, [UInt8])? {
        let w = max(1, Int((rect.width / 25.4 * dpi).rounded()))
        let h = max(1, Int((rect.height / 25.4 * dpi).rounded()))
        guard w * h < 40_000_000,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return nil }
        let px = data.bindMemory(to: UInt8.self, capacity: w * h)
        if mode == .grayscale {
            var out = [UInt8](repeating: 0, count: w * h)
            for i in 0..<(w * h) {
                let burn = 255 - Int(px[i])
                out[i] = burn < 8 ? 0 : UInt8(burn)      // gần trắng thì bỏ qua
            }
            return (w, h, out)
        }
        var g = [Float](repeating: 0, count: w * h)
        for i in 0..<(w * h) { g[i] = Float(px[i]) }
        var out = [UInt8](repeating: 0, count: w * h)

        let jarvisKernel: [(Int, Int, Float)] = [(1,0,7),(2,0,5),(-2,1,3),(-1,1,5),(0,1,7),(1,1,5),(2,1,3),
                                                 (-2,2,1),(-1,2,3),(0,2,5),(1,2,3),(2,2,1)]
        func spread(_ x: Int, _ y: Int, _ e: Float) {
            guard x >= 0, x < w, y < h else { return }
            g[y * w + x] += e
        }
        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x
                let old = g[i]
                let new: Float = old < 128 ? 0 : 255
                out[i] = new == 0 ? 255 : 0
                let e = old - new
                switch mode {
                case .threshold, .grayscale: break
                case .floyd:
                    spread(x + 1, y, e * 7 / 16); spread(x - 1, y + 1, e * 3 / 16)
                    spread(x, y + 1, e * 5 / 16); spread(x + 1, y + 1, e * 1 / 16)
                case .jarvis:
                    for (dx, dy, wgt) in jarvisKernel { spread(x + dx, y + dy, e * wgt / 48) }
                }
            }
        }
        return (w, h, out)
    }

    // MARK: Dải thử thang xám

    /// Dải 10 ô từ nhạt (10 %) tới đen (100 %), mỗi ô 8 × 8 mm, cách nhau 2 mm, đặt tại gốc + lề.
    /// Khắc bằng đúng thông số của lớp ảnh → so với ảnh gốc để chỉnh bảng 5 mức.
    func grayTestStrip(_ L: LaserLayer) -> [String] {
        // vẽ đúng lưới điểm theo dpi của lớp → không bị làm mịn mép, mỗi ô đúng một mức công suất
        let n = 10, cell = 8.0, gap = 2.0, pxPerMM = L.dpi / 25.4
        let wMM0 = Double(n) * cell + Double(n - 1) * gap, hMM0 = cell
        let w = Int((wMM0 * pxPerMM).rounded()), h = Int((hMM0 * pxPerMM).rounded())
        let wMM = Double(w) / pxPerMM, hMM = Double(h) / pxPerMM
        let margin = overscan + 1          // lùi vào để đường chạy đà không vượt ra ngoài gốc
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return [] }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        for k in 0..<n {
            let t = Double(k + 1) / Double(n)
            ctx.setFillColor(gray: 1 - t, alpha: 1)
            let x0 = (Double(k) * (cell + gap) * pxPerMM).rounded(), x1 = ((Double(k) * (cell + gap) + cell) * pxPerMM).rounded()
            ctx.fill(CGRect(x: x0, y: 0, width: x1 - x0, height: Double(h)))
        }
        guard let img = ctx.makeImage() else { return [] }
        var layer = L
        layer.dither = .grayscale
        layer.raster = RasterItem(image: img, rect: CGRect(x: margin, y: 0, width: wMM, height: hMM))
        var b = self
        b.docHeight = hMM + margin         // ô nằm từ Y = lề + 3 mm trở lên
        var g = ["; LASERAPP – dải thử thang xám 10 mức: " + layer.grayCurve.map { String(format: "%g", $0) }.joined(separator: "/") + " %",
                 "G21", "G90", "M5 S0", "M9"]
        g += b.raster(layer)
        g += ["M5 S0", "G0 X\(f(offsetX)) Y\(f(offsetY))"]
        return g
    }

    // MARK: Bảng thử vật liệu

    enum TestMode: String, CaseIterable, Identifiable { case engrave = "Khắc (tô kín ô)", cut = "Cắt (viền ô)"; var id: String { rawValue } }

    /// Lưới ô thử: cột = công suất tăng dần (trái → phải), hàng = tốc độ tăng dần (dưới → trên).
    /// Gốc lưới = (offsetX, offsetY). Mỗi ô có một vạch nhỏ ở góc dưới-trái để biết hướng.
    func testGrid(mode: TestMode, powers: [Double], speeds: [Double], cell: Double = 8, gap: Double = 3,
                  interval: Double = 0.1, passes: Int = 1, air: Bool) -> [String] {
        var g = ["; LASERAPP – bảng thử vật liệu", "G21", "G90", "M5 S0", air && airEnabled ? airOn : "M9", "M4 S0"]
        for (r, sp) in speeds.enumerated() {
            for (c, pw) in powers.enumerated() {
                let x0 = offsetX + Double(c) * (cell + gap), y0 = offsetY + Double(r) * (cell + gap)
                let sv = s(pw)
                g.append("; ô cột \(c + 1) (\(Int(pw))%) – hàng \(r + 1) (\(Int(sp)) mm/min)")
                for _ in 0..<max(1, passes) {
                    switch mode {
                    case .cut:
                        g.append("G0 X\(f(x0)) Y\(f(y0))")
                        g.append("G1 X\(f(x0 + cell)) Y\(f(y0)) S\(sv) F\(Int(sp))")
                        g.append("G1 X\(f(x0 + cell)) Y\(f(y0 + cell))")
                        g.append("G1 X\(f(x0)) Y\(f(y0 + cell))")
                        g.append("G1 X\(f(x0)) Y\(f(y0))")
                    case .engrave:
                        var y = y0, dir = true
                        g.append("G0 X\(f(x0)) Y\(f(y0))")
                        while y <= y0 + cell + 1e-6 {
                            g.append("G1 X\(f(dir ? x0 : x0 + cell)) Y\(f(y)) S0 F\(Int(sp))")
                            g.append("G1 X\(f(dir ? x0 + cell : x0)) S\(sv)")
                            dir.toggle(); y += interval
                        }
                    }
                }
            }
        }
        // vạch đánh dấu góc gốc (dưới-trái) = công suất thấp nhất, tốc độ chậm nhất
        g += ["G0 X\(f(offsetX - 3)) Y\(f(offsetY - 3))", "G1 X\(f(offsetX + 4)) Y\(f(offsetY - 3)) S\(s(30)) F2000",
              "G0 X\(f(offsetX - 3)) Y\(f(offsetY - 3))", "G1 X\(f(offsetX - 3)) Y\(f(offsetY + 4)) S\(s(30))",
              "M5 S0", "M9", "G0 X\(f(offsetX)) Y\(f(offsetY))"]
        return g
    }

    // MARK: Khung bao & thời gian

    func bounds(_ layers: [LaserLayer]) -> CGRect? {
        var r: CGRect?
        for L in layers where L.enabled {
            var pts: [CGPoint] = L.polylines.flatMap { $0 }
            if let R = L.raster { pts += [CGPoint(x: R.rect.minX, y: R.rect.minY), CGPoint(x: R.rect.maxX, y: R.rect.maxY)] }
            for p in pts.map(m) {
                let pr = CGRect(origin: p, size: .zero)
                r = r.map { $0.union(pr) } ?? pr
            }
        }
        return r
    }

    func estimateMinutes(_ layers: [LaserLayer]) -> Double {
        var t = 0.0
        for L in layers where L.enabled {
            switch L.kind {
            case .line:
                var len = 0.0
                for p in L.polylines { for k in 1..<max(1, p.count) { len += hypot(p[k].x - p[k-1].x, p[k].y - p[k-1].y) } }
                t += len * Double(max(1, L.passes)) / max(1, L.speed)
            case .image:
                if let R = L.raster {
                    let rows = R.rect.height / (25.4 / L.dpi)
                    t += rows * (R.rect.width + 2 * overscan) * Double(max(1, L.passes)) / max(1, L.speed)
                }
            }
        }
        return t
    }
}
