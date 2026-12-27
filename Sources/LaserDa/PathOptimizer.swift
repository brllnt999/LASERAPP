import Foundation
import CoreGraphics

/// Tối ưu đường chạy: giảm quãng di chuyển không khắc. Không đổi hình, công suất hay tốc độ khắc.
enum PathOptimizer {
    static func dist(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(a.x - b.x, a.y - b.y) }
    static func isClosed(_ p: [CGPoint]) -> Bool { p.count > 3 && dist(p[0], p[p.count - 1]) < 1e-6 }

    // MARK: Nét

    /// Nối các nét hở có đầu mút trùng nhau thành một nét dài → khỏi dừng, tắt laser rồi quay lại.
    static func join(_ polys: [[CGPoint]], tolerance: Double = 0.01) -> [[CGPoint]] {
        struct Key: Hashable { var x: Int, y: Int }
        func key(_ p: CGPoint) -> Key { Key(x: Int((p.x / tolerance).rounded()), y: Int((p.y / tolerance).rounded())) }
        var ends: [Key: [Int]] = [:]
        var used = polys.map(isClosed)
        for i in polys.indices where !used[i] {
            ends[key(polys[i][0]), default: []].append(i)
            ends[key(polys[i][polys[i].count - 1]), default: []].append(i)
        }
        func next(at p: CGPoint) -> [CGPoint]? {
            let k = key(p)
            for dx in -1...1 { for dy in -1...1 {
                for i in ends[Key(x: k.x + dx, y: k.y + dy)] ?? [] where !used[i] {
                    let q = polys[i]
                    if dist(q[0], p) <= tolerance { used[i] = true; return q }
                    if dist(q[q.count - 1], p) <= tolerance { used[i] = true; return q.reversed() }
                }
            } }
            return nil
        }
        var out: [[CGPoint]] = []
        for i in polys.indices {
            if isClosed(polys[i]) { out.append(polys[i]); continue }
            if used[i] { continue }
            used[i] = true
            var chain = polys[i]
            while let q = next(at: chain[chain.count - 1]) { chain += q.dropFirst() }
            chain.reverse()
            while let q = next(at: chain[chain.count - 1]) { chain += q.dropFirst() }
            // hai đầu chạm nhau: khép kín hẳn để chọn được điểm bắt đầu bất kỳ
            if chain.count > 3, dist(chain[0], chain[chain.count - 1]) <= tolerance { chain[chain.count - 1] = chain[0] }
            out.append(chain)
        }
        return out
    }

    /// `before[i]` = các hình bao ngoài hình i: hình trong phải chạy xong trước
    /// (cắt viền ngoài trước thì miếng da rời ra, lỗ bên trong sẽ lệch).
    private static func containers(_ polys: [[CGPoint]]) -> [[Int]] {
        let box = polys.map { p -> CGRect in
            var r = CGRect(origin: p[0], size: .zero)
            for q in p { r = r.union(CGRect(origin: q, size: .zero)) }
            return r
        }
        var out = [[Int]](repeating: [], count: polys.count)
        for o in polys.indices where isClosed(polys[o]) {
            let P = polys[o], B = box[o]
            for i in polys.indices where i != o {
                let b = box[i]
                guard b.minX >= B.minX, b.maxX <= B.maxX, b.minY >= B.minY, b.maxY <= B.maxY,
                      b.width + b.height < B.width + B.height else { continue }
                let c = polys[i][0]
                var inside = false, j = P.count - 1
                for k in P.indices {
                    if (P[k].y > c.y) != (P[j].y > c.y),
                       c.x < (P[j].x - P[k].x) * (c.y - P[k].y) / (P[j].y - P[k].y) + P[k].x { inside.toggle() }
                    j = k
                }
                if inside { out[i].append(o) }
            }
        }
        return out
    }

    /// Xếp thứ tự chạy: luôn tới nét gần nhất kế tiếp (hình trong trước, viền ngoài sau).
    /// Nét khép kín bắt đầu ở đỉnh gần nhất, nét hở chạy từ đầu gần hơn. `pos` = chỗ đầu laser, cập nhật sau khi xếp.
    static func order(_ polys: [[CGPoint]], from pos: inout CGPoint) -> [[CGPoint]] {
        guard !polys.isEmpty else { return [] }
        let outer = containers(polys)
        var waiting = [Int](repeating: 0, count: polys.count)      // số hình bên trong chưa chạy
        for o in outer { for k in o { waiting[k] += 1 } }
        // quá nhiều đỉnh thì chỉ xét điểm đầu của nét khép kín, để không phải chờ lâu lúc bấm Bắt đầu
        let everyVertex = polys.reduce(0) { $0 + $1.count } * polys.count < 100_000_000
        var left = Array(polys.indices), out: [[CGPoint]] = []
        while !left.isEmpty {
            var best = (d: Double.infinity, slot: 0, start: 0)
            for (slot, i) in left.enumerated() where waiting[i] == 0 {
                let p = polys[i]
                if isClosed(p) && everyVertex {
                    for k in 0..<(p.count - 1) { let d = dist(p[k], pos); if d < best.d { best = (d, slot, k) } }
                } else {
                    for k in [0, p.count - 1] { let d = dist(p[k], pos); if d < best.d { best = (d, slot, k) } }
                }
            }
            let i = left.remove(at: best.slot), p = polys[i]
            for k in outer[i] { waiting[k] -= 1 }
            let q: [CGPoint]
            if best.start == 0 { q = p }
            else if isClosed(p) { q = Array(p[best.start..<(p.count - 1)] + p[0...best.start]) }
            else { q = p.reversed() }
            out.append(q); pos = q[q.count - 1]
        }
        return out
    }

    // MARK: Quét (ảnh, khắc phủ, nét dày)

    /// Một đoạn đốt trong hàng: cột đầu, cột cuối, công suất S.
    typealias Run = (a: Int, b: Int, s: Int)
    /// Một phần của hàng quét.
    struct Row { var r: Int; var runs: [Run]; var a: Int { runs[0].a }; var b: Int { runs[runs.count - 1].b } }

    struct Motion {
        var step: Double       // mm mỗi điểm
        var speed: Double      // mm/s khi khắc
        var rapid: Double      // mm/s khi chạy nhanh
        var accel: Double      // mm/s²
        var overscan: Double   // mm
        /// Đoạn chạy lại đúng tốc độ khắc trước khi đốt tiếp, sau khi vượt khoảng trắng.
        var settle = 1.0
        /// Khoảng trắng ngắn nhất (mm) đáng để tăng tốc vượt qua.
        var minGap: Double { rapid > speed * 1.1 ? 2 * settle + 3 : .infinity }

        func gapTime(_ d: Double) -> Double {
            guard d >= minGap else { return d / speed }
            let x = d - settle
            let peak = min(rapid, (speed * speed + accel * x).squareRoot())
            return settle / speed + 2 * (peak - speed) / accel + (x - (peak * peak - speed * speed) / accel) / peak
        }
        func travel(_ d: Double) -> Double { d < rapid * rapid / accel ? 2 * (d / accel).squareRoot() : d / rapid + rapid / accel }
    }

    /// Chia các hàng thành dải: hai vùng cách nhau khoảng trắng rộng được quét riêng từng vùng,
    /// thay vì hàng nào cũng chạy qua lại cả khoảng trắng. Chọn cách chia có thời gian ước tính ngắn nhất.
    static func strips(_ rows: [Row], motion m: Motion) -> [[Row]] {
        var best: [[Row]] = [], bestT = Double.infinity
        for gap in [Double.infinity, 40, 25, 15, 10] {
            let s = split(rows, gap: gap, step: m.step)
            var t = 0.0
            for strip in s {
                t += m.travel(10)
                for row in strip {
                    t += 2 * m.overscan / m.speed + 2 * m.speed / m.accel
                    for (k, run) in row.runs.enumerated() {
                        t += Double(run.b - run.a) * m.step / m.speed
                        if k > 0 { t += m.gapTime(Double(run.a - row.runs[k - 1].b) * m.step) }
                    }
                }
            }
            if t < bestT { bestT = t; best = s }
        }
        return best
    }

    private static func split(_ rows: [Row], gap: Double, step: Double) -> [[Row]] {
        guard gap.isFinite else { return rows.isEmpty ? [] : [rows] }
        var done: [[Row]] = [], active: [[Row]] = []
        let margin = Int((1 / step).rounded(.up))                  // lệch dưới 1 mm vẫn coi là liền nhau
        for row in rows {
            var spans: [Row] = []
            for run in row.runs {
                if let last = spans.last, Double(run.a - last.b) * step < gap { spans[spans.count - 1].runs.append(run) }
                else { spans.append(Row(r: row.r, runs: [run])) }
            }
            // vùng đã hết (trống quá 0.5 mm) thì đóng lại
            let old = active.filter { Double(row.r - $0.last!.r) * step > max(0.5, 1.5 * step) }
            done += old
            active.removeAll { Double(row.r - $0.last!.r) * step > max(0.5, 1.5 * step) }
            func touch(_ x: Row, _ y: Row) -> Bool { x.a <= y.b + margin && y.a <= x.b + margin }
            var next: [[Row]] = [], taken = Set<Int>()
            for sp in spans {
                let hits = active.indices.filter { touch(active[$0].last!, sp) }
                if hits.count == 1, !taken.contains(hits[0]), spans.filter({ touch(active[hits[0]].last!, $0) }).count == 1 {
                    taken.insert(hits[0]); next.append(active[hits[0]] + [sp])
                } else {
                    for h in hits where !taken.contains(h) { taken.insert(h); done.append(active[h]) }   // tách / nhập nhánh
                    next.append([sp])
                }
            }
            next += active.indices.filter { !taken.contains($0) }.map { active[$0] }
            active = next
        }
        return done + active
    }
}
