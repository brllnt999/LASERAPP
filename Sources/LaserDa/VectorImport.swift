import Foundation
import CoreGraphics
import ImageIO

/// Mở các định dạng vector ngoài SVG, đưa hết về `SVGDocument` (mm, trục Y đi xuống).
///  - PDF, AI (có phần PDF): đọc thẳng bằng CoreGraphics.
///  - EPS, PS, AI cũ: Ghostscript đổi sang PDF rồi đọc. Dùng bản cài riêng hoặc bản kèm trong Inkscape.
///  - DXF, PLT / HPGL: bộ đọc riêng bên dưới.
///  - CDR, EMF, WMF: Inkscape đổi sang PDF rồi đọc.
enum VectorImport {
    static let extensions = ["svgz", "pdf", "ai", "eps", "epsf", "ps", "dxf", "plt", "hpgl", "hpg", "cdr", "emf", "wmf"]

    enum Failure: LocalizedError {
        case unreadable(String), needGhostscript, needInkscape(String), unsupported(String), empty
        var errorDescription: String? {
            switch self {
            case .unreadable(let s): return s
            case .needGhostscript: return "Đọc file EPS / PS cần Ghostscript. Cài Inkscape (inkscape.org) là có sẵn, rồi mở lại file."
            case .needInkscape(let e): return "Đọc file .\(e) cần Inkscape. Cài từ inkscape.org rồi mở lại, hoặc xuất file sang SVG / PDF."
            case .unsupported(let s): return s
            case .empty: return "File không có nét vector nào đọc được."
            }
        }
    }

    /// Chạy được ở luồng nền (có thể gọi chương trình ngoài mất vài giây).
    static func load(url: URL) throws -> SVGDocument {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { throw Failure.unreadable("Không đọc được file.") }
        let ext = url.pathExtension.lowercased()
        // ưu tiên nhận dạng theo nội dung: đuôi file hay bị đặt sai
        let head = data.prefix(1024)
        func has(_ s: String) -> Bool { head.range(of: Data(s.utf8)) != nil }
        var doc: SVGDocument
        if data.starts(with: [0x1F, 0x8B]) {
            doc = try SVGParser.parse(data: try run("/usr/bin/gunzip", ["-c"], input: data))
        } else if has("%PDF-") {
            doc = try readPDF(data, allowOutline: true)
        } else if has("%!PS") || data.starts(with: [0xC5, 0xD0, 0xD3, 0xC6]) {
            doc = try readPDF(try ghostscript(data), allowOutline: false)
        } else if has("AC10") && ext == "dwg" {
            throw Failure.unsupported("Chưa đọc được DWG. Trong AutoCAD chọn Save As → DXF rồi mở lại.")
        } else if ext == "dxf" {
            doc = try DXFReader.parse(data)
        } else if ["plt", "hpgl", "hpg"].contains(ext) {
            doc = try HPGLReader.parse(data)
        } else if ["cdr", "emf", "wmf"].contains(ext) {
            doc = try readPDF(try inkscape(url, ext), allowOutline: false)
        } else {
            throw Failure.unsupported("Nội dung file không đúng định dạng .\(ext).")
        }
        simplifyColors(&doc)
        guard !doc.shapes.isEmpty || !doc.rasters.isEmpty else { throw Failure.empty }
        return doc
    }

    // MARK: Chương trình ngoài

    private static func firstExisting(_ paths: [String]) -> String? { paths.first { FileManager.default.isExecutableFile(atPath: $0) } }
    static var ghostscriptPath: String? {
        firstExisting(["/opt/homebrew/bin/gs", "/usr/local/bin/gs",
                       "/Applications/Inkscape.app/Contents/Resources/bin/gs",
                       NSHomeDirectory() + "/Applications/Inkscape.app/Contents/Resources/bin/gs"])
    }
    static var inkscapePath: String? {
        firstExisting(["/Applications/Inkscape.app/Contents/MacOS/inkscape",
                       NSHomeDirectory() + "/Applications/Inkscape.app/Contents/MacOS/inkscape",
                       "/opt/homebrew/bin/inkscape", "/usr/local/bin/inkscape"])
    }

    /// Thư mục tạm riêng cho mỗi lần đổi file, tự xoá khi xong.
    private static func inTemp<T>(_ body: (URL) throws -> T) throws -> T {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("LASERAPP-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        return try body(dir)
    }

    private static func ghostscript(_ data: Data) throws -> Data {
        guard let gs = ghostscriptPath else { throw Failure.needGhostscript }
        return try inTemp { dir in
            let a = dir.appendingPathComponent("in.ps"), b = dir.appendingPathComponent("out.pdf")
            try data.write(to: a)
            // SAFER: file EPS là một chương trình, không cho nó đụng tới file khác. NoOutputFonts: chữ thành đường cong.
            _ = try run(gs, ["-q", "-dSAFER", "-dBATCH", "-dNOPAUSE", "-dEPSCrop", "-dNoOutputFonts", "-dLastPage=1",
                             "-dAutoRotatePages=/None", "-sDEVICE=pdfwrite", "-o", b.path, a.path])
            guard let d = try? Data(contentsOf: b) else { throw Failure.unreadable("Ghostscript không đọc được file này (file hỏng hoặc thiếu phần nội dung).") }
            return d
        }
    }

    private static func inkscape(_ url: URL, _ ext: String) throws -> Data {
        guard let ink = inkscapePath else { throw Failure.needInkscape(ext) }
        return try inTemp { dir in
            let a = dir.appendingPathComponent("in." + ext), b = dir.appendingPathComponent("out.pdf")
            try FileManager.default.copyItem(at: url, to: a)
            _ = try? run(ink, [a.path, "--export-type=pdf", "--export-text-to-path", "--export-filename=" + b.path])
            guard let d = try? Data(contentsOf: b) else { throw Failure.unreadable("Inkscape không đọc được file .\(ext) này. Hãy xuất file sang SVG hoặc PDF.") }
            return d
        }
    }

    @discardableResult
    private static func run(_ tool: String, _ args: [String], input: Data? = nil, timeout: Double = 90) throws -> Data {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        let inp = Pipe()
        p.standardInput = input == nil ? FileHandle.nullDevice : inp
        try p.run()
        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        if let input {
            DispatchQueue.global().async { try? inp.fileHandleForWriting.write(contentsOf: input); try? inp.fileHandleForWriting.close() }
        }
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit(); killer.cancel()
        guard p.terminationStatus == 0 else { throw Failure.unreadable("Không đổi được file (\((tool as NSString).lastPathComponent) báo lỗi \(p.terminationStatus)).") }
        return d
    }

    private static func readPDF(_ data: Data, allowOutline: Bool) throws -> SVGDocument {
        let doc = try PDFReader.parse(data)
        // PDF còn chữ: nhờ Ghostscript đổi chữ thành đường cong rồi đọc lại
        if allowOutline, doc.skippedText > 0, let d = try? ghostscript(data), let better = try? PDFReader.parse(d) { return better }
        return doc
    }

    // MARK: Màu

    private static let standard = ["#FF0000", "#0000FF", "#FF00FF", "#00E000", "#000000"]

    /// Đưa màu gần đúng (vd. đỏ CMYK #ED1C24 của Illustrator) về màu quy ước.
    static func snap(_ c: String) -> String {
        func rgb(_ s: String) -> [Double] { let v = Int(s.dropFirst(), radix: 16) ?? 0; return [Double(v >> 16 & 255), Double(v >> 8 & 255), Double(v & 255)] }
        guard c.count == 7, c.hasPrefix("#") else { return c }
        let a = rgb(c)
        return standard.first { let b = rgb($0); return hypot(hypot(a[0] - b[0], a[1] - b[1]), a[2] - b[2]) < 60 } ?? c
    }

    /// Đưa về màu quy ước; quá nhiều màu thì gộp các màu còn lại thành đen.
    private static func simplifyColors(_ doc: inout SVGDocument) {
        for i in doc.shapes.indices { doc.shapes[i].color = snap(doc.shapes[i].color) }
        let others = Set(doc.shapes.map(\.color)).subtracting(standard)
        if others.count > 6 {
            for i in doc.shapes.indices where others.contains(doc.shapes[i].color) { doc.shapes[i].color = "#000000" }
            doc.notes.append("Gộp \(others.count) màu khác thành đen.")
        }
        var merged: [VectorShape] = []
        for s in doc.shapes {
            if let i = merged.firstIndex(where: { $0.color == s.color && $0.filled == s.filled }) { merged[i].polylines += s.polylines }
            else { merged.append(s) }
        }
        doc.shapes = merged
    }

    // MARK: Dùng chung

    /// Số đoạn thẳng để vẽ đường cong Bézier bậc 3 với sai số `tol`.
    static func cubic(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint, tol: Double) -> [CGPoint] {
        let m = max(hypot(a.x - 2 * b.x + c.x, a.y - 2 * b.y + c.y), hypot(b.x - 2 * c.x + d.x, b.y - 2 * c.y + d.y))
        let n = max(1, min(400, Int((0.75 * m / max(tol, 1e-9)).squareRoot().rounded(.up))))
        return (1...n).map { k in
            let t = Double(k) / Double(n), u = 1 - t
            let w0 = u * u * u, w1 = 3 * u * u * t, w2 = 3 * u * t * t, w3 = t * t * t
            return CGPoint(x: w0 * a.x + w1 * b.x + w2 * c.x + w3 * d.x, y: w0 * a.y + w1 * b.y + w2 * c.y + w3 * d.y)
        }
    }

    /// Cung tròn từ góc `a0`, quét `sweep` (radian).
    static func arc(_ c: CGPoint, _ r: Double, _ a0: Double, _ sweep: Double, tol: Double = 0.02) -> [CGPoint] {
        let step = 2 * acos(max(0.5, 1 - tol / max(r, tol)))
        let n = max(2, min(2000, Int((abs(sweep) / step).rounded(.up))))
        return (0...n).map { let a = a0 + sweep * Double($0) / Double(n); return CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a)) }
    }

    /// Bản vẽ kỹ thuật (Y đi lên, gốc tuỳ ý) → tài liệu sát hình, Y đi xuống. Nối các nét rời chạm nhau.
    static func document(_ groups: [(String, [[CGPoint]])], skippedText: Int, notes: [String]) throws -> SVGDocument {
        let all = groups.flatMap { $0.1.flatMap { $0 } }.filter { $0.x.isFinite && $0.y.isFinite }
        guard let x0 = all.map(\.x).min(), let x1 = all.map(\.x).max(), let y0 = all.map(\.y).min(), let y1 = all.map(\.y).max() else { throw Failure.empty }
        let shapes = groups.map { g in
            VectorShape(color: g.0, polylines: PathOptimizer.join(g.1.filter { $0.count > 1 && $0.allSatisfy { $0.x.isFinite && $0.y.isFinite } }
                .map { $0.map { CGPoint(x: $0.x - x0, y: y1 - $0.y) } }))
        }.filter { !$0.polylines.isEmpty }
        return SVGDocument(widthMM: x1 - x0, heightMM: y1 - y0, shapes: shapes, rasters: [], skippedText: skippedText, notes: notes)
    }
}

// MARK: - PDF / AI

/// Đọc nét, mảng tô và ảnh JPEG ở trang đầu của PDF.
final class PDFReader {
    private struct State {
        var m = CGAffineTransform.identity
        var stroke = "#000000", fill = "#000000"
        var strokeSpace = "", fillSpace = ""
        var clip = CGRect.infinite
    }
    private var s = State(), saved: [State] = []
    private var subs: [[CGPoint]] = [], cur: [CGPoint] = [], pen = CGPoint.zero
    private var pendingClip = false
    private var groups: [String: Int] = [:], shapes: [VectorShape] = [], rasters: [RasterItem] = []
    private var text = 0, images = 0, cutByClip = 0, white = 0, shades = 0
    private var page = CGRect.zero, tol = 0.02, depth = 0
    private let table: CGPDFOperatorTableRef

    static func parse(_ data: Data) throws -> SVGDocument {
        guard let prov = CGDataProvider(data: data as CFData), let pdf = CGPDFDocument(prov) else {
            throw VectorImport.Failure.unreadable("Không đọc được phần PDF của file.")
        }
        guard pdf.isUnlocked || pdf.unlockWithPassword("") else { throw VectorImport.Failure.unreadable("File PDF có mật khẩu.") }
        guard let p = pdf.page(at: 1) else { throw VectorImport.Failure.empty }
        let r = PDFReader()
        r.read(p)
        var notes: [String] = []
        if pdf.numberOfPages > 1 { notes.append("Chỉ mở trang 1 trong \(pdf.numberOfPages) trang.") }
        if r.white > 0 { notes.append("Bỏ \(r.white) mảng trắng / nền.") }
        if r.images > 0 { notes.append("Bỏ \(r.images) ảnh nhúng không đọc được.") }
        if r.shades > 0 { notes.append("Bỏ \(r.shades) mảng chuyển màu.") }
        if r.cutByClip > 0 { notes.append("\(r.cutByClip) hình có mặt nạ (clip): app giữ cả hình, kiểm tra phần thừa.") }
        return SVGDocument(widthMM: r.page.width, heightMM: r.page.height, shapes: r.shapes, rasters: r.rasters, skippedText: r.text, notes: notes)
    }

    private init() {
        table = CGPDFOperatorTableCreate()!
        func on(_ op: String, _ f: @escaping CGPDFOperatorCallback) { CGPDFOperatorTableSetCallback(table, op, f) }
        on("q") { _, i in let r = PDFReader.me(i); r.saved.append(r.s) }
        on("Q") { _, i in let r = PDFReader.me(i); if let v = r.saved.popLast() { r.s = v } }
        on("cm") { sc, i in
            let r = PDFReader.me(i), n = PDFReader.nums(sc, 6); guard n.count == 6 else { return }
            r.s.m = CGAffineTransform(a: n[0], b: n[1], c: n[2], d: n[3], tx: n[4], ty: n[5]).concatenating(r.s.m)
        }
        on("m") { sc, i in let r = PDFReader.me(i), n = PDFReader.nums(sc, 2); if n.count == 2 { r.move(r.pt(n[0], n[1])) } }
        on("l") { sc, i in let r = PDFReader.me(i), n = PDFReader.nums(sc, 2); if n.count == 2 { r.line(r.pt(n[0], n[1])) } }
        on("c") { sc, i in let r = PDFReader.me(i), n = PDFReader.nums(sc, 6); if n.count == 6 { r.curve(r.pt(n[0], n[1]), r.pt(n[2], n[3]), r.pt(n[4], n[5])) } }
        on("v") { sc, i in let r = PDFReader.me(i), n = PDFReader.nums(sc, 4); if n.count == 4 { r.curve(r.pen, r.pt(n[0], n[1]), r.pt(n[2], n[3])) } }
        on("y") { sc, i in let r = PDFReader.me(i), n = PDFReader.nums(sc, 4); if n.count == 4 { let e = r.pt(n[2], n[3]); r.curve(r.pt(n[0], n[1]), e, e) } }
        on("h") { _, i in PDFReader.me(i).close() }
        on("re") { sc, i in
            let r = PDFReader.me(i), n = PDFReader.nums(sc, 4); guard n.count == 4 else { return }
            r.move(r.pt(n[0], n[1])); r.line(r.pt(n[0] + n[2], n[1])); r.line(r.pt(n[0] + n[2], n[1] + n[3])); r.line(r.pt(n[0], n[1] + n[3])); r.close()
        }
        on("S") { _, i in PDFReader.me(i).paint(stroke: true, fill: false) }
        on("s") { _, i in let r = PDFReader.me(i); r.close(); r.paint(stroke: true, fill: false) }
        for op in ["f", "F", "f*"] { on(op) { _, i in PDFReader.me(i).paint(stroke: false, fill: true) } }
        for op in ["B", "B*"] { on(op) { _, i in PDFReader.me(i).paint(stroke: true, fill: true) } }
        for op in ["b", "b*"] { on(op) { _, i in let r = PDFReader.me(i); r.close(); r.paint(stroke: true, fill: true) } }
        on("n") { _, i in PDFReader.me(i).paint(stroke: false, fill: false) }
        for op in ["W", "W*"] { on(op) { _, i in PDFReader.me(i).pendingClip = true } }
        on("G") { sc, i in PDFReader.me(i).s.stroke = PDFReader.color(PDFReader.nums(sc, 1)) }
        on("g") { sc, i in PDFReader.me(i).s.fill = PDFReader.color(PDFReader.nums(sc, 1)) }
        on("RG") { sc, i in PDFReader.me(i).s.stroke = PDFReader.color(PDFReader.nums(sc, 3)) }
        on("rg") { sc, i in PDFReader.me(i).s.fill = PDFReader.color(PDFReader.nums(sc, 3)) }
        on("K") { sc, i in PDFReader.me(i).s.stroke = PDFReader.color(PDFReader.nums(sc, 4)) }
        on("k") { sc, i in PDFReader.me(i).s.fill = PDFReader.color(PDFReader.nums(sc, 4)) }
        on("CS") { sc, i in let r = PDFReader.me(i); r.s.strokeSpace = PDFReader.name(sc) ?? ""; r.s.stroke = "#000000" }
        on("cs") { sc, i in let r = PDFReader.me(i); r.s.fillSpace = PDFReader.name(sc) ?? ""; r.s.fill = "#000000" }
        for op in ["SC", "SCN"] { on(op) { sc, i in let r = PDFReader.me(i); r.s.stroke = r.setColor(sc, r.s.strokeSpace) } }
        for op in ["sc", "scn"] { on(op) { sc, i in let r = PDFReader.me(i); r.s.fill = r.setColor(sc, r.s.fillSpace) } }
        for op in ["Tj", "TJ", "'", "\""] { on(op) { _, i in PDFReader.me(i).text += 1 } }
        on("sh") { _, i in PDFReader.me(i).shades += 1 }
        on("Do") { sc, i in PDFReader.me(i).xobject(sc) }
    }
    deinit { CGPDFOperatorTableRelease(table) }

    private static func me(_ i: UnsafeMutableRawPointer?) -> PDFReader { Unmanaged<PDFReader>.fromOpaque(i!).takeUnretainedValue() }
    /// Lấy tối đa `n` số trên ngăn xếp (thứ tự như trong file).
    private static func nums(_ sc: CGPDFScannerRef, _ n: Int) -> [Double] {
        var out: [Double] = [], v: CGPDFReal = 0
        while out.count < n, CGPDFScannerPopNumber(sc, &v) { out.append(Double(v)) }
        return out.reversed()
    }
    private static func name(_ sc: CGPDFScannerRef) -> String? {
        var p: UnsafePointer<CChar>?
        return CGPDFScannerPopName(sc, &p) && p != nil ? String(cString: p!) : nil
    }

    private func read(_ p: CGPDFPage) {
        var box = p.getBoxRect(.cropBox)
        if box.isEmpty { box = p.getBoxRect(.mediaBox) }
        var unit: CGPDFReal = 1
        if let d = p.dictionary { CGPDFDictionaryGetNumber(d, "UserUnit", &unit) }
        let k = 25.4 / 72 * max(0.01, Double(unit)), rot = ((Int(p.rotationAngle) % 360) + 360) % 360
        // điểm PDF (Y lên) → mm (Y xuống), kể cả trang xoay
        var m = CGAffineTransform(translationX: -box.minX, y: -box.minY)
        var w = box.width, h = box.height
        switch rot {
        case 90: m = m.concatenating(CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: w)); swap(&w, &h)
        case 180: m = m.concatenating(CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h))
        case 270: m = m.concatenating(CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: h, ty: 0)); swap(&w, &h)
        default: break
        }
        s.m = m.concatenating(CGAffineTransform(a: k, b: 0, c: 0, d: -k, tx: 0, ty: h * k))
        page = CGRect(x: 0, y: 0, width: w * k, height: h * k)
        s.clip = page
        // hình nhỏ thường được phóng to sau khi mở → làm phẳng mịn theo cỡ trang
        tol = min(0.02, max(page.width, page.height) / 5000)
        let cs = CGPDFContentStreamCreateWithPage(p)
        scan(cs); CGPDFContentStreamRelease(cs)
    }

    private func scan(_ cs: CGPDFContentStreamRef) {
        let sc = CGPDFScannerCreate(cs, table, Unmanaged.passUnretained(self).toOpaque())
        CGPDFScannerScan(sc); CGPDFScannerRelease(sc)
    }

    // đường
    private func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y).applying(s.m) }
    private func flush() { if cur.count > 1 { subs.append(cur) }; cur = [] }
    private func move(_ p: CGPoint) { flush(); cur = [p]; pen = p }
    private func line(_ p: CGPoint) { if cur.isEmpty { cur = [pen] }; cur.append(p); pen = p }
    private func curve(_ b: CGPoint, _ c: CGPoint, _ d: CGPoint) {
        if cur.isEmpty { cur = [pen] }
        cur += VectorImport.cubic(pen, b, c, d, tol: tol); pen = d
    }
    private func close() {
        guard let f = cur.first else { return }
        if hypot(f.x - pen.x, f.y - pen.y) > 1e-6 { cur.append(f) } else if cur.count > 1 { cur[cur.count - 1] = f }
        flush(); pen = f
    }

    private func paint(stroke: Bool, fill: Bool) {
        if fill && !stroke, cur.count > 2 { close() }     // tô mảng tự khép kín
        flush()
        defer { subs = []; pendingClip = false }
        var box = CGRect.null
        for p in subs { for q in p { box = box.union(CGRect(origin: q, size: .zero)) } }
        if stroke || fill, !subs.isEmpty {
            let color = stroke ? s.stroke : s.fill
            let background = box.width >= page.width * 0.98 && box.height >= page.height * 0.98 && subs.count == 1 && subs[0].count <= 5
            let e = 0.05
            if box.maxX < s.clip.minX - e || box.minX > s.clip.maxX + e || box.maxY < s.clip.minY - e || box.minY > s.clip.maxY + e {
                // nằm hẳn ngoài vùng nhìn thấy
            } else if !stroke && (color == "#FFFFFF" || background) {
                white += 1
            } else {
                if !s.clip.insetBy(dx: -0.3, dy: -0.3).contains(box) { cutByClip += 1 }
                add(color, filled: !stroke, subs)
            }
        }
        if pendingClip { s.clip = box.isNull ? .zero : s.clip.intersection(box); if s.clip.isNull { s.clip = CGRect(x: -1e9, y: -1e9, width: 0, height: 0) } }
    }

    private func add(_ color: String, filled: Bool, _ p: [[CGPoint]]) {
        let key = color + (filled ? "f" : "s")
        if let i = groups[key] { shapes[i].polylines += p } else {
            groups[key] = shapes.count; shapes.append(VectorShape(color: color, polylines: p, filled: filled))
        }
    }

    // màu: 1 số = xám, 3 = RGB, 4 = CMYK
    private static func color(_ n: [Double]) -> String {
        func hex(_ r: Double, _ g: Double, _ b: Double) -> String {
            func c(_ v: Double) -> Int { Int((max(0, min(1, v)) * 255).rounded()) }
            return String(format: "#%02X%02X%02X", c(r), c(g), c(b))
        }
        switch n.count {
        case 1: return hex(n[0], n[0], n[0])
        case 3: return hex(n[0], n[1], n[2])
        case 4: return hex((1 - n[0]) * (1 - n[3]), (1 - n[1]) * (1 - n[3]), (1 - n[2]) * (1 - n[3]))
        default: return "#000000"
        }
    }

    private func setColor(_ sc: CGPDFScannerRef, _ space: String) -> String {
        if Self.name(sc) != nil { return "#808080" }      // hoạ tiết (pattern)
        let n = Self.nums(sc, 32)
        let cs = CGPDFScannerGetContentStream(sc)
        // màu pha (Separation): nội suy theo hàm loại 2 nếu có
        if n.count == 1, let o = CGPDFContentStreamGetResource(cs, "ColorSpace", space) {
            var arr: CGPDFArrayRef?, kind: UnsafePointer<CChar>?
            if CGPDFObjectGetValue(o, .array, &arr), let arr, CGPDFArrayGetName(arr, 0, &kind), let kind,
               ["Separation", "DeviceN"].contains(String(cString: kind)) {
                var d: CGPDFDictionaryRef?, c0: CGPDFArrayRef?, c1: CGPDFArrayRef?
                func list(_ a: CGPDFArrayRef) -> [Double] { (0..<CGPDFArrayGetCount(a)).map { var v: CGPDFReal = 0; CGPDFArrayGetNumber(a, $0, &v); return Double(v) } }
                if CGPDFArrayGetDictionary(arr, 3, &d), let d, CGPDFDictionaryGetArray(d, "C1", &c1), let c1 {
                    let b = list(c1), a = CGPDFDictionaryGetArray(d, "C0", &c0) && c0 != nil ? list(c0!) : b.map { _ in 0 }
                    if a.count == b.count { return Self.color(zip(a, b).map { $0 + ($1 - $0) * n[0] }) }
                }
                return Self.color([1 - n[0]])
            }
        }
        return Self.color(n)
    }

    private func xobject(_ sc: CGPDFScannerRef) {
        guard let name = Self.name(sc) else { return }
        let cs = CGPDFScannerGetContentStream(sc)
        var stream: CGPDFStreamRef?
        guard let o = CGPDFContentStreamGetResource(cs, "XObject", name), CGPDFObjectGetValue(o, .stream, &stream), let stream,
              let d = CGPDFStreamGetDictionary(stream) else { return }
        var kind: UnsafePointer<CChar>?
        guard CGPDFDictionaryGetName(d, "Subtype", &kind), let kind else { return }
        if String(cString: kind) == "Form" {
            guard depth < 20 else { return }
            let keep = s, stack = saved
            var a: CGPDFArrayRef?
            if CGPDFDictionaryGetArray(d, "Matrix", &a), let a, CGPDFArrayGetCount(a) == 6 {
                let n = (0..<6).map { var v: CGPDFReal = 0; CGPDFArrayGetNumber(a, $0, &v); return Double(v) }
                s.m = CGAffineTransform(a: n[0], b: n[1], c: n[2], d: n[3], tx: n[4], ty: n[5]).concatenating(s.m)
            }
            var res: CGPDFDictionaryRef?
            CGPDFDictionaryGetDictionary(d, "Resources", &res)
            // form không có Resources riêng thì dùng của trang (qua luồng cha)
            let sub = CGPDFContentStreamCreateWithStream(stream, res ?? d, cs)
            depth += 1; scan(sub); depth -= 1
            CGPDFContentStreamRelease(sub)
            s = keep; saved = stack
        } else {
            var f = CGPDFDataFormat.raw
            let r = CGRect(x: 0, y: 0, width: 1, height: 1).applying(s.m)
            if let data = CGPDFStreamCopyData(stream, &f), f != .raw, abs(s.m.b) < 1e-6, abs(s.m.c) < 1e-6, s.m.a > 0, s.m.d < 0,
               let src = CGImageSourceCreateWithData(data, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                rasters.append(RasterItem(image: img, rect: r))
            } else { images += 1 }
        }
    }
}

// MARK: - DXF

/// DXF dạng chữ (R12 → 2018): LINE, LWPOLYLINE, POLYLINE, CIRCLE, ARC, ELLIPSE, SPLINE, INSERT (khối).
struct DXFReader {
    private typealias Pair = (c: Int, v: String)
    private struct Entity {
        var type: String, p: [Pair]
        func s(_ c: Int) -> String? { p.first { $0.c == c }?.v }
        func d(_ c: Int, _ def: Double = 0) -> Double { s(c).flatMap { Double($0) } ?? def }
        func i(_ c: Int, _ def: Int = 0) -> Int { s(c).flatMap { Int($0) } ?? def }
        func all(_ c: Int) -> [Double] { p.compactMap { $0.c == c ? Double($0.v) : nil } }
    }
    private var layerColor: [String: Int] = [:], hiddenLayers: Set<String> = []
    private var blocks: [String: (base: CGPoint, ents: [Entity])] = [:]
    private var groups: [(String, [[CGPoint]])] = []
    private var text = 0, other: [String: Int] = [:], k = 1.0

    static func parse(_ data: Data) throws -> SVGDocument {
        if data.starts(with: Data("AutoCAD Binary DXF".utf8)) {
            throw VectorImport.Failure.unsupported("Đây là DXF nhị phân. Hãy lưu lại ở dạng ASCII DXF rồi mở.")
        }
        let str = String(data: data, encoding: .utf8) ?? String(decoding: data, as: Unicode.ASCII.self)
        let lines = str.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        var pairs: [Pair] = []; pairs.reserveCapacity(lines.count / 2)
        var i = 0
        while i + 1 < lines.count { if let c = Int(lines[i]) { pairs.append((c, lines[i + 1])); i += 2 } else { i += 1 } }

        var r = DXFReader(), notes: [String] = []
        // tách thành khối bắt đầu bằng mã 0
        var items: [Entity] = []
        for p in pairs { if p.c == 0 { items.append(Entity(type: p.v.uppercased(), p: [])) } else if !items.isEmpty { items[items.count - 1].p.append(p) } }
        // phần đầu file: đơn vị
        var unit = 0
        if let h = pairs.firstIndex(where: { $0.c == 9 && $0.v == "$INSUNITS" }), h + 1 < pairs.count { unit = Int(pairs[h + 1].v) ?? 0 }
        let mm: [Int: Double] = [1: 25.4, 2: 304.8, 4: 1, 5: 10, 6: 1000, 8: 25.4e-6, 9: 0.0254, 10: 914.4, 13: 0.001, 14: 100]
        if let v = mm[unit] { r.k = v } else { notes.append("File DXF không ghi đơn vị, app hiểu là mm. Kiểm tra lại kích thước.") }

        var section = "", block: String? = nil, ents: [Entity] = []
        for e in items {
            switch e.type {
            case "SECTION": section = e.s(2)?.uppercased() ?? ""
            case "ENDSEC": section = ""
            case "LAYER" where section == "TABLES":
                let n = e.s(2) ?? "", c = e.i(62, 7)
                r.layerColor[n] = e.s(420).flatMap { Int($0) }.map { -1 - $0 } ?? abs(c)
                if c < 0 || e.i(70) & 1 != 0 { r.hiddenLayers.insert(n) }
            case "BLOCK" where section == "BLOCKS":
                block = e.s(2) ?? ""; r.blocks[block!] = (CGPoint(x: e.d(10), y: e.d(20)), [])
            case "ENDBLK": block = nil
            default:
                if section == "BLOCKS", let b = block { r.blocks[b]!.ents.append(e) }
                else if section == "ENTITIES" { ents.append(e) }
            }
        }
        guard !ents.isEmpty else { throw VectorImport.Failure.empty }
        r.draw(ents, .identity, inherit: nil, depth: 0)
        if !r.other.isEmpty { notes.append("Bỏ qua: " + r.other.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }.joined(separator: ", ") + ".") }
        return try VectorImport.document(r.groups, skippedText: r.text, notes: notes)
    }

    private static func aci(_ n: Int) -> String {
        if n < 0 { return String(format: "#%06X", (-1 - n) & 0xFFFFFF) }
        switch n {
        case 1: return "#FF0000"
        case 2: return "#FFFF00"
        case 3: return "#00E000"
        case 4: return "#00FFFF"
        case 5: return "#0000FF"
        case 6: return "#FF00FF"
        case 10...249:   // vòng màu AutoCAD: hàng chục = sắc độ, hàng đơn vị = độ đậm
            let h = Double(n / 10 - 1) * 15 / 60, v = [1, 0.65, 0.5, 0.3, 0.15][(n % 10) / 2], lo = n % 2 == 1 ? 0.5 : 0.0
            let x = 1 - abs(h.truncatingRemainder(dividingBy: 2) - 1)
            let c: [Double] = h < 1 ? [1, x, 0] : h < 2 ? [x, 1, 0] : h < 3 ? [0, 1, x] : h < 4 ? [0, x, 1] : h < 5 ? [x, 0, 1] : [1, 0, x]
            let q = c.map { Int(($0 * (1 - lo) + lo) * v * 255) }
            return String(format: "#%02X%02X%02X", q[0], q[1], q[2])
        default: return "#000000"        // 7 = trắng/đen theo nền → đen
        }
    }

    private mutating func put(_ pts: [CGPoint], _ m: CGAffineTransform, _ color: Int) {
        guard pts.count > 1 else { return }
        let key = Self.aci(color), q = pts.map { p -> CGPoint in let t = p.applying(m); return CGPoint(x: t.x * k, y: t.y * k) }
        if let i = groups.firstIndex(where: { $0.0 == key }) { groups[i].1.append(q) } else { groups.append((key, [q])) }
    }

    /// Các đỉnh có độ cong (bulge = tan(góc / 4)) → đường gấp khúc.
    private func bulged(_ v: [(CGPoint, Double)], closed: Bool, tol: Double) -> [CGPoint] {
        guard var last = v.first?.0 else { return [] }
        var out = [last]
        for i in 0..<(closed ? v.count : v.count - 1) {
            let b = v[(i + 1) % v.count].0, g = v[i].1
            if abs(g) < 1e-9 || hypot(b.x - last.x, b.y - last.y) < 1e-12 { out.append(b) } else {
                let sweep = 4 * atan(g), ch = hypot(b.x - last.x, b.y - last.y), r = ch / 2 / sin(abs(sweep) / 2)
                let h = r * cos(sweep / 2) * (g > 0 ? 1 : -1), nx = -(b.y - last.y) / ch, ny = (b.x - last.x) / ch
                let c = CGPoint(x: (last.x + b.x) / 2 + nx * h, y: (last.y + b.y) / 2 + ny * h)
                out += VectorImport.arc(c, r, atan2(last.y - c.y, last.x - c.x), sweep, tol: tol).dropFirst().dropLast() + [b]
            }
            last = b
        }
        return out
    }

    private mutating func draw(_ ents: [Entity], _ m0: CGAffineTransform, inherit: (color: Int, layer: String)?, depth: Int) {
        var n = 0
        let zoom = Double(sqrt(abs(m0.a * m0.d - m0.b * m0.c))) * k, tol = 0.02 / max(zoom, 1e-9)
        while n < ents.count {
            let e = ents[n]; n += 1
            var layer = e.s(8) ?? "0"
            if layer == "0", let p = inherit { layer = p.layer }
            var color = e.s(420).flatMap { Int($0) }.map { -1 - $0 } ?? e.i(62, 256)
            if color == 256 { color = layerColor[layer] ?? 7 } else if color == 0 { color = inherit?.color ?? 7 }
            let skip = e.i(67) == 1 || e.i(60) == 1 || hiddenLayers.contains(layer)     // trang in, bị ẩn
            // vật thể vẽ từ mặt sau (hướng Z âm) → lật X
            let m = e.d(230, 1) < 0 && !["LINE", "ELLIPSE", "SPLINE"].contains(e.type) ? CGAffineTransform(scaleX: -1, y: 1).concatenating(m0) : m0
            let c = CGPoint(x: e.d(10), y: e.d(20))
            switch e.type {
            case "POLYLINE":
                var v: [(CGPoint, Double)] = []
                while n < ents.count, ents[n].type == "VERTEX" {
                    let q = ents[n]; n += 1
                    if q.i(70) & 16 == 0 { v.append((CGPoint(x: q.d(10), y: q.d(20)), q.d(42))) }   // bỏ điểm điều khiển
                }
                if n < ents.count, ents[n].type == "SEQEND" { n += 1 }
                if !skip { put(bulged(v, closed: e.i(70) & 1 != 0, tol: tol), m, color) }
            case _ where skip: break
            case "LINE": put([c, CGPoint(x: e.d(11), y: e.d(21))], m, color)
            case "LWPOLYLINE":
                var v: [(CGPoint, Double)] = []
                for p in e.p {
                    guard let d = Double(p.v) else { continue }
                    if p.c == 10 { v.append((CGPoint(x: d, y: 0), 0)) } else if p.c == 20, !v.isEmpty { v[v.count - 1].0.y = d }
                    else if p.c == 42, !v.isEmpty { v[v.count - 1].1 = d }
                }
                put(bulged(v, closed: e.i(70) & 1 != 0, tol: tol), m, color)
            case "CIRCLE":
                var a = VectorImport.arc(c, e.d(40), 0, 2 * .pi, tol: tol); a[a.count - 1] = a[0]
                put(a, m, color)
            case "ARC":
                let a0 = e.d(50) * .pi / 180; var sw = e.d(51) * .pi / 180 - a0
                while sw <= 0 { sw += 2 * .pi }
                put(VectorImport.arc(c, e.d(40), a0, sw, tol: tol), m, color)
            case "ELLIPSE":
                let ux = e.d(11), uy = e.d(21), ratio = e.d(40, 1) * (e.d(230, 1) < 0 ? -1 : 1), t0 = e.d(41)
                var sw = e.d(42, 2 * .pi) - t0
                while sw <= 0 { sw += 2 * .pi }
                put(VectorImport.arc(.zero, hypot(ux, uy), t0, sw, tol: tol).map { p in
                    let r = hypot(ux, uy), x = p.x / r, y = p.y / r * ratio
                    return CGPoint(x: c.x + ux * x - uy * y, y: c.y + uy * x + ux * y)
                }, m, color)
            case "SPLINE": put(spline(e, tol: tol), m, color)
            case "INSERT":
                guard depth < 16, let name = e.s(2), let b = blocks[name] else { break }
                let a = e.d(50) * .pi / 180
                for row in 0..<max(1, min(500, e.i(71, 1))) { for col in 0..<max(1, min(500, e.i(70, 1))) {
                    let t = CGAffineTransform(translationX: -b.base.x, y: -b.base.y)
                        .concatenating(CGAffineTransform(scaleX: e.d(41, 1), y: e.d(42, 1)))
                        .concatenating(CGAffineTransform(translationX: Double(col) * e.d(44), y: Double(row) * e.d(45)))
                        .concatenating(CGAffineTransform(rotationAngle: a))
                        .concatenating(CGAffineTransform(translationX: c.x, y: c.y))
                    draw(b.ents, t.concatenating(m), inherit: (color, layer), depth: depth + 1)
                } }
            case "TEXT", "MTEXT", "ATTRIB", "ATTDEF": text += 1
            case "VERTEX", "SEQEND", "POINT", "VIEWPORT": break
            default: other[e.type, default: 0] += 1
            }
        }
    }

    /// NURBS (de Boor). Không có điểm điều khiển thì nối các điểm đi qua.
    private func spline(_ e: Entity, tol: Double) -> [CGPoint] {
        let xs = e.all(10), ys = e.all(20), knots = e.all(40), deg = e.i(71, 3)
        let count = min(xs.count, ys.count)
        guard count > deg, deg >= 1, knots.count >= count + deg + 1 else { return zip(e.all(11), e.all(21)).map { CGPoint(x: $0, y: $1) } }
        var w = e.all(41); if w.count != count { w = Array(repeating: 1, count: count) }
        func at(_ t: Double) -> CGPoint {
            var s = deg; while s < count - 1, t >= knots[s + 1] { s += 1 }
            var d = (0...deg).map { j -> (Double, Double, Double) in let q = j + s - deg; return (xs[q] * w[q], ys[q] * w[q], w[q]) }
            for r in 1...deg { for j in stride(from: deg, through: r, by: -1) {
                let i = j + s - deg, den = knots[i + deg - r + 1] - knots[i], a = den == 0 ? 0 : (t - knots[i]) / den
                d[j] = (d[j-1].0 * (1 - a) + d[j].0 * a, d[j-1].1 * (1 - a) + d[j].1 * a, d[j-1].2 * (1 - a) + d[j].2 * a)
            } }
            return CGPoint(x: d[deg].0 / d[deg].2, y: d[deg].1 / d[deg].2)
        }
        var out: [CGPoint] = []
        for s in deg..<count where knots[s + 1] > knots[s] {
            var len = 0.0; for q in (s - deg)..<s { len += hypot(xs[q + 1] - xs[q], ys[q + 1] - ys[q]) }
            let n = deg == 1 ? 1 : max(8, min(200, Int((len / max(tol, 1e-9)).squareRoot())))
            for i in 0..<n { out.append(at(knots[s] + (knots[s + 1] - knots[s]) * Double(i) / Double(n))) }
        }
        out.append(at(knots[count]))
        return out
    }
}

// MARK: - HPGL / PLT

/// File máy cắt decal, máy vẽ: 40 đơn vị = 1 mm.
struct HPGLReader {
    static func parse(_ data: Data) throws -> SVGDocument {
        let b = [UInt8](data)
        var i = 0, pos = CGPoint.zero, down = false, abs = true, pen = 1, text = 0
        var cur: [CGPoint] = [], groups: [(String, [[CGPoint]])] = [], notes: [String] = []
        let colors = [1: "#000000", 2: "#FF0000", 3: "#009060", 4: "#FFFF00", 5: "#0000FF", 6: "#FF00FF", 7: "#00FFFF"]
        func add(_ p: [CGPoint]) {
            guard p.count > 1 else { return }
            let c = colors[pen] ?? "#000000", q = p.map { CGPoint(x: $0.x / 40, y: $0.y / 40) }
            if let k = groups.firstIndex(where: { $0.0 == c }) { groups[k].1.append(q) } else { groups.append((c, [q])) }
        }
        func flush() { add(cur); cur = [] }
        func go(_ p: CGPoint) { if down { if cur.isEmpty { cur = [pos] }; cur.append(p) } else { flush() }; pos = p }
        func points(_ n: [Double]) {
            for k in stride(from: 0, to: n.count - 1, by: 2) { go(abs ? CGPoint(x: n[k], y: n[k + 1]) : CGPoint(x: pos.x + n[k], y: pos.y + n[k + 1])) }
        }
        func letter(_ c: UInt8) -> Bool { (65...90).contains(c & 0xDF) }
        while i + 1 < b.count {
            if b[i] == 27 {            // lệnh thoát ESC.x… hoặc ESC%-1B
                i += 1
                if b[i] == 46 { i += 2; while i < b.count, b[i] == 59 || b[i] == 58 || (48...57).contains(b[i]) { let end = b[i] == 58; i += 1; if end { break } } }
                else { while i < b.count, !letter(b[i]) { i += 1 }; i += 1 }
                continue
            }
            guard letter(b[i]), letter(b[i + 1]) else { i += 1; continue }
            let cmd = String(decoding: [b[i] & 0xDF, b[i + 1] & 0xDF], as: UTF8.self); i += 2
            if cmd == "LB" { while i < b.count, b[i] != 3 { i += 1 }; text += 1; continue }
            if cmd == "PE" { throw VectorImport.Failure.unsupported("File PLT dùng nét nén (PE) chưa đọc được. Hãy xuất lại dạng HPGL thường hoặc DXF.") }
            var j = i; while j < b.count, !letter(b[j]), b[j] != 59, b[j] != 27 { j += 1 }
            let n = SVGParser.numbers(String(decoding: b[i..<j], as: UTF8.self)); i = j
            switch cmd {
            case "PU": flush(); down = false; points(n)
            case "PD": down = true; points(n)
            case "PA": abs = true; points(n)
            case "PR": abs = false; points(n)
            case "SP": flush(); pen = n.first.map { Int($0) } ?? 1
            case "IN": flush(); down = false; abs = true; pos = .zero
            case "AA", "AR":
                guard n.count >= 3 else { break }
                let c = cmd == "AA" ? CGPoint(x: n[0], y: n[1]) : CGPoint(x: pos.x + n[0], y: pos.y + n[1])
                let r = hypot(pos.x - c.x, pos.y - c.y)
                for p in VectorImport.arc(c, r, atan2(pos.y - c.y, pos.x - c.x), n[2] * .pi / 180, tol: 0.8).dropFirst() { go(p) }
            case "CI":
                guard let r = n.first else { break }
                flush(); add(VectorImport.arc(pos, Swift.abs(r), 0, 2 * .pi, tol: 0.8))
            case "EA", "ER":
                guard n.count >= 2 else { break }
                let q = cmd == "EA" ? CGPoint(x: n[0], y: n[1]) : CGPoint(x: pos.x + n[0], y: pos.y + n[1])
                flush(); add([pos, CGPoint(x: q.x, y: pos.y), q, CGPoint(x: pos.x, y: q.y), pos])
            case "SC" where !n.isEmpty: notes.append("File PLT có tỉ lệ riêng (SC), kiểm tra lại kích thước.")
            default: break
            }
        }
        flush()
        return try VectorImport.document(groups, skippedText: text, notes: notes)
    }
}
