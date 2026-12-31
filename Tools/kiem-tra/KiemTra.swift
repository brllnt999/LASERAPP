// Đo thời gian từng lớp, ghi G-code, kiểm tra thứ tự trong/ngoài và chạy tiếp giữa chừng.
// Biên dịch cùng mã nguồn app (trừ LaserDaApp, ContentView, MainWindow) – xem so-sanh.sh.
import Foundation

@main @MainActor struct KiemTra {
    static let out0 = CommandLine.arguments[1]
    static let files0 = CommandLine.arguments.dropFirst(2)
    static func main() { thoiGian(); kiemTra() }
    static func thoiGian() {
    let out = out0
    let files = files0
    for fpath in files {
        let p = ProjectModel(); p.open(url: URL(fileURLWithPath: fpath))
        let name = (fpath as NSString).lastPathComponent
        func run(_ tag: String) {
            let g = p.gcode(); let q = parse(g)
            let a = simulate(q, acc: 1000), b = simulate(q, acc: 500), c = simulate(q, acc: 1000, serial: false)
            print(String(format: "%@ [%@] dòng %d, %d KB | a1000 %.0fs (đốt %.0f, G1 tắt %.0f, G0 %.0f) | a500 %.0fs | không nghẽn USB %.0fs", String(name.prefix(34)), tag, g.count, g.reduce(0){$0+$1.utf8.count+1}/1024, a.0, a.1, a.2, a.3, b.0, c.0))
            try? g.joined(separator: "\n").write(toFile: "\(out)/\(name)_\(tag.replacingOccurrences(of: "/", with: "-")).gcode", atomically: true, encoding: .utf8)
        }
        let all = p.layers
        for L in all { p.layers = [L]; p.layers[0].enabled = true; run(String(L.name.prefix(9))) }
        p.layers = all
        if let i = p.layers.firstIndex(where: { $0.kind == .image }) {
            p.layers = [all[i]]; p.layers[0].dither = .grayscale; run("xám")
        }
        if let i = all.firstIndex(where: { $0.name.hasPrefix("Hằn") }) {
            p.layers = [all[i]]; p.layers[0].lineMode = .thick; p.layers[0].bidirectional = false; p.layers[0].passes = 2; p.offsetX = 7; p.offsetY = 3; run("1chieu")
            p.offsetX = 0; p.offsetY = 0; p.layers = [all[i]]; p.layers[0].lineMode = .fill; run("phủ")
            p.layers = [all[i]]; p.layers[0].stitch = false; p.layers[0].lineMode = .thick; run("nét dày")
        }
    }
}
    static func kiemTra() {
  for fpath in files0 {
    let p = ProjectModel(); p.open(url: URL(fileURLWithPath: fpath)); let n = (fpath as NSString).lastPathComponent, out = out0
    func w(_ t: String) { try! p.gcode().joined(separator: "\n").write(toFile: "\(out)/\(n)_\(t).gcode", atomically: true, encoding: .utf8) }
    let all = p.layers
    p.layers = all.filter { $0.kind == .line }; w("moi-lop-net")
    if let i = all.firstIndex(where: { $0.kind == .image }) { p.layers = [all[i]]; p.layers[0].scanOffset = 0.15; w("bulech") }
    // thứ tự trong/ngoài của lớp Cắt
    for L in all where L.name.hasPrefix("Cắt") {
      p.layers = [L]; var polys: [[CGPoint]] = [], last = CGPoint(x: -1e9, y: 0)
      for e in parse(p.gcode()) where !e.rapid { if e.a == last { polys[polys.count-1].append(e.b) } else { polys.append([e.a, e.b]) }; last = e.b }
      func inside(_ c: CGPoint, _ P: [CGPoint]) -> Bool { var r = false, j = P.count-1; for k in P.indices { if (P[k].y > c.y) != (P[j].y > c.y), c.x < (P[j].x-P[k].x)*(c.y-P[k].y)/(P[j].y-P[k].y)+P[k].x { r.toggle() }; j = k }; return r }
      var bad = 0, pairs = 0
      for o in polys.indices { let P = polys[o]; guard P.count > 3, hypot(P[0].x-P.last!.x, P[0].y-P.last!.y) < 0.02 else { continue }
        for i in polys.indices where i != o && polys[i].allSatisfy({ inside($0, P) }) { pairs += 1; if i > o { bad += 1 } } }
      print(n, "lần", L.passes, "nét", polys.count, "cặp trong/ngoài", pairs, "sai thứ tự", bad)
    }
    p.layers = all; let g = p.gcode().filter { !$0.hasPrefix(";") }
    let full = parse(g); var bad = 0, tried = 0
    for s in stride(from: 40, to: g.count, by: max(1, g.count / 60)) {
      let (l, pre) = JobRecovery.resumeLines(g, from: s)
      let a = parse(Array(l)).filter { !$0.rapid && $0.s > 0 }, b = full.filter { !$0.rapid && $0.s > 0 }.suffix(a.count)
      tried += 1; _ = pre
      if !zip(a, b).allSatisfy({ $0.a == $1.a && $0.b == $1.b && $0.s == $1.s && $0.f == $1.f }) { bad += 1 }
    }
    print("  chạy tiếp: thử", tried, "sai", bad)
  }
}
}
