import Foundation
import CoreGraphics

enum LayerKind: String, Codable { case line = "Nét (Line)", image = "Khắc ảnh (Image)" }
/// Cách chạy một lớp nét.
enum LineMode: String, Codable, CaseIterable, Identifiable {
    case line = "Đường"            // chạy theo đường (cắt / hằn / vẽ nét)
    case fill = "Khắc phủ"         // quét kín bên trong các hình khép kín
    case thick = "Nét dày"         // quét một dải rộng dọc theo mỗi đường
    var id: String { rawValue }
}

/// Kiểu gia công chuẩn. Mỗi lớp thuộc đúng một kiểu; vật liệu + kiểu → công suất, tốc độ, số lần.
enum LaserOp: String, Codable, CaseIterable, Identifiable {
    case cut = "Cắt đứt", stitch = "Đục lỗ khâu", score = "Hằn gấp"
    case engrave = "Khắc nét", fill = "Khắc mảng", image = "Khắc ảnh", guide = "Không chạy"
    var id: String { rawValue }

    /// Các kiểu chọn được cho lớp nét (ảnh luôn là "Khắc ảnh").
    static let lineOps: [LaserOp] = [.cut, .stitch, .score, .engrave, .fill, .guide]

    /// Quy ước màu nét trong file SVG.
    static func forColor(_ color: String) -> LaserOp {
        switch color.uppercased() {
        case "#FF0000", "#E00000": return .cut
        case "#0000FF", "#0050FF": return .score
        case "#FF00FF", "#E000E0": return .stitch
        case "#00E000", "#00A040", "#008000", "#00FF00": return .guide
        default: return .engrave
        }
    }

    var hint: String {
        switch self {
        case .cut: return "Laser đi xuyên vật liệu theo nét"
        case .stitch: return "Tự chia nét thành các lỗ cách đều để khâu tay"
        case .score: return "Đốt nông theo nét để gấp hoặc kẻ dấu"
        case .engrave: return "Vẽ nét lên bề mặt"
        case .fill: return "Tô kín bên trong hình khép kín"
        case .image: return "Khắc ảnh, đậm nhạt theo ảnh"
        case .guide: return "Chỉ để căn hình, máy bỏ qua"
        }
    }

    /// Thứ tự chạy: khắc trước, cắt đứt sau cùng.
    var order: Int {
        switch self {
        case .image: return 0
        case .guide: return 5
        case .fill: return 12
        case .engrave: return 15
        case .score: return 20
        case .stitch: return 25
        case .cut: return 30
        }
    }

    /// Đục lỗ khâu cũng là cắt xuyên nên dùng chung thông số Cắt.
    var paramKey: String { self == .stitch ? LaserOp.cut.rawValue : rawValue }
}

/// Nhóm vật liệu để chọn nhanh.
enum MaterialGroup: String, Codable, CaseIterable, Identifiable {
    case leather = "Da", paper = "Giấy", wood = "Gỗ", other = "Khác"
    var id: String { rawValue }
    static func guess(_ name: String) -> MaterialGroup {
        let n = name.lowercased()
        if n.hasPrefix("da ") { return .leather }
        if ["giấy", "bìa", "carton"].contains(where: n.hasPrefix) { return .paper }
        if ["gỗ", "ván", "mdf"].contains(where: n.hasPrefix) { return .wood }
        return .other
    }
}

/// Kiểu lỗ may khi đục bằng laser.
enum StitchShape: String, Codable, CaseIterable, Identifiable {
    case round = "Tròn"
    case slantRight = "Xiên ⟋", slantLeft = "Xiên ⟍"          // vạch xiên 45° như bộ đục kiểu Pháp
    case diamondRight = "Thoi ⟋", diamondLeft = "Thoi ⟍"      // hình thoi xiên như bộ đục kiểu Nhật
    case slitAlong = "Khe dọc", slitAcross = "Khe ngang"       // khe dọc theo / vuông góc với đường may
    var id: String { rawValue }

    var hint: String {
        switch self {
        case .round: return "Dễ xỏ kim, mũi chỉ nằm thẳng"
        case .slantRight, .slantLeft: return "Vạch mảnh, mũi chỉ nghiêng đều. Mặt sau chọn hướng ngược lại"
        case .diamondRight, .diamondLeft: return "Lỗ thoi xiên, hợp chỉ dày. Mặt sau chọn hướng ngược lại"
        case .slitAlong: return "Khe nằm theo đường may, lỗ kín khi kéo chỉ"
        case .slitAcross: return "Khe vuông góc đường may, để luồn dây da hoặc vắt mép"
        }
    }
}

/// Cách xếp lỗ của đường khâu.
enum StitchPattern: String, Codable, CaseIterable, Identifiable {
    case single = "Một hàng", double = "Hai hàng", cross = "Chữ X", zigzag = "Zíc zắc"
    var id: String { rawValue }
    var twoRows: Bool { self != .single }

    var hint: String {
        switch self {
        case .single: return "Khâu yên ngựa, khâu luồn: dùng cho hầu hết đường may"
        case .double: return "Hai đường yên ngựa song song: quai, đai, chỗ chịu lực"
        case .cross: return "Chỉ bắt chéo giữa hai hàng lỗ thẳng nhau; cũng dùng cho khâu kiểu bóng chày"
        case .zigzag: return "Hai hàng lỗ so le nửa bước, chỉ chạy răng cưa"
        }
    }
}

/// Các lỗ của một đường may: hàng `a`, hàng `b` (rỗng nếu một hàng).
struct StitchRun {
    typealias Hole = (CGPoint, CGVector)
    var a: [Hole] = [], b: [Hole] = [], closed = false

    /// Đường chỉ nhìn từ mặt trước – chỉ để xem trước.
    func threads(_ p: StitchPattern) -> [(CGPoint, CGPoint)] {
        func row(_ h: [Hole]) -> [(CGPoint, CGPoint)] {
            guard h.count > 1 else { return [] }
            return (0..<(closed ? h.count : h.count - 1)).map { (h[$0].0, h[($0 + 1) % h.count].0) }
        }
        switch p {
        case .single, .double: return row(a) + row(b)
        case .cross:
            guard a.count == b.count, a.count > 1 else { return [] }
            return (0..<(closed ? a.count : a.count - 1)).flatMap { i -> [(CGPoint, CGPoint)] in
                let j = (i + 1) % a.count
                return [(a[i].0, b[j].0), (b[i].0, a[j].0)]
            }
        case .zigzag:
            guard a.count > 1 else { return [] }
            return b.indices.flatMap { [(a[$0].0, b[$0].0), (b[$0].0, a[($0 + 1) % a.count].0)] }
        }
    }
}

enum DitherMode: String, Codable, CaseIterable, Identifiable {
    case grayscale = "Thang xám (đổi công suất)"
    case jarvis = "Jarvis", stucki = "Stucki", atkinson = "Atkinson", floyd = "Floyd–Steinberg"
    case threshold = "Ngưỡng (đen/trắng)"
    var id: String { rawValue }
}

/// Một lớp gia công: nhóm nét cùng màu, hoặc một ảnh khắc.
struct LaserLayer: Identifiable, Codable {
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

    // Chỉnh ảnh trước khi khắc (như "Adjust Image" của LightBurn)
    var brightness: Double = 0       // -100…100
    var contrast: Double = 0         // -100…100
    var gamma: Double = 1            // 0.3…3; > 1 làm tông giữa đậm hơn
    var negative = false             // âm bản (đốt chỗ sáng)
    /// Tương phản công suất (-100…100 %): giãn 3 mức giữa của bảng 5 mức ra xa (hoặc dồn lại gần) mức Giữa.
    /// Mức Rất nhạt và Đen giữ nguyên → không bao giờ vượt khoảng công suất đã thử.
    var powerContrast: Double = 0
    /// Ngưỡng trắng (%): chỗ trong ảnh gốc sáng từ mức này trở lên thì không đốt (100 = tắt). Giữ nền sạch.
    var whiteClip: Double = 100
    /// Điểm đen / điểm trắng (% độ sáng ảnh gốc): kéo dải tông thật của ảnh ra hết bảng công suất ("Tự cân tông").
    var blackPoint: Double = 0
    var whitePoint: Double = 100
    /// Tương phản cục bộ (0…100 %): tách tông trong từng vùng nhỏ (CLAHE) → vùng xám đều hiện vân / lông.
    var localContrast: Double = 0
    /// Làm rõ chi tiết (0…100 %): làm nét viền và chi tiết nhỏ (unsharp mask).
    var sharpen: Double = 0
    // Quét
    var bidirectional = true         // khắc cả 2 chiều (nhanh); tắt = 1 chiều (nét hơn trên máy dây đai)
    var scanOffset: Double = 0       // mm – bù lệch giữa 2 chiều quét (như "Scanning Offset" của LightBurn)

    /// Khoảng cách giữa 2 dòng quét (mm) theo dpi.
    var lineInterval: Double { 25.4 / max(1, dpi) }

    /// Đưa các chỉnh ảnh về mặc định.
    mutating func resetImageAdjust() {
        resetToneAdjust(); bidirectional = true; scanOffset = 0
    }

    /// Đưa các chỉnh tông (sáng, tương phản ảnh, gamma, âm bản, tương phản công suất, ngưỡng trắng, điểm đen/trắng) về mặc định.
    mutating func resetToneAdjust() {
        brightness = 0; contrast = 0; gamma = 1; negative = false
        powerContrast = 0; whiteClip = 100; blackPoint = 0; whitePoint = 100
        localContrast = 0; sharpen = 0
    }

    /// Bảng 5 mức sau khi áp tương phản công suất – đây là công suất thật sẽ đốt.
    var effectiveCurve: [Double] {
        let c = grayCurve.count >= 2 ? grayCurve : [minPower, power]
        guard powerContrast != 0, c.count >= 3, let lo = c.first, let hi = c.last else { return c }
        let mid = c[c.count / 2], k = 1 + max(-100, min(100, powerContrast)) / 100
        var r = c
        for i in 1..<(c.count - 1) { r[i] = min(max(lo, hi), max(min(lo, hi), mid + (c[i] - mid) * k)) }
        return r
    }

    static let grayCurveLabels = ["Rất nhạt", "Nhạt", "Giữa", "Đậm", "Đen"]
    /// Đặt bảng 5 mức; công suất lớn nhất / nhỏ nhất của lớp đi theo bảng.
    mutating func setGrayCurve(_ c: [Double]) {
        grayCurve = c
        power = c.max() ?? power
        minPower = c.first ?? minPower
    }

    /// Công suất (%) cho mức đậm t (0 = gần trắng, 1 = đen) theo bảng 5 mức.
    func grayPower(_ t: Double) -> Double {
        let c = effectiveCurve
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
    // Khắc phủ / nét dày (chỉ lớp nét): quét như khắc ảnh, khoảng dòng theo `dpi`
    var lineMode: LineMode = .line
    /// Lớp nét: M3 = công suất cố định (không giảm khi máy chậm ở góc / đoạn ngắn / lỗ nhỏ).
    /// M4 = công suất động theo tốc độ – ở công suất thấp có thể tụt dưới ngưỡng phát tia.
    var constantPower = true
    var strokeWidth: Double = 0.6       // mm – bề rộng nét khi "Nét dày"
    var fillOutline = false             // chạy thêm đường viền sau khi phủ cho mép sắc
    // Đục lỗ may (chỉ lớp nét): thay đường liền bằng các lỗ cách đều để khâu tay
    var stitch = false
    var stitchSpacing: Double = 3.0     // mm giữa 2 lỗ (như bước đục 3 mm)
    var stitchSize: Double = 1.0        // mm – đường kính lỗ tròn / chiều dài lỗ xiên
    var stitchShape: StitchShape = .round
    var stitchPattern: StitchPattern = .single
    var stitchRowGap: Double = 4.0      // mm giữa 2 hàng; nét trong file là tim giữa 2 hàng
    var stitchCorners = false           // luôn có lỗ đúng góc nhọn, chia đều từng cạnh
    var stitchFlip = false              // zíc zắc: đổi hàng nào đi trước
    /// Kiểu gia công chuẩn của lớp (xem `LaserOp`).
    var op: LaserOp = .engrave
    var cut = CutOptions()              // bù vết cắt, cầu nối, đường chấm, hướng quét…
    var text: TextSpec? = nil           // lớp chữ tạo trong app

    /// Các lỗ may (tâm + hướng đường may, toạ độ tài liệu) của lớp này.
    var stitchHoles: [(CGPoint, CGVector)] {
        stitchRuns.flatMap { $0.a + $0.b }
    }
    var stitchRuns: [StitchRun] {
        polylines.map { GCodeBuilder.stitchRun($0, spacing: stitchSpacing, pattern: stitchPattern,
                                               gap: stitchRowGap, corners: stitchCorners, flip: stitchFlip) }
    }
    /// Phần da còn lại hẹp nhất giữa hai lỗ (mm), ước theo tâm lỗ trừ bề rộng lỗ theo hướng nối hai tâm.
    var stitchMinWeb: Double? {
        let h = stitchHoles
        guard h.count > 1 else { return nil }
        // xếp theo x để chỉ so các lỗ gần nhau
        let shapes = h.map { (c: $0.0, p: GCodeBuilder.holeShape(at: $0.0, dir: $0.1, size: stitchSize, shape: stitchShape)) }
            .sorted { $0.c.x < $1.c.x }
        var best = Double.infinity
        for i in shapes.indices {
            var j = i + 1
            while j < shapes.count, shapes[j].c.x - shapes[i].c.x < best + stitchSize {
                let dx = shapes[j].c.x - shapes[i].c.x, dy = shapes[j].c.y - shapes[i].c.y, d = hypot(dx, dy)
                if d < 1e-6 { return 0 }
                func reach(_ p: [CGPoint], _ c: CGPoint, _ s: Double) -> Double { p.map { (($0.x - c.x) * dx + ($0.y - c.y) * dy) / d * s }.max() ?? 0 }
                best = min(best, d - reach(shapes[i].p, shapes[i].c, 1) - reach(shapes[j].p, shapes[j].c, -1))
                j += 1
            }
        }
        return max(0, best)
    }

    /// Thông số mặc định theo màu (quy ước file của mình: đỏ = cắt, xanh dương = hằn, đen = nét khắc, xanh lá = căn chỉnh).
    static func defaults(for color: String) -> (name: String, power: Double, speed: Double, passes: Int, enabled: Bool, order: Int) {
        switch color.uppercased() {
        case "#FF0000", "#E00000": return ("Cắt", 95, 900, 1, true, 30)
        case "#0000FF", "#0050FF": return ("Hằn / đường may", 18, 3000, 1, true, 20)
        case "#000000", "#333333": return ("Khắc nét", 20, 2000, 1, true, 15)
        case "#00E000", "#00A040", "#008000", "#00FF00": return ("Căn chỉnh (tắt)", 5, 4000, 1, false, 5)
        case "#FF00FF", "#E000E0": return ("Đục lỗ may", 95, 900, 1, true, 25)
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
    // Chỉnh ảnh lưu kèm preset (nil = preset cũ chưa có → giữ nguyên chỉnh của lớp)
    var imageDither: String? = nil
    var imageBrightness: Double? = nil
    var imageContrast: Double? = nil
    var imageGamma: Double? = nil
    var imageGrayCurve: [Double]? = nil
    var imagePowerContrast: Double? = nil
    var imageWhiteClip: Double? = nil
    var imageBlackPoint: Double? = nil
    var imageWhitePoint: Double? = nil
    var imageLocalContrast: Double? = nil
    var imageSharpen: Double? = nil
    // Quy chuẩn (nil = preset cũ → suy ra)
    var group: String? = nil
    var fillPower: Double? = nil, fillSpeed: Double? = nil
    var extraPasses: [String: Int]? = nil      // số lần của các kiểu ngoài Cắt (mặc định 1)
    var testedOps: [String]? = nil             // các kiểu đã thử đạt trên máy thật

    var materialGroup: MaterialGroup { group.flatMap(MaterialGroup.init(rawValue:)) ?? .guess(name) }
    /// Bản gốc của app (nil nếu là vật liệu người dùng tự lưu).
    var factory: MaterialPreset? { Self.builtIn.first { $0.name == name } }
    func isTested(_ op: LaserOp) -> Bool { testedOps?.contains(op.paramKey) ?? false }

    /// Thông số chuẩn của vật liệu này cho một kiểu gia công.
    func standard(_ op: LaserOp) -> (power: Double, speed: Double, passes: Int) {
        let n = extraPasses?[op.paramKey] ?? 1
        switch op {
        case .cut, .stitch: return (cutPower, cutSpeed, cutPasses)
        case .score: return (scorePower, scoreSpeed, n)
        case .engrave: return (linePower, lineSpeed, n)
        case .fill: return (fillPower ?? factory?.fillPower ?? imagePower, fillSpeed ?? factory?.fillSpeed ?? imageSpeed, n)
        case .image: return (imagePower, imageSpeed, n)
        case .guide: return (5, 4000, 1)
        }
    }

    mutating func setStandard(_ op: LaserOp, power: Double, speed: Double, passes: Int) {
        switch op {
        case .cut, .stitch: cutPower = power; cutSpeed = speed; cutPasses = passes
        case .score: scorePower = power; scoreSpeed = speed
        case .engrave: linePower = power; lineSpeed = speed
        case .fill: fillPower = power; fillSpeed = speed
        case .image: imagePower = power; imageSpeed = speed
        case .guide: return
        }
        if op.paramKey != LaserOp.cut.rawValue { extraPasses = (extraPasses ?? [:]).merging([op.paramKey: passes]) { $1 } }
    }

    static let builtIn: [MaterialPreset] = [
        MaterialPreset(name: "Da bò lạng 0.6–0.8 mm", cutPower: 95, cutSpeed: 900, cutPasses: 1,
                       scorePower: 18, scoreSpeed: 3000, linePower: 20, lineSpeed: 2000,
                       imagePower: 30, imageSpeed: 3500, imageDPI: 254, fillPower: 20, fillSpeed: 3500),
        MaterialPreset(name: "Da 1.0–1.2 mm", cutPower: 100, cutSpeed: 550, cutPasses: 2,
                       scorePower: 20, scoreSpeed: 3000, linePower: 22, lineSpeed: 2000,
                       imagePower: 32, imageSpeed: 3500, imageDPI: 254, fillPower: 22, fillSpeed: 3500),
        MaterialPreset(name: "Da 1.5–2.0 mm", cutPower: 100, cutSpeed: 350, cutPasses: 3,
                       scorePower: 22, scoreSpeed: 2500, linePower: 25, lineSpeed: 1800,
                       imagePower: 35, imageSpeed: 3000, imageDPI: 254, fillPower: 25, fillSpeed: 3000),
        // Số khởi điểm suy từ các mức bên cạnh, chưa thử trên máy
        MaterialPreset(name: "Da mỏng 0.4–0.5 mm", cutPower: 85, cutSpeed: 1200, cutPasses: 1,
                       scorePower: 14, scoreSpeed: 3000, linePower: 16, lineSpeed: 2200,
                       imagePower: 25, imageSpeed: 3500, imageDPI: 254, fillPower: 16, fillSpeed: 3500),
        MaterialPreset(name: "Giấy rô ki 0.2–0.3 mm", cutPower: 80, cutSpeed: 1500, cutPasses: 1,
                       scorePower: 10, scoreSpeed: 4000, linePower: 12, lineSpeed: 4000,
                       imagePower: 15, imageSpeed: 5000, imageDPI: 254, fillPower: 12, fillSpeed: 5000),
        MaterialPreset(name: "Bìa cứng (cắt thử)", cutPower: 80, cutSpeed: 800, cutPasses: 1,
                       scorePower: 10, scoreSpeed: 3000, linePower: 12, lineSpeed: 2500,
                       imagePower: 20, imageSpeed: 4000, imageDPI: 254, fillPower: 15, fillSpeed: 4000),
        // ---- Giấy (số khởi điểm cho laser diode 10 W – luôn chạy bảng thử trước) ----
        MaterialPreset(name: "Giấy kraft / giấy màu 0.2 mm", cutPower: 60, cutSpeed: 2500, cutPasses: 1,
                       scorePower: 8, scoreSpeed: 4000, linePower: 12, lineSpeed: 4000,
                       imagePower: 15, imageSpeed: 5000, imageDPI: 254, fillPower: 10, fillSpeed: 5000),
        MaterialPreset(name: "Giấy bìa / carton 1–2 mm", cutPower: 100, cutSpeed: 700, cutPasses: 1,
                       scorePower: 12, scoreSpeed: 3500, linePower: 18, lineSpeed: 3000,
                       imagePower: 22, imageSpeed: 4500, imageDPI: 254, fillPower: 16, fillSpeed: 4500),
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
    var overscan: Double = 2.0     // mm chạy đà tối thiểu khi khắc ảnh
    var rapid: Double = 6000       // mm/phút – tốc độ chạy nhanh G0 ($110 của máy, nếu đã đọc được)
    var accel: Double = 1000       // mm/s² – gia tốc ($120 của máy nếu đã đọc được, không thì ước lượng) để tính quãng chạy đà

    /// Quãng chạy đà đủ để đầu laser đạt đúng tốc độ trước khi đốt (LightBurn tự tính theo tốc độ):
    /// v² / (2a) cộng 20 %, không dưới `overscan`.
    func overscanFor(speed: Double) -> Double {
        let v = speed / 60
        return max(overscan, (v * v / (2 * accel) * 1.2 * 10).rounded(.up) / 10)
    }
    var airOn: String = "M8"       // lệnh bật khí thổi (M8, hoặc M7 tuỳ bo mạch)
    var airEnabled = true          // máy có bộ khí thổi tự động

    /// Căn theo 2 điểm đã in (In rồi cắt): áp sau cùng lên toạ độ làm việc.
    var align: CGAffineTransform? = nil

    func m(_ p: CGPoint) -> CGPoint {
        let q = CGPoint(x: p.x + offsetX, y: docHeight - p.y + offsetY)
        return align.map { q.applying($0) } ?? q
    }
    private func s(_ pct: Double) -> Int { Int((max(0, min(100, pct)) / 100 * sMax).rounded()) }
    private func f(_ v: Double) -> String { String(format: "%.3f", v) }

    func build(_ layers: [LaserLayer]) -> [String] {
        var g = ["; LASERAPP – G-code cho GRBL", "G21", "G90", "M5 S0"]
        for L in layers.filter({ $0.enabled }).sorted(by: { $0.order < $1.order }) {
            g.append("; --- \(L.name) (\(Int(L.power))% / \(Int(L.speed)) mm/min x\(L.passes))")
            let air = airEnabled && L.airAssist
            g.append(air ? airOn : "M9")
            switch L.kind {
            case .line:
                if L.stitch { g += stitchHoles(L) }
                else if L.lineMode == .line { g += vector(L) }
                else {
                    g += vectorFill(L)
                    if L.fillOutline { g += vector(L) }
                }
            case .image: g += raster(L)
            }
        }
        g += ["M5 S0", "M9", "G0 X\(f(offsetX)) Y\(f(offsetY))"]
        return g
    }

    // MARK: Khắc phủ / nét dày

    /// Vẽ lớp nét thành ảnh đen trắng theo dpi của lớp: Khắc phủ = tô kín hình khép kín (chẵn-lẻ),
    /// Nét dày = tô dải rộng `strokeWidth` dọc mỗi đường. Trả về ảnh + khung (toạ độ tài liệu, mm).
    static func fillRaster(_ L: LaserLayer) -> RasterItem? {
        let polys = L.polylines.filter { $0.count >= 2 }
        var path = CGMutablePath()
        for p in polys {
            let closed = hypot(p[0].x - p[p.count - 1].x, p[0].y - p[p.count - 1].y) < 0.05
            if L.lineMode == .fill && !closed { continue }
            path.addLines(between: p)
            if closed { path.closeSubpath() }
        }
        if path.isEmpty { return nil }
        if L.lineMode == .thick {
            path = path.copy(strokingWithWidth: max(0.05, L.strokeWidth), lineCap: .round, lineJoin: .round, miterLimit: 4).mutableCopy()!
        }
        let step = 25.4 / max(1, L.dpi)
        var box = path.boundingBoxOfPath.insetBy(dx: -step, dy: -step)
        // khung theo đúng lưới điểm để mỗi điểm ảnh = một dòng quét
        let w = max(1, Int((box.width / step).rounded(.up))), h = max(1, Int((box.height / step).rounded(.up)))
        box.size = CGSize(width: Double(w) * step, height: Double(h) * step)
        guard w * h < 40_000_000,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        // tài liệu (Y xuống) → điểm ảnh (Y lên): hàng trên cùng của ảnh = box.minY
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1 / step, y: -1 / step)
        ctx.translateBy(x: -box.minX, y: -box.minY)
        ctx.addPath(path)
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fillPath(using: .evenOdd)
        guard let img = ctx.makeImage() else { return nil }
        return RasterItem(image: img, rect: box)
    }

    /// Lớp tạm kiểu ảnh để quét phủ bằng bộ khắc ảnh (chạy đà, 2 chiều, bù lệch dùng chung).
    static func fillLayer(_ L: LaserLayer) -> LaserLayer? {
        guard let R = fillRaster(L) else { return nil }
        var T = L
        T.kind = .image; T.raster = R; T.dither = .threshold; T.polylines = []
        T.resetToneAdjust()
        return T
    }

    private func vectorFill(_ L: LaserLayer) -> [String] {
        if L.cut.scanAngle != 0 || L.cut.crossHatch {
            // xoay hình ngược lại, quét ngang như thường rồi xoay đường chạy về đúng hướng
            guard let box = Geometry.box(L.polylines) else { return [] }
            let c = CGPoint(x: box.midX, y: box.midY), C = CGPoint(x: c.x + offsetX, y: docHeight - c.y + offsetY)
            func spin(_ o: CGPoint, _ a: Double) -> CGAffineTransform {
                CGAffineTransform(translationX: -o.x, y: -o.y).concatenating(CGAffineTransform(rotationAngle: a)).concatenating(CGAffineTransform(translationX: o.x, y: o.y))
            }
            var out: [String] = []
            for deg in L.cut.crossHatch ? [L.cut.scanAngle, L.cut.scanAngle + 90] : [L.cut.scanAngle] {
                let a = deg * .pi / 180, t = spin(c, a)
                var R = L
                R.polylines = L.polylines.map { $0.map { $0.applying(t) } }
                guard let T = Self.fillLayer(R) else { continue }
                out += ["; \(L.lineMode.rawValue) – hướng quét \(Int(deg))°"] + raster(T, turn: spin(C, a))
            }
            return out
        }
        guard let T = Self.fillLayer(L) else { return ["; \(L.name): không có hình khép kín để khắc phủ"] }
        return ["; \(L.lineMode.rawValue) – khoảng dòng \(String(format: "%.3f", T.lineInterval)) mm"] + raster(T)
    }

    // MARK: Đục lỗ may

    /// Chia đường thành các lỗ cách đều. Đường khép kín: số lỗ = làm tròn(chu vi / bước), bước co giãn nhẹ cho đều,
    /// bắt đầu từ điểm cao nhất của đường → mặt trước và mặt sau (hình đối xứng gương) có lỗ trùng nhau.
    /// Đường hở: có lỗ ở cả 2 đầu.
    static func stitchPoints(_ poly: [CGPoint], spacing: Double) -> [(CGPoint, CGVector)] {
        stitchRun(poly, spacing: spacing).a
    }

    /// Chia lỗ một đường may. Hai hàng: dời đường ra hai bên `gap / 2` rồi lấy cùng vị trí dọc đường,
    /// nên các cặp lỗ luôn đối nhau và không chồng nhau ở góc.
    static func stitchRun(_ poly: [CGPoint], spacing: Double, pattern: StitchPattern = .single,
                          gap: Double = 0, corners: Bool = false, flip: Bool = false) -> StitchRun {
        guard poly.count >= 2, spacing > 0.2 else { return StitchRun() }
        // bỏ điểm trùng để hướng và pháp tuyến luôn xác định
        var pts = [poly[0]]
        for p in poly.dropFirst() where hypot(p.x - pts[pts.count - 1].x, p.y - pts[pts.count - 1].y) > 1e-6 { pts.append(p) }
        guard pts.count >= 2 else { return StitchRun() }
        let closed = pts.count > 2 && hypot(pts[0].x - pts[pts.count - 1].x, pts[0].y - pts[pts.count - 1].y) < 0.05
        func unit(_ a: CGPoint, _ b: CGPoint) -> CGVector {
            let l = hypot(b.x - a.x, b.y - a.y)
            return l > 0 ? CGVector(dx: (b.x - a.x) / l, dy: (b.y - a.y) / l) : CGVector(dx: 1, dy: 0)
        }
        func sharp(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> Bool {
            let u = unit(a, b), v = unit(b, c)
            return u.dx * v.dx + u.dy * v.dy < 0.82      // gãy hơn ~35°
        }
        if closed {
            pts.removeLast()
            // điểm cao nhất (y nhỏ nhất trong toạ độ tài liệu); hoà thì lấy điểm giữa theo x
            let minY = pts.map(\.y).min()!
            let tops = pts.indices.filter { pts[$0].y - minY < 0.01 }
            var i0 = tops[tops.count / 2]
            let n = pts.count
            if corners, let c = (0..<n).map({ (i0 + $0) % n }).first(where: { sharp(pts[($0 + n - 1) % n], pts[$0], pts[($0 + 1) % n]) }) { i0 = c }
            pts = Array(pts[i0...] + pts[..<i0]) + [pts[i0]]
        }
        let last = pts.count - 1
        var cum = [0.0]
        for i in 1...last { cum.append(cum[i - 1] + hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y)) }
        guard cum[last] > 0.1 else { return StitchRun() }

        // các mốc bắt buộc có lỗ: hai đầu, và góc nhọn nếu bật
        var marks = [0]
        if corners, last > 1 { marks += (1..<last).filter { sharp(pts[$0 - 1], pts[$0], pts[$0 + 1]) } }
        marks.append(last)
        let isCorner = Set(marks.dropFirst().dropLast())

        // vị trí lỗ dọc đường (mm): `on` = hàng chính, `mid` = giữa hai lỗ (hàng so le)
        var on: [Double] = [], mid: [Double] = []
        for (m0, m1) in zip(marks, marks.dropFirst()) {
            let len = cum[m1] - cum[m0]
            let n = max(closed && marks.count == 2 ? 3 : 1, Int((len / spacing).rounded())), step = len / Double(n)
            for k in 0..<n { on.append(cum[m0] + Double(k) * step); mid.append(cum[m0] + (Double(k) + 0.5) * step) }
        }
        if !closed { on.append(cum[last]) }

        // pháp tuyến ở từng đỉnh (nối góc nhọn, giới hạn 2 lần)
        func offset(_ d: Double) -> [CGPoint] {
            guard d != 0 else { return pts }
            return pts.indices.map { i in
                let prev = i > 0 ? unit(pts[i - 1], pts[i]) : (closed ? unit(pts[last - 1], pts[last]) : unit(pts[0], pts[1]))
                let next = i < last ? unit(pts[i], pts[i + 1]) : (closed ? unit(pts[0], pts[1]) : prev)
                var nx = -(prev.dy + next.dy), ny = prev.dx + next.dx
                let l = hypot(nx, ny)
                if l < 1e-6 { nx = -next.dy; ny = next.dx } else { nx /= l; ny /= l }
                let k = d / max(0.5, -nx * next.dy + ny * next.dx)
                return CGPoint(x: pts[i].x + nx * k, y: pts[i].y + ny * k)
            }
        }
        func place(_ ds: [Double], on q: [CGPoint]) -> [StitchRun.Hole] {
            var j = 1
            return ds.map { d0 in
                let d = min(cum[last], d0)
                while j < last && cum[j] < d { j += 1 }
                let t = (d - cum[j - 1]) / max(1e-9, cum[j] - cum[j - 1])
                var dir = unit(pts[j - 1], pts[j])
                if j < last, t > 1 - 1e-9, isCorner.contains(j) {   // lỗ đúng góc: hướng phân giác
                    let v = unit(pts[j], pts[j + 1]), l = hypot(dir.dx + v.dx, dir.dy + v.dy)
                    if l > 1e-6 { dir = CGVector(dx: (dir.dx + v.dx) / l, dy: (dir.dy + v.dy) / l) }
                }
                return (CGPoint(x: q[j - 1].x + (q[j].x - q[j - 1].x) * t, y: q[j - 1].y + (q[j].y - q[j - 1].y) * t), dir)
            }
        }
        guard pattern.twoRows else { return StitchRun(a: place(on, on: pts), closed: closed) }

        // hàng a = phía ngoài (đường kín) hoặc phía trên (đường hở) → mặt trước và mặt sau lật gương vẫn trùng lỗ
        var side = 1.0
        if closed {
            var area = 0.0
            for i in 1...last { area += pts[i - 1].x * pts[i].y - pts[i].x * pts[i - 1].y }
            side = area > 0 ? -1 : 1
        } else { side = pts[last].x >= pts[0].x ? -1 : 1 }
        if flip { side = -side }
        let h = gap / 2 * side
        return StitchRun(a: place(on, on: offset(h)), b: place(pattern == .zigzag ? mid : on, on: offset(-h)), closed: closed)
    }

    /// Hình một lỗ (toạ độ tài liệu). Tròn, thoi = đa giác khép kín; xiên, khe = một vạch thẳng.
    static func holeShape(at c: CGPoint, dir: CGVector, size: Double, shape: StitchShape) -> [CGPoint] {
        let h = max(0.05, size / 2)
        /// điểm cách tâm `u` dọc trục nghiêng `ang` so với đường may và `v` vuông góc trục đó
        func at(_ ang: Double, _ u: Double, _ v: Double) -> CGPoint {
            let x = dir.dx * cos(ang) - dir.dy * sin(ang), y = dir.dx * sin(ang) + dir.dy * cos(ang)
            return CGPoint(x: c.x + x * u - y * v, y: c.y + y * u + x * v)
        }
        func slit(_ ang: Double) -> [CGPoint] { [at(ang, -h, 0), at(ang, h, 0)] }
        func diamond(_ ang: Double) -> [CGPoint] { [at(ang, -h, 0), at(ang, 0, h * 0.45), at(ang, h, 0), at(ang, 0, -h * 0.45), at(ang, -h, 0)] }
        switch shape {
        case .round:
            return (0...16).map { i in
                let a = Double(i) / 16 * 2 * .pi
                return CGPoint(x: c.x + h * cos(a), y: c.y + h * sin(a))
            }
        // trục Y tài liệu đi xuống nên góc âm = nghiêng ⟋ khi nhìn trên màn hình và trên da
        case .slantRight: return slit(-.pi / 4)
        case .slantLeft: return slit(.pi / 4)
        case .diamondRight: return diamond(-.pi / 4)
        case .diamondLeft: return diamond(.pi / 4)
        case .slitAlong: return slit(0)
        case .slitAcross: return slit(.pi / 2)
        }
    }

    private func stitchHoles(_ L: LaserLayer) -> [String] {
        let holes = L.stitchHoles
        guard !holes.isEmpty else { return [] }
        let sv = s(L.power)
        var out = ["; \(holes.count) lỗ may, \(L.stitchPattern.rawValue), cách \(L.stitchSpacing) mm, \(L.stitchShape.rawValue) \(L.stitchSize) mm", L.constantPower ? "M3 S0" : "M4 S0"]
        for _ in 0..<max(1, L.passes) {
            var pos: CGPoint? = nil
            for (c, d) in holes {
                var shape = Self.holeShape(at: c, dir: d, size: L.stitchSize, shape: L.stitchShape).map(m)
                // bắt đầu lỗ ở điểm gần lỗ trước nhất
                if var p = pos { shape = PathOptimizer.order([shape], from: &p)[0] }
                pos = shape[shape.count - 1]
                out.append("G0 X\(f(shape[0].x)) Y\(f(shape[0].y))" + (L.constantPower ? " S0" : ""))
                out.append("G1 X\(f(shape[1].x)) Y\(f(shape[1].y)) S\(sv) F\(Int(L.speed))")
                for q in shape.dropFirst(2) { out.append("G1 X\(f(q.x)) Y\(f(q.y))") }
                out.append("G1 S0")
            }
        }
        out.append("M5 S0")
        return out
    }

    // MARK: Vector

    /// Sai lệch tối đa khi gộp các đoạn gần thẳng hàng (mm) – nhỏ hơn cỡ chấm laser (~0.08 mm).
    var simplifyTolerance: Double = 0.02

    private func vector(_ L: LaserLayer) -> [String] {
        var out: [String] = []
        // nối nét liền nhau, rồi luôn chạy tới nét gần nhất – hình bên trong trước, viền ngoài sau
        let polys = PathOptimizer.join(L.polylines.filter { $0.count >= 2 }
            .map { Self.simplify($0, tolerance: simplifyTolerance).map(m) })
        if L.cut.changesPath && L.lineMode == .line { return advancedCut(L, polys) }
        var pos = CGPoint(x: offsetX, y: offsetY)
        let sv = s(L.power)
        out.append(L.constantPower ? "M3 S0" : "M4 S0")
        for _ in 0..<max(1, L.passes) {
            for poly in PathOptimizer.order(polys, from: &pos) {
                let p0 = poly[0]
                out.append("G0 X\(f(p0.x)) Y\(f(p0.y))" + (L.constantPower ? " S0" : ""))
                var first = true
                for q in poly.dropFirst() {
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

    /// Cắt có bù vết cắt, cầu nối, đường chấm, vào dao, cắt lố. `raw` ở toạ độ máy.
    private func advancedCut(_ L: LaserLayer, _ raw: [[CGPoint]]) -> [String] {
        let o = L.cut, sv = s(L.power), st = s(min(o.tabPower, L.power)), polys = Geometry.kerf(raw, width: o.kerf)
        let deep = Geometry.depths(polys)
        // thứ tự chạy có thể đổi điểm đầu / chiều của hình, nên nhận lại hình bằng khung bao và độ dài
        struct Info { var box: CGRect, len: Double, hole: Bool, tabs: [CGPoint] }
        let infos = polys.indices.map { i -> Info in
            let p = polys[i], len = Geometry.length(p), hole = deep[i] % 2 == 1
            var tabs: [CGPoint] = []
            if o.tabs > 0, Geometry.isClosed(p), !hole || o.tabInner, len > Double(o.tabs) * o.tabWidth * 4, len > 20 {
                // vị trí cố định theo hình: các lần cắt lặp lại chừa đúng chỗ cũ
                tabs = (0..<o.tabs).map { Self.point(p, at: len * (Double($0) + 0.5) / Double(o.tabs)) }
            }
            return Info(box: Geometry.box([p]) ?? .zero, len: len, hole: hole, tabs: tabs)
        }
        var out = [L.constantPower ? "M3 S0" : "M4 S0"], pos = CGPoint(x: offsetX, y: offsetY)
        for pass in 0..<max(1, L.passes) {
            for p in PathOptimizer.order(polys, from: &pos) {
                let len = Geometry.length(p), b = Geometry.box([p]) ?? .zero, closed = Geometry.isClosed(p)
                let info = infos.first { abs($0.len - len) < 1e-6 && abs($0.box.minX - b.minX) < 1e-6 && abs($0.box.minY - b.minY) < 1e-6 && abs($0.box.maxX - b.maxX) < 1e-6 && abs($0.box.maxY - b.maxY) < 1e-6 }
                // các khoảng đổi công suất dọc theo nét: (từ, tới, S)
                var spans: [(Double, Double, Int)] = []
                if o.dashed {
                    let n = max(1, ((len + (closed ? 0 : o.dashOff)) / (o.dashOn + o.dashOff)).rounded())
                    let step = (len + (closed ? 0 : o.dashOff)) / n
                    let on = step * o.dashOn / (o.dashOn + o.dashOff)
                    if len > o.dashOn { spans = (0..<Int(n)).map { (Double($0) * step + on, min(len, Double($0 + 1) * step), 0) }.filter { $0.1 - $0.0 > 1e-6 } }
                }
                for c in info?.tabs ?? [] {
                    let at = Self.locate(c, on: p), h = o.tabWidth / 2
                    spans.append((max(0, at - h), min(len, at + h), st))
                    if at < h { spans.append((len + at - h, len, st)) }
                    if at + h > len { spans.append((0, at + h - len, st)) }
                }
                func power(_ x: Double) -> Int { spans.reduce(sv) { x > $1.0 && x < $1.1 ? min($0, $1.2) : $0 } }
                // cắt nét tại các mốc đổi công suất
                let marks = spans.flatMap { [$0.0, $0.1] }.sorted()
                var path: [(CGPoint, Int)] = [], run = 0.0, k = 0
                for (a, c) in zip(p, p.dropFirst()) {
                    let l = hypot(c.x - a.x, c.y - a.y); var from = run
                    while k < marks.count, marks[k] <= run + 1e-6 { k += 1 }
                    while k < marks.count, marks[k] < run + l - 1e-6 {
                        if marks[k] - from > 1e-6 {
                            let f = (marks[k] - run) / l
                            path.append((CGPoint(x: a.x + (c.x - a.x) * f, y: a.y + (c.y - a.y) * f), power((from + marks[k]) / 2)))
                            from = marks[k]
                        }
                        k += 1
                    }
                    path.append((c, power((from + run + l) / 2))); run += l
                }
                var start = p[0]
                if closed, pass == max(1, L.passes) - 1, o.overcut > 0, !o.dashed {
                    var left = min(o.overcut, len)
                    for (a, c) in zip(p, p.dropFirst()) where left > 1e-6 {
                        let l = hypot(c.x - a.x, c.y - a.y), f = min(1, left / max(l, 1e-9))
                        path.append((CGPoint(x: a.x + (c.x - a.x) * f, y: a.y + (c.y - a.y) * f), sv)); left -= l
                    }
                }
                if closed, o.leadIn > 0, let q = Self.lead(p, length: o.leadIn, hole: info?.hole ?? false) {
                    path.insert((p[0], sv), at: 0); start = q
                }
                out.append("G0 X\(f(start.x)) Y\(f(start.y))" + (L.constantPower ? " S0" : ""))
                var last = -1
                for (i, (q, sq)) in path.enumerated() {
                    out.append("G1 X\(f(q.x)) Y\(f(q.y))" + (sq != last ? " S\(sq)" : "") + (i == 0 ? " F\(Int(L.speed))" : ""))
                    last = sq
                }
            }
        }
        out.append("M5 S0")
        return out
    }

    private static func point(_ p: [CGPoint], at d: Double) -> CGPoint {
        var left = d
        for (a, b) in zip(p, p.dropFirst()) {
            let l = hypot(b.x - a.x, b.y - a.y)
            if left <= l, l > 0 { return CGPoint(x: a.x + (b.x - a.x) * left / l, y: a.y + (b.y - a.y) * left / l) }
            left -= l
        }
        return p[p.count - 1]
    }

    /// Vị trí (mm dọc theo nét) của điểm gần `c` nhất.
    private static func locate(_ c: CGPoint, on p: [CGPoint]) -> Double {
        var run = 0.0, best = (Double.infinity, 0.0)
        for (a, b) in zip(p, p.dropFirst()) {
            let dx = b.x - a.x, dy = b.y - a.y, l = hypot(dx, dy)
            if l > 0 {
                let t = max(0, min(1, ((c.x - a.x) * dx + (c.y - a.y) * dy) / (l * l)))
                let d = hypot(a.x + dx * t - c.x, a.y + dy * t - c.y)
                if d < best.0 - 1e-9 { best = (d, run + t * l) }
            }
            run += l
        }
        return best.1
    }

    /// Điểm vào dao: từ phía bỏ đi (ngoài viền ngoài, trong lòng lỗ). Không đủ chỗ thì rút ngắn, rồi bỏ.
    private static func lead(_ p: [CGPoint], length: Double, hole: Bool) -> CGPoint? {
        guard let q = p.dropFirst().first(where: { hypot($0.x - p[0].x, $0.y - p[0].y) > 1e-6 }) else { return nil }
        let l = hypot(q.x - p[0].x, q.y - p[0].y), tx = (q.x - p[0].x) / l, ty = (q.y - p[0].y) / l
        let side = (Geometry.area(p) > 0) != hole ? -1.0 : 1.0       // +1 = bên trái hướng chạy
        // hướng vào: chéo từ sau tới; ở góc của lỗ không có chỗ thì chéo từ phía trước, rồi vuông góc
        for k in [1, 0.5, 0.25] { for (u, v) in [(-0.7071, 0.7071), (0.7071, 0.7071), (0, 1)] {
            let r = length * k
            let s = CGPoint(x: p[0].x + (tx * u - ty * side * v) * r, y: p[0].y + (ty * u + tx * side * v) * r)
            let ok = [0.02, 0.25, 0.5, 1].allSatisfy { h in
                Geometry.contains(p, CGPoint(x: p[0].x + (s.x - p[0].x) * h, y: p[0].y + (s.y - p[0].y) * h)) == hole
            }
            if ok { return s }
        } }
        return nil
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

    // MARK: Ảnh

    /// `turn`: xoay cả đường quét (hướng quét nghiêng), ở toạ độ làm việc chưa căn.
    private func raster(_ L: LaserLayer, turn: CGAffineTransform? = nil) -> [String] {
        let post: CGAffineTransform? = turn == nil && align == nil ? nil : (turn ?? .identity).concatenating(align ?? .identity)
        /// Không xoay thì chỉ ghi trục thay đổi (ngắn, chạy nhanh); xoay thì ghi cả X và Y.
        func go(_ x: Double, _ y: Double, both: Bool) -> String {
            guard let post else { return both ? "X\(f(x)) Y\(f(y))" : "X\(f(x))" }
            let q = CGPoint(x: x, y: y).applying(post)
            return "X\(f(q.x)) Y\(f(q.y))"
        }
        guard let R = L.raster, let lv = Self.dither(L) else { return [] }
        let overscan = overscanFor(speed: L.speed)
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
        // các đoạn liên tiếp cùng công suất trong mỗi hàng
        var rows: [PathOptimizer.Row] = []
        for r in 0..<h {
            var runs: [PathOptimizer.Run] = []
            var c = 0
            while c < w {
                let sv = sValue(level[r * w + c])
                if sv > 0 {
                    let s0 = c
                    while c < w && sValue(level[r * w + c]) == sv { c += 1 }
                    runs.append((a: s0, b: c, s: sv))
                } else { c += 1 }
            }
            if !runs.isEmpty { rows.append(.init(r: r, runs: runs)) }
        }
        let motion = PathOptimizer.Motion(step: step, speed: max(1, L.speed) / 60, rapid: rapid / 60, accel: accel, overscan: overscan)
        let strips = PathOptimizer.strips(rows, motion: motion)
        let left = R.rect.minX + offsetX
        func yOf(_ r: Int) -> Double { docHeight - (R.rect.minY + (Double(r) + 0.5) * step) + offsetY }

        var out = ["M4 S0", "G1 F\(Int(L.speed))"]
        for _ in 0..<max(1, L.passes) {
            var todo = Array(strips.indices), pos: CGPoint? = nil
            while !todo.isEmpty {
                // dải gần nhất kế tiếp, quét từ đầu gần hơn (trên xuống hoặc dưới lên)
                var pick = (slot: 0, flip: false, d: Double.infinity)
                if let pos {
                    for (slot, i) in todo.enumerated() {
                        for (row, flip) in [(strips[i].first!, false), (strips[i].last!, true)] {
                            let xs = L.bidirectional ? [row.a, row.b] : [row.a]
                            let d = xs.map { hypot(left + Double($0) * step - pos.x, yOf(row.r) - pos.y) }.min()!
                            if d < pick.d { pick = (slot, flip, d) }
                        }
                    }
                }
                let strip = strips[todo.remove(at: pick.slot)]
                let first = pick.flip ? strip.last! : strip.first!
                // vào dải từ phía gần hơn; quét 1 chiều thì luôn trái → phải
                var dir = true
                if L.bidirectional, let pos {
                    dir = abs(left + Double(first.a) * step - pos.x) <= abs(left + Double(first.b) * step - pos.x)
                }
                for row in pick.flip ? strip.reversed() : strip {
                    let y = yOf(row.r)
                    // chiều ngược: cộng bù lệch để 2 chiều quét khớp nhau
                    let x0 = left + (dir ? 0 : L.scanOffset), sign = dir ? 1.0 : -1.0
                    let runs: [PathOptimizer.Run] = dir ? row.runs : row.runs.reversed().map { (a: $0.b, b: $0.a, s: $0.s) }
                    out.append("G0 \(go(x0 + Double(runs[0].a) * step - sign * overscan, y, both: true))")
                    var lastEnd: Int? = nil
                    for (a, b, sv) in runs {
                        if a != lastEnd {
                            // khoảng trắng rộng: vượt bằng chạy nhanh (laser tắt), về đúng tốc độ khắc trước khi đốt tiếp
                            if let e = lastEnd, Double(abs(a - e)) * step >= motion.minGap {
                                out.append("G0 \(go(x0 + Double(a) * step - sign * motion.settle, y, both: false)) S0")
                            }
                            out.append("G1 \(go(x0 + Double(a) * step, y, both: false)) S0")
                        }
                        out.append("G1 \(go(x0 + Double(b) * step, y, both: false)) S\(sv)")
                        lastEnd = b
                    }
                    let endX = x0 + Double(runs.last!.b) * step + sign * overscan
                    out.append("G1 \(go(endX, y, both: false)) S0")
                    pos = CGPoint(x: endX, y: y)
                    if L.bidirectional { dir.toggle() }
                }
            }
        }
        out.append("M5 S0")
        return out
    }

    /// Ảnh → lưới mức đốt theo dpi khắc: 0 = không đốt, 255 = đốt mạnh nhất.
    /// Đã áp chỉnh ảnh (sáng, tương phản, gamma, âm bản) của lớp.
    /// Dither: chỉ có 0 hoặc 255. Thang xám: 0…255 theo độ đậm của ảnh.
    static func dither(_ L: LaserLayer) -> (Int, Int, [UInt8])? {
        guard let R = L.raster else { return nil }
        let rect = R.rect, dpi = L.dpi, mode = L.dither
        let w = max(1, Int((rect.width / 25.4 * dpi).rounded()))
        let h = max(1, Int((rect.height / 25.4 * dpi).rounded()))
        guard w * h < 40_000_000,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        ctx.draw(R.image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return nil }
        let px = data.bindMemory(to: UInt8.self, capacity: w * h)
        enhance(px, w: w, h: h, L: L, pxPerMM: dpi / 25.4)

        let (lut, skip) = toneTables(L)

        if mode == .grayscale {
            var out = [UInt8](repeating: 0, count: w * h)
            for i in 0..<(w * h) {
                let v = Int(px[i])
                let burn = 255 - Int(lut[v].rounded())
                if skip[v] || burn < 8 { continue }               // gần trắng sau chỉnh thì bỏ qua
                out[i] = UInt8(min(255, burn))
            }
            return (w, h, out)
        }
        var g = [Float](repeating: 0, count: w * h)
        for i in 0..<(w * h) { g[i] = skip[Int(px[i])] ? 255 : lut[Int(px[i])] }
        var out = [UInt8](repeating: 0, count: w * h)

        // nhân khuếch tán sai số: (dx, dy, trọng số), chia cho tổng
        let kernel: [(Int, Int, Float)]
        let div: Float
        switch mode {
        case .floyd: kernel = [(1,0,7),(-1,1,3),(0,1,5),(1,1,1)]; div = 16
        case .jarvis: kernel = [(1,0,7),(2,0,5),(-2,1,3),(-1,1,5),(0,1,7),(1,1,5),(2,1,3),
                                (-2,2,1),(-1,2,3),(0,2,5),(1,2,3),(2,2,1)]; div = 48
        case .stucki: kernel = [(1,0,8),(2,0,4),(-2,1,2),(-1,1,4),(0,1,8),(1,1,4),(2,1,2),
                                (-2,2,1),(-1,2,2),(0,2,4),(1,2,2),(2,2,1)]; div = 42
        case .atkinson: kernel = [(1,0,1),(2,0,1),(-1,1,1),(0,1,1),(1,1,1),(0,2,1)]; div = 8   // chỉ lan 6/8: tương phản cao, ít lốm đốm
        case .threshold, .grayscale: kernel = []; div = 1
        }
        // quét rắn bò (dòng chẵn trái→phải, dòng lẻ phải→trái) để không bị vệt chéo
        for y in 0..<h {
            let rev = y % 2 == 1
            for k in 0..<w {
                let x = rev ? w - 1 - k : k
                let i = y * w + x
                let old = g[i]
                let new: Float = old < 128 ? 0 : 255
                out[i] = new == 0 && !skip[Int(px[i])] ? 255 : 0
                let e = old - new
                if kernel.isEmpty || e == 0 { continue }
                for (dx, dy, wgt) in kernel {
                    let xx = rev ? x - dx : x + dx, yy = y + dy
                    guard xx >= 0, xx < w, yy < h else { continue }
                    g[yy * w + xx] += e * wgt / div
                }
            }
        }
        return (w, h, out)
    }

    // MARK: Làm ảnh nhiều tông hơn

    /// Điểm sáng từ mức này trở lên coi là nền trắng: không đổi, không tính vào thống kê tông.
    static let backgroundLevel: UInt8 = 250

    /// Tương phản cục bộ rồi làm rõ chi tiết, trên lưới điểm theo dpi khắc (độ lớn tính theo mm nên xem trước và khắc giống nhau).
    static func enhance(_ px: UnsafeMutablePointer<UInt8>, w: Int, h: Int, L: LaserLayer, pxPerMM: Double) {
        if L.localContrast > 0 { localContrast(px, w: w, h: h, strength: min(1, L.localContrast / 100), pxPerMM: pxPerMM) }
        if L.sharpen > 0 { unsharp(px, w: w, h: h, amount: min(1, L.sharpen / 100) * 2, pxPerMM: pxPerMM) }
    }

    /// CLAHE: chia ảnh thành ô ~6 mm, mỗi ô cân bằng tông riêng (giới hạn để không khuếch đại nhiễu),
    /// nội suy giữa các ô cho mượt, rồi trộn với ảnh gốc theo `strength`. Nền trắng giữ nguyên.
    /// Chống viền sáng ở mép: phần nền trong ô được lấp bằng phân bố tông cả ảnh, và giữ độ sáng trung bình mỗi ô.
    static func localContrast(_ px: UnsafeMutablePointer<UInt8>, w: Int, h: Int, strength: Double, pxPerMM: Double) {
        let tile = max(8, Int((6 * pxPerMM).rounded()))
        let nx = max(1, (w + tile - 1) / tile), ny = max(1, (h + tile - 1) / tile)
        let bg = Int(backgroundLevel)
        // phân bố tông của cả ảnh (bỏ nền): dùng thay cho phần nền trắng trong mỗi ô
        var global = [Double](repeating: 0, count: 256), gn = 0.0
        for i in 0..<(w * h) { let v = Int(px[i]); if v < bg { global[v] += 1; gn += 1 } }
        guard gn > 0 else { return }
        var maps = [[Double]](repeating: (0...255).map { Double($0) }, count: nx * ny)
        for ty in 0..<ny {
            for tx in 0..<nx {
                var hist = [Double](repeating: 0, count: 256), n = 0.0, sum = 0.0
                let ys = (ty * tile)..<min(h, (ty + 1) * tile), xs = (tx * tile)..<min(w, (tx + 1) * tile)
                for y in ys { for x in xs { let v = Int(px[y * w + x]); if v < bg { hist[v] += 1; n += 1; sum += Double(v) } } }
                guard n >= 16 else { continue }
                let mean = sum / n
                // ô sát mép: phần nền được lấp bằng phân bố của cả ảnh → không bị cân bằng chỉ trên một tông
                let missing = Double(ys.count * xs.count) - n
                if missing > 0 { for v in 0..<bg { hist[v] += global[v] * missing / gn } }
                let total = hist.reduce(0, +)
                // giới hạn mỗi mức ≤ 3 × trung bình, phần thừa chia đều → tương phản tăng có chừng mực
                let limit = 3 * total / Double(bg)
                var excess = 0.0
                for v in 0..<bg where hist[v] > limit { excess += hist[v] - limit; hist[v] = limit }
                for v in 0..<bg { hist[v] += excess / Double(bg) }
                var acc = 0.0, m = maps[ty * nx + tx]
                for v in 0..<bg {
                    acc += hist[v]
                    m[v] = (acc - hist[v] / 2) / total * Double(bg - 1)
                }
                // giữ độ sáng trung bình của ô: chỉ tách tông, không làm sáng / tối cả mảng
                var mapped = 0.0
                for y in ys { for x in xs { let v = Int(px[y * w + x]); if v < bg { mapped += m[v] } } }
                let shift = mapped / n - mean
                for v in 0..<bg { m[v] -= shift }
                maps[ty * nx + tx] = m
            }
        }
        let t = Double(tile)
        for y in 0..<h {
            let fy = (Double(y) + 0.5) / t - 0.5
            let y0 = max(0, min(ny - 1, Int(fy.rounded(.down)))), y1 = min(ny - 1, y0 + 1)
            let wy = max(0, min(1, fy - Double(y0)))
            for x in 0..<w {
                let i = y * w + x, v = Int(px[i])
                if v >= bg { continue }
                let fx = (Double(x) + 0.5) / t - 0.5
                let x0 = max(0, min(nx - 1, Int(fx.rounded(.down)))), x1 = min(nx - 1, x0 + 1)
                let wx = max(0, min(1, fx - Double(x0)))
                let a = maps[y0 * nx + x0][v], b = maps[y0 * nx + x1][v]
                let c = maps[y1 * nx + x0][v], d = maps[y1 * nx + x1][v]
                let eq = (a * (1 - wx) + b * wx) * (1 - wy) + (c * (1 - wx) + d * wx) * wy
                px[i] = UInt8(max(0, min(Double(bg - 1), (Double(v) + (eq - Double(v)) * strength).rounded())))
            }
        }
    }

    /// Unsharp mask: ảnh + amount × (ảnh − ảnh làm mờ bán kính ~0.25 mm). Nền trắng giữ nguyên.
    static func unsharp(_ px: UnsafeMutablePointer<UInt8>, w: Int, h: Int, amount: Double, pxPerMM: Double) {
        let r = max(1, Int((0.25 * pxPerMM).rounded()))
        var a = (0..<(w * h)).map { Float(px[$0]) }, b = a
        // 3 lần làm mờ hộp ≈ làm mờ Gauss
        for _ in 0..<3 {
            for y in 0..<h {                                   // theo hàng
                var sum: Float = 0
                for k in -r...r { sum += a[y * w + max(0, min(w - 1, k))] }
                for x in 0..<w {
                    b[y * w + x] = sum / Float(2 * r + 1)
                    sum += a[y * w + min(w - 1, x + r + 1)] - a[y * w + max(0, x - r)]
                }
            }
            for x in 0..<w {                                   // theo cột
                var sum: Float = 0
                for k in -r...r { sum += b[max(0, min(h - 1, k)) * w + x] }
                for y in 0..<h {
                    a[y * w + x] = sum / Float(2 * r + 1)
                    sum += b[min(h - 1, y + r + 1) * w + x] - b[max(0, y - r) * w + x]
                }
            }
        }
        let bg = Float(backgroundLevel), k = Float(amount)
        for i in 0..<(w * h) {
            let v = Float(px[i])
            if v >= bg { continue }
            px[i] = UInt8(max(0, min(bg - 1, (v + k * (v - a[i])).rounded())))
        }
    }

    /// Bảng chỉnh tông 256 mức theo độ sáng gốc của điểm ảnh:
    /// `lut` = độ sáng sau chỉnh (0 = đen … 255 = trắng), `skip` = điểm bị ngưỡng trắng loại (không đốt).
    /// Thứ tự: âm bản → ngưỡng trắng → điểm đen/trắng → độ sáng → tương phản → gamma.
    static func toneTables(_ L: LaserLayer) -> ([Float], [Bool]) {
        let cf = L.contrast >= 0 ? 1 + L.contrast / 50 : 1 + L.contrast / 100
        let bp = max(0, min(99, L.blackPoint)) / 100
        let wp = max(bp + 0.01, min(1, L.whitePoint / 100))
        let levels = L.blackPoint > 0 || L.whitePoint < 100
        var lut = [Float](repeating: 255, count: 256), skip = [Bool](repeating: false, count: 256)
        for v in 0...255 {
            var x = Double(v) / 255
            if L.negative { x = 1 - x }
            if L.whiteClip < 100 && x * 100 >= L.whiteClip - 1e-9 { skip[v] = true; continue }
            // tông thật của ảnh [điểm đen, điểm trắng] → [đen, gần trắng]: tông sáng nhất vẫn được đốt ở mức Rất nhạt
            // phần sáng hơn điểm trắng chuyển dần về trắng → nền trắng vẫn không đốt
            if levels {
                let top = wp < 0.999 ? 0.96 : 1
                x = x <= wp ? max(0, (x - bp) / (wp - bp) * top) : top + (x - wp) / max(0.001, 1 - wp) * (1 - top)
            }
            x += L.brightness / 200
            x = (x - 0.5) * cf + 0.5
            x = min(1, max(0, x))
            x = pow(x, max(0.1, L.gamma))
            lut[v] = Float(x * 255)
        }
        return (lut, skip)
    }

    /// "Tự cân tông": tìm điểm đen / điểm trắng (%) từ tông thật của ảnh, bỏ nền trắng
    /// (và phần đã bị ngưỡng trắng loại) và 0.5 % điểm ở mỗi đầu để vài điểm lạ không làm lệch.
    static func autoLevels(_ L: LaserLayer) -> (black: Double, white: Double)? {
        guard let R = L.raster else { return nil }
        let iw = R.image.width, ih = R.image.height
        let k = min(1, (400_000 / Double(max(1, iw * ih))).squareRoot())
        let w = max(1, Int(Double(iw) * k)), h = max(1, Int(Double(ih) * k))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        ctx.draw(R.image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return nil }
        let px = data.bindMemory(to: UInt8.self, capacity: w * h)
        let limit = L.whiteClip < 100 ? L.whiteClip / 100 : 0.98
        var hist = [Int](repeating: 0, count: 256), n = 0
        for i in 0..<(w * h) {
            var x = Double(px[i]) / 255
            if L.negative { x = 1 - x }
            if x >= limit { continue }
            hist[Int((x * 255).rounded())] += 1; n += 1
        }
        guard n >= 50 else { return nil }
        func percentile(_ p: Double) -> Double {
            let target = Int(Double(n) * p)
            var acc = 0
            for v in 0...255 { acc += hist[v]; if acc > target { return Double(v) / 255 * 100 } }
            return 100
        }
        let b = (percentile(0.005) * 2).rounded(.down) / 2, wv = (percentile(0.995) * 2).rounded(.up) / 2
        guard wv - b >= 5 else { return nil }
        return (b, min(100, wv))
    }

    /// Kết quả xem trước: ảnh + thống kê để vẽ biểu đồ công suất.
    struct Preview {
        var image: CGImage?
        /// Số điểm ở mỗi mức đốt 1…255 (chỉ số 0 = không đốt). Thang xám: mức → công suất qua `grayPower`.
        var counts: [Int]
        var total: Int
    }

    /// Ảnh xám cho xem trước đúng như sẽ khắc (đen = đốt mạnh).
    /// Thang xám: độ đậm theo công suất thật của bảng 5 mức (so với mức Đen).
    /// Ảnh quá lớn thì giảm dpi khi xem trước cho nhanh (không ảnh hưởng lúc khắc).
    static func processedPreview(_ L: LaserLayer, maxPixels: Double = 1_500_000) -> Preview? {
        var L = L
        if let R = L.raster {
            let px = (R.rect.width / 25.4 * L.dpi) * (R.rect.height / 25.4 * L.dpi)
            if px > maxPixels { L.dpi *= (maxPixels / px).squareRoot() }
        }
        guard let (w, h, lv) = dither(L) else { return nil }
        var counts = [Int](repeating: 0, count: 256)
        for v in lv { counts[Int(v)] += 1 }
        let top = max(0.1, L.effectiveCurve.max() ?? L.power)
        let shade: [UInt8] = (0...255).map { v in
            guard v > 0 else { return 255 }
            guard L.dither == .grayscale else { return 0 }
            return UInt8(max(0, min(255, 255 - L.grayPower(Double(v) / 255) / top * 255)))
        }
        var px = lv.map { shade[Int($0)] }
        let img = px.withUnsafeMutableBytes { buf -> CGImage? in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return nil }
            return ctx.makeImage()
        }
        return Preview(image: img, counts: counts, total: lv.count)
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
        let margin = overscanFor(speed: L.speed) + 1          // lùi vào để đường chạy đà không vượt ra ngoài gốc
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
        layer.resetImageAdjust()           // ô thử: đúng mức xám của bảng 5 mức gốc, không chỉnh ảnh / tương phản công suất
        layer.bidirectional = L.bidirectional; layer.scanOffset = L.scanOffset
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
        // nhãn: công suất (%) trên đầu mỗi cột, tốc độ (mm/phút) bên phải mỗi hàng
        let top = offsetY + Double(speeds.count) * (cell + gap), right = offsetX + Double(powers.count) * (cell + gap)
        for (c, pw) in powers.enumerated() { g += label(String(Int(pw)), x: offsetX + Double(c) * (cell + gap), y: top) }
        for (r, sp) in speeds.enumerated() { g += label(String(Int(sp)), x: right, y: offsetY + Double(r) * (cell + gap) + cell / 2 - 1.2) }
        // vạch đánh dấu góc gốc (dưới-trái) = công suất thấp nhất, tốc độ chậm nhất
        g += ["G0 X\(f(offsetX - 3)) Y\(f(offsetY - 3))", "G1 X\(f(offsetX + 4)) Y\(f(offsetY - 3)) S\(s(30)) F2000",
              "G0 X\(f(offsetX - 3)) Y\(f(offsetY - 3))", "G1 X\(f(offsetX - 3)) Y\(f(offsetY + 4)) S\(s(30))",
              "M5 S0", "M9", "G0 X\(f(offsetX)) Y\(f(offsetY))"]
        return g
    }

    private func label(_ t: String, x: Double, y: Double) -> [String] {
        Geometry.digits(t, at: CGPoint(x: x, y: y), height: 2.4).flatMap {
            ["G0 X\(f($0[0].x)) Y\(f($0[0].y))", "G1 X\(f($0[1].x)) Y\(f($0[1].y)) S\(s(30)) F2000"]
        }
    }

    /// Thử khoảng dòng: một hàng ô khắc cùng công suất / tốc độ, khác dpi. Nhãn = dpi.
    func intervalTest(dpis: [Double], power: Double, speed: Double, cell: Double = 10) -> [String] {
        var g = ["; LASERAPP – thử khoảng dòng", "G21", "G90", "M5 S0", "M9", "M4 S0"]
        let run = overscanFor(speed: speed), gap = 3 + 2 * run
        for (i, dpi) in dpis.enumerated() {
            let x0 = offsetX + run + Double(i) * (cell + gap), step = 25.4 / max(25, dpi), n = Int((cell / step).rounded(.down))
            for k in 0...n {
                let y = offsetY + Double(k) * step, a = k % 2 == 0 ? x0 : x0 + cell, b = k % 2 == 0 ? x0 + cell : x0, d = b > a ? run : -run
                g += ["G0 X\(f(a - d)) Y\(f(y))", "G1 X\(f(a)) S0 F\(Int(speed))", "G1 X\(f(b)) S\(s(power))", "G1 X\(f(b + d)) S0"]
            }
            g += label(String(Int(dpi)), x: x0, y: offsetY + cell + 2)
        }
        return g + ["M5 S0", "M9", "G0 X\(f(offsetX)) Y\(f(offsetY))"]
    }

    /// Đo bề rộng vết cắt: thanh 100 × 15 mm cắt thành 10 miếng. Xếp khít 10 miếng, đo được D mm → vết cắt = (100 − D) / 10.
    func kerfTest(power: Double, speed: Double, passes: Int, air: Bool) -> [String] {
        func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: docHeight - y) }
        var L = LaserLayer(name: "Đo vết cắt", color: "#FF0000", kind: .line, power: power, speed: speed, passes: passes, airAssist: air, op: .cut)
        L.polylines = (1..<10).map { [p(Double($0) * 10, 0), p(Double($0) * 10, 15)] } + [[p(0, 0), p(100, 0), p(100, 15), p(0, 15), p(0, 0)]]
        return build([L])
    }

    // MARK: Khung bao & thời gian

    func bounds(_ layers: [LaserLayer]) -> CGRect? { Geometry.box([outline(layers)]) }

    /// Mọi điểm của các lớp đang bật (toạ độ máy).
    func outline(_ layers: [LaserLayer]) -> [CGPoint] {
        layers.filter(\.enabled).flatMap { L -> [CGPoint] in
            var pts = L.polylines.flatMap { $0 }
            if let R = L.raster?.rect {
                pts += [CGPoint(x: R.minX, y: R.minY), CGPoint(x: R.maxX, y: R.minY), CGPoint(x: R.maxX, y: R.maxY), CGPoint(x: R.minX, y: R.maxY)]
            }
            return pts.map(m)
        }
    }
}
