import Foundation

/// Gửi G-code cho GRBL theo kiểu "đếm ký tự" (character-counting), như LightBurn / UGS:
/// luôn giữ bộ đệm nhận 128 byte của GRBL gần đầy thay vì gửi 1 dòng rồi chờ "ok".
/// Nhờ vậy bộ lập kế hoạch chuyển động của máy không bị rỗng khi chạy các đoạn rất ngắn
/// (nét hằn, khắc ảnh) → máy chạy mượt, không giật / khựng.
///
/// Mọi trạng thái chỉ được đọc/ghi trên `port.queue` (hàng đợi riêng ưu tiên cao),
/// nên giao diện bận vẽ hay macOS làm chậm app cũng không làm máy phải chờ lệnh.
final class LineStreamer: @unchecked Sendable {
    private let port: SerialPort
    private var q: DispatchQueue { port.queue }
    /// Bộ đệm nhận của GRBL là 128 byte; chừa 1 byte cho an toàn.
    let rxSize = 127

    private var job: [String] = []
    private var jobPos = 0
    private var jobActive = false
    private var jobAcked = 0
    private var jobTotal = 0
    private var cmds: [String] = []                       // lệnh lẻ (jog, khung, lệnh tay…) – ưu tiên trước job
    private var inFlight: [(line: String, bytes: Int, isJob: Bool)] = []
    private var inFlightBytes = 0
    private var exclusive = false                         // lệnh hệ thống "$…" đang chờ trả lời: không gửi gì thêm

    /// Gọi trên `port.queue` khi GRBL báo lỗi một dòng: (dòng trả lời, lệnh gây lỗi).
    var onError: ((String, String) -> Void)?
    /// Gọi trên `port.queue` khi GRBL đã nhận hết các dòng của job.
    var onJobFinished: (() -> Void)?

    init(port: SerialPort) { self.port = port }

    /// Lệnh hệ thống của GRBL ($X, $#, $$, $H…) – GRBL yêu cầu bộ đệm rỗng trước khi gửi. "$J=" (jog) thì gửi liên tục được.
    private static func isSystem(_ s: String) -> Bool { s.hasPrefix("$") && !s.hasPrefix("$J=") }

    func enqueue(_ cmd: String) {
        q.async { self.cmds.append(cmd); self.pump() }
    }

    func startJob(_ lines: [String]) {
        q.async {
            self.job = lines; self.jobPos = 0; self.jobAcked = 0; self.jobTotal = lines.count
            self.jobActive = !lines.isEmpty
            self.pump()
        }
    }

    /// Bỏ các dòng chưa gửi (job + lệnh lẻ). Các dòng đã nằm trong bộ đệm GRBL vẫn chạy tiếp.
    func clearQueued() {
        q.async {
            self.job = []; self.jobPos = 0; self.jobActive = false; self.cmds = []
        }
    }

    /// GRBL đã khởi động lại (hoặc vừa kết nối): bộ đệm của nó đã trống.
    func machineWasReset() {
        q.async {
            self.inFlight.removeAll(); self.inFlightBytes = 0; self.exclusive = false
            self.pump()
        }
    }

    /// Reset mềm (Ctrl-X): gửi 0x18 rồi coi như bộ đệm GRBL đã trống – trên cùng hàng đợi để đúng thứ tự.
    func softReset() {
        q.async {
            self.job = []; self.jobPos = 0; self.jobActive = false; self.cmds = []
            self.port.write(Data([0x18]))
            self.inFlight.removeAll(); self.inFlightBytes = 0; self.exclusive = false
        }
    }

    /// Tiến độ job: (số dòng GRBL đã nhận, tổng số dòng).
    func progress() -> (acked: Int, total: Int) {
        q.sync { (jobAcked, jobTotal) }
    }

    /// Xử lý một dòng GRBL gửi về (gọi trên `port.queue`). Trả về true nếu là "ok"/"error" và đã xử lý xong.
    func consume(_ line: String) -> Bool {
        let isOk = line == "ok"
        let isErr = line.hasPrefix("error")
        guard isOk || isErr else { return false }
        if !inFlight.isEmpty {
            let f = inFlight.removeFirst()
            inFlightBytes -= f.bytes
            if f.isJob { jobAcked += 1 }
            if Self.isSystem(f.line) { exclusive = false }
            if isErr { onError?(line, f.line) }
        }
        pump()
        return true
    }

    private func pump() {
        while port.isOpen && !exclusive {
            let fromCmd = !cmds.isEmpty
            let next: String
            if fromCmd { next = cmds[0] }
            else if jobActive && jobPos < job.count { next = job[jobPos] }
            else { break }

            let bytes = next.utf8.count + 1
            if Self.isSystem(next) {
                guard inFlight.isEmpty else { break }
            } else if !inFlight.isEmpty && inFlightBytes + bytes > rxSize {
                break                                   // bộ đệm GRBL đầy: chờ "ok"
            }
            if fromCmd { cmds.removeFirst() } else { jobPos += 1 }
            inFlight.append((next, bytes, !fromCmd))
            inFlightBytes += bytes
            if Self.isSystem(next) { exclusive = true }
            guard port.writeLine(next) else { return }
        }
        if jobActive && jobAcked >= jobTotal {
            jobActive = false; job = []
            onJobFinished?()
        }
    }
}
