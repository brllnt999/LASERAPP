import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var grbl: GrblController
    @EnvironmentObject var project: ProjectModel
    @LState private var importing = false
    @LState private var exporting = false
    @LState private var exportDoc: GCodeFile? = nil
    @LState private var confirmStart = false
    @LState private var keyMonitor: KeyJogMonitor? = nil
    @LState private var showResume = false
    @LState private var tool: ToolSheet? = nil
    @StateObject private var go = GoTo()
    @AppStorage("advancedCut") private var advanced = true
    @AppStorage("frameHull") private var frameHull = false

    var body: some View {
        HSplitView {
            MachinePanel(go: go)
                .frame(minWidth: 270, idealWidth: 290, maxWidth: 330)
            VStack(spacing: 0) {
                if let r = grbl.resumeInfo, !grbl.jobRunning {
                    resumeBanner(r)
                }
                toolbar
                if grbl.jobRunning { LiveBar() }
                infoBar
                BedPreview(go: go)
                    .clipShape(RoundedRectangle(cornerRadius: Hero.radius, style: .continuous)).card(0)
                    .padding(.horizontal, 10).padding(.bottom, 10)
                    .dropDestination(for: URL.self) { urls, _ in
                        guard let u = urls.first, !grbl.jobRunning else { return false }
                        project.open(url: u); return true
                    }
                ConsoleView()
                    .frame(height: 150).clipShape(RoundedRectangle(cornerRadius: Hero.radius, style: .continuous)).card(0)
                    .padding(.horizontal, 10).padding(.bottom, 12)
            }
            .frame(minWidth: 520)
            LayersPanel()
                .frame(minWidth: 330, idealWidth: 360, maxWidth: 420)
        }
        .heroStyle()
        .disabled(project.previewLayerID != nil)   // modal đang mở: khoá phía sau, phím gõ không lọt vào ô bên dưới
        .fileImporter(isPresented: $importing, allowedContentTypes: Self.fileTypes) { result in
            if case .success(let url) = result { project.open(url: url) }
        }
        .fileExporter(isPresented: $exporting, document: exportDoc,
                      contentType: .plainText, defaultFilename: "laserda.gcode") { _ in }
        .alert("Chạy dải thử 10 mức xám?", isPresented: Binding(get: { project.pendingStrip != nil },
                                                                 set: { if !$0 { project.pendingStrip = nil } })) {
            Button("Huỷ", role: .cancel) { project.pendingStrip = nil }
            Button("Chạy") {
                if let g = project.pendingStrip { grbl.startJob(g, name: "Dải thử thang xám") }
                project.pendingStrip = nil
            }
        } message: {
            Text("Dải 10 ô 8 × 8 mm (98 × 8 mm) từ nhạt tới đen, đặt tại gốc + lề, dùng thông số của lớp ảnh.\nĐeo kính bảo hộ, lấy nét trước. So từng ô với tông trong ảnh rồi chỉnh bảng 5 mức.")
        }
        .sheet(isPresented: $showResume) { ResumeSheet() }
        .sheet(item: $tool) { ToolSheetView(sheet: $0).environmentObject(project).environmentObject(grbl) }
        .onReceive(NotificationCenter.default.publisher(for: .openTool)) { n in tool = n.object as? ToolSheet }
        .onReceive(NotificationCenter.default.publisher(for: .openFile)) { _ in importing = true }
        // gốc đổi thì phép căn 2 dấu không còn đúng
        .onChange(of: grbl.wcoX) { _ in project.align = nil }
        .onChange(of: grbl.wcoY) { _ in project.align = nil }
        .overlay { imagePreviewModal }
        .alert("Bắt đầu chạy laser?", isPresented: $confirmStart) {
            Button("Huỷ", role: .cancel) { }
            Button("Bắt đầu") { grbl.startJob(project.gcode(), name: project.fileName) }
        } message: {
            Text("Đã đeo kính bảo hộ, bật hút khói, lấy nét và chạy Khung (Frame) chưa?\nKhông rời máy khi đang chạy.")
        }
        .onAppear {
            if keyMonitor == nil { keyMonitor = KeyJogMonitor(grbl: grbl) }
            // mở file truyền khi chạy app: open LASERAPP.app --args /đường/dẫn/file.svg
            if let path = CommandLine.arguments.dropFirst().first(where: { (["svg", "png", "jpg", "jpeg", ProjectFile.ext] + VectorImport.extensions).contains(URL(fileURLWithPath: $0).pathExtension.lowercased()) }),
               FileManager.default.fileExists(atPath: path) {
                project.open(url: URL(fileURLWithPath: path))
            }
            // không để ô nhập nào giữ con trỏ lúc mở app, để phím mũi tên dùng được ngay
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NSApp.keyWindow?.makeFirstResponder(nil) }
        }
        .alert(project.notice ?? "", isPresented: Binding(get: { project.notice != nil }, set: { if !$0 { project.notice = nil } })) {
            Button("OK") { project.notice = nil }
        }
    }

    /// Khung "Xem & chỉnh ảnh sẽ khắc": modal giữa cửa sổ, nền mờ phía sau.
    @ViewBuilder private var imagePreviewModal: some View {
        if let id = project.previewLayerID, let current = project.layers.first(where: { $0.id == id }) {
            let binding = Binding<LaserLayer>(
                get: { project.layers.first(where: { $0.id == id }) ?? current },
                set: { v in if let i = project.layers.firstIndex(where: { $0.id == id }) { project.layers[i] = v } })
            GeometryReader { geo in
                ZStack {
                    Color.black.opacity(0.4)
                        .ignoresSafeArea()
                        .onTapGesture { project.previewLayerID = nil }
                    ImagePreviewPanel(layer: binding) { project.previewLayerID = nil }
                        .frame(width: min(geo.size.width - 60, 1180), height: min(geo.size.height - 50, 780))
                        .background(Hero.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.gray.opacity(0.35)))
                        .shadow(radius: 24)
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .transition(.opacity)
        }
    }

    private func resumeBanner(_ r: ResumeInfo) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "clock.arrow.circlepath").foregroundStyle(Hero.warningText)
            VStack(alignment: .leading, spacing: 1) {
                Text("Job chạy dở: \(r.fileName) – \(Int(r.percent)) %").font(.callout.bold()).lineLimit(1)
                Text("\(r.stopReason ?? "Bị dừng bất ngờ") · \(r.updated.formatted(date: .abbreviated, time: .shortened))")
                    .font(.small).foregroundStyle(.secondary).lineLimit(1)
            }
            .layoutPriority(-1)
            Spacer(minLength: 0)
            Button("Chạy tiếp…") { showResume = true }
                .buttonStyle(.hero(.primary)).fixedSize()
            Button("Bỏ") { grbl.discardSavedJob() }.fixedSize()
                .help("Xoá tiến trình đã lưu")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: Hero.radius, style: .continuous).fill(Hero.warningSoft))
        .padding([.horizontal, .top], 10)
    }

    /// Dòng thông tin: kích thước, thời gian, cảnh báo, chế độ đang bật. Tách khỏi thanh nút để nút DỪNG không bao giờ bị che.
    private var infoBar: some View {
        HStack(spacing: 8) {
            Text(project.fileName).truncationMode(.middle).layoutPriority(-1)      // co lại trước tiên
            if let b = project.job.bounds {
                Text(String(format: "%.0f × %.0f mm", b.width, b.height)).monospacedDigit().fixedSize()
                if !project.fitsBed(wcoX: grbl.wcoX, wcoY: grbl.wcoY) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Hero.warningText)
                        .help("Thiết kế ra ngoài bàn 410×400 mm")
                }
            }
            if project.fireRisk {
                Image(systemName: "flame.fill").foregroundStyle(Hero.dangerText)
                    .help("Tốc độ cắt < 200 mm/phút ở công suất cao – dễ cháy")
            }
            Text(grbl.jobRunning ? String(format: "%.0f %%", grbl.progress * 100) + (grbl.remaining.map { " · còn \(SimulationSheet.clock($0))" } ?? "")
                                 : (project.layers.isEmpty ? "" : project.minutes.map { $0 < 10 ? String(format: "≈ %.1f phút", $0) : String(format: "≈ %.0f phút", $0) } ?? "…"))
                .foregroundStyle(.secondary).monospacedDigit().fixedSize()
            if grbl.isConnected && (grbl.state == .run || grbl.state == .hold || grbl.ovSpindle != 100) {
                // công suất máy đang dùng thật (S trong báo cáo trạng thái GRBL)
                Text(String(format: "S %.0f · F %.0f", grbl.liveS, grbl.liveFeed))
                    .font(.small).monospacedDigit().foregroundStyle(grbl.liveS > 0 ? .orange : .secondary).fixedSize()
                    .help("Công suất (S, thang 0–1000) và tốc độ máy đang chạy thật. S 0 khi đang khắc = laser tắt.")
            }
            if grbl.isConnected && grbl.ovSpindle != 100 {
                Button(String(format: "Công suất máy %d %% – Đặt lại 100 %%", grbl.ovSpindle)) { grbl.resetSpindleOverride() }
                    .foregroundStyle(Hero.dangerText).fixedSize()
            }
            if project.array.isOn {
                Chip(text: "Nhân bản \(project.array.cols) × \(project.array.rows)", icon: "square.grid.3x2", tone: .accent)
                Button("Sửa…") { tool = .array }
                Button("Bỏ") { project.array = ArraySpec() }
            }
            if project.align != nil {
                Chip(text: "Đang căn theo 2 dấu trên bản in", icon: "scope", tone: .accent)
                Button("Bỏ căn") { project.align = nil }
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1).controlSize(.small).font(.small).padding(.horizontal, 14).frame(height: 30).padding(.bottom, 4)
    }

    private func runFrame() {
        let j = project.job
        guard let b = j.bounds else { return }
        if frameHull { grbl.framePath(GCodeBuilder.simplify(Geometry.hull(j.builder.outline(j.layers)), tolerance: 0.3), powerPercent: 1) }
        else { grbl.frame(minX: b.minX, minY: b.minY, maxX: b.maxX, maxY: b.maxY, powerPercent: 1) }
    }

    /// SVG, ảnh và mọi định dạng vector đọc được.
    private static let fileTypes: [UTType] = [.svg, .png, .jpeg, .pdf]
        + (VectorImport.extensions + [ProjectFile.ext]).flatMap { UTType.types(tag: $0, tagClass: .filenameExtension, conformingTo: nil) }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Button { importing = true } label: { Image(systemName: "folder") }
                .help("Mở dự án, SVG, EPS, AI, PDF, DXF, PLT, CDR… hoặc ảnh PNG / JPG (⌘O, hoặc kéo thả file vào bàn)").fixedSize().buttonStyle(.hero(icon: true))
            Button { project.saveProject() } label: { Image(systemName: "square.and.arrow.down") }
                .help("Lưu dự án kèm mọi thông số (⌘S)").fixedSize().buttonStyle(.hero(icon: true)).disabled(project.layers.isEmpty)
            ToolMenu(sheet: $tool, advanced: $advanced)
            if let f = project.importing {
                ProgressView().controlSize(.small)
                Text("Đang đọc \(f)…").font(.small).foregroundStyle(.secondary).lineLimit(1).layoutPriority(-1)
            }
            Spacer(minLength: 0)
            if !grbl.jobRunning { HStack(spacing: 2) {
                Button { runFrame() } label: { Label("Khung", systemImage: "viewfinder") }
                    .help("Chạy viền bao với laser 1 %").fixedSize()
                Menu {
                    Picker("Kiểu khung", selection: $frameHull) { Text("Chữ nhật bao ngoài").tag(false); Text("Ôm sát hình").tag(true) }.pickerStyle(.inline)
                } label: { HeroFace(label: Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)), icon: true) }
                    .heroMenu().fixedSize().help("Đổi kiểu khung").accessibilityLabel("Kiểu khung")
            }
                .disabled(!grbl.isConnected || project.layers.isEmpty) }
            if grbl.jobRunning {
                if grbl.jobPaused {
                    Button { grbl.resumeJob() } label: { Label("Tiếp tục", systemImage: "play.fill") }
                        .buttonStyle(.hero(.success)).fixedSize()
                        .help("Tiếp tục chạy (phím Space)")
                } else {
                    Button { grbl.pauseJob() } label: { Label("Tạm dừng", systemImage: "pause.fill") }
                        .buttonStyle(.hero(.warning)).fixedSize()
                        .help("Tạm dừng: máy hãm êm, laser tắt, giữ nguyên vị trí (phím Space)")
                }
            } else {
                Button { confirmStart = true } label: { Label("Bắt đầu", systemImage: "play.fill") }
                    .buttonStyle(.hero(.primary)).fixedSize()
                    .disabled(!grbl.isConnected || project.layers.isEmpty || !project.fitsBed(wcoX: grbl.wcoX, wcoY: grbl.wcoY))
            }
            Button(role: .destructive) { grbl.stopJob() } label: { Label("DỪNG", systemImage: "stop.fill") }
                .buttonStyle(.hero(.danger)).fixedSize()
                .keyboardShortcut(.escape, modifiers: [])
                .disabled(!grbl.isConnected)
            Button {
                exportDoc = GCodeFile(text: project.gcode().joined(separator: "\n"))
                exporting = true
            } label: { Image(systemName: "square.and.arrow.up") }
                .help("Xuất file G-code").fixedSize().buttonStyle(.hero(icon: true))
                .disabled(project.layers.isEmpty)
        }
        .padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 6)
        .overlay(alignment: .bottom) {
            if grbl.jobRunning {
                Capsule().fill(Hero.fill).frame(height: 4)
                    .overlay(alignment: .leading) { GeometryReader { g in Capsule().fill(Hero.accent).frame(width: g.size.width * min(1, max(0, grbl.progress))) } }
                    .padding(.horizontal, 12).offset(y: 2)
                    .accessibilityElement().accessibilityLabel("Tiến độ").accessibilityValue("\(Int(grbl.progress * 100)) %")
            }
        }
    }
}

/// Phím mũi tên di chuyển đầu laser (Shift = 0.1 mm); phím L bật/tắt laser nhẹ. Bỏ qua khi đang gõ vào ô nhập.
@MainActor
final class KeyJogMonitor {
    private var token: Any?
    init(grbl: GrblController) {
        token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak grbl] e in
            guard let grbl else { return e }
            // phím Space: tạm dừng / tiếp tục job
            if e.keyCode == 49 && grbl.jobRunning {
                if e.window?.firstResponder is NSTextView { return e }
                if e.window?.attachedSheet != nil || e.window?.isSheet == true { return e }
                if e.isARepeat { return nil }
                grbl.jobPaused ? grbl.resumeJob() : grbl.pauseJob()
                return nil
            }
            // phím L: bật/tắt laser nhẹ (quan sát)
            if e.keyCode == 37 {
                if e.window?.firstResponder is NSTextView { return e }
                if e.window?.attachedSheet != nil || e.window?.isSheet == true { return e }
                let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
                if !flags.intersection([.command, .option, .control, .shift]).isEmpty { return e }
                if e.isARepeat { return nil }
                if grbl.pointerOn { grbl.setPointer(false) }
                else if grbl.canJog && e.window?.isVisible == true { grbl.setPointer(true) }
                return nil
            }
            let dir: (Double, Double)?
            switch e.keyCode {
            case 123: dir = (-1, 0)
            case 124: dir = (1, 0)
            case 125: dir = (0, -1)
            case 126: dir = (0, 1)
            default: dir = nil
            }
            // cửa sổ đang ẩn: không di chuyển máy
            guard let d = dir, e.window?.isVisible == true else { return e }
            // đang gõ chữ/số trong ô nhập → để phím mũi tên di chuyển con trỏ chữ như bình thường
            if e.window?.firstResponder is NSTextView { return e }
            // chỉ cửa sổ chính (không phải bảng thử, hộp thoại)
            if e.window?.attachedSheet != nil || e.window?.isSheet == true { return e }
            let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags.contains(.command) || flags.contains(.option) || flags.contains(.control) { return e }
            let fine = flags.contains(.shift)
            // giữ phím: chỉ lặp với bước 0.1 mm, tránh chạy quá đà
            if e.isARepeat && !(fine || grbl.jogStep <= 0.1) { return nil }
            grbl.jogStepDir(d.0, d.1, fine: fine)
            return nil
        }
    }
    deinit { if let t = token { NSEvent.removeMonitor(t) } }
}

struct GCodeFile: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    var text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws { text = "" }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data((text + "\n").utf8))
    }
}

// MARK: - Bảng máy

/// Mục bấm để mở / đóng. `note` là tóm tắt hiện cả khi đang đóng.
struct Accordion<Content: View>: View {
    let title: String
    @Binding var isOpen: Bool
    let note: String?
    let content: Content
    init(_ title: String, isOpen: Binding<Bool>, note: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title; _isOpen = isOpen; self.note = note; self.content = content()
    }
    var body: some View {
        Button { isOpen.toggle() } label: {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 12.5, weight: .medium))
                Spacer(minLength: 0)
                if let note { Text(note).font(.small).foregroundStyle(.secondary).lineLimit(1) }
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        if isOpen { content }
    }
}

struct MachinePanel: View {
    @ObservedObject var go: GoTo
    @AppStorage("showGoTo") private var showGoTo = true
    @EnvironmentObject var grbl: GrblController
    @EnvironmentObject var project: ProjectModel
    @AppStorage("showOriginSteps") private var showSteps = false
    @AppStorage("showOriginOptions") private var showOptions = false
    @AppStorage("showAir") private var showAir = false

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                section("Kết nối") { connection }
                section("Đặt gốc X0 Y0") {
                    origin
                    Line()
                    Accordion("Hướng dẫn 5 bước", isOpen: $showSteps) { steps }
                    Line()
                    Accordion("Lề và gốc khác", isOpen: $showOptions, note: offsetNote) { options }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Accordion("Đi tới toạ độ", isOpen: $showGoTo) { GoToCard(go: go) }
                }
                .card()
                VStack(alignment: .leading, spacing: 10) {
                    Accordion("Khí thổi (Air Assist)", isOpen: $showAir, note: airNote) { air }
                    // lỗi khí thổi luôn hiện, kể cả khi mục đang đóng
                    if project.airEnabled, let err = grbl.airError {
                        Label(err, systemImage: "exclamationmark.triangle.fill")
                            .font(.small).foregroundStyle(Hero.warningText)
                    }
                }
                .card()
            }
            .padding(12)
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading).card()
    }

    // MARK: Kết nối

    @ViewBuilder private var connection: some View {
        if grbl.isConnected {
            HStack(spacing: 8) {
                Circle().fill(grbl.state == .alarm ? Hero.danger : Hero.success).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(grbl.state.rawValue)
                    Text(String(format: "X %.1f   Y %.1f", grbl.posX, grbl.posY))
                        .font(.small).monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button("Ngắt") { grbl.disconnect() }.fixedSize()
                    .help("Ngắt kết nối \(grbl.selectedPort)")
            }
            if grbl.state == .alarm {
                Button { grbl.unlock() } label: { Text("Mở khoá ($X)").frame(maxWidth: .infinity) }
                    .buttonStyle(.hero(.primary))
            }
        } else {
            HStack(spacing: 6) {
                HeroSelect("Cổng", selection: $grbl.selectedPort,
                           options: grbl.ports.map { ($0, $0.replacingOccurrences(of: "/dev/cu.", with: "")) })
                Button { grbl.refreshPorts() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.hero(icon: true)).help("Tìm lại cổng USB")
                Button("Kết nối") { grbl.connect() }.buttonStyle(.hero(.primary)).fixedSize()
            }
        }
    }

    // MARK: Đặt gốc

    @ViewBuilder private var origin: some View {
        Label(grbl.originIsSet ? String(format: "Gốc ở X %.1f  Y %.1f trên bàn", grbl.wcoX, grbl.wcoY)
                               : "Chưa đặt gốc (= chỗ lúc bật máy)",
              systemImage: grbl.originIsSet ? "scope" : "power")
            .font(.small).foregroundStyle(grbl.originIsSet ? .blue : .secondary)
        VStack(spacing: 8) {
            HeroTabs("Bước", selection: $grbl.jogStep, options: [0.1, 1, 10, 50].map { ($0, String(format: "%g", $0)) })
            .help("Bước di chuyển (mm)")
            .overlay(alignment: .trailing) { Text("mm").font(.small).foregroundStyle(.secondary).offset(x: 26) }
            .padding(.trailing, 26)
            HStack(spacing: 8) {
                Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                    GridRow { Color.clear.frame(width: 1, height: 1); jogButton("arrow.up", 0, 1); Color.clear.frame(width: 1, height: 1) }
                    GridRow { jogButton("arrow.left", -1, 0)
                        Button { grbl.goToOrigin() } label: { Image(systemName: "house").frame(width: 34) }
                            .buttonStyle(.hero(icon: true))
                            .help("Về gốc X0 Y0").disabled(!grbl.canJog)
                        jogButton("arrow.right", 1, 0) }
                    GridRow { Color.clear.frame(width: 1, height: 1); jogButton("arrow.down", 0, -1); Color.clear.frame(width: 1, height: 1) }
                }
                .help("Bàn phím: ← ↑ → ↓ đi theo bước đã chọn (mm), giữ Shift = 0.1 mm")
                VStack(spacing: 6) {
                    Button { grbl.setPointer(!grbl.pointerOn) } label: {
                        Text(grbl.pointerOn ? "Tắt laser" : "Laser nhẹ").lineLimit(1).fixedSize().frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.hero(grbl.pointerOn ? .danger : .neutral))
                    .help("Phím tắt: L. Bật chấm laser công suất thấp để xem vị trí đầu laser trên bàn. Tự tắt sau 60 giây. Đeo kính bảo hộ.")
                    .disabled(grbl.pointerOn ? !grbl.isConnected : !grbl.canJog)
                    HeroSelect("Công suất laser nhẹ", selection: $grbl.pointerPower,
                               options: [0.5, 1, 2, 3].map { ($0, String(format: "%g %%", $0)) })
                    .disabled(grbl.pointerOn).help("Công suất laser nhẹ")
                }
            }
            if grbl.pointerOn {
                Text("⚠︎ Laser đang bật – đeo kính, không nhìn thẳng vào chấm sáng. Esc hoặc DỪNG để tắt ngay.")
                    .font(.small).foregroundStyle(Hero.dangerText).fixedSize(horizontal: false, vertical: true)
            }
            Button { grbl.setOriginHere() } label: {
                Label("Đặt gốc tại đây (X0 Y0)", systemImage: "scope").frame(maxWidth: .infinity)
            }
            .buttonStyle(.hero(.primary))
            .disabled(!grbl.canJog)
        }
    }

    @ViewBuilder private var steps: some View {
        stepRow(1, "Tắt máy, lấy tay đẩy nhẹ đầu laser về góc trước-trái bàn, bật máy rồi bấm Kết nối.")
        stepRow(2, "Đặt vật liệu sát thước/ke vuông, lấy nét bằng cột lấy nét. Từ giờ không đẩy đầu laser bằng tay.")
        stepRow(3, "Đưa tâm chấm laser tới góc dưới-trái vật liệu: bước 10 mm tới gần, rồi 1 mm, 0.1 mm. Phím mũi tên cũng di chuyển được, giữ Shift = 0.1 mm, L = bật/tắt laser nhẹ.")
        stepRow(4, "Bấm Đặt gốc tại đây.")
        stepRow(5, "Mở file rồi bấm Khung ở thanh trên (đeo kính): laser 1 % chạy viền bao. Lệch thì chỉnh 0.1–1 mm và đặt gốc lại.")
    }

    /// Lề khác 0 thì luôn hiện, để không quên khi mục đang đóng.
    private var offsetNote: String? {
        project.offsetX == 0 && project.offsetY == 0 ? nil : String(format: "Lề %g / %g mm", project.offsetX, project.offsetY)
    }

    @ViewBuilder private var options: some View {
        HStack {
            Text("Lề từ gốc")
            Spacer()
            TextField("X", value: $project.offsetX, format: .number).labelsHidden().frame(width: 48)
            TextField("Y", value: $project.offsetY, format: .number).labelsHidden().frame(width: 48)
            Text("mm").font(.small)
        }
        .help("X / Y. 0 / 0 = thiết kế bắt đầu đúng tại gốc. Đặt vài mm nếu muốn chừa mép.")
        AnchorGrid()
        Button { grbl.resetToBedCorner() } label: {
            Label("Về góc trước-trái bàn", systemImage: "arrow.down.left.circle").frame(maxWidth: .infinity)
        }
        .help("Xoá gốc đã đặt và đưa đầu laser (tắt) về góc trước-trái bàn cắt")
        .disabled(!grbl.canJog)
        Button { grbl.clearOrigin() } label: { Label("Chỉ xoá gốc đã đặt", systemImage: "xmark.circle").frame(maxWidth: .infinity) }
            .help("X0 Y0 trở lại chỗ đầu laser lúc bật máy, đầu laser không di chuyển")
            .disabled(!grbl.canJog || !grbl.originIsSet)
    }

    // MARK: Khí thổi

    private var airNote: String {
        guard project.airEnabled else { return "Tắt" }
        return (project.airCommand == "M7" ? grbl.airMist : grbl.airFlood) == true ? "Đang thổi" : "Tự động"
    }

    @ViewBuilder private var air: some View {
        Toggle("Máy có khí thổi tự động", isOn: $project.airEnabled)
        if project.airEnabled {
            HStack { Text("Lệnh bật"); HeroTabs("Lệnh bật", selection: $project.airCommand, options: [("M8", "M8"), ("M7", "M7")]) }
            HStack {
                Button("Bật khí") { grbl.setAir(true, command: project.airCommand) }
                Button("Tắt khí") { grbl.setAir(false, command: project.airCommand) }
            }
            .disabled(!grbl.isConnected)
            Text("Máy báo \"Đang thổi\" mà bơm không chạy: kiểm tra dây cắm bơm vào cổng Air trên bo, hoặc đổi M7/M8.")
                .font(.small).foregroundStyle(.secondary)
        } else {
            Text("Bo mạch S10 gốc không có cổng khí thổi – bật/tắt bơm bằng công tắc của bơm.")
                .font(.small).foregroundStyle(.secondary)
        }
    }

    private func jogButton(_ icon: String, _ dx: Double, _ dy: Double) -> some View {
        Button { grbl.jogStepDir(dx, dy) } label: {
            Image(systemName: icon).frame(width: 34)
        }
        .buttonStyle(.hero(icon: true))
        .disabled(!grbl.canJog)
    }

    private func stepRow(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(n)").font(.small.bold()).foregroundStyle(.white)
                .frame(width: 18, height: 18).background(Circle().fill(Hero.accent))
            Text(text).font(.small).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Xem trước bàn máy

struct BedPreview: View {
    @ObservedObject var go: GoTo
    @AppStorage("spots") private var spots = "[]"
    @EnvironmentObject var grbl: GrblController
    @EnvironmentObject var project: ProjectModel
    // Phóng to / thu nhỏ bàn làm việc
    @LState private var zoom: Double = 1            // 1 = vừa cả bàn
    @LState private var center: CGPoint? = nil      // tâm khung nhìn (mm toạ độ máy); nil = giữa bàn
    @LState private var dragStart: CGPoint? = nil
    @LState private var pinchStart: Double? = nil
    // Đo khoảng cách bằng chuột (toạ độ máy, mm)
    @LState private var measureMode = false
    @LState private var measure: (a: CGPoint, b: CGPoint)? = nil
    @LState private var snapCache: [CGPoint] = []

    private let zMin = 0.5, zMax = 40.0

    /// Khung bao thiết kế theo toạ độ máy (mm), đã cộng gốc làm việc.
    private var designBounds: CGRect? {
        let j = project.job
        if let c = j.bounds, project.layers.allSatisfy(\.enabled) { return c.offsetBy(dx: grbl.wcoX, dy: grbl.wcoY) }   // trường hợp thường gặp: đã tính sẵn
        let b = j.builder
        var r: CGRect? = nil
        func add(_ p: CGPoint) {
            let q = CGPoint(x: p.x + grbl.wcoX, y: p.y + grbl.wcoY)
            r = r.map { $0.union(CGRect(origin: q, size: .zero)) } ?? CGRect(origin: q, size: .zero)
        }
        for L in j.layers {
            if let R = L.raster {
                add(b.m(CGPoint(x: R.rect.minX, y: R.rect.minY)))
                add(b.m(CGPoint(x: R.rect.maxX, y: R.rect.maxY)))
            }
            for poly in L.polylines { for v in poly { add(b.m(v)) } }
        }
        return r
    }

    /// Các điểm để bắt dính khi đo (toạ độ máy): đỉnh nét, góc ảnh, tâm lỗ may, gốc X0 Y0.
    private func snapPoints() -> [CGPoint] {
        let job = project.job, b = job.builder
        var out: [CGPoint] = [CGPoint(x: grbl.wcoX, y: grbl.wcoY)]
        func add(_ p: CGPoint) { let q = b.m(p); out.append(CGPoint(x: q.x + grbl.wcoX, y: q.y + grbl.wcoY)) }
        for L in job.layers where L.enabled {
            if let R = L.raster {
                for p in [CGPoint(x: R.rect.minX, y: R.rect.minY), CGPoint(x: R.rect.maxX, y: R.rect.minY),
                          CGPoint(x: R.rect.minX, y: R.rect.maxY), CGPoint(x: R.rect.maxX, y: R.rect.maxY)] { add(p) }
            }
            if L.kind == .line && L.stitch { for (c, _) in L.stitchHoles { add(c) } }
            for poly in L.polylines { for v in GCodeBuilder.simplify(poly, tolerance: 0.05) { add(v) } }
        }
        return out
    }

    private func baseK(_ size: CGSize) -> Double {
        let t = Double(RulerOverlay.thick)
        return min((size.width - t) / project.bedW, (size.height - t) / project.bedH) * 0.96
    }

    private func setZoom(_ z: Double) { zoom = min(zMax, max(zMin, z)) }

    private func fitDesign(_ size: CGSize) {
        guard let r = designBounds, r.width > 0 || r.height > 0 else { return }
        let w = max(r.width, 5) * 1.25, h = max(r.height, 5) * 1.25
        let t = Double(RulerOverlay.thick)
        let k = min((size.width - t) / w, (size.height - t) / h)
        setZoom(k / baseK(size))
        center = CGPoint(x: r.midX, y: r.midY)
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let W = project.bedW, H = project.bedH
            let k = baseK(size) * zoom
            let c = center ?? CGPoint(x: W / 2, y: H / 2)
            // vùng nhìn chừa chỗ cho thước ở cạnh trên và cạnh trái
            let t = Double(RulerOverlay.thick)
            let ox = t + (size.width - t) / 2 - c.x * k
            let oy = t + (size.height - t) / 2 - (H - c.y) * k

            ZStack(alignment: .bottomTrailing) {
                ZStack {
                // bàn + thiết kế: chỉ vẽ lại khi thiết kế, khung nhìn hoặc gốc đổi
                // (trước đây vẽ lại cả ảnh khắc và hàng nghìn điểm nét mỗi khi máy trả lời → app treo khi chạy job)
                DesignCanvas(project: project, revision: project.revision, k: k, ox: ox, oy: oy,
                             wx: grbl.wcoX, wy: grbl.wcoY)
                    .equatable()
                Canvas { ctx, _ in
                    func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: ox + x * k, y: oy + (H - y) * k) }
                    let wx = grbl.wcoX, wy = grbl.wcoY
                    func wpt(_ x: Double, _ y: Double) -> CGPoint { pt(x + wx, y + wy) }
                    // điểm đã lưu và điểm đang nhập
                    for s in Spot.load(spots) {
                        let b = s.onBed(wx, wy), p = pt(b.x, b.y)
                        ctx.fill(Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)), with: .color(Hero.accent))
                        ctx.draw(Text(s.name).font(.caption2).foregroundColor(Color(red: 0.12, green: 0.39, blue: 0.68)), at: CGPoint(x: p.x + 6, y: p.y - 7), anchor: .leading)
                    }
                    if let s = go.spot {
                        let b = s.onBed(wx, wy), p = pt(b.x, b.y)
                        var t = Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12))
                        for (dx, dy) in [(1.0, 0.0), (-1, 0), (0, 1), (0, -1)] { t.move(to: CGPoint(x: p.x + dx * 3, y: p.y + dy * 3)); t.addLine(to: CGPoint(x: p.x + dx * 11, y: p.y + dy * 11)) }
                        ctx.stroke(t, with: .color(Hero.accent), lineWidth: 1.5)
                    }
                    // đầu laser
                    let head = wpt(grbl.posX, grbl.posY)
                    ctx.stroke(Path(ellipseIn: CGRect(x: head.x - 5, y: head.y - 5, width: 10, height: 10)), with: .color(.orange), lineWidth: 2)
                    // dấu gốc làm việc X0 Y0
                    let o = wpt(0, 0)
                    var cross = Path()
                    cross.move(to: CGPoint(x: o.x - 6, y: o.y)); cross.addLine(to: CGPoint(x: o.x + 6, y: o.y))
                    cross.move(to: CGPoint(x: o.x, y: o.y - 6)); cross.addLine(to: CGPoint(x: o.x, y: o.y + 6))
                    ctx.stroke(cross, with: .color(.blue), lineWidth: 1.5)
                    ctx.draw(Text("X0 Y0").font(.caption2).foregroundColor(.blue), at: CGPoint(x: o.x + 18, y: o.y - 8))
                }
                // thước mm ở cạnh trên và cạnh trái (toạ độ bàn máy)
                RulerOverlay(k: k, ox: ox, oy: oy, bedW: W, bedH: H,
                             head: CGPoint(x: grbl.posX + grbl.wcoX, y: grbl.posY + grbl.wcoY),
                             origin: CGPoint(x: grbl.wcoX, y: grbl.wcoY), design: designBounds)
                    .allowsHitTesting(false)
                if let m = measure {
                    MeasureOverlay(a: CGPoint(x: ox + m.a.x * k, y: oy + (H - m.a.y) * k),
                                   b: CGPoint(x: ox + m.b.x * k, y: oy + (H - m.b.y) * k), mmA: m.a, mmB: m.b)
                        .allowsHitTesting(false)
                }
                }
                .contentShape(Rectangle())
                // kéo chuột để di chuyển khung nhìn
                // kéo chuột để di chuyển khung nhìn; chế độ Đo (hoặc giữ ⌥) thì kéo để đo
                .gesture(DragGesture(minimumDistance: 2)
                    .onChanged { v in
                        let flags = NSEvent.modifierFlags
                        if measureMode || flags.contains(.option) {
                            if dragStart == nil { dragStart = c; snapCache = snapPoints() }
                            func mm(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - ox) / k, y: H - (p.y - oy) / k) }
                            func snap(_ p: CGPoint) -> CGPoint {
                                let tol = 8 / k
                                var best = p, bd = tol
                                for q in snapCache { let d = hypot(q.x - p.x, q.y - p.y); if d < bd { bd = d; best = q } }
                                return best
                            }
                            let a = snap(mm(v.startLocation))
                            var b = mm(v.location)
                            if flags.contains(.shift) {
                                // giữ ⇧: khoá theo góc 0° / 45° / 90°
                                let ang = atan2(b.y - a.y, b.x - a.x), r = hypot(b.x - a.x, b.y - a.y)
                                let q = (ang / (.pi / 4)).rounded() * (.pi / 4)
                                b = CGPoint(x: a.x + r * cos(q), y: a.y + r * sin(q))
                            } else { b = snap(b) }
                            measure = (a, b)
                            return
                        }
                        let s = dragStart ?? c
                        if dragStart == nil { dragStart = c }
                        center = CGPoint(x: s.x - v.translation.width / k, y: s.y + v.translation.height / k)
                    }
                    .onEnded { _ in dragStart = nil; snapCache = [] })
                // chụm 2 ngón trên trackpad để phóng to / thu nhỏ
                .simultaneousGesture(MagnificationGesture()
                    .onChanged { m in
                        let s = pinchStart ?? zoom
                        if pinchStart == nil { pinchStart = zoom }
                        setZoom(s * Double(m))
                    }
                    .onEnded { _ in pinchStart = nil })
                .onTapGesture(count: 2) { fitDesign(size) }

                // chọn điểm cho "Đi tới toạ độ": chỉ điền số, không tự di chuyển đầu laser
                if go.picking {
                    ClickCatcher { q in
                        let raw = CGPoint(x: (q.x - ox) / k, y: H - (q.y - oy) / k)
                        var p = raw, d = 8 / k
                        for s in snapPoints() { let e = hypot(s.x - raw.x, s.y - raw.y); if e < d { d = e; p = s } }
                        p = CGPoint(x: min(W, max(0, p.x)), y: min(H, max(0, p.y)))
                        go.fill(Spot(x: p.x, y: p.y).converted(fromOrigin: go.fromOrigin, grbl.wcoX, grbl.wcoY))
                        go.picking = false
                    }
                }

                // thanh phóng to / thu nhỏ
                HStack(spacing: 6) {
                    Button { measureMode.toggle(); if !measureMode { measure = nil } } label: { Label("Đo", systemImage: "ruler") }
                    .buttonStyle(.hero(measureMode ? .primary : .ghost)).accessibilityAddTraits(measureMode ? .isSelected : [])
                    .help("Đo khoảng cách: kéo chuột trên bàn (hoặc giữ ⌥ rồi kéo bất cứ lúc nào). Tự bắt dính vào điểm của thiết kế; giữ ⇧ để đo thẳng ngang / dọc / 45°")
                    if measure != nil {
                        Button { measure = nil } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.hero(.ghost, icon: true)).help("Xoá số đo")
                    }
                    Line(vertical: true)
                    Button { setZoom(zoom / 1.5) } label: { Image(systemName: "minus.magnifyingglass") }.buttonStyle(.hero(.ghost, icon: true))
                        .help("Thu nhỏ (⌘ −)").keyboardShortcut("-", modifiers: .command)
                    Text("\(Int((zoom * 100).rounded())) %").font(.small).monospacedDigit().frame(minWidth: 42)
                    Button { setZoom(zoom * 1.5) } label: { Image(systemName: "plus.magnifyingglass") }.buttonStyle(.hero(.ghost, icon: true))
                        .help("Phóng to (⌘ +)").keyboardShortcut("=", modifiers: .command)
                    Line(vertical: true)
                    Button("Vừa bàn") { zoom = 1; center = nil }.buttonStyle(.hero(.ghost))
                        .help("Xem cả bàn làm việc (⌘ 0)").keyboardShortcut("0", modifiers: .command)
                    Button("Vừa thiết kế") { fitDesign(size) }.buttonStyle(.hero(.ghost))
                        .help("Phóng tới vùng thiết kế (⌘ 9) · hoặc nhấp đúp lên bàn")
                        .keyboardShortcut("9", modifiers: .command)
                        .disabled(designBounds == nil)
                }
                .controlSize(.small)
                .padding(4)
                .background(Capsule().fill(Hero.surface).shadow(color: .black.opacity(0.12), radius: 6, y: 2)).overlay(Capsule().strokeBorder(Hero.line))
                .padding(10).padding(.top, 20)                       // dưới thước; góc trên-phải ít che hình vì gốc nằm dưới-trái
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
            .clipped()
        }
        .background(Hero.surface)
    }
}

/// Đường đo: 2 đầu, khoảng cách, ΔX, ΔY, góc.
struct MeasureOverlay: View {
    let a, b: CGPoint          // điểm trên màn hình
    let mmA, mmB: CGPoint      // toạ độ máy (mm)

    var body: some View {
        Canvas { ctx, _ in
            let col = Color.purple
            var p = Path(); p.move(to: a); p.addLine(to: b)
            ctx.stroke(p, with: .color(.white), lineWidth: 3)
            ctx.stroke(p, with: .color(col), lineWidth: 1.5)
            // đường gióng ΔX / ΔY
            var g = Path(); g.move(to: a); g.addLine(to: CGPoint(x: b.x, y: a.y)); g.addLine(to: b)
            ctx.stroke(g, with: .color(col.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            for q in [a, b] {
                ctx.fill(Path(ellipseIn: CGRect(x: q.x - 3.5, y: q.y - 3.5, width: 7, height: 7)), with: .color(col))
                ctx.stroke(Path(ellipseIn: CGRect(x: q.x - 3.5, y: q.y - 3.5, width: 7, height: 7)), with: .color(.white), lineWidth: 1)
            }
            let dx = mmB.x - mmA.x, dy = mmB.y - mmA.y
            let d = hypot(dx, dy)
            var ang = atan2(dy, dx) * 180 / .pi
            if ang < 0 { ang += 360 }
            let text = String(format: "%.2f mm", d)
            let sub = String(format: "ΔX %.2f · ΔY %.2f · %.1f°", dx, dy, ang)
            let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 - 22)
            let r = CGRect(x: mid.x - 78, y: mid.y - 15, width: 156, height: 32)
            ctx.fill(Path(roundedRect: r, cornerRadius: 6), with: .color(Color.black.opacity(0.75)))
            ctx.draw(Text(text).font(.system(size: 12, weight: .semibold)).foregroundColor(.white), at: CGPoint(x: mid.x, y: mid.y - 6))
            ctx.draw(Text(sub).font(.system(size: 9)).foregroundColor(.white.opacity(0.85)), at: CGPoint(x: mid.x, y: mid.y + 8))
        }
    }
}

/// Thước mm dọc cạnh trên (X) và cạnh trái (Y) của khung xem bàn, theo toạ độ máy.
/// Vạch tự dày / thưa theo mức phóng; dải xanh = vùng thiết kế, vạch xanh = gốc X0 Y0, tam giác cam = đầu laser.
struct RulerOverlay: View {
    let k, ox, oy, bedW, bedH: Double
    let head: CGPoint, origin: CGPoint
    let design: CGRect?
    static let thick: CGFloat = 20

    /// Bước vạch nhỏ nhất ≥ 5 px và bước có số ≥ 45 px.
    private func steps() -> (minor: Double, major: Double) {
        let nice: [Double] = [0.5, 1, 2, 5, 10, 20, 50, 100, 200, 500]
        let minor = nice.first { $0 * k >= 5 } ?? 500
        let major = nice.first { $0 * k >= 45 && $0 >= minor * 2 } ?? 500
        return (minor, major)
    }

    var body: some View {
        Canvas { ctx, size in
            let t = Self.thick
            let (minor, major) = steps()
            let mid = major / 2
            let bg = Color(nsColor: .windowBackgroundColor).opacity(0.93)
            let ink = Color(nsColor: .secondaryLabelColor)
            func sx(_ x: Double) -> CGFloat { ox + x * k }
            func sy(_ y: Double) -> CGFloat { oy + (bedH - y) * k }
            func isMultiple(_ v: Double, _ s: Double) -> Bool { abs(v / s - (v / s).rounded()) < 1e-6 }
            func label(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v) }

            // nền thước
            ctx.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: t)), with: .color(bg))
            ctx.fill(Path(CGRect(x: 0, y: 0, width: t, height: size.height)), with: .color(bg))

            // vùng thiết kế
            if let d = design, d.width > 0 || d.height > 0 {
                ctx.fill(Path(CGRect(x: sx(d.minX), y: 0, width: max(1, d.width * k), height: t)), with: .color(.blue.opacity(0.12)))
                ctx.fill(Path(CGRect(x: 0, y: sy(d.maxY), width: t, height: max(1, d.height * k))), with: .color(.blue.opacity(0.12)))
            }

            // X: chỉ vẽ phần nhìn thấy
            let x0 = max(0, ((0 - ox) / k / minor).rounded(.down) * minor)
            let x1 = min(bedW, ((Double(size.width) - ox) / k / minor).rounded(.up) * minor)
            var ticks = Path()
            if x0 <= x1 {
                for x in stride(from: x0, through: x1, by: minor) {
                    let px = sx(x); if px < t { continue }
                    let len: CGFloat = isMultiple(x, major) ? t * 0.55 : isMultiple(x, mid) ? t * 0.38 : t * 0.22
                    ticks.move(to: CGPoint(x: px, y: t)); ticks.addLine(to: CGPoint(x: px, y: t - len))
                    if isMultiple(x, major) {
                        ctx.draw(Text(label(x)).font(.system(size: 9)).foregroundColor(ink), at: CGPoint(x: px + 2, y: 1), anchor: .topLeading)
                    }
                }
            }
            // Y (0 ở dưới, như máy)
            let yA = max(0, (bedH - (Double(size.height) - oy) / k) / minor).rounded(.down) * minor
            let yB = min(bedH, ((bedH - (0 - oy) / k) / minor).rounded(.up) * minor)
            if yA <= yB {
                for y in stride(from: yA, through: yB, by: minor) {
                    let py = sy(y); if py < t { continue }
                    let len: CGFloat = isMultiple(y, major) ? t * 0.55 : isMultiple(y, mid) ? t * 0.38 : t * 0.22
                    ticks.move(to: CGPoint(x: t, y: py)); ticks.addLine(to: CGPoint(x: t - len, y: py))
                    if isMultiple(y, major) {
                        var c = ctx
                        c.translateBy(x: 1, y: py - 2)
                        c.rotate(by: .degrees(-90))
                        c.draw(Text(label(y)).font(.system(size: 9)).foregroundColor(ink), at: .zero, anchor: .topLeading)
                    }
                }
            }
            ctx.stroke(ticks, with: .color(ink), lineWidth: 0.7)

            // gốc X0 Y0 (xanh) và đầu laser (cam)
            var o = Path()
            o.move(to: CGPoint(x: sx(origin.x), y: 0)); o.addLine(to: CGPoint(x: sx(origin.x), y: t))
            o.move(to: CGPoint(x: 0, y: sy(origin.y))); o.addLine(to: CGPoint(x: t, y: sy(origin.y)))
            ctx.stroke(o, with: .color(.blue), lineWidth: 1.2)
            var h = Path()
            let hx = sx(head.x), hy = sy(head.y)
            h.move(to: CGPoint(x: hx, y: t)); h.addLine(to: CGPoint(x: hx - 4, y: t - 7)); h.addLine(to: CGPoint(x: hx + 4, y: t - 7)); h.closeSubpath()
            h.move(to: CGPoint(x: t, y: hy)); h.addLine(to: CGPoint(x: t - 7, y: hy - 4)); h.addLine(to: CGPoint(x: t - 7, y: hy + 4)); h.closeSubpath()
            ctx.fill(h, with: .color(.orange))

            // viền và ô góc
            var edge = Path()
            edge.move(to: CGPoint(x: 0, y: t)); edge.addLine(to: CGPoint(x: size.width, y: t))
            edge.move(to: CGPoint(x: t, y: 0)); edge.addLine(to: CGPoint(x: t, y: size.height))
            ctx.stroke(edge, with: .color(Color.gray.opacity(0.5)), lineWidth: 0.5)
            ctx.fill(Path(CGRect(x: 0, y: 0, width: t, height: t)), with: .color(Color(nsColor: .windowBackgroundColor)))
            ctx.draw(Text("mm").font(.system(size: 8)).foregroundColor(ink), at: CGPoint(x: t / 2, y: t / 2))
        }
    }
}

/// Bàn làm việc + thiết kế. So sánh bằng `revision` và khung nhìn để SwiftUI bỏ qua việc vẽ lại khi không có gì đổi.
struct DesignCanvas: View, Equatable {
    let project: ProjectModel
    let revision: Int
    let k, ox, oy, wx, wy: Double

    static func == (a: DesignCanvas, b: DesignCanvas) -> Bool {
        a.revision == b.revision && a.k == b.k && a.ox == b.ox && a.oy == b.oy && a.wx == b.wx && a.wy == b.wy
    }

    var body: some View {
        Canvas { ctx, _ in
            let W = project.bedW, H = project.bedH
            func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: ox + x * k, y: oy + (H - y) * k) }
            // bàn vẽ theo toạ độ máy; thiết kế ở toạ độ làm việc → cộng WCO
            func wpt(_ x: Double, _ y: Double) -> CGPoint { pt(x + wx, y + wy) }

            // bàn & lưới: 50 mm, khi phóng to thêm lưới 10 mm và 1 mm
            let bed = CGRect(x: ox, y: oy, width: W * k, height: H * k)
            ctx.fill(Path(bed), with: .color(Color(white: 0.97)))
            for (step, shade, minPx) in [(1.0, 0.93, 6.0), (10.0, 0.89, 6.0), (50.0, 0.83, 0.0)] where step * k >= minPx {
                var grid = Path()
                for x in stride(from: 0.0, through: W, by: step) { grid.move(to: pt(x, 0)); grid.addLine(to: pt(x, H)) }
                for y in stride(from: 0.0, through: H, by: step) { grid.move(to: pt(0, y)); grid.addLine(to: pt(W, y)) }
                ctx.stroke(grid, with: .color(Color(white: shade)), lineWidth: 0.5)
            }
            ctx.stroke(Path(bed), with: .color(.gray), lineWidth: 1)

            let job = project.job, b = job.builder
            for L in job.layers.sorted(by: { $0.order < $1.order }) {
                if let R = L.raster {
                    // góc trên-trái ảnh và góc xoay (khi căn theo bản in)
                    let p0 = b.m(R.rect.origin), p1 = b.m(CGPoint(x: R.rect.maxX, y: R.rect.minY)), o = wpt(p0.x, p0.y)
                    let z = hypot(p1.x - p0.x, p1.y - p0.y) / max(1e-9, R.rect.width) * k
                    var c = ctx
                    c.translateBy(x: o.x, y: o.y); c.rotate(by: .radians(-atan2(p1.y - p0.y, p1.x - p0.x)))
                    c.opacity = L.enabled ? 0.85 : 0.2
                    c.draw(Image(decorative: R.image, scale: 1), in: CGRect(x: 0, y: 0, width: R.rect.width * z, height: R.rect.height * z))
                }
                if L.kind == .line && !L.stitch && L.lineMode != .line {
                    // khắc phủ / nét dày: tô vùng sẽ quét
                    var p = Path()
                    for poly in L.polylines where poly.count >= 2 {
                        let q = poly.map(b.m)
                        let closed = hypot(poly[0].x - poly[poly.count - 1].x, poly[0].y - poly[poly.count - 1].y) < 0.05
                        if L.lineMode == .fill && !closed { continue }
                        p.move(to: wpt(q[0].x, q[0].y))
                        for v in q.dropFirst() { p.addLine(to: wpt(v.x, v.y)) }
                        if closed { p.closeSubpath() }
                    }
                    let col = Color(hex: L.color).opacity(L.enabled ? 0.55 : 0.15)
                    if L.lineMode == .fill {
                        ctx.fill(p, with: .color(col), style: FillStyle(eoFill: true))
                    } else {
                        ctx.stroke(p, with: .color(col), style: StrokeStyle(lineWidth: max(1, L.strokeWidth * k), lineCap: .round, lineJoin: .round))
                    }
                    if L.fillOutline { ctx.stroke(p, with: .color(Color(hex: L.color).opacity(L.enabled ? 1 : 0.25)), lineWidth: 1) }
                } else if L.kind == .line && L.stitch {
                    // chỉ mờ (xem trước) + từng lỗ
                    var guide = Path(), holes = Path()
                    let runs = L.stitchRuns
                    for r in runs {
                        for (a, c) in r.threads(L.stitchPattern) {
                            let p = b.m(a), q = b.m(c)
                            guide.move(to: wpt(p.x, p.y)); guide.addLine(to: wpt(q.x, q.y))
                        }
                    }
                    for (c, d) in runs.flatMap({ $0.a + $0.b }) {
                        let shape = GCodeBuilder.holeShape(at: c, dir: d, size: L.stitchSize, shape: L.stitchShape).map(b.m)
                        holes.move(to: wpt(shape[0].x, shape[0].y))
                        for v in shape.dropFirst() { holes.addLine(to: wpt(v.x, v.y)) }
                    }
                    let col = Color(hex: L.color).opacity(L.enabled ? 1 : 0.25)
                    ctx.stroke(guide, with: .color(col.opacity(0.3)), lineWidth: max(0.5, min(3, 0.5 * k)))
                    ctx.stroke(holes, with: .color(col), lineWidth: L.enabled ? 1.2 : 0.6)
                } else if !L.polylines.isEmpty {
                    var p = Path()
                    for poly in L.polylines where !poly.isEmpty {
                        let q = poly.map(b.m)
                        p.move(to: wpt(q[0].x, q[0].y))
                        for v in q.dropFirst() { p.addLine(to: wpt(v.x, v.y)) }
                    }
                    ctx.stroke(p, with: .color(Color(hex: L.color).opacity(L.enabled ? 1 : 0.25)), lineWidth: L.enabled ? 1 : 0.6)
                }
            }
        }
    }
}

extension Color {
    init(hex: String) {
        let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let v = UInt32(h, radix: 16) ?? 0
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

// MARK: - Bảng lớp

/// Chọn vật liệu: nhóm → loại. Chọn xong là áp thông số chuẩn cho mọi lớp.
struct MaterialPanel: View {
    @EnvironmentObject var project: ProjectModel
    @EnvironmentObject var grbl: GrblController
    @LState private var showTest = false
    @LState private var showGuide = false

    private var group: MaterialGroup { project.currentPreset?.materialGroup ?? .leather }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Vật liệu").font(.headline)
                Spacer()
                Button { showGuide.toggle() } label: { Image(systemName: "questionmark.circle") }
                    .buttonStyle(.hero(.ghost, icon: true)).controlSize(.small).help("Quy ước màu và kiểu gia công")
                    .popover(isPresented: $showGuide) { guide }
                Menu {
                    Button("Áp lại số chuẩn cho mọi lớp") { if let p = project.currentPreset { project.apply(p) } }
                    Button("Lưu thành vật liệu mới…") { savePreset() }
                    if project.currentPreset?.factory != nil {
                        Button("Trả về số khởi điểm của app") { project.restoreFactory() }
                    } else {
                        Button("Xoá vật liệu này", role: .destructive) {
                            if let id = project.selectedPresetID { project.deletePreset(id) }
                        }
                    }
                } label: { HeroFace(label: Image(systemName: "ellipsis"), kind: .ghost, icon: true) }
                    .heroMenu().controlSize(.small).fixedSize()
                    .help("Lưu, xoá, khôi phục vật liệu")
            }
            HeroTabs("Nhóm", selection: Binding(
                get: { group },
                set: { g in if g != group, let p = project.materials(in: g).first { project.selectMaterial(p.id) } }),
                options: MaterialGroup.allCases.map { ($0, $0.rawValue) })
            HeroSelect("Loại", selection: Binding(
                get: { project.selectedPresetID },
                set: { id in if let id { project.selectMaterial(id) } }),
                options: project.materials(in: group).map { (Optional($0.id), $0.name) })
            Button { showTest = true } label: { Label("Thử vật liệu này…", systemImage: "square.grid.3x3") }
                .controlSize(.small)
                .disabled(grbl.jobRunning)
                .help("Chạy lưới ô thử quanh thông số chuẩn để tìm số đẹp nhất")
        }
        .card().padding([.horizontal, .top], 12)
        .sheet(isPresented: $showTest) { TestGridSheet().environmentObject(grbl).environmentObject(project) }
    }

    private var guide: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Màu nét trong file quyết định kiểu gia công").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                ForEach([("#FF0000", LaserOp.cut), ("#FF00FF", .stitch), ("#0000FF", .score), ("#000000", .engrave), ("#00E000", .guide)], id: \.0) { c, op in
                    GridRow {
                        RoundedRectangle(cornerRadius: 3).fill(Color(hex: c)).frame(width: 14, height: 14)
                        Text(op.rawValue).bold()
                        Text(op.hint).foregroundStyle(.secondary)
                    }
                }
                GridRow { Color.clear.frame(width: 14, height: 14); Text(LaserOp.fill.rawValue).bold(); Text("Chọn trong lớp. " + LaserOp.fill.hint).foregroundStyle(.secondary) }
                GridRow { Image(systemName: "photo"); Text(LaserOp.image.rawValue).bold(); Text("Ảnh PNG / JPG").foregroundStyle(.secondary) }
            }
            Text("Thứ tự chạy: ảnh, mảng, nét, hằn, lỗ khâu, cắt đứt sau cùng.").foregroundStyle(.secondary)
        }
        .font(.callout).padding(16).foregroundStyle(Hero.text, Hero.muted)
    }

    private func savePreset() {
        let alert = NSAlert()
        alert.messageText = "Tên preset vật liệu"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = "Da mới"
        alert.accessoryView = field
        alert.addButton(withTitle: "Lưu"); alert.addButton(withTitle: "Huỷ")
        if alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty {
            project.saveCurrentAsPreset(name: field.stringValue)
        }
    }
}

struct LayersPanel: View {
    @EnvironmentObject var project: ProjectModel
    /// Kích thước thiết kế, sửa một số thì cả hình phóng / thu theo tỉ lệ.
    private func sizeRow(_ b: CGRect) -> some View {
        HStack(spacing: 6) {
            Text("Kích thước")
            NumberField(value: Binding(get: { (b.width * 100).rounded() / 100 }, set: { project.scaleDesign(by: $0 / ((b.width * 100).rounded() / 100)) }), range: 0.1...2000, step: 0.01, width: 56)
            Text("×")
            NumberField(value: Binding(get: { (b.height * 100).rounded() / 100 }, set: { project.scaleDesign(by: $0 / ((b.height * 100).rounded() / 100)) }), range: 0.1...2000, step: 0.01, width: 56)
            Text("mm")
            Spacer(minLength: 0)
        }
        .font(.small).padding(.horizontal, 16).padding(.bottom, 8)
        .help("Ngang × cao của các lớp đang bật. Sửa một số, cả hình phóng / thu theo tỉ lệ (⌘Z để hoàn tác)")
    }
    private var sortedIDs: [UUID] { project.layers.sorted { $0.order < $1.order }.map(\.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MaterialPanel()
            HStack(spacing: 6) {
                Text("Lớp gia công").font(.headline)
                    .help("Chạy từ trên xuống. Nút ⋯ hoặc chuột phải vào lớp để nhân đôi, xoá, đổi thứ tự.")
                Spacer()
                Button { project.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .help("Hoàn tác (⌘Z)").disabled(!project.canUndo).buttonStyle(.hero(.ghost, icon: true))
                Button { project.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .help("Làm lại (⇧⌘Z)").disabled(!project.canRedo).buttonStyle(.hero(.ghost, icon: true))
                Button { project.clearAll() } label: { Image(systemName: "xmark.bin") }
                    .help("Đóng file / xoá hết các lớp (có thể hoàn tác)").buttonStyle(.hero(.ghost, icon: true))
                    .disabled(project.layers.isEmpty)
            }
            .padding(.leading, 16).padding(.trailing, 12).padding(.top, 10).padding(.bottom, 4)
            if let b = ProjectModel.content(project.layers.filter(\.enabled)), b.width > 0.01, b.height > 0.01 { sizeRow(b) }
            ScrollView {
                LazyVStack(spacing: 8) {
                if project.layers.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "square.3.layers.3d").font(.system(size: 26)).foregroundStyle(.secondary)
                        Text("Chưa có lớp nào").font(.headline)
                        Text("Mở file (⌘O), kéo thả file vào bàn, hoặc thêm chữ và hình từ nút Công cụ.")
                            .font(.small).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 12).card()
                }
                ForEach(sortedIDs, id: \.self) { id in
                    if let L = project.layers.first(where: { $0.id == id }) {
                        // binding theo id (không theo chỉ số) để xoá / đổi thứ tự lớp không bị lỗi
                        LayerRow(layer: Binding(
                            get: { project.layers.first { $0.id == id } ?? L },
                            set: { nv in if let i = project.layers.firstIndex(where: { $0.id == id }) { project.layers[i] = nv } }))
                    }
                }
                }
                .padding(.horizontal, 12).padding(.bottom, 12)
            }
        }
    }
}

/// Mẫu xem trước đường khâu: đoạn thẳng 34 mm, chỉ màu nâu, lỗ màu đen.
struct StitchSwatch: View {
    let layer: LaserLayer
    var body: some View {
        Canvas { ctx, size in
            let k = size.width / 40
            let y = size.height / 2 / k
            let run = GCodeBuilder.stitchRun([CGPoint(x: 3, y: y), CGPoint(x: 37, y: y)], spacing: layer.stitchSpacing,
                                             pattern: layer.stitchPattern, gap: layer.stitchRowGap, flip: layer.stitchFlip)
            func pt(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * k, y: p.y * k) }
            var t = Path(), h = Path()
            for (a, b) in run.threads(layer.stitchPattern) { t.move(to: pt(a)); t.addLine(to: pt(b)) }
            for (c, d) in run.a + run.b {
                h.addLines(GCodeBuilder.holeShape(at: c, dir: d, size: layer.stitchSize, shape: layer.stitchShape).map(pt))
            }
            ctx.stroke(t, with: .color(Color(red: 0.72, green: 0.42, blue: 0.15)), style: StrokeStyle(lineWidth: 0.7 * k, lineCap: .round))
            ctx.stroke(h, with: .color(.black), lineWidth: 1)
        }
        .frame(height: layer.stitchPattern.twoRows ? min(90, max(48, layer.stitchRowGap * 8 + 24)) : 30)
        .background(Color(red: 0.96, green: 0.9, blue: 0.8)).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .help("Xem trước: chỉ nhìn từ mặt trước")
    }
}

struct LayerRow: View {
    @Binding var layer: LaserLayer
    @EnvironmentObject var project: ProjectModel
    @EnvironmentObject var grbl: GrblController

    private var gray: Bool { layer.kind == .image && layer.dither == .grayscale }
    @LState private var showAdjust = false
    @LState private var showScan = false
    @LState private var showDetail = false
    @LState private var showCut = false
    @AppStorage("advancedCut") private var advanced = true

    private func adjustRow(_ title: String, _ v: Binding<Double>, _ r: ClosedRange<Double>, _ step: Double, help: String) -> some View {
        HStack {
            Text(title).frame(width: 74, alignment: .leading)
            HeroSlider(value: v, in: r, step: step)
            NumberField(value: v, range: r, step: step, width: 48)
        }
        .help(help)
    }

    private func setCurve(_ c: [Double]) { layer.setGrayCurve(c) }

    /// Tinh chỉnh cách chạy của lớp nét.
    @ViewBuilder private var lineControls: some View {
        if layer.stitch || layer.lineMode == .line {
            Toggle("Công suất cố định (M3)", isOn: $layer.constantPower)
                .font(.small)
                .help("Bật: laser giữ đúng công suất đặt cả khi máy chạy chậm ở góc, đoạn ngắn, lỗ nhỏ – nét đều, lỗ thủng chắc. Tắt (M4): công suất giảm theo tốc độ thực tế, góc đỡ cháy hơn nhưng ở công suất thấp laser có thể không phát tia.")
        }
        if layer.op == .engrave {
            Toggle("Nét dày (quét dải rộng dọc mỗi nét)", isOn: Binding(
                get: { layer.lineMode == .thick }, set: { layer.lineMode = $0 ? .thick : .line }))
                .font(.small)
        }
        if !layer.stitch && layer.lineMode != .line {
            VStack(alignment: .leading, spacing: 4) {
                if layer.lineMode == .thick {
                    HStack {
                        Text("Bề rộng nét").frame(width: 72, alignment: .leading)
                        NumberField(value: $layer.strokeWidth, range: 0.1...10, step: 0.1, width: 48)
                        Text("mm")
                    }
                }
                HStack {
                    Text("Khoảng dòng").frame(width: 72, alignment: .leading)
                    NumberField(value: $layer.dpi, range: 50...500, step: 1, width: 48)
                    Text(String(format: "dpi = %.3f mm", layer.lineInterval))
                }
                .help("Khoảng cách giữa 2 dòng quét. 254 dpi = 0.1 mm (phủ kín, đậm); 170 dpi ≈ 0.15 mm (nhanh hơn, nhạt hơn)")
                Toggle("Khắc 2 chiều (nhanh hơn)", isOn: $layer.bidirectional)
                Toggle("Chạy thêm đường viền sau khi phủ (mép sắc)", isOn: $layer.fillOutline)
                if layer.lineMode == .fill && !layer.polylines.contains(where: { $0.count > 2 && hypot($0[0].x - $0[$0.count - 1].x, $0[0].y - $0[$0.count - 1].y) < 0.05 }) {
                    Text("Lớp này không có hình khép kín – chọn kiểu Khắc nét rồi bật \"Nét dày\".").foregroundStyle(Hero.warningText)
                }
            }
            .font(.small)
        }
    }

    /// Kiểu đường khâu, hình lỗ, bước và cỡ lỗ.
    @ViewBuilder private var stitchHoleControls: some View {
        if layer.stitch {
            VStack(alignment: .leading, spacing: 5) {
                StitchSwatch(layer: layer)
                HStack {
                    Text("Đường khâu").frame(width: 72, alignment: .leading)
                    HeroSelect("Đường khâu", selection: $layer.stitchPattern, options: StitchPattern.allCases.map { ($0, $0.rawValue) }).controlSize(.small)
                }
                .help(layer.stitchPattern.hint)
                HStack {
                    Text("Hình lỗ").frame(width: 72, alignment: .leading)
                    HeroSelect("Hình lỗ", selection: $layer.stitchShape, options: StitchShape.allCases.map { ($0, $0.rawValue) }).controlSize(.small)
                }
                .help(layer.stitchShape.hint)
                HStack {
                    Text("Bước / cỡ lỗ").frame(width: 72, alignment: .leading)
                    NumberField(value: $layer.stitchSpacing, range: 1.5...12, step: 0.01, width: 44)
                    Text("/")
                    NumberField(value: $layer.stitchSize, range: 0.3...6, step: 0.1, width: 38)
                    Text("mm").fixedSize()
                    Menu {
                        ForEach([2.7, 3.0, 3.38, 3.85, 4.0, 5.0], id: \.self) { v in
                            Button(String(format: "Bước %g mm", v)) { layer.stitchSpacing = v }
                        }
                    } label: { HeroFace(label: Text("Chuẩn")) }
                    .heroMenu().controlSize(.small).fixedSize()
                    .help("Bước của các bộ đục lỗ da thường gặp")
                }
                .help("Bước = khoảng cách giữa 2 lỗ. Cỡ = đường kính lỗ tròn, hoặc chiều dài vạch / thoi / khe")
                if layer.stitchPattern.twoRows {
                    HStack {
                        Text("Hai hàng cách").frame(width: 72, alignment: .leading)
                        NumberField(value: $layer.stitchRowGap, range: 1...20, step: 0.1, width: 44)
                        Text("mm, nét trong file ở giữa")
                    }
                    if layer.stitchPattern == .zigzag {
                        Toggle("Đổi bên bắt đầu", isOn: $layer.stitchFlip)
                            .help("Bật ở một mặt nếu hai mặt da úp vào nhau mà lỗ bị so le")
                    }
                }
                Toggle("Luôn có lỗ ở góc vuông / góc nhọn", isOn: $layer.stitchCorners)
                    .help("Chia lỗ đều riêng từng cạnh để góc nào cũng có lỗ. Tắt: chia đều cả chu vi")
                Text("\(layer.stitchHoles.count) lỗ" + (layer.stitchShape == .round ? String(format: " · hợp chỉ khoảng %.1f mm", layer.stitchSize * 0.7) : ""))
                    .foregroundStyle(.secondary)
                if let w = layer.stitchMinWeb, w < 0.8 {
                    Label(String(format: "Da giữa hai lỗ chỉ còn %.1f mm, dễ rách. Tăng bước hoặc khoảng cách hàng.", w), systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Hero.warningText).fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.small)
        }
    }

    private func curveBinding(_ i: Int) -> Binding<Double> {
        Binding(get: { layer.grayCurve.indices.contains(i) ? layer.grayCurve[i] : 0 },
                set: { v in
                    var c = layer.grayCurve
                    guard c.indices.contains(i) else { return }
                    c[i] = min(100, max(0, v.rounded()))
                    setCurve(c)
                })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle("", isOn: $layer.enabled).labelsHidden().toggleStyle(HeroSwitch()).accessibilityLabel("Bật lớp \(layer.name)")
                if layer.kind == .image {
                    Image(systemName: "photo")
                } else {
                    Circle().fill(Color(hex: layer.color)).overlay(Circle().strokeBorder(Hero.muted.opacity(0.5))).frame(width: 14, height: 14)
                }
                TextField("Tên", text: $layer.name).textFieldStyle(.plain).font(.body.bold())
                Spacer()
                Menu { editMenu } label: { HeroFace(label: Image(systemName: "ellipsis"), kind: .ghost, icon: true) }
                    .heroMenu().controlSize(.small).fixedSize()
                    .help("Sửa lớp")
            }
            if layer.kind == .line {
                HeroSelect("Kiểu", selection: Binding(get: { layer.op }, set: { project.setOp(layer.id, $0) }),
                           options: LaserOp.lineOps.map { ($0, $0.rawValue) })
                .help(layer.op.hint)
            }
            if layer.op == .guide {
                Text(layer.op.hint).font(.small).foregroundStyle(.secondary)
            } else {
                summary
                stitchHoleControls
                if layer.kind == .image {
                    Button { project.previewLayerID = layer.id } label: {
                        Label("Xem & chỉnh ảnh sẽ khắc", systemImage: "eye")
                    }
                    .controlSize(.small)
                }
                Accordion("Tinh chỉnh", isOpen: $showDetail) { details }
            }
        }
        .card(12)
        .opacity(layer.enabled ? 1 : 0.6)
        .contextMenu { editMenu }
    }

    /// Một dòng: thông số đang dùng + đã thử hay chưa.
    @ViewBuilder private var summary: some View {
        let name = project.currentPreset?.name ?? ""
        if layer.power == 0 {
            Text("Vật liệu này không \(layer.op.rawValue.lowercased()) được bằng laser 10 W.").font(.small).foregroundStyle(Hero.warningText)
        } else {
            HStack(spacing: 6) {
                Text(String(format: "%g %% · %g mm/phút · %d lần", layer.power, layer.speed, layer.passes))
                    .monospacedDigit().lineLimit(1)
                Spacer(minLength: 0)
                if !project.isStandard(layer) {
                    Chip(text: "Đã chỉnh", tone: .warning).help("Khác số chuẩn của \(name)")
                } else if project.currentPreset?.isTested(layer.op) == true {
                    Chip(text: "Đã thử", icon: "checkmark", tone: .success).help("Số đã thử đạt trên máy")
                } else {
                    Chip(text: "Chưa thử").help("Số khởi điểm: chạy thử trên miếng vụn trước")
                }
            }
            .font(.small)
            if !showDetail, let n = cutNote { Text("Nâng cao: " + n).font(.small).foregroundStyle(Hero.accentText).lineLimit(1) }
        }
    }

    /// Tuỳ chọn nâng cao đang bật, hiện cả khi mục đang đóng.
    private var cutNote: String? {
        let c = layer.cut
        var n: [String] = []
        if layer.kind == .line && !layer.stitch {
            if layer.lineMode == .line {
                if c.kerf > 0 { n.append("bù \(String(format: "%g", c.kerf))") }
                if c.tabs > 0 { n.append("\(c.tabs) cầu nối") }
                if c.dashed { n.append("chấm") }
                if c.overcut > 0 { n.append("cắt lố") }
                if c.leadIn > 0 { n.append("vào dao") }
            } else {
                if c.scanAngle != 0 { n.append("\(Int(c.scanAngle))°") }
                if c.crossHatch { n.append("2 lượt") }
            }
        }
        return n.isEmpty ? nil : n.joined(separator: ", ")
    }

    @ViewBuilder private var details: some View {
            if gray {
                Text("Công suất (%) theo độ đậm của ảnh").font(.small)
                HStack(spacing: 4) {
                    ForEach(0..<5, id: \.self) { i in
                        VStack(spacing: 1) {
                            TextField("", value: curveBinding(i), format: .number)
                                .multilineTextAlignment(.center).frame(width: 46)
                            Text(LaserLayer.grayCurveLabels[i]).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                HStack {
                    Button("Nối thẳng") { setCurve(LaserLayer.linearCurve(layer.grayCurve.first ?? 5, layer.grayCurve.last ?? layer.power)) }
                        .help("Đặt 3 mức giữa nằm đều giữa Rất nhạt và Đen")
                    Button("Chạy dải thử 10 mức xám…") { project.requestGrayStrip(layer.id) }
                        .disabled(!grbl.canJog)
                        .help("Khắc 10 ô từ nhạt tới đen để so với ảnh và chỉnh bảng công suất")
                }
                .controlSize(.small)
            } else {
                HStack {
                    Text("Công suất").frame(width: 70, alignment: .leading)
                    HeroSlider(value: $layer.power, in: 0...100, step: 1)
                    NumberField(value: $layer.power, range: 0...100, step: 0.5, width: 48)
                    Text("%").font(.small)
                }
            }
            HStack {
                Text("Tốc độ").frame(width: 70, alignment: .leading)
                TextField("", value: $layer.speed, format: .number).frame(width: 70)
                Text("mm/phút").font(.small).fixedSize()
                Spacer(minLength: 0)
            }
            HStack {
                HeroStepper("Số lần: \(layer.passes)", value: $layer.passes, in: 1...10)
                Spacer(minLength: 0)
                HeroStepper("Thứ tự: \(layer.order)", value: $layer.order, in: 0...99)
                    .help("Lớp có số nhỏ chạy trước")
            }
            .font(.small)
            Toggle(project.airEnabled ? "Thổi khí khi chạy lớp này" : "Thổi khí (đang tắt – bật \"Máy có khí thổi tự động\" ở cột trái)",
                   isOn: $layer.airAssist).font(.small).disabled(!project.airEnabled)
            if layer.kind == .line { lineControls }
            if advanced { Accordion("Nâng cao", isOpen: $showCut, note: cutNote) { CutOptionsView(layer: $layer) } }
            if layer.kind == .image {
                HStack {
                    HeroSelect("Dither", selection: $layer.dither, options: DitherMode.allCases.map { ($0, $0.rawValue) })
                    TextField("dpi", value: $layer.dpi, format: .number).frame(width: 55)
                    Text("dpi").font(.small)
                }
                Text(String(format: "Khoảng dòng %.3f mm · chạy đà %.1f mm mỗi đầu (tự tính theo tốc độ)",
                            layer.lineInterval, project.builder.overscanFor(speed: layer.speed)))
                    .font(.caption2).foregroundStyle(.secondary)
                Accordion("Chỉnh ảnh (sáng, tương phản, gamma)", isOpen: $showAdjust) {
                    adjustRow("Độ sáng", $layer.brightness, -100...100, 1, help: "Dương = sáng hơn (đốt ít hơn)")
                    adjustRow("Tương phản", $layer.contrast, -100...100, 1, help: "Dương = tách tông rõ hơn")
                    adjustRow("Gamma", $layer.gamma, 0.3...3, 0.05, help: "> 1 làm tông giữa đậm hơn, < 1 nhạt hơn")
                    HStack {
                        Toggle("Âm bản", isOn: $layer.negative)
                        Spacer()
                        Button("Mặc định") { layer.resetToneAdjust() }.controlSize(.small)
                    }
                }
                .font(.small)
                Accordion("Quét", isOpen: $showScan) {
                    Toggle("Khắc 2 chiều (nhanh hơn)", isOn: $layer.bidirectional)
                        .help("Tắt = chỉ đốt khi đi một chiều: chậm gần gấp đôi nhưng nét hơn nếu máy bị lệch khi đổi chiều")
                    if layer.bidirectional {
                        HStack {
                            Text("Bù lệch 2 chiều").frame(width: 100, alignment: .leading)
                            NumberField(value: $layer.scanOffset, range: -1...1, step: 0.01, width: 56)
                            Text("mm").font(.small)
                        }
                        .help("Nếu cạnh dọc bị răng cưa / bóng mờ: khắc thử rồi chỉnh vài phần trăm mm cho 2 chiều khớp nhau")
                    }
                }
                .font(.small)
                Text(gray
                     ? "Thang xám: chạy dải thử, xem ô nào khớp tông Nhạt/Giữa/Đậm của ảnh rồi nhập công suất ô đó. Da: thử 127–170 dpi, 5–35 %."
                     : "Dither: mọi chấm cùng công suất, đậm nhạt nhờ chấm dày/thưa. Da: thử 127–170 dpi, 25–35 %. Công suất cao làm chấm loang thành mảng đều màu.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            HStack {
                Button("Thử đạt – lưu làm chuẩn") { project.saveLayerAsStandard(layer) }
                    .help("Ghi số đang dùng thành chuẩn \(layer.op.rawValue) của \(project.currentPreset?.name ?? "vật liệu") và đánh dấu Đã thử")
                    .disabled(layer.power == 0 || project.currentPreset == nil)
                Button("Về số chuẩn") { project.resetLayer(layer.id) }.disabled(project.isStandard(layer))
            }
            .controlSize(.small)
    }

    @ViewBuilder private var editMenu: some View {
        let id = layer.id
        Button { project.moveLayer(id, by: -1) } label: { Label("Lên trên (chạy sớm hơn)", systemImage: "arrow.up") }
            .disabled(!project.canMoveLayer(id, by: -1))
        Button { project.moveLayer(id, by: 1) } label: { Label("Xuống dưới (chạy muộn hơn)", systemImage: "arrow.down") }
            .disabled(!project.canMoveLayer(id, by: 1))
        Divider()
        if layer.text != nil {
            Button { NotificationCenter.default.post(name: .openTool, object: ToolSheet.text(id)) } label: { Label("Sửa chữ…", systemImage: "character.cursor.ibeam") }
        }
        if layer.kind == .image {
            Button { NotificationCenter.default.post(name: .openTool, object: ToolSheet.trace(id)) } label: { Label("Dò nét thành đường cắt…", systemImage: "scribble") }
        }
        Button { project.duplicateLayer(id) } label: { Label("Nhân đôi lớp", systemImage: "plus.square.on.square") }
        Button { project.resetLayer(id) } label: { Label("Về số chuẩn của vật liệu", systemImage: "arrow.counterclockwise") }
        Divider()
        Button(role: .destructive) { project.deleteLayer(id) } label: { Label("Xoá lớp", systemImage: "trash") }
    }
}

/// Ô nhập số: gõ trực tiếp (Enter hoặc rời ô để nhận), tự giới hạn trong khoảng cho phép.
struct NumberField: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    var width: CGFloat = 48

    var body: some View {
        TextField("", value: Binding(
            get: { value },
            set: { value = min(range.upperBound, max(range.lowerBound, ($0 / step).rounded() * step)) }),
                  format: .number.precision(.fractionLength(0...2)))
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .frame(width: width)
    }
}

/// Chọn dòng chạy tiếp cho job dở.
struct ResumeSheet: View {
    @EnvironmentObject var grbl: GrblController
    @Environment(\.dismiss) private var dismiss
    @LState private var start: Double = 0
    @LState private var lines: [String] = []
    @LState private var restoreOrigin = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Chạy tiếp job dở").font(.system(size: 17, weight: .semibold))
            if let r = grbl.resumeInfo {
                Text(String(format: "%@ · máy đã nhận %d/%d dòng (%.0f %%)", r.fileName, r.done, r.total, r.percent))
                    .font(.callout)
                HStack {
                    Text("Chạy tiếp từ dòng")
                    NumberField(value: $start, range: 0...Double(max(0, lines.count - 1)), step: 1, width: 70)
                    Text(String(format: "/ %d (%.1f %%)", lines.count, start / Double(max(1, lines.count)) * 100))
                        .foregroundStyle(.secondary).monospacedDigit()
                }
                Text("App đã lùi 30 dòng (phần có thể còn trong bộ đệm máy, chưa kịp chạy khi dừng). Đầu laser tắt chạy tới đúng điểm đó rồi đốt tiếp với công suất và tốc độ cũ. Vài đoạn ngắn có thể bị đốt lại; muốn tránh thì tăng số dòng một chút.")
                    .font(.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if lines.indices.contains(Int(start)) {
                    Text("Dòng bắt đầu: \(lines[Int(start)])").font(.system(.caption, design: .monospaced))
                }
                Line()
                Toggle("Đặt lại gốc X0 Y0 như lúc chạy job cũ", isOn: $restoreOrigin)
                Text(String(format: "Gốc cũ: X %.1f  Y %.1f so với chỗ đầu laser lúc bật máy. Nếu máy đã tắt/bật lại: phải bật máy khi đầu laser ở đúng chỗ như lần trước (góc trước-trái), và không xê dịch vật liệu.", r.wcoX, r.wcoY))
                    .font(.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if !grbl.isConnected {
                    Label("Chưa kết nối máy", systemImage: "exclamationmark.triangle").foregroundStyle(Hero.warningText)
                } else if grbl.state == .alarm {
                    Label("Máy đang báo lỗi – bấm Mở khoá ($X) trước", systemImage: "exclamationmark.triangle").foregroundStyle(Hero.warningText)
                }
            }
            HStack {
                Spacer()
                Button("Huỷ") { dismiss() }
                Button("Chạy tiếp") {
                    grbl.continueSavedJob(from: Int(start), restoreOrigin: restoreOrigin)
                    dismiss()
                }
                .buttonStyle(.hero(.primary))
                .disabled(!grbl.canJog || lines.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 460).heroStyle()
        .onAppear {
            lines = JobRecovery.loadLines() ?? []
            if let r = grbl.resumeInfo { start = Double(JobRecovery.suggestedStart(lines, done: r.done)) }
        }
    }
}

/// Xem trước ảnh sẽ khắc và chỉnh ảnh trực tiếp (tương phản %, sáng, gamma, âm bản, dither); lưu vào preset.
struct ImagePreviewPanel: View {
    @Binding var layer: LaserLayer
    var close: () -> Void = {}
    @EnvironmentObject var project: ProjectModel
    @EnvironmentObject var grbl: GrblController
    @LState private var image: CGImage? = nil
    @LState private var stats: PowerStats? = nil
    @LState private var showOriginal = false
    @LState private var generation = 0
    @LState private var busy = false

    /// Đổi khi bất kỳ thông số ảnh nào đổi → tính lại ảnh xem trước.
    private var key: String {
        "\(layer.brightness)|\(layer.contrast)|\(layer.gamma)|\(layer.negative)|\(layer.dither.rawValue)|\(layer.dpi)|\(layer.grayCurve)|" +
        "\(layer.powerContrast)|\(layer.whiteClip)|\(layer.blackPoint)|\(layer.whitePoint)|\(layer.power)|\(layer.localContrast)|\(layer.sharpen)"
    }
    private var gray: Bool { layer.dither == .grayscale }

    private func curveBinding(_ i: Int) -> Binding<Double> {
        Binding(get: { layer.grayCurve.indices.contains(i) ? layer.grayCurve[i] : 0 },
                set: { v in
                    var c = layer.grayCurve
                    guard c.indices.contains(i) else { return }
                    c[i] = min(100, max(0, v.rounded()))
                    layer.setGrayCurve(c)
                })
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "eye")
                Text("Xem & chỉnh ảnh sẽ khắc").font(.headline)
                Text("– \(layer.name)").foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                HeroTabs("Ảnh", selection: $showOriginal, options: [(false, "Sẽ khắc"), (true, "Ảnh gốc")]).frame(width: 180)
                Button("Đóng", action: close).keyboardShortcut(.cancelAction)
            }
            .padding(12)
            Line()
            HStack(spacing: 0) {
                ZStack {
                    Color.white
                    if showOriginal, let R = layer.raster {
                        Image(decorative: R.image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    } else if let img = image {
                        Image(decorative: img, scale: 1).resizable().interpolation(.none).aspectRatio(contentMode: .fit)
                    }
                    if busy { ProgressView().controlSize(.small).padding(8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .border(Color.gray.opacity(0.3))
                .padding(12)
                Rectangle().fill(Hero.line).frame(width: 1)
                ScrollView { controls.padding(14) }
                    .frame(width: 330)
            }
        }
        .heroStyle()
        .onAppear { recompute() }
        .onChange(of: key) { _ in recompute() }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HeroSelect("Dither", selection: $layer.dither, options: DitherMode.allCases.map { ($0, $0.rawValue) })
            HStack {
                Text("Độ phân giải").frame(width: 80, alignment: .leading)
                NumberField(value: $layer.dpi, range: 50...500, step: 1, width: 52)
                Text("dpi").font(.small)
            }
            Line()
            Text("Tông ảnh").font(.subheadline.bold())
            HStack {
                Button {
                    if let r = GCodeBuilder.autoLevels(layer) { layer.blackPoint = r.black; layer.whitePoint = r.white }
                    else { project.notice = "Ảnh gần như một màu – không tự cân tông được." }
                } label: { Label("Tự cân tông", systemImage: "wand.and.stars") }
                .help("Kéo tông tối nhất của ảnh về mức Đen, tông sáng nhất (trừ nền trắng) về mức Rất nhạt → dùng hết bảng công suất")
                Spacer()
                Button("Bỏ") { layer.blackPoint = 0; layer.whitePoint = 100 }
                    .disabled(layer.blackPoint == 0 && layer.whitePoint == 100)
            }
            .controlSize(.small)
            HStack {
                Text("Điểm đen").frame(width: 62, alignment: .leading)
                NumberField(value: $layer.blackPoint, range: 0...99, step: 0.5, width: 44)
                Spacer()
                Text("Điểm trắng")
                NumberField(value: $layer.whitePoint, range: 1...100, step: 0.5, width: 44)
                Text("%").font(.small)
            }
            .help("Tông ảnh gốc từ điểm đen tới điểm trắng được giãn ra hết bảng công suất. 0 và 100 = không giãn")
            row("Ngưỡng trắng", $layer.whiteClip, 50...100, 0.5, unit: "%")
                .help("Chỗ nào trong ảnh gốc sáng từ mức này trở lên thì không đốt – giữ nền da sạch. 100 = tắt")
            row("Tương phản", $layer.contrast, -100...100, 1, unit: "%")
                .help("Tương phản của ảnh: tách tông sáng / tối rõ hơn trước khi đổi ra công suất")
            row("TP cục bộ", $layer.localContrast, 0...100, 1, unit: "%")
                .help("Tương phản cục bộ: tách tông trong từng vùng ~6 mm, vùng xám đều sẽ hiện vân / lông. Thử 30–60 %")
            row("Làm rõ", $layer.sharpen, 0...100, 1, unit: "%")
                .help("Làm rõ chi tiết: nét viền và chi tiết nhỏ rõ hơn. Thử 20–50 %; cao quá sẽ lộ nhiễu")
            row("Độ sáng", $layer.brightness, -100...100, 1, unit: "%")
            row("Gamma", $layer.gamma, 0.3...3, 0.05, unit: "")
            HStack {
                Toggle("Âm bản", isOn: $layer.negative)
                Spacer()
                Button("Đặt lại tông") { layer.resetToneAdjust() }
                    .controlSize(.small)
            }
            Line()
            if gray {
                Text("Công suất (%) theo độ đậm").font(.subheadline.bold())
                row("Tương phản", $layer.powerContrast, -100...100, 1, unit: "%")
                    .help("Tương phản công suất: giãn 3 mức Nhạt / Giữa / Đậm ra xa mức Giữa (dương) hoặc dồn lại (âm). Rất nhạt và Đen giữ nguyên")
                HStack(spacing: 4) {
                    ForEach(0..<5, id: \.self) { i in
                        VStack(spacing: 1) {
                            TextField("", value: curveBinding(i), format: .number)
                                .multilineTextAlignment(.center).frame(width: 50)
                            Text(LaserLayer.grayCurveLabels[i]).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                if layer.powerContrast != 0 {
                    Text("Đốt thật: " + layer.effectiveCurve.map { String(format: "%g", ($0 * 10).rounded() / 10) }.joined(separator: " · ") + " %")
                        .font(.small).foregroundStyle(Hero.warningText)
                }
                HStack {
                    Button("Nối thẳng") {
                        layer.setGrayCurve(LaserLayer.linearCurve(layer.grayCurve.first ?? 5, layer.grayCurve.last ?? layer.power))
                    }
                    Button("Dải thử 10 mức…") { project.requestGrayStrip(layer.id) }
                        .disabled(!grbl.canJog)
                }
                .controlSize(.small)
            } else {
                Text("Công suất").font(.subheadline.bold())
                row("Công suất", $layer.power, 0...100, 0.5, unit: "%")
            }
            Line()
            Text("Biểu đồ công suất").font(.subheadline.bold())
            if let st = stats { PowerHistogramView(stats: st) } else { ProgressView().controlSize(.small) }
            Text(gray
                 ? "Đậm nhạt trong ảnh = công suất thật theo bảng 5 mức. Tăng tương phản để tách tông rõ hơn; gamma > 1 làm tông giữa đậm hơn."
                 : "Mỗi điểm đen = một chấm đốt cùng công suất. Tăng độ sáng nếu ảnh quá dày chấm (dễ cháy loang).")
                .font(.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Line()
            Button {
                project.saveImageSettingsToCurrentPreset(from: layer)
            } label: {
                Label("Lưu vào preset \"\(project.currentPreset?.name ?? "–")\"", systemImage: "square.and.arrow.down")
                    .frame(maxWidth: .infinity)
            }
            .disabled(project.currentPreset == nil)
            .help("Ghi công suất, tốc độ, dpi, dither, tương phản, sáng, gamma, bảng thang xám vào preset đang chọn")
            Button { saveNew() } label: { Text("Lưu thành preset mới…").frame(maxWidth: .infinity) }
        }
    }

    private func row(_ title: String, _ v: Binding<Double>, _ r: ClosedRange<Double>, _ step: Double, unit: String) -> some View {
        HStack {
            Text(title).lineLimit(1).fixedSize().frame(width: 88, alignment: .leading)
            HeroSlider(value: v, in: r, step: step)
            NumberField(value: v, range: r, step: step, width: 52)
            Text(unit).font(.small).frame(width: 14, alignment: .leading)
        }
    }

    /// Tính ảnh xem trước ở luồng nền; chỉ nhận kết quả của lần chỉnh mới nhất (kéo thanh trượt không bị giật).
    private func recompute() {
        generation += 1
        let gen = generation
        let L = layer
        busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            let r = GCodeBuilder.processedPreview(L)
            let st = r.map { PowerStats(counts: $0.counts, total: $0.total, layer: L) }
            DispatchQueue.main.async {
                guard gen == generation else { return }
                image = r?.image; stats = st; busy = false
            }
        }
    }

    private func saveNew() {
        let alert = NSAlert()
        alert.messageText = "Tên preset vật liệu"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = "Da – khắc ảnh"
        alert.accessoryView = field
        alert.addButton(withTitle: "Lưu"); alert.addButton(withTitle: "Huỷ")
        if alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty {
            project.saveCurrentAsPreset(name: field.stringValue)
        }
    }
}

/// Thống kê điểm đốt theo công suất, tính từ ảnh xem trước.
struct PowerStats {
    let gray: Bool
    let top: Double                 // công suất lớn nhất (%)
    let bins: [Double]              // tỉ lệ điểm đốt trong mỗi khoảng công suất 0…top
    let burnedFraction: Double      // phần diện tích ảnh có đốt
    let p10: Double, p90: Double    // 80 % điểm đốt nằm trong khoảng này (%)
    let curve: [Double]

    static let binCount = 30

    init(counts: [Int], total: Int, layer L: LaserLayer) {
        gray = L.dither == .grayscale
        curve = L.effectiveCurve
        top = gray ? max(0.1, curve.max() ?? L.power) : max(0.1, L.power)
        let burned = counts.dropFirst().reduce(0, +)
        burnedFraction = total > 0 ? Double(burned) / Double(total) : 0
        var b = [Double](repeating: 0, count: Self.binCount)
        var pw: [(Double, Int)] = []
        for v in 1...255 where counts[v] > 0 {
            let p = gray ? L.grayPower(Double(v) / 255) : L.power
            pw.append((p, counts[v]))
            b[min(Self.binCount - 1, max(0, Int(p / top * Double(Self.binCount))))] += Double(counts[v])
        }
        bins = burned > 0 ? b.map { $0 / Double(burned) } : b
        pw.sort { $0.0 < $1.0 }
        func pct(_ q: Double) -> Double {
            let target = Double(burned) * q
            var acc = 0.0
            for (p, c) in pw { acc += Double(c); if acc >= target { return p } }
            return pw.last?.0 ?? 0
        }
        p10 = pct(0.1); p90 = pct(0.9)
    }
}

/// Biểu đồ: bao nhiêu phần ảnh sẽ đốt ở mỗi mức công suất. Vạch cam = 5 mức của bảng (sau tương phản công suất).
struct PowerHistogramView: View {
    let stats: PowerStats

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            let peak = max(0.0001, stats.bins.max() ?? 1)
            GeometryReader { geo in
                let bw = geo.size.width / CGFloat(stats.bins.count)
                ZStack(alignment: .bottomLeading) {
                    Rectangle().fill(Color.gray.opacity(0.08))
                    ForEach(stats.bins.indices, id: \.self) { i in
                        let t = (Double(i) + 0.5) / Double(stats.bins.count)
                        Rectangle()
                            .fill(Color(white: max(0, 0.85 - 0.85 * t)))
                            .frame(width: max(1, bw - 1), height: geo.size.height * CGFloat(stats.bins[i] / peak))
                            .offset(x: CGFloat(i) * bw)
                    }
                    if stats.gray {
                        ForEach(stats.curve.indices, id: \.self) { i in
                            Rectangle().fill(Color.orange)
                                .frame(width: 1.5, height: geo.size.height)
                                .offset(x: geo.size.width * CGFloat(stats.curve[i] / stats.top) - 0.75)
                        }
                    }
                }
            }
            .frame(height: 70)
            HStack {
                Text("0 %"); Spacer(); Text(String(format: "%g %%", (stats.top * 10).rounded() / 10))
            }
            .font(.caption2).foregroundStyle(.secondary)
            Group {
                if stats.burnedFraction == 0 {
                    Text("Không có điểm nào được đốt.")
                } else if stats.gray {
                    Text(String(format: "Đốt %.0f %% diện tích ảnh. 80 %% điểm đốt ở %.1f–%.1f %% công suất.",
                                stats.burnedFraction * 100, stats.p10, stats.p90))
                } else {
                    Text(String(format: "Chấm đốt chiếm %.0f %% diện tích, tất cả ở %g %% công suất.",
                                stats.burnedFraction * 100, stats.top))
                }
            }
            .font(.small).fixedSize(horizontal: false, vertical: true)
            if stats.gray {
                Text("Cột dồn về một phía → tăng tương phản / Tự cân tông để dùng hết dải công suất. Vạch cam = 5 mức của bảng.")
                    .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Console

struct ConsoleView: View {
    @EnvironmentObject var grbl: GrblController
    @LState private var cmd = ""

    var body: some View {
        VStack(spacing: 4) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(grbl.log.suffix(200).enumerated()), id: \.offset) { i, line in
                            Text(line).font(.system(size: 11, design: .monospaced)).id(i)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                }
                .onChange(of: grbl.log.count) { _ in
                    proxy.scrollTo(min(grbl.log.count, 200) - 1, anchor: .bottom)
                }
            }
            HStack {
                TextField("Lệnh G-code / GRBL (vd: $$, $X, G0 X10)", text: $cmd)
                    .onSubmit(sendCmd)
                Button("Gửi", action: sendCmd).disabled(!grbl.isConnected)
                MacroMenu()
            }
            .controlSize(.small).padding([.horizontal, .bottom], 10)
        }
        .background(Hero.surface)
    }

    private func sendCmd() {
        let c = cmd.trimmingCharacters(in: .whitespaces)
        guard !c.isEmpty else { return }
        grbl.send(c); cmd = ""
    }
}


// MARK: - Bảng thử vật liệu

struct TestGridSheet: View {
    @EnvironmentObject var grbl: GrblController
    @EnvironmentObject var project: ProjectModel
    @Environment(\.dismiss) private var dismiss
    /// Bài thử: lưới công suất × tốc độ (khắc / cắt), khoảng dòng, bề rộng vết cắt.
    private enum Kind: String, CaseIterable { case engrave = "Khắc", cut = "Cắt", interval = "Khoảng dòng", kerf = "Vết cắt" }
    @LState private var kind = Kind.engrave
    private var mode: GCodeBuilder.TestMode { kind == .cut ? .cut : .engrave }
    @LState private var dMin = 127.0
    @LState private var dMax = 317.0
    @LState private var measured = 99.0
    @LState private var pMin = 10.0
    @LState private var pMax = 50.0
    @LState private var sMin = 1000.0
    @LState private var sMax = 5000.0
    @LState private var cols = 5
    @LState private var rows = 5
    @LState private var cell = 8.0
    @LState private var passes = 1
    @LState private var air = true

    /// Điền khoảng thử quanh số chuẩn của vật liệu đang chọn.
    private func prefill() {
        guard let p = project.currentPreset else { return }
        let s = p.standard(mode == .cut ? .cut : .fill)
        guard s.power > 0 else { return }
        func r50(_ v: Double) -> Double { (v / 50).rounded() * 50 }
        if mode == .cut {
            pMax = min(100, s.power + 10); pMin = max(10, pMax - 40)
            sMin = max(200, r50(s.speed * 0.5)); sMax = max(sMin + 100, r50(s.speed * 1.5))
        } else {
            pMin = max(3, (s.power * 0.5).rounded()); pMax = min(100, (s.power * 1.5).rounded())
            sMin = r50(s.speed * 0.6); sMax = min(6000, r50(s.speed * 1.4))
        }
        passes = s.passes
    }

    private func steps(_ a: Double, _ b: Double, _ n: Int) -> [Double] {
        n <= 1 ? [a] : (0..<n).map { (a + (b - a) * Double($0) / Double(n - 1)).rounded() }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Thử vật liệu: \(project.currentPreset?.name ?? "–")").font(.system(size: 17, weight: .semibold))
                .onAppear { prefill() }
                .onChange(of: kind) { _ in prefill() }
            HeroTabs("Bài thử", selection: $kind, options: Kind.allCases.map { ($0, $0.rawValue) })
            switch kind {
            case .engrave, .cut: powerGrid
            case .interval:
                HStack {
                    Text("Từ"); NumberField(value: $dMin, range: 50...500, width: 50)
                    Text("tới"); NumberField(value: $dMax, range: 50...500, width: 50); Text("dpi")
                    HeroStepper("\(cols) ô", value: $cols, in: 2...10)
                }
                Text("Các ô khắc cùng công suất và tốc độ chuẩn Khắc mảng của vật liệu, chỉ khác khoảng dòng. Số trên ô là dpi. Chọn ô phủ kín mà không bị cháy đậm, rồi nhập dpi đó vào lớp.")
                    .font(.small).foregroundStyle(.secondary)
            case .kerf:
                Text("Cắt một thanh 100 × 15 mm thành 10 miếng bằng số chuẩn Cắt đứt. Xếp khít 10 miếng thành hàng, đo cả hàng bằng thước kẹp rồi nhập số đo.")
                    .font(.small).foregroundStyle(.secondary)
                HStack {
                    Text("Đo được"); NumberField(value: $measured, range: 90...100, step: 0.01, width: 56); Text("mm")
                    Text(String(format: "→ vết cắt %.2f mm", (100 - measured) / 10)).bold()
                    Button("Ghi vào lớp Cắt đứt") {
                        for i in project.layers.indices where project.layers[i].op == .cut { project.layers[i].cut.kerf = ((100 - measured) * 10).rounded() / 100 }
                        dismiss()
                    }.disabled(!project.layers.contains { $0.op == .cut })
                }
            }
            HStack {
                Spacer()
                Button("Huỷ") { dismiss() }
                Button("Chạy bảng thử") {
                    let p = project.currentPreset, b = project.builder
                    if kind == .interval, let q = p?.standard(.fill) {
                        grbl.startJob(b.intervalTest(dpis: steps(dMin, dMax, cols), power: q.power, speed: q.speed), name: "Thử khoảng dòng"); dismiss(); return
                    }
                    if kind == .kerf, let q = p?.standard(.cut) {
                        grbl.startJob(b.kerfTest(power: q.power, speed: q.speed, passes: q.passes, air: air), name: "Đo vết cắt"); dismiss(); return
                    }
                    let g = project.builder.testGrid(mode: mode, powers: steps(pMin, pMax, cols),
                                                     speeds: steps(sMin, sMax, rows), cell: cell,
                                                     passes: passes, air: air)
                    grbl.startJob(g, name: "Bảng thử vật liệu"); dismiss()
                }.buttonStyle(.hero(.primary))
                    .disabled(!grbl.canJog || (kind == .kerf && project.currentPreset?.standard(.cut).power == 0))
            }
        }
        .padding(20)
        .frame(width: 560).heroStyle()
    }

    @ViewBuilder private var powerGrid: some View {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow { Text("Công suất (%)"); TextField("", value: $pMin, format: .number).frame(width: 60)
                          Text("→"); TextField("", value: $pMax, format: .number).frame(width: 60)
                          HeroStepper("\(cols) cột", value: $cols, in: 2...10) }
                GridRow { Text("Tốc độ (mm/phút)"); TextField("", value: $sMin, format: .number).frame(width: 60)
                          Text("→"); TextField("", value: $sMax, format: .number).frame(width: 60)
                          HeroStepper("\(rows) hàng", value: $rows, in: 2...10) }
                GridRow { Text("Cỡ ô (mm)"); TextField("", value: $cell, format: .number).frame(width: 60)
                          Text(""); HeroStepper("Lần: \(passes)", value: $passes, in: 1...10); Toggle("Thổi khí", isOn: $air) }
            }
            let w = Double(cols) * (cell + 3) - 3, h = Double(rows) * (cell + 3) - 3
            Text(String(format: "Kích thước lưới: %.0f × %.0f mm, bắt đầu tại X %.0f Y %.0f (ô Vị trí thiết kế).", w, h, project.offsetX, project.offsetY))
                .font(.small)
            Text("Đọc kết quả: cột trái → phải = công suất tăng; hàng dưới → trên = tốc độ tăng. Số khắc cạnh lưới là công suất (trên) và tốc độ (phải). Nhập ô đẹp nhất vào Tinh chỉnh của lớp rồi bấm Thử đạt – lưu làm chuẩn.")
                .font(.small).foregroundStyle(.secondary)
            if mode == .cut && sMin < 200 {
                Label("Tốc độ cắt dưới 200 mm/phút dễ làm gỗ/giấy bắt lửa – không rời máy.", systemImage: "flame.fill")
                    .foregroundStyle(Hero.dangerText).font(.small)
            }
    }
}

extension Notification.Name {
    static let openTool = Notification.Name("laserapp.openTool")
    static let openFile = Notification.Name("laserapp.openFile")
}
