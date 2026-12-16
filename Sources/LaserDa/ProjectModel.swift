import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Dự án đang mở: các lớp, vị trí trên bàn, preset vật liệu.
@MainActor
final class ProjectModel: ObservableObject {
    @Published var layers: [LaserLayer] = []
    @Published var docWidth: Double = 0
    @Published var docHeight: Double = 0
    /// Lề từ gốc X0 Y0 tới góc dưới-trái thiết kế (mm). Mặc định 0 = thiết kế bắt đầu đúng tại gốc; nhớ giữa các lần mở app.
    @Published var offsetX: Double = UserDefaults.standard.object(forKey: "offsetX") as? Double ?? 0 {
        didSet { UserDefaults.standard.set(offsetX, forKey: "offsetX") }
    }
    @Published var offsetY: Double = UserDefaults.standard.object(forKey: "offsetY") as? Double ?? 0 {
        didSet { UserDefaults.standard.set(offsetY, forKey: "offsetY") }
    }
    @Published var fileName = "Chưa mở file"
    @Published var notice: String?
    @Published var presets: [MaterialPreset] = []
    @Published var selectedPresetID: UUID?
    /// Khí thổi tự động: chỉ dùng được khi bo mạch có cổng Air Assist (vd. bộ nâng cấp Sculpfun cho S9/S10)
    @Published var airEnabled: Bool = UserDefaults.standard.object(forKey: "airEnabled") as? Bool ?? false {
        didSet { UserDefaults.standard.set(airEnabled, forKey: "airEnabled") }
    }
    @Published var airCommand: String = UserDefaults.standard.string(forKey: "airCommand") ?? "M8" {
        didSet { UserDefaults.standard.set(airCommand, forKey: "airCommand") }
    }

    let bedW = 410.0, bedH = 400.0      // vùng làm việc Sculpfun S10

    init() { loadPresets() }

    var builder: GCodeBuilder {
        var b = GCodeBuilder(docHeight: docHeight, offsetX: offsetX, offsetY: offsetY)
        b.airOn = airCommand; b.airEnabled = airEnabled
        return b
    }

    // MARK: Mở file

    func open(url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let ext = url.pathExtension.lowercased()
        do {
            if ext == "svg" { try openSVG(url) } else { try openImage(url) }
            fileName = url.lastPathComponent
        } catch {
            notice = error.localizedDescription
        }
    }

    private func openSVG(_ url: URL) throws {
        let doc = try SVGParser.parse(url: url)
        var out: [LaserLayer] = []
        for (k, r) in doc.rasters.enumerated() {
            let p = currentPreset
            out.append(LaserLayer(name: "Khắc ảnh \(k + 1)", color: "IMAGE", kind: .image,
                                  power: p?.imagePower ?? 30, speed: p?.imageSpeed ?? 3500, passes: 1,
                                  raster: r, dpi: p?.imageDPI ?? 254, order: k, airAssist: false))
        }
        for s in doc.shapes {
            let d = LaserLayer.defaults(for: s.color)
            out.append(LaserLayer(name: d.name, color: s.color, kind: .line, enabled: d.enabled,
                                  power: d.power, speed: d.speed, passes: d.passes,
                                  polylines: s.polylines, order: d.order,
                                  airAssist: d.name == "Cắt" || d.name.hasPrefix("Hằn")))
        }
        layers = out
        docWidth = doc.widthMM; docHeight = doc.heightMM
        if let p = currentPreset { apply(p) }
        var msg = "Đã đọc \(doc.shapes.count) màu nét, \(doc.rasters.count) ảnh."
        if doc.skippedText > 0 { msg += " Bỏ qua \(doc.skippedText) chữ (đổi chữ sang đường cong trước khi khắc)." }
        notice = msg
    }

    /// Mở ảnh PNG/JPG đơn lẻ: đọc dpi trong file để ra kích thước mm (mặc định 300 dpi).
    private func openImage(_ url: URL) throws {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { throw SVGError.unreadable }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let dpi = (props?[kCGImagePropertyDPIWidth] as? Double) ?? 300
        let w = Double(img.width) / dpi * 25.4, h = Double(img.height) / dpi * 25.4
        let p = currentPreset
        layers = [LaserLayer(name: "Khắc ảnh", color: "IMAGE", kind: .image,
                             power: p?.imagePower ?? 30, speed: p?.imageSpeed ?? 3500, passes: 1,
                             raster: RasterItem(image: img, rect: CGRect(x: 0, y: 0, width: w, height: h)),
                             dpi: p?.imageDPI ?? 254, airAssist: false)]
        docWidth = w; docHeight = h
        notice = String(format: "Ảnh %.1f × %.1f mm (theo %.0f dpi trong file).", w, h, dpi)
    }

    // MARK: Preset vật liệu

    var currentPreset: MaterialPreset? { presets.first { $0.id == selectedPresetID } }

    func apply(_ p: MaterialPreset) {
        for i in layers.indices {
            switch (layers[i].kind, layers[i].color.uppercased()) {
            case (.image, _):
                layers[i].power = p.imagePower; layers[i].speed = p.imageSpeed; layers[i].dpi = p.imageDPI
            case (.line, "#FF0000"), (.line, "#E00000"):
                layers[i].power = p.cutPower; layers[i].speed = p.cutSpeed; layers[i].passes = p.cutPasses
            case (.line, "#0000FF"), (.line, "#0050FF"):
                layers[i].power = p.scorePower; layers[i].speed = p.scoreSpeed
            case (.line, "#000000"), (.line, "#333333"):
                layers[i].power = p.linePower; layers[i].speed = p.lineSpeed
            default: break
            }
            // preset kim loại đặt công suất 0 cho Cắt/Hằn → tắt hẳn lớp đó
            if layers[i].kind == .line && layers[i].power == 0 { layers[i].enabled = false }
        }
    }

    /// Lưu thông số hiện tại của các lớp thành preset mới.
    func saveCurrentAsPreset(name: String) {
        func find(_ colors: [String]) -> LaserLayer? { layers.first { $0.kind == .line && colors.contains($0.color.uppercased()) } }
        let cut = find(["#FF0000", "#E00000"]), score = find(["#0000FF", "#0050FF"]), line = find(["#000000", "#333333"])
        let img = layers.first { $0.kind == .image }
        let base = currentPreset ?? MaterialPreset.builtIn[0]
        let p = MaterialPreset(name: name,
                               cutPower: cut?.power ?? base.cutPower, cutSpeed: cut?.speed ?? base.cutSpeed,
                               cutPasses: cut?.passes ?? base.cutPasses,
                               scorePower: score?.power ?? base.scorePower, scoreSpeed: score?.speed ?? base.scoreSpeed,
                               linePower: line?.power ?? base.linePower, lineSpeed: line?.speed ?? base.lineSpeed,
                               imagePower: img?.power ?? base.imagePower, imageSpeed: img?.speed ?? base.imageSpeed,
                               imageDPI: img?.dpi ?? base.imageDPI)
        presets.append(p); selectedPresetID = p.id
        savePresets()
    }

    func deletePreset(_ id: UUID) {
        presets.removeAll { $0.id == id }
        if selectedPresetID == id { selectedPresetID = presets.first?.id }
        savePresets()
    }

    private var presetURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LaserDa", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("presets.json")
    }

    private func loadPresets() {
        if let data = try? Data(contentsOf: presetURL),
           let list = try? JSONDecoder().decode([MaterialPreset].self, from: data), !list.isEmpty {
            presets = list
            // thêm các preset mới có sẵn (giấy, gỗ…) mà file cũ chưa có
            let names = Set(list.map(\.name))
            let missing = MaterialPreset.builtIn.filter { !names.contains($0.name) }
            if !missing.isEmpty { presets += missing; savePresets() }
        } else {
            presets = MaterialPreset.builtIn
            savePresets()
        }
        selectedPresetID = presets.first?.id
    }

    func savePresets() {
        if let data = try? JSONEncoder().encode(presets) { try? data.write(to: presetURL) }
    }

    // MARK: Job

    func gcode() -> [String] { builder.build(layers) }

    /// Kiểm tra thiết kế nằm trong bàn 410×400. Toạ độ G-code là toạ độ làm việc (tính từ gốc X0 Y0);
    /// cộng WCO để ra toạ độ máy (0,0 = chỗ đầu laser lúc bật nguồn – nên để ở góc trước-trái khi bật máy).
    func fitsBed(wcoX: Double = 0, wcoY: Double = 0) -> Bool {
        guard let b = builder.bounds(layers) else { return true }
        let e = 0.5
        return b.minX + wcoX >= -e && b.minY + wcoY >= -e && b.maxX + wcoX <= bedW + e && b.maxY + wcoY <= bedH + e
    }

    /// Cảnh báo cháy: laser diode ≥10 W cắt chậm dưới 200 mm/phút dễ làm gỗ/giấy bắt lửa.
    var fireRisk: Bool {
        layers.contains { $0.enabled && $0.kind == .line && $0.power >= 60 && $0.speed < 200 }
    }

    func exportGCode(to url: URL) {
        let text = gcode().joined(separator: "\n") + "\n"
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }
}
