import Foundation
import CoreGraphics

// Đi tới toạ độ tuyệt đối và các điểm đã lưu.

/// Một vị trí: tính từ góc trước-trái bàn (toạ độ máy) hoặc từ gốc X0 Y0 đang đặt.
struct Spot: Codable, Hashable, Identifiable {
    var id = UUID()
    var name = ""
    var x = 0.0, y = 0.0
    var fromOrigin = false

    /// Vị trí trên bàn (toạ độ máy, mm).
    func onBed(_ wx: Double, _ wy: Double) -> CGPoint { fromOrigin ? CGPoint(x: x + wx, y: y + wy) : CGPoint(x: x, y: y) }
    /// Cùng một chỗ trên bàn, đổi cách tính.
    func converted(fromOrigin o: Bool, _ wx: Double, _ wy: Double) -> Spot {
        let p = onBed(wx, wy); var s = self
        s.fromOrigin = o; s.x = o ? p.x - wx : p.x; s.y = o ? p.y - wy : p.y
        return s
    }
    func fits(_ wx: Double, _ wy: Double, bed: CGSize) -> Bool {
        let p = onBed(wx, wy), e = 0.01
        return p.x >= -e && p.y >= -e && p.x <= bed.width + e && p.y <= bed.height + e
    }
    /// Lệnh jog tuyệt đối: không đổi G90/G91 của máy, dừng giữa chừng được (0x85) mà không mất vị trí.
    func command(feed: Double) -> String {
        String(format: "$J=G90 G21 %@X%.3f Y%.3f F%.0f", fromOrigin ? "" : "G53 ", x, y, feed)
    }
    var text: String { "X \(Self.num(x))  Y \(Self.num(y))" }

    static func num(_ v: Double) -> String { String(format: "%g", (v * 100).rounded() / 100 + 0) }
    /// Nhận cả dấu phẩy lẫn dấu chấm thập phân.
    static func parse(_ s: String) -> Double? {
        guard let v = Double(s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")), v.isFinite else { return nil }
        return v
    }
    static func load(_ raw: String) -> [Spot] { (try? JSONDecoder().decode([Spot].self, from: Data(raw.utf8))) ?? [] }
    static func save(_ l: [Spot]) -> String { (try? JSONEncoder().encode(l)).map { String(decoding: $0, as: UTF8.self) } ?? "[]" }
}
