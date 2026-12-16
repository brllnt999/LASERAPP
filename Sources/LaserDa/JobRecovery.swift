import Foundation

/// Thông tin job đang chạy dở, lưu ra đĩa để chạy tiếp sau sự cố (mất điện, rút cáp, app treo…).
struct ResumeInfo: Codable, Equatable {
    var fileName: String
    var started: Date
    var updated: Date
    var total: Int             // tổng số dòng G-code của job gốc
    var done: Int              // số dòng máy đã nhận (máy có thể chưa chạy hết các dòng trong bộ đệm)
    var wcoX: Double           // gốc làm việc lúc chạy job (so với chỗ đầu laser lúc bật máy)
    var wcoY: Double
    var stopReason: String?

    var percent: Double { Double(done) / Double(max(1, total)) * 100 }
}

/// Lưu / đọc tiến trình job và dựng lại G-code để chạy tiếp từ một dòng.
enum JobRecovery {
    private static var dir: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LaserDa", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private static var gcodeURL: URL { dir.appendingPathComponent("resume.gcode") }
    private static var infoURL: URL { dir.appendingPathComponent("resume.json") }

    /// Bắt đầu job mới: lưu toàn bộ G-code (đã lọc) và tiến trình 0.
    static func begin(lines: [String], info: ResumeInfo) {
        try? (lines.joined(separator: "\n") + "\n").write(to: gcodeURL, atomically: true, encoding: .utf8)
        save(info)
    }

    static func save(_ info: ResumeInfo) {
        if let d = try? JSONEncoder().encode(info) { try? d.write(to: infoURL, options: .atomic) }
    }

    static func loadInfo() -> ResumeInfo? {
        guard let d = try? Data(contentsOf: infoURL) else { return nil }
        return try? JSONDecoder().decode(ResumeInfo.self, from: d)
    }

    static func loadLines() -> [String]? {
        guard let t = try? String(contentsOf: gcodeURL, encoding: .utf8) else { return nil }
        return t.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
    }

    static func clear() {
        try? FileManager.default.removeItem(at: infoURL)
        try? FileManager.default.removeItem(at: gcodeURL)
    }

    /// Dòng nên chạy tiếp: lùi `margin` dòng so với số dòng máy đã nhận – phần có thể còn nằm trong bộ đệm máy
    /// (16 đoạn chuyển động + 128 byte) mà chưa kịp chạy khi bị dừng.
    static func suggestedStart(_ lines: [String], done: Int, margin: Int = 30) -> Int {
        min(max(0, done - margin), max(0, lines.count - 1))
    }

    /// G-code để chạy tiếp từ dòng `start` (kể cả giữa một đường nét hay một hàng quét):
    /// phần mở đầu khôi phục chế độ (đơn vị, khí thổi, laser, công suất S, tốc độ F),
    /// rồi chạy nhanh với laser tắt tới đúng điểm cuối của dòng trước đó.
    /// Trả về (các dòng, số dòng mở đầu).
    static func resumeLines(_ lines: [String], from start: Int) -> ([String], Int) {
        let s = min(max(0, start), lines.count)
        var x: String?, y: String?, feed: String?, power: String?
        var laser = "M4", air = "M9", absolute = true
        func value(_ u: Substring, _ letter: Character) -> String? {
            guard let i = u.firstIndex(of: letter) else { return nil }
            let num = u[u.index(after: i)...].prefix { $0.isNumber || $0 == "." || $0 == "-" }
            return num.isEmpty ? nil : String(num)
        }
        for l in lines[0..<s] {
            let u = Substring(l.uppercased())
            if u.hasPrefix("M3") { laser = "M3" } else if u.hasPrefix("M4") { laser = "M4" }
            if u.hasPrefix("M7") || u.hasPrefix("M8") || u.hasPrefix("M9") { air = String(u.prefix(2)) }
            if u.contains("G91") { absolute = false } else if u.contains("G90") { absolute = true }
            guard u.hasPrefix("G") || u.hasPrefix("M") else { continue }
            if u.hasPrefix("G0") || u.hasPrefix("G1") {
                if let v = value(u, "X") { x = v }
                if let v = value(u, "Y") { y = v }
                if let v = value(u, "F") { feed = v }
            }
            if let v = value(u, "S") { power = v }
        }
        var pre = ["G21", "G90", "M5 S0", air]
        if absolute, x != nil || y != nil {
            pre.append("G0" + (x.map { " X\($0)" } ?? "") + (y.map { " Y\($0)" } ?? ""))
        }
        pre.append("\(laser) S\(power ?? "0")")
        if let f = feed { pre.append("G1 F\(f)") }
        return (pre + lines[s...], pre.count)
    }
}
