import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Ảnh trong lớp được lưu dạng PNG.
extension RasterItem: Codable {
    private enum K: String, CodingKey { case png, rect }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        guard let src = CGImageSourceCreateWithData(try c.decode(Data.self, forKey: .png) as CFData, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { throw SVGError.unreadable }
        self.init(image: img, rect: try c.decode(CGRect.self, forKey: .rect))
    }
    func encode(to e: Encoder) throws {
        let data = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw SVGError.unreadable }
        CGImageDestinationAddImage(dst, image, nil)
        guard CGImageDestinationFinalize(dst) else { throw SVGError.unreadable }
        var c = e.container(keyedBy: K.self)
        try c.encode(data as Data, forKey: .png); try c.encode(rect, forKey: .rect)
    }
}

/// File dự án `.laserapp`: mọi lớp, thông số, vị trí, lưới nhân bản.
struct ProjectFile: Codable {
    var version = 1
    var docWidth = 0.0, docHeight = 0.0, offsetX = 0.0, offsetY = 0.0
    var material: String? = nil
    var array = ArraySpec()
    var layers: [LaserLayer] = []

    static let ext = "laserapp"

    enum Failure: LocalizedError {
        case bad, newer
        var errorDescription: String? { self == .bad ? "Không đọc được file dự án." : "File dự án được lưu bằng bản app mới hơn. Hãy cập nhật app." }
    }

    func encoded() throws -> Data { try JSONEncoder().encode(self) }

    /// Đọc file: trường còn thiếu (file của bản cũ) lấy giá trị mặc định.
    static func decode(_ data: Data) throws -> ProjectFile {
        guard var o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let ls = o["layers"] as? [[String: Any]] else { throw Failure.bad }
        guard (o["version"] as? Int ?? 1) <= 1 else { throw Failure.newer }
        func plain<T: Encodable>(_ v: T) throws -> [String: Any] { try JSONSerialization.jsonObject(with: JSONEncoder().encode(v)) as? [String: Any] ?? [:] }
        func fill(_ d: [String: Any], _ base: [String: Any]) -> [String: Any] {
            base.merging(d) { b, v in if let x = b as? [String: Any], let y = v as? [String: Any] { return fill(y, x) }; return v }
        }
        let base = try plain(LaserLayer(name: "", color: "#000000", kind: .line, power: 0, speed: 1000, passes: 1))
        o["layers"] = ls.map { fill($0, base) }
        do { return try JSONDecoder().decode(ProjectFile.self, from: JSONSerialization.data(withJSONObject: fill(o, try plain(ProjectFile())))) }
        catch { throw Failure.bad }
    }
}
