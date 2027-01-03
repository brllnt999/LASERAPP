import SwiftUI
import AppKit

/// Các bảng công cụ nâng cao mở từ nút Công cụ.
enum ToolSheet: Identifiable {
    case array, text(UUID?), shape, parallel, trace(UUID), align, simulate
    var id: String {
        switch self {
        case .array: return "array"
        case .text(let i): return "text\(i?.uuidString ?? "")"
        case .shape: return "shape"
        case .parallel: return "parallel"
        case .trace(let i): return "trace\(i)"
        case .align: return "align"
        case .simulate: return "sim"
        }
    }
}

/// Khung chung của các bảng: tiêu đề, nội dung, hàng nút.
struct ToolFrame<Content: View, Buttons: View>: View {
    let title: String, hint: String
    var width: CGFloat = 430
    @ViewBuilder let content: Content
    @ViewBuilder let buttons: Buttons
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 17, weight: .semibold))
            Text(hint).font(.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            content
            HStack { Spacer(); buttons }
        }
        .padding(20).frame(width: width).heroStyle()
    }
}

/// Một dòng: nhãn + ô số + đơn vị.
struct NumRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step = 0.1, unit = "mm"
    var body: some View {
        HStack {
            Text(title).frame(width: 130, alignment: .leading)
            NumberField(value: $value, range: range, step: step, width: 60)
            Text(unit).foregroundStyle(.secondary)
        }
    }
}

struct ToolSheetView: View {
    let sheet: ToolSheet
    var body: some View {
        switch sheet {
        case .array: ArraySheet()
        case .text(let id): TextSheet(layerID: id)
        case .shape: ShapeSheet()
        case .parallel: ParallelSheet()
        case .trace(let id): TraceSheet(layerID: id)
        case .align: AlignSheet()
        case .simulate: SimulationSheet()
        }
    }
}

/// Nút Công cụ trên thanh trên.
struct ToolMenu: View {
    @EnvironmentObject var project: ProjectModel
    @Binding var sheet: ToolSheet?
    @Binding var advanced: Bool
    var body: some View {
        let empty = project.layers.isEmpty
        Menu {
            Section("Thêm") {
                Button("Chữ, số thứ tự…") { sheet = .text(nil) }
                Button("Hình chữ nhật, hình tròn…") { sheet = .shape }
                Button("Đường khâu / đường song song mép…") { sheet = .parallel }.disabled(empty)
            }
            Section("Cả thiết kế") {
                Button("Nhân bản thành lưới…") { sheet = .array }.disabled(empty)
                Menu("Xoay, lật") {
                    Button("Xoay trái 90°") { project.rotateDesign(90) }
                    Button("Xoay phải 90°") { project.rotateDesign(-90) }
                    Button("Xoay 45°") { project.rotateDesign(45) }
                    Button("Lật ngang (cắt từ mặt sau)") { project.mirrorDesign(horizontal: true) }
                    Button("Lật dọc") { project.mirrorDesign(horizontal: false) }
                }.disabled(empty)
                Button("Xoá nét vẽ trùng") { project.removeDuplicateLines() }.disabled(empty)
            }
            Section("Chạy") {
                Button("Xem mô phỏng…") { sheet = .simulate }.disabled(empty)
                Button("In rồi cắt: căn 2 dấu…") { sheet = .align }.disabled(empty)
            }
            Divider()
            Toggle("Hiện tuỳ chọn cắt nâng cao", isOn: $advanced).toggleStyle(.automatic)
        } label: { HeroFace(label: Image(systemName: "wrench.and.screwdriver"), icon: true) }.heroMenu()
            .fixedSize().help("Công cụ: chữ, hình, nhân bản, xoay lật, mô phỏng, in rồi cắt")
    }
}

// MARK: - Nhân bản

struct ArraySheet: View {
    @EnvironmentObject var project: ProjectModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("sheetW") private var w = 300.0
    @AppStorage("sheetH") private var h = 200.0
    var body: some View {
        ToolFrame(title: "Nhân bản thành lưới", hint: "Bản gốc vẫn là một: sửa thông số hay hình là mọi bản đổi theo. Chữ có {n} tự tăng số ở từng bản.") {
            HeroStepper("Số cột: \(project.array.cols)", value: $project.array.cols, in: 1...100)
            HeroStepper("Số hàng: \(project.array.rows)", value: $project.array.rows, in: 1...100)
            NumRow(title: "Cách ngang", value: $project.array.gapX, range: -50...200)
            NumRow(title: "Cách dọc", value: $project.array.gapY, range: -50...200)
            Toggle("Hàng xen kẽ lệch nửa bước", isOn: $project.array.stagger)
            Line()
            HStack {
                Text("Tấm vật liệu")
                NumberField(value: $w, range: 10...410, width: 50); Text("×"); NumberField(value: $h, range: 10...400, width: 50); Text("mm")
                Button("Xếp kín tấm") { project.fillSheet(w, h) }
            }
            if let b = project.job.bounds {
                Text(String(format: "%d bản · %.0f × %.0f mm", project.array.cols * project.array.rows, b.width, b.height)).monospacedDigit()
            }
        } buttons: {
            Button("Bỏ nhân bản") { project.array = ArraySpec(); dismiss() }
            Button("Xong") { dismiss() }.buttonStyle(.hero(.primary)).keyboardShortcut(.defaultAction)
        }
    }
}

// MARK: - Chữ, hình, đường song song

struct OpPicker: View {
    @Binding var op: LaserOp
    var body: some View {
        HStack {
            Text("Kiểu gia công").frame(width: 130, alignment: .leading)
            HeroSelect("Kiểu", selection: $op, options: LaserOp.lineOps.map { ($0, $0.rawValue) })
        }
    }
}

struct TextSheet: View {
    let layerID: UUID?
    @EnvironmentObject var project: ProjectModel
    @Environment(\.dismiss) private var dismiss
    @LState private var s = TextSpec(text: "", font: "Helvetica-Bold")
    @LState private var op = LaserOp.fill
    @LState private var family = "Helvetica"
    private static let families = NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") }

    /// Các kiểu chữ trong một họ: (tên hiện, tên PostScript).
    private func faces(_ f: String) -> [(String, String)] {
        (NSFontManager.shared.availableMembers(ofFontFamily: f) ?? []).compactMap { m in
            guard let ps = m[0] as? String, let n = m[1] as? String else { return nil }
            return (n, ps)
        }
    }

    var body: some View {
        ToolFrame(title: layerID == nil ? "Thêm chữ" : "Sửa chữ",
                  hint: "{n} = số thứ tự tăng theo từng bản nhân bản, {nnn} = đủ 3 chữ số (001), {ngay} = ngày hôm nay.") {
            TextEditor(text: $s.text).font(.body).frame(height: 60)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.gray.opacity(0.4)))
            HStack {
                Text("Phông"); HeroSelect("Phông", selection: $family, options: Self.families.map { ($0, $0) })
                    .onChange(of: family) { f in
                        let all = faces(f)
                        if !all.contains(where: { $0.1 == s.font }), let x = all.first(where: { $0.0.contains("Bold") }) ?? all.first { s.font = x.1 }
                    }
                HeroSelect("Kiểu chữ", selection: $s.font, options: faces(family).map { ($0.1, $0.0) }).frame(width: 120)
            }
            NumRow(title: "Cao chữ hoa", value: $s.height, range: 1...200)
            HStack {
                Text("Canh hàng").frame(width: 130, alignment: .leading)
                HeroTabs("Canh hàng", selection: $s.align, options: [(0, "Trái"), (1, "Giữa"), (2, "Phải")]).frame(width: 180)
            }
            if s.isSerial {
                NumRow(title: "Bắt đầu từ số", value: Binding(get: { Double(s.start) }, set: { s.start = Int($0) }), range: 0...999_999, step: 1, unit: "")
            }
            if layerID == nil { OpPicker(op: $op) }
            preview
        } buttons: {
            Button("Huỷ") { dismiss() }
            Button(layerID == nil ? "Thêm" : "Lưu") {
                if let id = layerID { project.updateText(id, s) } else { project.addText(s, op: op) }
                dismiss()
            }
            .buttonStyle(.hero(.primary)).disabled(s.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .onAppear {
            if let t = project.layers.first(where: { $0.id == layerID })?.text { s = t }
            family = NSFont(name: s.font, size: 12)?.familyName ?? "Helvetica"
        }
    }

    private var preview: some View {
        let p = Geometry.text(s.resolved(0), font: s.font, capHeight: s.height, align: s.align), b = Geometry.box(p) ?? .zero
        return VStack(alignment: .leading, spacing: 4) {
            PolyPreview(polys: p, filled: true).frame(height: 90)
            Text(String(format: "%.1f × %.1f mm", b.width, b.height)).font(.small).foregroundStyle(.secondary)
        }
    }
}

/// Hình xem trước nhỏ, tự co vừa khung.
struct PolyPreview: View {
    let polys: [[CGPoint]]
    var filled = false
    var body: some View {
        Canvas { ctx, size in
            guard let b = Geometry.box(polys), b.width > 0 || b.height > 0 else { return }
            let k = min((size.width - 12) / max(b.width, 0.1), (size.height - 12) / max(b.height, 0.1))
            var p = Path()
            for q in polys where q.count > 1 {
                p.addLines(q.map { CGPoint(x: (size.width - b.width * k) / 2 + ($0.x - b.minX) * k, y: (size.height - b.height * k) / 2 + ($0.y - b.minY) * k) })
            }
            if filled { ctx.fill(p, with: .color(.black), style: FillStyle(eoFill: true)) } else { ctx.stroke(p, with: .color(.black), lineWidth: 1) }
        }
        .background(Color.white).clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.3)))
    }
}

struct ShapeSheet: View {
    @EnvironmentObject var project: ProjectModel
    @Environment(\.dismiss) private var dismiss
    @LState private var round = false
    @LState private var w = 80.0
    @LState private var h = 50.0
    @LState private var r = 5.0
    @LState private var op = LaserOp.cut
    @LState private var stitch = false
    @LState private var inset = 4.0
    var body: some View {
        ToolFrame(title: "Thêm hình", hint: "Hình được đặt giữa thiết kế. Dời bằng ô Vị trí trong phần Nâng cao của lớp.") {
            HeroTabs("Hình", selection: $round, options: [(false, "Chữ nhật"), (true, "Tròn / bầu dục")])
            NumRow(title: "Ngang", value: $w, range: 1...410)
            NumRow(title: "Cao", value: $h, range: 1...400)
            if !round { NumRow(title: "Bo góc", value: $r, range: 0...200) }
            OpPicker(op: $op)
            if op == .cut {
                Toggle("Thêm đường khâu chạy quanh mép", isOn: $stitch)
                if stitch { NumRow(title: "Cách mép", value: $inset, range: 1...50) }
            }
        } buttons: {
            Button("Huỷ") { dismiss() }
            Button("Thêm") {
                let c = project.designCenter
                func at(_ p: [CGPoint]) -> [[CGPoint]] { [p.map { CGPoint(x: $0.x + c.x, y: $0.y + c.y) }] }
                let shape = at(round ? Geometry.ellipse(w, h) : Geometry.rectangle(w, h, radius: r))
                let first = project.layers.isEmpty
                project.add(shape, name: round ? "Hình tròn" : "Chữ nhật", op: op)
                if op == .cut && stitch {
                    let base = first ? project.layers.last?.polylines ?? shape : shape
                    let line = Geometry.parallel(base, by: -inset)
                    if line.isEmpty { project.notice = "Hình quá nhỏ để có đường khâu cách mép \(inset) mm." }
                    else { project.add(line, name: String(format: "Đường khâu cách mép %g mm", inset), op: .stitch) }
                }
                dismiss()
            }.buttonStyle(.hero(.primary)).keyboardShortcut(.defaultAction)
        }
    }
}

struct ParallelSheet: View {
    @EnvironmentObject var project: ProjectModel
    @Environment(\.dismiss) private var dismiss
    @LState private var d = 4.0
    @LState private var inside = true
    @LState private var op = LaserOp.stitch
    var body: some View {
        ToolFrame(title: "Đường song song mép", hint: "Lấy viền ngoài của các lớp Cắt đứt đang bật. Dùng cho đường khâu cách mép, đường hằn trang trí, hoặc viền chừa mép.") {
            NumRow(title: "Cách mép", value: $d, range: 0.1...100)
            HeroTabs("Phía", selection: $inside, options: [(true, "Vào trong"), (false, "Ra ngoài")])
            OpPicker(op: $op)
        } buttons: {
            Button("Huỷ") { dismiss() }
            Button("Tạo") { project.addParallel(d, inside: inside, op: op); dismiss() }.buttonStyle(.hero(.primary)).keyboardShortcut(.defaultAction)
        }
    }
}

// MARK: - Dò nét ảnh

struct TraceSheet: View {
    let layerID: UUID
    @EnvironmentObject var project: ProjectModel
    @Environment(\.dismiss) private var dismiss
    @LState private var level = 50.0
    @LState private var minArea = 0.5
    @LState private var smooth = 0.05
    @LState private var op = LaserOp.cut
    @LState private var keep = false
    @LState private var polys: [[CGPoint]] = []

    private func run() {
        guard let r = project.layers.first(where: { $0.id == layerID })?.raster else { return }
        polys = Geometry.trace(r, threshold: level / 100, minArea: minArea, smooth: smooth)
    }

    var body: some View {
        ToolFrame(title: "Dò nét ảnh thành đường cắt", hint: "Lấy viền các vùng tối hơn ngưỡng. Hợp với logo, hình bóng, bản vẽ nét đậm; ảnh chụp nhiều tông thì nên khắc ảnh.", width: 520) {
            PolyPreview(polys: polys).frame(height: 240)
            HStack { Text("Ngưỡng tối").frame(width: 130, alignment: .leading); HeroSlider(value: $level, in: 2...98); Text("\(Int(level)) %").monospacedDigit().frame(width: 44) }
            NumRow(title: "Bỏ đốm nhỏ hơn", value: $minArea, range: 0...100, unit: "mm²")
            NumRow(title: "Làm mượt", value: $smooth, range: 0.01...1, step: 0.01)
            OpPicker(op: $op)
            Toggle("Giữ lại lớp ảnh", isOn: $keep)
            Text("\(polys.count) đường kín").font(.small).foregroundStyle(.secondary)
        } buttons: {
            Button("Huỷ") { dismiss() }
            Button("Tạo lớp nét") {
                project.add(polys, name: "Dò nét", op: op)
                if !keep { project.deleteLayer(layerID) }
                dismiss()
            }.buttonStyle(.hero(.primary)).disabled(polys.isEmpty)
        }
        .onAppear { run() }
        .onChange(of: level) { _ in run() }.onChange(of: minArea) { _ in run() }.onChange(of: smooth) { _ in run() }
    }
}

// MARK: - In rồi cắt

struct AlignSheet: View {
    @EnvironmentObject var project: ProjectModel
    @EnvironmentObject var grbl: GrblController
    @Environment(\.dismiss) private var dismiss
    @LState private var found: [CGPoint?] = [nil, nil]
    @LState private var scale = false

    var body: some View {
        ToolFrame(title: "In rồi cắt: căn theo 2 dấu", hint: "Vẽ 2 dấu (vòng tròn hoặc dấu cộng) màu xanh lá #00E000 ở hai góc đối nhau trong file, in cả dấu cùng hình. Đưa chấm laser nhẹ vào tâm từng dấu trên bản in, app tự tính góc lệch và chỗ cắt.", width: 480) {
            if let m = project.marksOnBed {
                ForEach(0..<2, id: \.self) { i in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(i == 0 ? "Dấu 1 (bên trái)" : "Dấu 2 (bên phải)").bold()
                            Text(found[i].map { String(format: "Đã lấy: X %.2f  Y %.2f", $0.x, $0.y) } ?? String(format: "Trong file: X %.1f  Y %.1f", m[i].x, m[i].y))
                                .font(.small).monospacedDigit().foregroundStyle(found[i] == nil ? Color.secondary : .green)
                        }
                        Spacer()
                        Button("Lấy vị trí đầu laser") { found[i] = CGPoint(x: grbl.posX, y: grbl.posY) }.disabled(!grbl.canJog)
                    }
                }
                jog
                Toggle("Co giãn theo bản in", isOn: $scale).help("Bật khi máy in làm hình to / nhỏ đi")
                if let p = found[0], let q = found[1] {
                    if let a = ProjectModel.alignment(m, [p, q], scale: scale) {
                        Text(String(format: "Bản in lệch %.2f° · khoảng cách 2 dấu sai %.2f %%", a.angle, a.stretch))
                            .foregroundStyle(abs(a.stretch) > 1 ? .orange : .primary)
                        if abs(a.stretch) > 1 && !scale { Text("Sai hơn 1 %: kiểm tra lại đã lấy đúng dấu, hoặc bản in bị co giãn.").font(.small).foregroundStyle(Hero.warningText) }
                    } else { Text("Hai điểm quá gần nhau.").foregroundStyle(Hero.warningText) }
                }
            } else {
                Label("Chưa thấy đúng 2 dấu xanh lá trong thiết kế.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Hero.warningText)
            }
        } buttons: {
            if project.align != nil { Button("Bỏ căn") { project.align = nil; dismiss() } }
            Button("Đóng") { dismiss() }
            Button("Áp dụng") {
                if let m = project.marksOnBed, let p = found[0], let q = found[1] { project.align = ProjectModel.alignment(m, [p, q], scale: scale)?.t }
                if grbl.pointerOn { grbl.setPointer(false) }
                dismiss()
            }.buttonStyle(.hero(.primary)).disabled(found.contains { $0 == nil } || project.marksOnBed == nil)
        }
        .onDisappear { if grbl.pointerOn { grbl.setPointer(false) } }
    }

    private var jog: some View {
        HStack(spacing: 6) {
            ForEach([("arrow.left", -1.0, 0.0), ("arrow.right", 1, 0), ("arrow.up", 0, 1), ("arrow.down", 0, -1)], id: \.0) { icon, x, y in
                Button { grbl.jogStepDir(x, y) } label: { Image(systemName: icon) }.buttonStyle(.hero(icon: true))
            }
            HeroTabs("Bước", selection: $grbl.jogStep, options: [0.1, 1, 10, 50].map { ($0, String(format: "%g", $0)) }).frame(width: 150)
            Text("mm")
            Button(grbl.pointerOn ? "Tắt laser" : "Laser nhẹ") { grbl.setPointer(!grbl.pointerOn) }.buttonStyle(.hero(grbl.pointerOn ? .danger : .neutral))
        }
        .disabled(!grbl.canJog && !grbl.pointerOn)
    }
}

// MARK: - Mô phỏng

/// Vẽ dần đường chạy lên một ảnh: chạy tới thì vẽ thêm, lùi lại thì vẽ từ đầu.
final class SimRenderer {
    let sim: GCodeSim, area: CGRect, k: Double
    private let ctx: CGContext
    private var done = 0, travel = true
    init?(_ sim: GCodeSim) {
        self.sim = sim
        var r = sim.moves.reduce(CGRect.null) { $0.union(CGRect(x: min($1.a.x, $1.b.x), y: min($1.a.y, $1.b.y), width: abs($1.a.x - $1.b.x), height: abs($1.a.y - $1.b.y))) }
        guard !r.isNull else { return nil }
        r = r.insetBy(dx: -max(2, r.width * 0.03), dy: -max(2, r.height * 0.03))
        area = r; k = 1500 / max(r.width, r.height)
        guard let c = CGContext(data: nil, width: max(1, Int(r.width * k)), height: max(1, Int(r.height * k)), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx = c; clear()
    }
    private func clear() {
        ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height)); done = 0
    }
    private func pt(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - area.minX) * k, y: (p.y - area.minY) * k) }

    func image(upTo n: Int, showTravel: Bool) -> CGImage? {
        if n < done || showTravel != travel { travel = showTravel; clear() }
        var i = done
        while i < n {
            let m = sim.moves[i], off = m.s <= 0
            var j = i
            let path = CGMutablePath(); path.move(to: pt(m.a))
            while j < n, sim.moves[j].s == m.s, sim.moves[j].rapid == m.rapid, j - i < 2000 { path.addLine(to: pt(sim.moves[j].b)); j += 1 }
            if !off || showTravel {
                ctx.addPath(path)
                let v = Double(min(1000, m.s)) / 1000
                ctx.setStrokeColor(off ? CGColor(red: 0.2, green: 0.5, blue: 1, alpha: 0.35) : CGColor(red: 0.75 * (1 - v), green: 0.45 * (1 - v), blue: 0.25 * (1 - v), alpha: 1))
                ctx.setLineWidth(off ? 0.8 : max(1, 0.1 * k))
                ctx.strokePath()
            }
            i = j
        }
        done = n
        return ctx.makeImage()
    }
}

struct SimulationSheet: View {
    @EnvironmentObject var project: ProjectModel
    @Environment(\.dismiss) private var dismiss
    @LState private var r: SimRenderer? = nil
    @LState private var t = 0.0
    @LState private var playing = false
    @LState private var speed = 20.0
    @LState private var travel = true
    @LState private var last = Date()
    private let tick = Timer.publish(every: 1.0 / 20, on: .main, in: .common).autoconnect()

    static func clock(_ s: Double) -> String {
        let n = Int(s.rounded())
        return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60) : String(format: "%d:%02d", n / 60, n % 60)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text("Mô phỏng đường chạy").font(.system(size: 17, weight: .semibold)); Spacer(); Button("Đóng") { dismiss() }.keyboardShortcut(.cancelAction) }
            if let r {
                let n = r.sim.index(at: t)
                GeometryReader { g in
                    let f = min(g.size.width / r.area.width, g.size.height / r.area.height), w = r.area.width * f, h = r.area.height * f
                    let p = n > 0 ? r.sim.moves[n - 1].b : r.sim.moves[0].a
                    ZStack(alignment: .topLeading) {
                        if let img = r.image(upTo: n, showTravel: travel) { Image(decorative: img, scale: 1).resizable().frame(width: w, height: h) }
                        Circle().stroke(Color.orange, lineWidth: 2).frame(width: 10, height: 10)
                            .offset(x: (p.x - r.area.minX) * f - 5, y: h - (p.y - r.area.minY) * f - 5)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                HeroSlider(value: $t, in: 0...max(0.1, r.sim.total))
                HStack {
                    Button { if t >= r.sim.total { t = 0 }; last = Date(); playing.toggle() } label: { Image(systemName: playing ? "pause.fill" : "play.fill").frame(width: 20) }
                        .keyboardShortcut(.space, modifiers: [])
                    HeroTabs("Tốc độ xem", selection: $speed, options: [1.0, 5, 20, 100].map { ($0, "×\(Int($0))") }).frame(width: 180)
                    Text("\(Self.clock(t)) / \(Self.clock(r.sim.total))").monospacedDigit()
                    Spacer()
                    Toggle("Hiện đường chạy không", isOn: $travel)
                }
                Text(String(format: "Đốt %@ (%.1f m) · chạy không %@ (%.1f m). Thời gian là ước tính theo gia tốc máy.",
                            Self.clock(r.sim.burnTime), r.sim.burnLength / 1000, Self.clock(r.sim.travelTime), r.sim.travelLength / 1000))
                    .font(.small).foregroundStyle(.secondary)
            } else {
                ProgressView("Đang dựng đường chạy…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(20).frame(width: 860, height: 640).heroStyle()
        .task {
            let j = project.job
            let sim = await Task.detached(priority: .userInitiated) { GCodeSim(j.builder.build(j.layers), rapid: j.builder.rapid, accel: j.builder.accel) }.value
            if let x = SimRenderer(sim) { r = x; t = sim.total } else { project.notice = "Không có lớp nào đang bật để mô phỏng."; dismiss() }
        }
        .onReceive(tick) { now in
            guard playing, let r else { return }
            t = min(r.sim.total, t + now.timeIntervalSince(last) * speed); last = now
            if t >= r.sim.total { playing = false }
        }
    }
}

// MARK: - Chỉnh khi đang chạy, lệnh nhanh

struct LiveBar: View {
    @EnvironmentObject var grbl: GrblController
    private func group(_ title: String, _ what: GrblController.Live, _ v: Int) -> some View {
        HStack(spacing: 0) {
            Text(title).foregroundStyle(.secondary).fixedSize().padding(.trailing, 6)
            HStack(spacing: 0) {
            step("−10", what, -10)
            step("−1", what, -1)
            Button { grbl.adjustLive(what, 0) } label: { Text("\(v) %").frame(width: 46, height: 24).contentShape(Rectangle()) }
                .buttonStyle(.plain).font(.small.bold()).monospacedDigit().foregroundStyle(v == 100 ? Hero.text : Hero.warningText).help("Bấm để về 100 %")
            step("+1", what, 1)
            step("+10", what, 10)
            }
            .background(Hero.fill).clipShape(Capsule())
        }
    }
    /// Một ô trong dải nút liền.
    private func step(_ t: String, _ what: GrblController.Live, _ d: Int) -> some View {
        Button { grbl.adjustLive(what, d) } label: {
            Text(t).frame(width: 34, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    var body: some View {
        HStack(spacing: 14) {
            group("Công suất", .power, grbl.ovSpindle)
            group("Tốc độ", .speed, grbl.ovFeed)
            Spacer(minLength: 0)
        }
        .controlSize(.small).font(.small).padding(.horizontal, 12).padding(.vertical, 5)
        .help("Chỉnh ngay khi máy đang chạy, chỉ áp dụng cho job này. Công suất không vượt được mức tối đa của máy.")
    }
}

/// Lệnh G-code người dùng tự lưu.
struct MacroMenu: View {
    struct Macro: Codable, Hashable { var name: String, cmd: String }
    @EnvironmentObject var grbl: GrblController
    @AppStorage("macros") private var raw = "[]"
    private var list: [Macro] { (try? JSONDecoder().decode([Macro].self, from: Data(raw.utf8))) ?? [] }
    private func save(_ l: [Macro]) { if let d = try? JSONEncoder().encode(l) { raw = String(decoding: d, as: UTF8.self) } }

    var body: some View {
        Menu {
            ForEach(list, id: \.self) { m in
                Button(m.name) { m.cmd.split(separator: ";").forEach { grbl.send($0.trimmingCharacters(in: .whitespaces)) } }
                    .disabled(!grbl.canJog)
            }
            if !list.isEmpty { Divider() }
            Button("Thêm lệnh…") { add() }
            if !list.isEmpty { Menu("Xoá") { ForEach(list, id: \.self) { m in Button(m.name) { save(list.filter { $0 != m }) } } } }
        } label: { HeroFace(label: Text("Lệnh nhanh")) }
        .heroMenu().fixedSize().help("Các lệnh bạn hay dùng, vd. đưa đầu laser tới chỗ thay vật liệu")
    }

    private func add() {
        let a = NSAlert(); a.messageText = "Lệnh nhanh mới"
        a.informativeText = "Nhiều lệnh thì cách nhau bằng dấu ; – ví dụ: G90 ; G0 X0 Y380"
        let name = NSTextField(frame: NSRect(x: 0, y: 30, width: 280, height: 24)), cmd = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        name.placeholderString = "Tên nút"; cmd.placeholderString = "Lệnh G-code"
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 56)); box.addSubview(name); box.addSubview(cmd); a.accessoryView = box
        a.addButton(withTitle: "Lưu"); a.addButton(withTitle: "Huỷ")
        if a.runModal() == .alertFirstButtonReturn, !name.stringValue.isEmpty, !cmd.stringValue.isEmpty { save(list + [Macro(name: name.stringValue, cmd: cmd.stringValue)]) }
    }
}

// MARK: - Tuỳ chọn cắt của lớp

struct CutOptionsView: View {
    @Binding var layer: LaserLayer
    @EnvironmentObject var project: ProjectModel

    private func row(_ t: String, _ v: WritableKeyPath<CutOptions, Double>, _ r: ClosedRange<Double>, _ step: Double = 0.1, unit: String = "mm", help: String) -> some View {
        HStack {
            Text(t).frame(width: 110, alignment: .leading)
            NumberField(value: Binding(get: { layer.cut[keyPath: v] }, set: { layer.cut[keyPath: v] = $0 }), range: r, step: step, width: 48)
            Text(unit).foregroundStyle(.secondary)
        }.help(help)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if layer.kind == .line && !layer.stitch && layer.lineMode == .line {
                row("Bù vết cắt", \.kerf, 0...1, 0.01, help: "Bề rộng vết cháy. Viền ngoài nới ra, lỗ thu vào nửa số này để miếng cắt ra đúng kích thước. Đo bằng Thử vật liệu → Vết cắt")
                HStack {
                    HeroStepper("Cầu nối: \(layer.cut.tabs)", value: $layer.cut.tabs, in: 0...40).frame(width: 150, alignment: .leading)
                    if layer.cut.tabs > 0 {
                        NumberField(value: $layer.cut.tabWidth, range: 0.1...10, step: 0.1, width: 40); Text("mm")
                    }
                }.help("Chừa vài chỗ không cắt ở mỗi hình để miếng không rơi hay xê dịch, cắt xong bẻ nhẹ")
                if layer.cut.tabs > 0 {
                    row("Đốt ở cầu nối", \.tabPower, 0...100, 1, unit: "%", help: "0 = chừa nguyên. Đặt vài chục % để cầu nối mỏng hơn, dễ bẻ")
                    Toggle("Cả ở lỗ bên trong", isOn: $layer.cut.tabInner)
                }
                Toggle("Đường chấm (bấm gấp, xé)", isOn: Binding(get: { layer.cut.dashed }, set: { on in
                    layer.cut.dashOn = on ? 2 : 0; layer.cut.dashOff = on ? 1 : 0 }))
                    .help("Cắt đứt quãng: giấy rô ki gấp thẳng, hoặc đường xé")
                if layer.cut.dashed {
                    HStack {
                        Text("Đốt / chừa").frame(width: 110, alignment: .leading)
                        NumberField(value: $layer.cut.dashOn, range: 0.1...50, step: 0.1, width: 40); Text("/")
                        NumberField(value: $layer.cut.dashOff, range: 0.1...50, step: 0.1, width: 40); Text("mm")
                    }
                }
                row("Cắt lố", \.overcut, 0...10, help: "Chạy quá điểm bắt đầu một đoạn ở lần cắt cuối, để chỗ nối chắc chắn đứt")
                row("Vào dao", \.leadIn, 0...10, help: "Bắt đầu từ phần bỏ đi rồi mới vào mép, vết cháy lúc khởi động không nằm trên miếng da. Cần chừa chừng này mm quanh hình")
            }
            if layer.kind == .line && !layer.stitch && layer.lineMode != .line {
                row("Hướng quét", \.scanAngle, -90...90, 1, unit: "độ", help: "0 = ngang. Nghiêng theo hướng khác thớ gỗ / mặt da để nền mịn hơn")
                Toggle("Quét thêm lượt vuông góc", isOn: $layer.cut.crossHatch).help("Nền đều hơn, thời gian gấp đôi")
            }
            if let b = ProjectModel.content([layer]), project.align == nil {
                HStack {
                    Text("Vị trí lớp X / Y").frame(width: 110, alignment: .leading)
                    NumberField(value: Binding(get: { b.minX }, set: { project.moveLayer(layer.id, dx: $0 - b.minX, dy: 0) }), range: -410...410, step: 0.01, width: 52)
                    NumberField(value: Binding(get: { project.docHeight - b.maxY }, set: { project.moveLayer(layer.id, dx: 0, dy: (project.docHeight - b.maxY) - $0) }), range: -410...410, step: 0.01, width: 52)
                    Text("mm").foregroundStyle(.secondary)
                }.help("Góc dưới-trái của lớp, tính từ góc dưới-trái bản vẽ")
            }
        }
        .font(.small)
    }
}

/// 9 điểm neo: chọn điểm nào của thiết kế nằm tại X0 Y0.
struct AnchorGrid: View {
    @EnvironmentObject var project: ProjectModel
    var body: some View {
        HStack {
            Text("Điểm đặt tại gốc").help("Vd. chọn tâm: đặt gốc ở giữa miếng da là hình nằm chính giữa")
            Spacer()
            let b = project.job.bounds
            Grid(horizontalSpacing: 2, verticalSpacing: 2) {
                ForEach([1.0, 0.5, 0.0], id: \.self) { y in
                    GridRow {
                        ForEach([0.0, 0.5, 1.0], id: \.self) { x in
                            let on = b.map { abs($0.minX + x * $0.width) < 0.02 && abs($0.minY + y * $0.height) < 0.02 } ?? false
                            Button { project.anchor(x, y) } label: {
                                Image(systemName: on ? "circle.inset.filled" : "circle").font(.small).foregroundStyle(on ? Hero.accent : .secondary)
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }.disabled(b == nil)
        }
    }
}

// MARK: - Đi tới toạ độ

/// Điểm đang nhập, dùng chung cho ô nhập và bàn xem trước.
@MainActor
final class GoTo: ObservableObject {
    @Published var x = ""
    @Published var y = ""
    @Published var fromOrigin = false
    /// Đang chờ bấm chọn một chỗ trên bàn.
    @Published var picking = false

    /// nil khi ô nhập trống hoặc không phải số.
    var spot: Spot? {
        guard let a = Spot.parse(x), let b = Spot.parse(y) else { return nil }
        return Spot(x: a, y: b, fromOrigin: fromOrigin)
    }
    func fill(_ s: Spot) { x = Spot.num(s.x); y = Spot.num(s.y); fromOrigin = s.fromOrigin }
}

/// Thẻ "Đi tới toạ độ".
struct GoToCard: View {
    @EnvironmentObject var grbl: GrblController
    @EnvironmentObject var project: ProjectModel
    @ObservedObject var go: GoTo
    @AppStorage("spots") private var raw = "[]"

    private var bed: CGSize { CGSize(width: project.bedW, height: project.bedH) }
    private func fits(_ s: Spot) -> Bool { s.fits(grbl.wcoX, grbl.wcoY, bed: bed) }
    private func bedSpot(_ x: Double, _ y: Double) { go.fill(Spot(x: x, y: y)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HeroTabs("Tính từ", selection: Binding(get: { go.fromOrigin }, set: { o in
                // đổi cách tính thì số đổi theo, điểm trên bàn giữ nguyên
                if let s = go.spot { go.fill(s.converted(fromOrigin: o, grbl.wcoX, grbl.wcoY)) } else { go.fromOrigin = o }
            }), options: [(false, "Từ góc bàn"), (true, "Từ gốc X0 Y0")])
            .help("Từ góc bàn: số trên thước, không đổi khi đặt gốc lại. Từ gốc X0 Y0: tính từ gốc đang đặt, được dùng số âm")
            HStack(spacing: 6) {
                Text("X"); TextField("0", text: $go.x).monospacedDigit()
                Text("Y"); TextField("0", text: $go.y).monospacedDigit()
                Text("mm").font(.small).foregroundStyle(.secondary).fixedSize()
                Button { go.picking.toggle() } label: { Image(systemName: "cursorarrow.click") }
                    .buttonStyle(.hero(go.picking ? .primary : .neutral, icon: true)).controlSize(.small)
                    .help("Chọn điểm trên bàn: bấm nút này rồi bấm vào hình bàn. Tự bắt dính vào góc, đỉnh nét, tâm lỗ")
                    .accessibilityLabel("Chọn điểm trên bàn")
            }
            if go.picking {
                Text("Bấm vào một chỗ trên bàn để lấy toạ độ.").font(.small).foregroundStyle(Hero.accentText)
            } else if let s = go.spot, !fits(s) {
                Label("Ngoài bàn \(Int(bed.width)) × \(Int(bed.height)) mm", systemImage: "exclamationmark.triangle.fill")
                    .font(.small).foregroundStyle(Hero.warningText)
            }
            HStack(spacing: 6) {
                if grbl.traveling && grbl.state == .jog {
                    Button { grbl.cancelJog() } label: { Label("Dừng lại", systemImage: "stop.fill").frame(maxWidth: .infinity) }
                        .buttonStyle(.hero(.danger)).help("Hãm êm và đứng lại, không mất vị trí")
                } else {
                    Button { if let s = go.spot, fits(s) { grbl.travel(to: s) } } label: { Label("Đi tới", systemImage: "arrow.up.right").frame(maxWidth: .infinity) }
                        .buttonStyle(.hero(.primary)).disabled(!grbl.canJog || !(go.spot.map(fits) ?? false))
                        .help("Đưa đầu laser tới đúng toạ độ này. Nhấc vật cản trên đường đi trước")
                }
                presets
            }
            ForEach(Spot.load(raw)) { row($0) }
            Button { saveSpot() } label: { Label("Lưu điểm này…", systemImage: "plus") }
                .controlSize(.small).disabled(!(go.spot.map(fits) ?? false))
                .help("Đặt tên cho toạ độ đang nhập để lần sau bấm một cái là tới")
        }
    }

    /// Chỉ điền số vào ô, không tự chạy.
    private var presets: some View {
        Menu {
            Button("Chỗ đầu laser đang đứng") { go.fill(Spot(x: grbl.posX + grbl.wcoX, y: grbl.posY + grbl.wcoY).converted(fromOrigin: go.fromOrigin, grbl.wcoX, grbl.wcoY)) }
                .disabled(!grbl.isConnected)
            Button("Gốc X0 Y0") { go.fill(Spot(fromOrigin: true)) }
            Menu("Bàn cắt") {
                Button("Giữa bàn") { bedSpot(bed.width / 2, bed.height / 2) }
                Button("Góc trước-trái") { bedSpot(0, 0) }
                Button("Góc trước-phải") { bedSpot(bed.width, 0) }
                Button("Góc sau-trái") { bedSpot(0, bed.height) }
                Button("Góc sau-phải") { bedSpot(bed.width, bed.height) }
            }
            Menu("Thiết kế") {
                if let b = project.job.bounds {
                    ForEach([("Giữa hình", 0.5, 0.5), ("Góc dưới-trái", 0, 0), ("Góc dưới-phải", 1, 0), ("Góc trên-trái", 0, 1), ("Góc trên-phải", 1, 1)], id: \.0) { name, u, v in
                        Button(name) { go.fill(Spot(x: b.minX + u * b.width, y: b.minY + v * b.height, fromOrigin: true)) }
                    }
                }
            }.disabled(project.job.bounds == nil)
        } label: {
            HeroFace(label: HStack(spacing: 5) { Text("Chọn nhanh"); Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)) })
        }
        .heroMenu().fixedSize().help("Điền sẵn toạ độ: góc bàn, giữa bàn, góc thiết kế…")
    }

    private func row(_ s: Spot) -> some View {
        HStack(spacing: 6) {
            Button { go.fill(s) } label: {
                HStack {
                    Text(s.name).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 4)
                    Text((s.fromOrigin ? "gốc · " : "") + s.text).font(.small).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).fixedSize()
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Điền toạ độ vào ô" + (s.fromOrigin ? " (tính từ gốc X0 Y0)" : ""))
            Button { go.fill(s); grbl.travel(to: s) } label: { Image(systemName: "arrow.up.right") }
                .buttonStyle(.hero(icon: true)).controlSize(.small).disabled(!grbl.canJog || !fits(s))
                .help(fits(s) ? "Đi tới \(s.name)" : "Điểm này đang nằm ngoài bàn").accessibilityLabel("Đi tới \(s.name)")
        }
        .contextMenu {
            Button("Đổi tên…") { rename(s) }
            Button("Ghi lại bằng toạ độ đang nhập") { if let n = go.spot { update(s.id) { $0.x = n.x; $0.y = n.y; $0.fromOrigin = n.fromOrigin } } }
                .disabled(!(go.spot.map(fits) ?? false))
            Button("Xoá", role: .destructive) { raw = Spot.save(Spot.load(raw).filter { $0.id != s.id }) }
        }
    }

    private func update(_ id: UUID, _ f: (inout Spot) -> Void) {
        var l = Spot.load(raw)
        if let i = l.firstIndex(where: { $0.id == id }) { f(&l[i]); raw = Spot.save(l) }
    }
    private func askName(_ title: String, _ old: String) -> String? {
        let a = NSAlert(); a.messageText = title
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24)); f.stringValue = old; f.placeholderString = "vd. Góc ke, Chỗ thay vật liệu"
        a.accessoryView = f; a.addButton(withTitle: "Lưu"); a.addButton(withTitle: "Huỷ"); a.window.initialFirstResponder = f
        let n = a.runModal() == .alertFirstButtonReturn ? f.stringValue.trimmingCharacters(in: .whitespaces) : ""
        return n.isEmpty ? nil : n
    }
    private func rename(_ s: Spot) { if let n = askName("Đổi tên điểm", s.name) { update(s.id) { $0.name = n } } }
    private func saveSpot() {
        guard var s = go.spot, let n = askName("Lưu điểm \(s.text)", "") else { return }
        s.name = n; raw = Spot.save(Spot.load(raw) + [s])
    }
}

/// Lớp trong suốt nhận một cú bấm, trả về vị trí tính từ góc trên-trái.
struct ClickCatcher: NSViewRepresentable {
    let hit: @MainActor (CGPoint) -> Void
    final class Pad: NSView {
        var hit: (@MainActor (CGPoint) -> Void)?
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
        override func mouseDown(with event: NSEvent) { }
        override func mouseUp(with event: NSEvent) {
            let p = convert(event.locationInWindow, from: nil)
            if bounds.contains(p) { hit?(p) }
        }
    }
    func makeNSView(context: Context) -> Pad { let v = Pad(); v.hit = hit; return v }
    func updateNSView(_ v: Pad, context: Context) { v.hit = hit }
}
