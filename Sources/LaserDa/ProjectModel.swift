import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import AppKit

/// Dự án đang mở: các lớp, vị trí trên bàn, preset vật liệu.
@MainActor
final class ProjectModel: ObservableObject {
    @Published var layers: [LaserLayer] = [] { didSet { noteChange() } }
    @Published var docWidth: Double = 0 { didSet { noteChange() } }
    @Published var docHeight: Double = 0 { didSet { noteChange() } }
    /// Lề từ gốc X0 Y0 tới góc dưới-trái thiết kế (mm). Mặc định 0 = thiết kế bắt đầu đúng tại gốc; nhớ giữa các lần mở app.
    @Published var offsetX: Double = UserDefaults.standard.object(forKey: "offsetX") as? Double ?? 0 {
        didSet { UserDefaults.standard.set(offsetX, forKey: "offsetX"); if oldValue != offsetX { align = nil }; noteChange() }
    }
    @Published var offsetY: Double = UserDefaults.standard.object(forKey: "offsetY") as? Double ?? 0 {
        didSet { UserDefaults.standard.set(offsetY, forKey: "offsetY"); if oldValue != offsetY { align = nil }; noteChange() }
    }
    /// Nhân bản thành lưới lúc chạy.
    @Published var array = ArraySpec() { didSet { noteChange() } }
    /// Căn theo 2 dấu đã in. Mất khi mở file khác, đổi lề, đổi gốc hoặc sửa hình.
    @Published var align: CGAffineTransform? { didSet { noteChange() } }
    /// File dự án đang lưu (⌘S ghi đè).
    private(set) var projectURL: URL?
    @Published var fileName = "Chưa mở file" { didSet { noteChange() } }
    @Published var notice: String?
    @Published var presets: [MaterialPreset] = []
    @Published var selectedPresetID: UUID? { didSet { noteChange() } }
    /// Khí thổi tự động: chỉ dùng được khi bo mạch có cổng Air Assist (vd. bộ nâng cấp Sculpfun cho S9/S10)
    @Published var airEnabled: Bool = UserDefaults.standard.object(forKey: "airEnabled") as? Bool ?? false {
        didSet { UserDefaults.standard.set(airEnabled, forKey: "airEnabled") }
    }
    @Published var airCommand: String = UserDefaults.standard.string(forKey: "airCommand") ?? "M8" {
        didSet { UserDefaults.standard.set(airCommand, forKey: "airCommand") }
    }

    let bedW = 410.0, bedH = 400.0      // vùng làm việc Sculpfun S10

    init() {
        loadPresets()
        committed = snapshot()
    }

    // MARK: Hoàn tác / Làm lại

    /// Trạng thái có thể hoàn tác: các lớp, file đang mở, lề.
    struct Snapshot {
        var layers: [LaserLayer]
        var docWidth, docHeight: Double
        var fileName: String
        var offsetX, offsetY: Double
        var presetID: UUID?
        var array: ArraySpec
    }

    /// Tăng mỗi khi lớp / file / lề thay đổi – để hình xem trước chỉ vẽ lại khi cần.
    @Published private(set) var revision = 0
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    private var committed: Snapshot?          // trạng thái đã ghi gần nhất
    private var hasPending = false            // có thay đổi chưa ghi vào lịch sử
    private var restoring = false
    private var pendingWork: DispatchWorkItem?
    private let historyLimit = 50

    private func snapshot() -> Snapshot {
        Snapshot(layers: layers, docWidth: docWidth, docHeight: docHeight,
                 fileName: fileName, offsetX: offsetX, offsetY: offsetY, presetID: selectedPresetID, array: array)
    }

    /// So sánh nhanh hai trạng thái (mảng nét chưa sửa dùng chung vùng nhớ nên so gần như tức thì).
    private func same(_ a: Snapshot, _ b: Snapshot) -> Bool {
        guard a.docWidth == b.docWidth, a.docHeight == b.docHeight, a.fileName == b.fileName,
              a.presetID == b.presetID, a.array == b.array, a.offsetX == b.offsetX, a.offsetY == b.offsetY, a.layers.count == b.layers.count else { return false }
        return zip(a.layers, b.layers).allSatisfy { x, y in
            x.id == y.id && x.op == y.op && x.cut == y.cut && x.text == y.text && x.raster?.rect == y.raster?.rect && x.polylines == y.polylines && x.name == y.name && x.enabled == y.enabled && x.power == y.power && x.speed == y.speed &&
            x.passes == y.passes && x.minPower == y.minPower && x.grayCurve == y.grayCurve &&
            x.brightness == y.brightness && x.contrast == y.contrast && x.gamma == y.gamma && x.negative == y.negative &&
            x.powerContrast == y.powerContrast && x.whiteClip == y.whiteClip &&
            x.blackPoint == y.blackPoint && x.whitePoint == y.whitePoint &&
            x.localContrast == y.localContrast && x.sharpen == y.sharpen &&
            x.stitch == y.stitch && x.constantPower == y.constantPower && x.lineMode == y.lineMode && x.strokeWidth == y.strokeWidth && x.fillOutline == y.fillOutline && x.stitchSpacing == y.stitchSpacing && x.stitchSize == y.stitchSize && x.stitchShape == y.stitchShape && x.stitchPattern == y.stitchPattern && x.stitchRowGap == y.stitchRowGap && x.stitchCorners == y.stitchCorners && x.stitchFlip == y.stitchFlip &&
            x.bidirectional == y.bidirectional && x.scanOffset == y.scanOffset && x.dpi == y.dpi && x.dither == y.dither && x.order == y.order && x.airAssist == y.airAssist
        }
    }

    /// Gom các thay đổi liên tiếp (kéo thanh trượt, gõ chữ…) thành một bước hoàn tác.
    private func noteChange() {
        revision &+= 1
        cached = nil
        guard !restoring, let base = committed else { return }
        hasPending = !same(snapshot(), base)
        updateHistoryFlags()
        pendingWork?.cancel()
        let w = DispatchWorkItem { [weak self] in Task { @MainActor in self?.commitPending() } }
        pendingWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
    }

    private func commitPending() {
        pendingWork?.cancel(); pendingWork = nil
        guard hasPending, let base = committed else { return }
        hasPending = false
        guard !same(snapshot(), base) else { updateHistoryFlags(); return }
        undoStack.append(base)
        if undoStack.count > historyLimit { undoStack.removeFirst(undoStack.count - historyLimit) }
        redoStack.removeAll()
        committed = snapshot()
        updateHistoryFlags()
    }

    private func restore(_ s: Snapshot) {
        restoring = true
        layers = s.layers; docWidth = s.docWidth; docHeight = s.docHeight
        fileName = s.fileName; offsetX = s.offsetX; offsetY = s.offsetY; array = s.array
        if let id = s.presetID, presets.contains(where: { $0.id == id }) { selectedPresetID = id }
        restoring = false
        committed = s
    }

    private func updateHistoryFlags() {
        let u = hasPending || !undoStack.isEmpty, r = !redoStack.isEmpty
        if canUndo != u { canUndo = u }
        if canRedo != r { canRedo = r }
    }

    func undo() {
        commitPending()
        guard let s = undoStack.popLast() else { return }
        redoStack.append(snapshot())
        restore(s)
        updateHistoryFlags()
    }

    func redo() {
        commitPending()
        guard let s = redoStack.popLast() else { return }
        undoStack.append(snapshot())
        restore(s)
        updateHistoryFlags()
    }

    // MARK: Sửa lớp

    private func sortedIndices() -> [Int] { layers.indices.sorted { layers[$0].order < layers[$1].order } }

    func duplicateLayer(_ id: UUID) {
        guard let i = layers.firstIndex(where: { $0.id == id }) else { return }
        var c = layers[i]
        c.id = UUID(); c.name += " (bản sao)"
        var all = layers
        all.insert(c, at: i + 1)
        // đặt bản sao ngay sau lớp gốc trong thứ tự chạy
        let order = all.indices.sorted { all[$0].order < all[$1].order || (all[$0].order == all[$1].order && $0 < $1) }
        for (n, k) in order.enumerated() { all[k].order = n * 5 }
        layers = all
    }

    func deleteLayer(_ id: UUID) {
        layers.removeAll { $0.id == id }
    }

    /// Đổi thứ tự chạy: -1 = lên trên (chạy sớm hơn), +1 = xuống dưới.
    func moveLayer(_ id: UUID, by delta: Int) {
        var all = layers
        let order = sortedIndices()
        guard let pos = order.firstIndex(where: { all[$0].id == id }) else { return }
        let target = pos + delta
        guard order.indices.contains(target) else { return }
        for (n, k) in order.enumerated() { all[k].order = n * 5 }
        let a = order[pos], b = order[target]
        (all[a].order, all[b].order) = (all[b].order, all[a].order)
        layers = all
    }

    func canMoveLayer(_ id: UUID, by delta: Int) -> Bool {
        let order = sortedIndices()
        guard let pos = order.firstIndex(where: { layers[$0].id == id }) else { return false }
        return order.indices.contains(pos + delta)
    }

    /// Đưa công suất / tốc độ / số lần của lớp về mặc định theo màu (hoặc theo preset đang chọn với ảnh).
    func resetLayer(_ id: UUID) {
        guard let i = layers.firstIndex(where: { $0.id == id }) else { return }
        var L = layers[i]
        if L.kind == .image {
            let p = currentPreset
            L.power = p?.imagePower ?? 30; L.speed = p?.imageSpeed ?? 3500; L.dpi = p?.imageDPI ?? 254
            L.passes = 1; L.dither = .jarvis; L.minPower = 5
            L.grayCurve = LaserLayer.linearCurve(5, L.power)
            L.resetImageAdjust()
        } else if let p = currentPreset {
            Self.applyStandard(p, L.op, to: &L)
        } else {
            let d = LaserLayer.defaults(for: L.color)
            L.power = d.power; L.speed = d.speed; L.passes = d.passes
        }
        layers[i] = L
    }

    /// Xoá hết các lớp (đóng file). Có thể hoàn tác.
    func clearAll() {
        layers = []; docWidth = 0; docHeight = 0; fileName = "Chưa mở file"
        array = ArraySpec(); align = nil; projectURL = nil
    }

    /// Thiết kế như sẽ chạy (đã nhân bản), khung bao và bộ sinh G-code. Chỉ tính lại khi có thay đổi.
    struct Job { var layers: [LaserLayer], builder: GCodeBuilder, bounds: CGRect? }
    private var cached: Job?
    var job: Job {
        if let c = cached { return c }
        let a = Self.arranged(layers, height: docHeight, array: array, content: Self.content(layers))
        var b = builder; b.docHeight = a.height
        let j = Job(layers: a.layers, builder: b, bounds: b.bounds(a.layers))
        cached = j
        scheduleEstimate()
        return j
    }

    /// Phút chạy ước tính bằng mô phỏng gia tốc thật của máy. nil = đang tính.
    @Published private(set) var minutes: Double?
    private var estimateID = 0
    private func scheduleEstimate() {
        estimateID += 1
        let id = estimateID
        Task {
            try? await Task.sleep(nanoseconds: 500_000_000)        // chờ người dùng chỉnh xong
            guard id == estimateID, let j = cached else { return }
            let m = await Task.detached(priority: .utility) { GCodeSim(j.builder.build(j.layers), rapid: j.builder.rapid, accel: j.builder.accel).total / 60 }.value
            if id == estimateID { minutes = m }
        }
    }

    var builder: GCodeBuilder {
        var b = GCodeBuilder(docHeight: docHeight, offsetX: offsetX, offsetY: offsetY)
        b.align = align
        b.airOn = airCommand; b.airEnabled = airEnabled
        // tốc độ / gia tốc trục X thật của máy, đọc được ở lần kết nối gần nhất
        let d = UserDefaults.standard
        if case let v = d.double(forKey: "grblRapidX"), v >= 500 { b.rapid = v }
        if case let v = d.double(forKey: "grblAccelX"), v >= 50 { b.accel = v }
        return b
    }

    // MARK: Mở file

    func open(url: URL) {
        importID += 1; importing = nil                  // bỏ lần đổi file đang chờ (nếu có)
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let ext = url.pathExtension.lowercased()
        do {
            if ext == ProjectFile.ext { try openProject(url); return }
            if VectorImport.extensions.contains(ext) { importVector(url); return }
            if ext == "svg" { try openSVG(url) } else { try openImage(url) }
            fileName = url.lastPathComponent
        } catch {
            notice = error.localizedDescription
        }
    }

    // MARK: File dự án

    private func openProject(_ url: URL) throws {
        let p = try ProjectFile.decode(Data(contentsOf: url))
        newDocument()
        if let m = presets.first(where: { $0.name == p.material }) { selectedPresetID = m.id }
        layers = p.layers; docWidth = p.docWidth; docHeight = p.docHeight
        offsetX = p.offsetX; offsetY = p.offsetY; array = p.array
        fileName = url.lastPathComponent; projectURL = url
    }

    /// Lưu dự án. `ask` = luôn hỏi tên file.
    func saveProject(ask: Bool = false) {
        guard !layers.isEmpty else { return }
        var url = projectURL
        if ask || url == nil {
            let p = NSSavePanel()
            p.nameFieldStringValue = ((fileName as NSString).deletingPathExtension) + "." + ProjectFile.ext
            p.allowedContentTypes = [UTType(filenameExtension: ProjectFile.ext) ?? .json]
            guard p.runModal() == .OK, let u = p.url else { return }
            url = u
        }
        guard let url else { return }
        do {
            let f = ProjectFile(docWidth: docWidth, docHeight: docHeight, offsetX: offsetX, offsetY: offsetY, material: currentPreset?.name, array: array, layers: layers)
            try f.encoded().write(to: url, options: .atomic)
            projectURL = url; fileName = url.lastPathComponent
        } catch { notice = "Không lưu được dự án: \(error.localizedDescription)" }
    }

    /// Mở thiết kế mới: bỏ những gì thuộc về file cũ.
    private func newDocument() { array = ArraySpec(); align = nil; projectURL = nil }

    /// Đang đổi file (EPS, CDR… mất vài giây).
    @Published private(set) var importing: String?
    private var importID = 0

    /// Đọc ở luồng nền để không khựng app khi máy đang chạy.
    private func importVector(_ url: URL) {
        importID += 1
        let id = importID
        importing = url.lastPathComponent
        Task {
            let r = await Task.detached(priority: .userInitiated) { () -> Result<SVGDocument, Error> in
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                return Result { try VectorImport.load(url: url) }
            }.value
            guard id == importID else { return }       // đã mở file khác trong lúc chờ
            importing = nil
            switch r {
            case .success(var doc):
                if max(doc.widthMM, doc.heightMM) < 25 {
                    doc.notes.append(String(format: "Hình khá nhỏ (%.1f × %.1f mm). Sửa ở ô Kích thước trên danh sách lớp.", doc.widthMM, doc.heightMM))
                }
                show(doc); fileName = url.lastPathComponent
            case .failure(let e): notice = e.localizedDescription
            }
        }
    }

    /// Phóng / thu cả thiết kế để bề ngang hoặc chiều cao đạt số mm mong muốn. Cỡ lỗ khâu không đổi, số lỗ tự tính lại.
    func scaleDesign(by k: Double) {
        guard k.isFinite, k > 0.0001, abs(k - 1) > 1e-6 else { return }
        var all = layers
        for i in all.indices {
            all[i].polylines = all[i].polylines.map { $0.map { CGPoint(x: $0.x * k, y: $0.y * k) } }
            if let x = all[i].text?.xf { all[i].text?.xf = x.concatenating(CGAffineTransform(scaleX: k, y: k)) }
            if let r = all[i].raster {
                all[i].raster = RasterItem(image: r.image, rect: r.rect.applying(CGAffineTransform(scaleX: k, y: k)))
            }
        }
        align = nil
        docWidth *= k; docHeight *= k
        layers = all
    }

    private func openSVG(_ url: URL) throws { show(try SVGParser.parse(url: url)) }

    /// Đưa tài liệu đã đọc thành các lớp.
    private func show(_ doc: SVGDocument) {
        var out: [LaserLayer] = []
        for (k, r) in doc.rasters.enumerated() {
            let p = currentPreset
            out.append(LaserLayer(name: "Khắc ảnh \(k + 1)", color: "IMAGE", kind: .image,
                                  power: p?.imagePower ?? 30, speed: p?.imageSpeed ?? 3500, passes: 1,
                                  raster: r, dpi: p?.imageDPI ?? 254, order: k, airAssist: false, op: .image))
        }
        for s in doc.shapes {
            let d = LaserLayer.defaults(for: s.color)
            // mảng tô màu thường → Khắc mảng; màu quy ước (đỏ, xanh…) vẫn theo nét
            if s.filled, LaserOp.forColor(s.color) == .engrave {
                out.append(LaserLayer(name: s.color == "#000000" ? "Khắc mảng" : "Mảng \(s.color)", color: s.color, kind: .line,
                                      power: d.power, speed: d.speed, passes: d.passes, polylines: s.polylines,
                                      order: LaserOp.fill.order, airAssist: false, lineMode: .fill, op: .fill))
                continue
            }
            out.append(LaserLayer(name: d.name, color: s.color, kind: .line, enabled: d.enabled,
                                  power: d.power, speed: d.speed, passes: d.passes,
                                  polylines: s.polylines, order: d.order,
                                  airAssist: d.name == "Cắt" || d.name.hasPrefix("Hằn") || d.name.hasPrefix("Đục"),
                                  stitch: d.name.hasPrefix("Đục"), op: .forColor(s.color)))
        }
        newDocument()
        layers = out
        docWidth = doc.widthMM; docHeight = doc.heightMM
        if let p = currentPreset { apply(p) }
        var msg = "Đã đọc \(doc.shapes.count) màu nét, \(doc.rasters.count) ảnh."
        if doc.skippedText > 0 { msg += " Bỏ qua \(doc.skippedText) chữ (đổi chữ sang đường cong trước khi khắc)." }
        for n in doc.notes { msg += "\n" + n }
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
        newDocument()
        layers = [LaserLayer(name: "Khắc ảnh", color: "IMAGE", kind: .image,
                             power: p?.imagePower ?? 30, speed: p?.imageSpeed ?? 3500, passes: 1,
                             raster: RasterItem(image: img, rect: CGRect(x: 0, y: 0, width: w, height: h)),
                             dpi: p?.imageDPI ?? 254, airAssist: false, op: .image)]
        docWidth = w; docHeight = h
        notice = String(format: "Ảnh %.1f × %.1f mm (theo %.0f dpi trong file).", w, h, dpi)
    }

    // MARK: Preset vật liệu

    var currentPreset: MaterialPreset? { presets.first { $0.id == selectedPresetID } }

    /// Chọn vật liệu = áp luôn thông số chuẩn cho mọi lớp (hoàn tác được).
    func selectMaterial(_ id: UUID) {
        guard let p = presets.first(where: { $0.id == id }) else { return }
        selectedPresetID = id
        apply(p)
    }

    /// Vật liệu trong một nhóm: có sẵn trước (mỏng → dày theo số mm trong tên), tự lưu sau.
    func materials(in g: MaterialGroup) -> [MaterialPreset] {
        let rank = Dictionary(MaterialPreset.builtIn.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { a, _ in a })
        func key(_ e: (offset: Int, element: MaterialPreset)) -> (Double, Int) {
            guard let r = rank[e.element.name] else { return (1000, e.offset) }
            let mm = e.element.name.split(whereSeparator: { !$0.isNumber && $0 != "." }).first.flatMap { Double($0) }
            return (mm ?? 999, r)
        }
        return presets.enumerated().filter { $0.element.materialGroup == g }
            .sorted { key($0) < key($1) }
            .map(\.element)
    }

    /// Đặt lớp nét về đúng thông số chuẩn của vật liệu cho một kiểu gia công.
    static func applyStandard(_ p: MaterialPreset, _ op: LaserOp, to L: inout LaserLayer) {
        let s = p.standard(op), wasOff = L.power == 0
        L.op = op
        L.power = s.power; L.speed = s.speed; L.passes = s.passes
        L.stitch = op == .stitch
        if op == .fill { L.lineMode = .fill; L.dpi = p.imageDPI }
        else if op != .engrave || L.lineMode == .fill { L.lineMode = .line }   // Khắc nét được giữ "Nét dày"
        // vật liệu không cắt / hằn được (kim loại) có công suất 0 → tắt lớp; đổi sang vật liệu khác thì bật lại
        if s.power == 0 { L.enabled = false } else if wasOff && op != .guide { L.enabled = true }
    }

    /// Đổi kiểu gia công của một lớp.
    func setOp(_ id: UUID, _ op: LaserOp) {
        guard let i = layers.firstIndex(where: { $0.id == id }), layers[i].kind == .line, layers[i].op != op else { return }
        var L = layers[i]
        L.enabled = op != .guide
        Self.applyStandard(currentPreset ?? MaterialPreset.builtIn[0], op, to: &L)
        L.order = op.order
        L.airAssist = op == .cut || op == .stitch || op == .score
        layers[i] = L
    }

    /// Lớp đang dùng đúng thông số chuẩn của vật liệu?
    func isStandard(_ L: LaserLayer) -> Bool {
        guard let s = currentPreset?.standard(L.op) else { return false }
        return L.power == s.power && L.speed == s.speed && L.passes == s.passes
    }

    /// Đã thử đạt trên máy: ghi thông số của lớp thành chuẩn của vật liệu đang chọn.
    func saveLayerAsStandard(_ L: LaserLayer) {
        guard let i = presets.firstIndex(where: { $0.id == selectedPresetID }), L.op != .guide else { return }
        if L.kind == .image { Self.copyImageSettings(from: L, to: &presets[i]) }
        presets[i].setStandard(L.op, power: L.power, speed: L.speed, passes: L.passes)
        presets[i].testedOps = Array(Set(presets[i].testedOps ?? []).union([L.op.paramKey])).sorted()
        savePresets()
    }

    /// Bỏ số đã lưu, trả vật liệu có sẵn về số khởi điểm của app rồi áp lại.
    func restoreFactory() {
        guard let i = presets.firstIndex(where: { $0.id == selectedPresetID }), var f = presets[i].factory else { return }
        f.id = presets[i].id
        presets[i] = f
        savePresets()
        apply(f)
    }

    func apply(_ p: MaterialPreset) {
        for i in layers.indices {
            if layers[i].kind == .line {
                if layers[i].op != .guide { Self.applyStandard(p, layers[i].op, to: &layers[i]) }
                continue
            }
            switch (layers[i].kind, layers[i].color.uppercased()) {
            case (.image, _):
                // bảng thang xám co giãn theo công suất mới của preset (giữ hình dạng đường cong đã chỉnh)
                let k = p.imagePower / max(1, layers[i].grayCurve.max() ?? layers[i].power)
                layers[i].grayCurve = layers[i].grayCurve.map { min(100, ($0 * k).rounded()) }
                layers[i].power = p.imagePower; layers[i].speed = p.imageSpeed; layers[i].dpi = p.imageDPI
                if let c = p.imageGrayCurve, c.count == 5 { layers[i].grayCurve = c }
                if let d = p.imageDither, let m = DitherMode(rawValue: d) { layers[i].dither = m }
                if let v = p.imageBrightness { layers[i].brightness = v }
                if let v = p.imageContrast { layers[i].contrast = v }
                if let v = p.imageGamma { layers[i].gamma = v }
                if let v = p.imagePowerContrast { layers[i].powerContrast = v }
                if let v = p.imageWhiteClip { layers[i].whiteClip = v }
                if let v = p.imageBlackPoint { layers[i].blackPoint = v }
                if let v = p.imageWhitePoint { layers[i].whitePoint = v }
                if let v = p.imageLocalContrast { layers[i].localContrast = v }
                if let v = p.imageSharpen { layers[i].sharpen = v }
            default: break
            }
            layers[i].passes = p.standard(.image).passes
        }
    }

    /// Lưu thông số hiện tại của các lớp thành preset mới.
    func saveCurrentAsPreset(name: String) {
        func find(_ ops: LaserOp...) -> LaserLayer? { layers.first { $0.kind == .line && $0.enabled && ops.contains($0.op) } }
        let cut = find(.cut) ?? find(.stitch), score = find(.score), line = find(.engrave)
        let img = layers.first { $0.kind == .image }
        let base = currentPreset ?? MaterialPreset.builtIn[0]
        var p = MaterialPreset(name: name,
                               cutPower: cut?.power ?? base.cutPower, cutSpeed: cut?.speed ?? base.cutSpeed,
                               cutPasses: cut?.passes ?? base.cutPasses,
                               scorePower: score?.power ?? base.scorePower, scoreSpeed: score?.speed ?? base.scoreSpeed,
                               linePower: line?.power ?? base.linePower, lineSpeed: line?.speed ?? base.lineSpeed,
                               imagePower: img?.power ?? base.imagePower, imageSpeed: img?.speed ?? base.imageSpeed,
                               imageDPI: img?.dpi ?? base.imageDPI)
        let fill = find(.fill), f = base.standard(.fill)
        p.setStandard(.fill, power: fill?.power ?? f.power, speed: fill?.speed ?? f.speed, passes: fill?.passes ?? f.passes)
        for (op, L) in [(LaserOp.score, score), (.engrave, line), (.image, img)] {
            p.extraPasses?[op.paramKey] = L?.passes ?? base.standard(op).passes
        }
        p.group = base.materialGroup.rawValue
        if let img { Self.copyImageSettings(from: img, to: &p) }
        presets.append(p); selectedPresetID = p.id
        savePresets()
    }

    /// Chép thông số khắc ảnh của lớp (công suất, tốc độ, dpi, dither, chỉnh ảnh, bảng thang xám) vào preset.
    static func copyImageSettings(from L: LaserLayer, to p: inout MaterialPreset) {
        p.imagePower = L.power; p.imageSpeed = L.speed; p.imageDPI = L.dpi
        p.imageDither = L.dither.rawValue
        p.imageBrightness = L.brightness; p.imageContrast = L.contrast; p.imageGamma = L.gamma
        p.imageGrayCurve = L.grayCurve
        p.imagePowerContrast = L.powerContrast; p.imageWhiteClip = L.whiteClip
        p.imageBlackPoint = L.blackPoint; p.imageWhitePoint = L.whitePoint
        p.imageLocalContrast = L.localContrast; p.imageSharpen = L.sharpen
    }

    /// Lưu thông số khắc ảnh của lớp vào preset đang chọn.
    func saveImageSettingsToCurrentPreset(from L: LaserLayer) {
        guard let i = presets.firstIndex(where: { $0.id == selectedPresetID }) else { return }
        Self.copyImageSettings(from: L, to: &presets[i])
        savePresets()
        notice = "Đã lưu thông số khắc ảnh vào preset \"\(presets[i].name)\"."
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

    /// G-code dải thử thang xám đang chờ xác nhận chạy.
    @Published var pendingStrip: [String]?
    /// Lớp ảnh đang mở trong khung "Xem & chỉnh ảnh" (modal giữa cửa sổ).
    @Published var previewLayerID: UUID?

    func requestGrayStrip(_ id: UUID) {
        guard let L = layers.first(where: { $0.id == id }), L.kind == .image else { return }
        pendingStrip = builder.grayTestStrip(L)
    }

    func gcode() -> [String] { let j = job; return j.builder.build(j.layers) }

    /// Kiểm tra thiết kế nằm trong bàn 410×400. Toạ độ G-code là toạ độ làm việc (tính từ gốc X0 Y0);
    /// cộng WCO để ra toạ độ máy (0,0 = chỗ đầu laser lúc bật nguồn – nên để ở góc trước-trái khi bật máy).
    func fitsBed(wcoX: Double = 0, wcoY: Double = 0) -> Bool {
        guard let b = job.bounds else { return true }
        let e = 0.5 - (layers.filter { $0.enabled && $0.op == .cut }.map(\.cut.margin).max() ?? 0)     // vào dao, bù vết cắt chạy ra ngoài hình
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
