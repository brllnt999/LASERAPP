// Mô phỏng máy GRBL (gia tốc, bộ đệm 16 đoạn, cổng 115200) để đo thời gian G-code.
// Là ước tính, dùng để so sánh giữa hai bản mã, không phải thời gian thật.
import Foundation
struct Seg { var a: CGPoint, b: CGPoint, s: Int, rapid: Bool, f: Double, bytes: Int, stop: Bool }
func parse(_ g: [String]) -> [Seg] {
    var out: [Seg] = [], x = 0.0, y = 0.0, mode = 0, s = 0, f = 1000.0, extra = 0, stop = false
    for l in g where !l.hasPrefix(";") && !l.isEmpty {
        var ax = false, nx = x, ny = y
        let cs = Array(l.utf8); var i = 0
        while i < cs.count {
            let c = cs[i]; i += 1
            if c == 32 { continue }
            var j = i; while j < cs.count, (cs[j] >= 48 && cs[j] <= 57) || cs[j] == 46 || cs[j] == 45 { j += 1 }
            let v = Double(String(decoding: cs[i..<j], as: UTF8.self)) ?? 0; i = j
            switch c {
            case 71: if v == 0 || v == 1 { mode = Int(v) }
            case 77: stop = true
            case 88: nx = v; ax = true
            case 89: ny = v; ax = true
            case 83: s = Int(v)
            case 70: f = v
            default: break
            }
        }
        if ax && (nx != x || ny != y) {
            out.append(Seg(a: CGPoint(x: x, y: y), b: CGPoint(x: nx, y: ny), s: mode == 0 ? 0 : s, rapid: mode == 0, f: f, bytes: cs.count + 1 + extra, stop: stop))
            extra = 0; stop = false; x = nx; y = ny
        } else { extra += cs.count + 1; if !ax && l.contains("S") { stop = true } }
    }
    return out
}
/// trả về (tổng giây, giây đốt, giây G1 tắt laser, giây G0)
func simulate(_ q: [Seg], acc: Double, rapid: Double = 6000, serial: Bool = true) -> (Double, Double, Double, Double) {
    let n = q.count; if n == 0 { return (0,0,0,0) }
    var len = [Double](), vn = [Double](), ux = [Double](), uy = [Double](), vj = [Double](repeating: 0, count: n + 1), am = [Double]()
    for e in q { let dx = e.b.x - e.a.x, dy = e.b.y - e.a.y, l = hypot(dx, dy); len.append(l); ux.append(dx/l); uy.append(dy/l)
        let m = max(abs(dx/l), abs(dy/l)); vn.append(min(e.rapid ? 1e9 : e.f, rapid / m) / 60); am.append(acc / m) }
    for i in 1..<n where !q[i].stop {
        let c = -(ux[i-1]*ux[i] + uy[i-1]*uy[i]); var v = min(vn[i-1], vn[i])
        if c > 0.999999 { v = 0 } else if c > -0.999999 { let sh = sqrt(0.5*(1-c)); v = min(v, sqrt(acc*0.01*sh/(1-sh))) }
        vj[i] = v
    }
    var fin = [Double](repeating: 0, count: n), parsed = fin, arr = fin
    var t = 0.0, ve = 0.0, last = -1, k = -1, out = 0
    var r = (0.0, 0.0, 0.0, 0.0)
    func arrive(_ j: Int, _ now: Double) { // nhận dòng j
        out += q[j].bytes; var st = j > 0 ? arr[j-1] : 0
        while out > 127 && k < j - 1 { k += 1; out -= q[k].bytes; st = max(st, parsed[k]) }
        arr[j] = st + Double(q[j].bytes) / 11520
        parsed[j] = max(arr[j] + 0.0007, max(j > 0 ? parsed[j-1] : 0, j >= 15 ? fin[j-15] : 0))
    }
    for i in 0..<n {
        if last < i { arrive(i, t); last = i }
        if serial && parsed[i] > t { t = parsed[i]; ve = 0 }
        while last + 1 < n && last + 1 < i + 15 { if serial && parsed[last] > t { break }; arrive(last + 1, t); last += 1 }
        var hi = min(last, i + 14); if serial { while hi > i && parsed[hi] > t { hi -= 1 } }
        var vx = 0.0, j = hi
        while j > i { vx = min(vj[j], sqrt(vx*vx + 2*am[j]*len[j])); j -= 1 }
        vx = min(vx, sqrt(ve*ve + 2*am[i]*len[i]))
        let a = am[i], v0 = min(ve, vn[i])
        let vp = min(vn[i], sqrt((2*a*len[i] + v0*v0 + vx*vx)/2))
        let d1 = max(0,(vp*vp - v0*v0)/(2*a)), d2 = max(0,(vp*vp - vx*vx)/(2*a))
        let dt = max(0,(vp - v0)/a) + max(0,(vp - vx)/a) + max(0, len[i]-d1-d2)/max(vp, 1e-3)
        t += dt; ve = vx; fin[i] = t
        if q[i].rapid { r.3 += dt } else if q[i].s > 0 { r.1 += dt } else { r.2 += dt }
    }
    r.0 = t; return r
}
