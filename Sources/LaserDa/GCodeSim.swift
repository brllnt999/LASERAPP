import Foundation
import CoreGraphics

/// Mô phỏng G-code theo cách GRBL tăng / giảm tốc: ra thời gian từng đoạn.
/// Là ước tính: chưa tính độ trễ cổng USB và bộ đệm 16 đoạn của máy.
struct GCodeSim {
    struct Move { var a: CGPoint, b: CGPoint, s: Float, rapid: Bool, line: Int32, end: Float }   // end = giây lúc xong đoạn
    var moves: [Move] = []
    var total = 0.0, burnTime = 0.0, travelTime = 0.0
    var burnLength = 0.0, travelLength = 0.0
    var box = CGRect.null
    var lineCount = 0

    init(_ g: [String], rapid: Double = 6000, accel: Double = 1000) {
        var x = 0.0, y = 0.0, mode = 0, s = 0.0, f = 1000.0, stop = true, line = 0
        var feed: [Double] = [], stops: [Bool] = []
        moves.reserveCapacity(g.count)
        for raw in g where !raw.isEmpty && !raw.hasPrefix(";") {
            var nx = x, ny = y, axis = false, num = 0.0, cmd: UInt8 = 0, frac = 0.0, neg = false
            func apply() {
                let v = neg ? -num : num
                switch cmd {
                case 71: if v == 0 || v == 1 { mode = Int(v) }
                case 77: stop = true
                case 88: nx = v; axis = true
                case 89: ny = v; axis = true
                case 83: s = v
                case 70: f = v
                default: break
                }
            }
            for c in raw.utf8 {
                if c >= 65 { apply(); cmd = c & 0xDF; num = 0; frac = 0; neg = false }
                else if c == 45 { neg = true } else if c == 46 { frac = 1 }
                else if c >= 48, c <= 57 {
                    if frac > 0 { frac /= 10; num += Double(c - 48) * frac } else { num = num * 10 + Double(c - 48) }
                }
            }
            apply()
            if axis, nx != x || ny != y {
                let b = CGPoint(x: nx, y: ny)
                moves.append(Move(a: CGPoint(x: x, y: y), b: b, s: mode == 0 ? 0 : Float(s), rapid: mode == 0, line: Int32(line), end: 0))
                feed.append(f); stops.append(stop); stop = false
                if mode == 1, s > 0 { box = box.union(CGRect(x: min(x, nx), y: min(y, ny), width: abs(nx - x), height: abs(ny - y))) }
                x = nx; y = ny
            }
            line += 1
        }
        lineCount = line
        let n = moves.count
        guard n > 0 else { return }
        // tốc độ danh định, gia tốc theo hướng, tốc độ qua khớp nối (độ lệch khớp 0.01 mm)
        var len = [Double](repeating: 0, count: n), vn = len, acc = len, vj = [Double](repeating: 0, count: n + 1)
        var px = 0.0, py = 0.0
        for i in 0..<n {
            let m = moves[i], dx = m.b.x - m.a.x, dy = m.b.y - m.a.y, l = hypot(dx, dy), ux = dx / l, uy = dy / l
            let k = max(abs(ux), abs(uy))
            len[i] = l; acc[i] = accel / k; vn[i] = min(m.rapid ? .infinity : max(1, feed[i]), rapid / k) / 60
            if i > 0, !stops[i] {
                let c = -(px * ux + py * uy)
                var v = min(vn[i - 1], vn[i])
                if c > 0.999999 { v = 0 } else if c > -0.999999 { let h = (0.5 * (1 - c)).squareRoot(); v = min(v, (accel * 0.01 * h / (1 - h)).squareRoot()) }
                vj[i] = v
            }
            px = ux; py = uy
        }
        for i in stride(from: n - 1, through: 0, by: -1) { vj[i] = min(vj[i], (vj[i + 1] * vj[i + 1] + 2 * acc[i] * len[i]).squareRoot()) }
        var t = 0.0, v0 = 0.0
        for i in 0..<n {
            let a = acc[i], v1 = min(vj[i + 1], (v0 * v0 + 2 * a * len[i]).squareRoot())
            let top = min(vn[i], ((2 * a * len[i] + v0 * v0 + v1 * v1) / 2).squareRoot())
            let d = max(0, len[i] - (top * top - v0 * v0) / (2 * a) - (top * top - v1 * v1) / (2 * a))
            let dt = max(0, top - v0) / a + max(0, top - v1) / a + d / max(top, 1e-3)
            t += dt; v0 = v1; moves[i].end = Float(t)
            if moves[i].s > 0 { burnTime += dt; burnLength += len[i] } else { travelTime += dt; travelLength += len[i] }
        }
        total = t
    }

    /// Giây đã chạy khi máy nhận xong dòng thứ i (để tính thời gian còn lại).
    func timeByLine() -> [Float] {
        var out = [Float](repeating: 0, count: lineCount + 1), k = 0, t: Float = 0
        for i in 0..<lineCount {
            while k < moves.count, Int(moves[k].line) <= i { t = moves[k].end; k += 1 }
            out[i + 1] = t
        }
        return out
    }

    /// Số đoạn đã chạy xong ở giây thứ `t`.
    func index(at t: Double) -> Int {
        var lo = 0, hi = moves.count
        while lo < hi { let m = (lo + hi) / 2; if Double(moves[m].end) <= t { lo = m + 1 } else { hi = m } }
        return lo
    }
}
