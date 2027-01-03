import Foundation
import Combine

/// Điều khiển máy laser GRBL (Sculpfun S10): kết nối, trạng thái, jog, chạy G-code.
@MainActor
final class GrblController: ObservableObject {
    enum MachineState: String { case disconnected = "Chưa kết nối", idle = "Sẵn sàng", run = "Đang chạy",
                                hold = "Tạm dừng", jog = "Đang di chuyển", alarm = "Báo lỗi (Alarm)",
                                door = "Cửa", home = "Về gốc", unknown = "Đang chờ…" }

    @Published var ports: [String] = SerialPort.availablePorts()
    @Published var selectedPort: String = ""
    @Published var state: MachineState = .disconnected
    @Published var posX: Double = 0
    @Published var posY: Double = 0
    @Published var log: [String] = []
    @Published var progress: Double = 0          // 0…1
    @Published var jobRunning = false
    @Published var jobPaused = false
    @Published var lastError: String?
    /// Độ lệch gốc làm việc so với toạ độ máy (WCO = MPos − WPos), để vẽ đúng chỗ trên bàn.
    @Published var wcoX: Double = 0
    @Published var wcoY: Double = 0
    /// Trạng thái khí thổi theo báo cáo của GRBL (trường A: F = M8, M = M7). nil = chưa biết.
    @Published var airFlood: Bool? = nil
    @Published var airMist: Bool? = nil
    @Published var airError: String?
    /// Bước di chuyển đầu laser (mm) – dùng chung cho nút mũi tên và phím mũi tên.
    @Published var jogStep: Double = 10
    var jogFeed: Double = 3000
    /// Laser nhẹ để quan sát vị trí (chấm sáng), tính theo %.
    @Published var pointerOn = false
    /// Đọc từ báo cáo trạng thái GRBL: tốc độ và công suất S máy đang dùng thật, mức chỉnh công suất (Ov, %).
    @Published var liveFeed: Double = 0
    @Published var liveS: Double = 0
    @Published var ovSpindle: Int = 100
    @Published var ovFeed: Int = 100
    private var jobID = 0
    /// Cài đặt GRBL đọc được ($30 = S tối đa, $32 = chế độ laser)
    @Published var grblMaxS: Double? = nil
    @Published var grblLaserMode: Bool? = nil
    @Published var pointerPower: Double = 1
    private var pointerTimer: Timer?
    /// Tự tắt laser nhẹ sau chừng này giây, phòng quên.
    let pointerAutoOff: TimeInterval = 60

    /// Đã đặt gốc riêng (X0 Y0 khác chỗ lúc bật máy) hay chưa.
    var originIsSet: Bool { abs(wcoX) > 0.05 || abs(wcoY) > 0.05 }
    /// Có thể di chuyển tay lúc này không.
    var canJog: Bool { isConnected && !jobRunning && (state == .idle || state == .jog) }

    /// Di chuyển một bước theo hướng (dx, dy ∈ -1/0/1). `fine` = bước 0.1 mm (giữ Shift).
    func jogStepDir(_ dx: Double, _ dy: Double, fine: Bool = false) {
        guard canJog else { return }
        let s = fine ? 0.1 : jogStep
        traveling = false
        jog(dx: dx * s, dy: dy * s, feed: s < 1 ? 600 : jogFeed)
    }

    /// Job chạy dở đã lưu trên đĩa (hiện thanh "Chạy tiếp"). nil = không có.
    @Published var resumeInfo: ResumeInfo? = JobRecovery.loadInfo()
    private var recovery: ResumeInfo?            // tiến trình job đang chạy
    private var recoveryBase = 0                 // dòng của job gốc ứng với dòng đầu phần chạy tiếp
    private var recoveryPre = 0                  // số dòng mở đầu thêm vào khi chạy tiếp
    private var recoveryTick = 0

    private let port = SerialPort()
    /// Gửi G-code liên tục trên hàng đợi riêng (xem LineStreamer).
    private let streamer: LineStreamer
    private var resetAfterHold = false           // DỪNG: chờ máy hãm hẳn rồi mới reset để không mất vị trí
    private var g54Checked = false
    private var statusTimer: Timer?
    private var jobTotal = 0
    private var wco: [Double] = [0, 0, 0]
    /// Báo macOS: đang điều khiển máy (không cho App Nap làm chậm app) / đang chạy job (không cho Mac ngủ).
    private var connectionActivity: NSObjectProtocol?
    private var jobActivity: NSObjectProtocol?

    init() {
        let st = LineStreamer(port: port)
        streamer = st
        // "ok"/"error" được xử lý ngay trên hàng đợi cổng serial; chỉ các dòng khác mới chuyển về luồng chính.
        port.onLine = { [weak self] line in
            if st.consume(line) { return }
            Task { @MainActor in self?.handle(line) }
        }
        st.onError = { [weak self] resp, cmd in
            Task { @MainActor in self?.reportError(resp, command: cmd) }
        }
        st.onJobFinished = { [weak self] in
            Task { @MainActor in self?.jobFinished() }
        }
        port.onClose = { [weak self] in
            Task { @MainActor in self?.didClose() }
        }
        port.onFailure = { [weak self] msg in
            Task { @MainActor in
                guard let self else { return }
                if self.jobRunning { self.append("✕ Job bị dừng giữa chừng.") }
                self.lastError = msg
                self.append("✕ \(msg)")
            }
        }
        if let first = ports.first { selectedPort = first }
    }

    var isConnected: Bool { port.isOpen }

    // MARK: Kết nối

    func refreshPorts() {
        ports = SerialPort.availablePorts()
        if !ports.contains(selectedPort) { selectedPort = ports.first ?? "" }
    }

    func connect() {
        guard !selectedPort.isEmpty else { lastError = "Chưa chọn cổng USB"; return }
        do {
            try port.open(path: selectedPort)
            state = .unknown
            append("» Đã mở \(selectedPort)")
            streamer.machineWasReset()
            connectionActivity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
                reason: "Đang kết nối máy laser")
            // đánh thức GRBL
            port.write(Data([0x0D, 0x0A, 0x0D, 0x0A]))
            statusTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.statusTick() }
            }
            statusTimer?.tolerance = 0.02
            // nếu bo không tự khởi động lại khi mở cổng (không có dòng "Grbl …") thì vẫn kiểm tra gốc G54
            g54Checked = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                Task { @MainActor in self?.checkStoredOrigin() }
            }
        } catch {
            lastError = error.localizedDescription
            append("✕ \(error.localizedDescription)")
        }
    }

    func disconnect() {
        stopJob(immediate: true)
        port.close()
    }

    /// S10 không có công tắc hành trình: toạ độ máy = 0 tại chỗ đầu laser lúc bật nguồn.
    /// Gốc G54 lại được GRBL lưu vĩnh viễn trong EEPROM, nên sau khi tắt/bật máy gốc cũ bị cộng dồn
    /// lên vị trí mới → X0 Y0 lệch khỏi chỗ đã đặt. Khi kết nối: nếu G54 ≠ 0 thì đưa về 0.
    private func checkStoredOrigin() {
        guard isConnected, !g54Checked else { return }
        g54Checked = true
        send("$#")
        send("$$")
    }

    private func didClose() {
        jobInterrupted("Mất kết nối")
        statusTimer?.invalidate(); statusTimer = nil
        state = .disconnected
        jobRunning = false; jobPaused = false
        streamer.clearQueued(); streamer.machineWasReset()
        pointerWasTurnedOff()
        endJobActivity()
        if let a = connectionActivity { ProcessInfo.processInfo.endActivity(a); connectionActivity = nil }
        append("» Đã ngắt kết nối")
    }

    /// 4 lần/giây: hỏi trạng thái máy, cập nhật thanh tiến độ (không cập nhật theo từng dòng để giao diện không phải vẽ lại liên tục).
    private func statusTick() {
        port.write(Data("?".utf8))
        if jobRunning, jobTotal > 0 {
            let p = streamer.progress()
            let v = Double(p.acked) / Double(max(1, p.total))
            if abs(v - progress) > 0.001 { progress = v }
            recoveryTick += 1
            if recoveryTick % 4 == 0 {
                recordProgress()                                // lưu tiến trình mỗi giây
                if timeline.count > p.acked, let all = timeline.last { remaining = Double(all - timeline[p.acked]) * 100 / Double(max(10, ovFeed)) }
            }
        }
    }

    /// Ghi tiến trình hiện tại ra đĩa.
    private func recordProgress(reason: String? = nil) {
        guard var r = recovery else { return }
        let p = streamer.progress()
        r.done = min(r.total, recoveryBase + max(0, p.acked - recoveryPre))
        r.updated = Date()
        if let reason { r.stopReason = reason }
        recovery = r
        JobRecovery.save(r)
    }

    /// Job dừng giữa chừng (dừng tay, lỗi, mất kết nối…): giữ tiến trình để chạy tiếp được.
    private func jobInterrupted(_ reason: String) {
        guard jobRunning, recovery != nil else { return }
        recordProgress(reason: reason)
        resumeInfo = recovery
        recovery = nil
        if let r = resumeInfo {
            append(String(format: "» Đã lưu tiến trình: %.0f %% (dòng %d/%d) – có thể chạy tiếp", r.percent, r.done, r.total))
        }
    }

    /// Bỏ job dở đã lưu.
    func discardSavedJob() {
        JobRecovery.clear()
        resumeInfo = nil
    }

    /// Chạy tiếp job đã lưu từ dòng `start` của job gốc.
    /// `restoreOrigin`: đặt lại gốc làm việc như lúc chạy job cũ (cần thiết khi máy đã tắt/bật lại –
    /// với điều kiện lúc bật máy đầu laser ở đúng chỗ như lần trước, vì S10 không có công tắc hành trình).
    func continueSavedJob(from start: Int, restoreOrigin: Bool) {
        guard canJog, let info = resumeInfo, let original = JobRecovery.loadLines(), !original.isEmpty else {
            lastError = "Không đọc được job đã lưu"; return
        }
        if pointerOn { send("M5 S0"); pointerWasTurnedOff() }
        if restoreOrigin {
            // WPos mới = MPos − gốc cũ  →  G92 đặt vị trí hiện tại thành giá trị đó
            let mx = posX + wcoX, my = posY + wcoY
            send(String(format: "G92 X%.3f Y%.3f", mx - info.wcoX, my - info.wcoY))
        }
        let s = min(max(0, start), original.count - 1)
        let (lines, pre) = JobRecovery.resumeLines(original, from: s)
        var r = info
        r.stopReason = nil; r.updated = Date(); r.done = s
        recovery = r; recoveryBase = s; recoveryPre = pre
        JobRecovery.save(r)
        resumeInfo = nil
        append(String(format: "» Chạy tiếp job \"%@\" từ dòng %d/%d (%.0f %%)", info.fileName, s, info.total, Double(s) / Double(max(1, info.total)) * 100))
        run(lines)
    }

    private func endJobActivity() {
        if let a = jobActivity { ProcessInfo.processInfo.endActivity(a); jobActivity = nil }
    }

    /// GRBL đã nhận hết các dòng của job (máy có thể còn chạy nốt vài đoạn trong bộ đệm).
    private func jobFinished() {
        guard jobRunning else { return }
        JobRecovery.clear(); recovery = nil; resumeInfo = nil
        jobRunning = false; jobPaused = false; progress = 1
        endJobActivity()
        append("✓ Hoàn tất job")
    }

    private func reportError(_ resp: String, command: String) {
        append("✕ \(resp)  (lệnh: \(command))")
        let cmd = command.uppercased()
        if cmd.contains("M7") || cmd.contains("M8") || cmd.contains("M9") {
            airError = "Bo mạch không nhận lệnh khí thổi \(command) (\(resp)). Thử đổi M7/M8, hoặc bo không có cổng Air Assist."
            append("✕ \(airError!)")
        }
    }

    // MARK: Lệnh

    /// Gửi một lệnh lẻ (chờ "ok" trước khi gửi lệnh kế).
    func send(_ cmd: String) {
        guard isConnected else { return }
        streamer.enqueue(cmd)
        if !jobRunning { append("→ \(cmd)") }
    }

    func unlock() { send("$X") }

    func jog(dx: Double, dy: Double, feed: Double = 3000) {
        send(String(format: "$J=G91 G21 X%.3f Y%.3f F%.0f", dx, dy, feed))
    }

    /// Đang chạy tới một toạ độ (không phải bước mũi tên), để hiện nút Dừng lại.
    private(set) var traveling = false

    /// Đi tới toạ độ tuyệt đối. Nơi gọi phải kiểm tra điểm nằm trong bàn: S10 không có công tắc hành trình để tự dừng.
    func travel(to s: Spot, feed: Double = 6000) {
        guard canJog else { return }
        traveling = true
        send(s.command(feed: feed))
    }

    func cancelJog() { port.write(Data([0x85])) }

    /// Đặt gốc toạ độ làm việc (X0 Y0) tại vị trí đầu laser hiện tại.
    /// Dùng G92 (không ghi EEPROM, mất khi tắt nguồn) thay cho G10 L20 (lưu vĩnh viễn → lệch sau khi bật lại máy).
    func setOriginHere() { send("G92 X0 Y0") }

    /// Xoá gốc tạm: X0 Y0 trở về chỗ đầu laser lúc bật nguồn.
    func clearOrigin() { send("G92.1") }

    /// Bật/tắt khí thổi. Khi đang chạy job dùng lệnh tức thời của GRBL (0xA0 = M8, 0xA1 = M7) để không chen vào luồng G-code.
    func setAir(_ on: Bool, command: String) {
        guard isConnected else { return }
        airError = nil
        if jobRunning {
            let mist = command == "M7"
            let current = (mist ? airMist : airFlood) ?? !on
            if current != on { port.write(Data([mist ? 0xA1 : 0xA0])) }
            append("» Khí thổi \(on ? "BẬT" : "TẮT") (lệnh tức thời)")
        } else {
            send(on ? command : "M9")
        }
    }

    // MARK: Chỉnh khi đang chạy

    /// Mức chỉnh tốc độ tức thời (Ov, %).
    enum Live { case power, speed }

    /// Chỉnh công suất / tốc độ ngay khi máy đang chạy bằng lệnh tức thời của GRBL (10–200 %). `delta` = ±10, ±1, hoặc 0 = về 100 %.
    func adjustLive(_ what: Live, _ delta: Int) {
        guard isConnected, jobRunning || delta == 0 else { return }
        let base: UInt8 = what == .power ? 0x99 : 0x90
        let code: UInt8
        switch delta {
        case 10: code = base + 1
        case -10: code = base + 2
        case 1: code = base + 3
        case -1: code = base + 4
        default: code = base
        }
        port.write(Data([code]))
    }

    /// Giây còn lại của job (theo mô phỏng, đã tính mức chỉnh tốc độ). nil = chưa biết.
    @Published private(set) var remaining: Double?
    private var timeline: [Float] = []

    private func measureJob(_ lines: [String]) {
        timeline = []; remaining = nil
        let d = UserDefaults.standard
        let rapid = d.double(forKey: "grblRapidX"), accel = d.double(forKey: "grblAccelX"), id = jobID
        Task {
            let t = await Task.detached(priority: .utility) {
                GCodeSim(lines, rapid: rapid >= 500 ? rapid : 6000, accel: accel >= 50 ? accel : 1000).timeByLine()
            }.value
            if id == jobID { timeline = t }
        }
    }

    /// Chạy theo các điểm cho trước với công suất thấp (khung sát hình).
    func framePath(_ pts: [CGPoint], powerPercent: Double, feed: Double = 3000) {
        guard let p = pts.first, pts.count > 1 else { return }
        send("G21 G90")
        send(String(format: "G0 X%.3f Y%.3f", p.x, p.y))
        send("M4 S\(Int(max(0, min(100, powerPercent)) * 10))")
        for q in pts.dropFirst() + [p] { send(String(format: "G1 X%.3f Y%.3f F%.0f", q.x, q.y, feed)) }
        send("M5 S0")
    }

    /// Đưa mức chỉnh công suất tức thời (Ov) về 100 % (lệnh tức thời 0x99 của GRBL).
    func resetSpindleOverride() {
        guard isConnected else { return }
        port.write(Data([0x99]))
        append("» Đặt lại công suất máy về 100 %")
    }

    func goToOrigin() { send("G90 G0 X0 Y0") }

    /// Bật/tắt laser nhẹ đứng yên để thấy chấm sáng trên bàn.
    /// Chế độ laser của GRBL chỉ bắn khi có lệnh G1 → gửi "G1 F1000" rồi M3 (công suất cố định).
    func setPointer(_ on: Bool) {
        pointerTimer?.invalidate(); pointerTimer = nil
        guard isConnected else { pointerOn = false; return }
        if on {
            guard !jobRunning else { return }
            let s = Int(max(0.1, min(5, pointerPower)) * 10)
            send("G1 F1000")
            send("M3 S\(s)")
            pointerOn = true
            append(String(format: "» Laser nhẹ BẬT (%g %%) – tự tắt sau %.0f s", pointerPower, pointerAutoOff))
            pointerTimer = Timer.scheduledTimer(withTimeInterval: pointerAutoOff, repeats: false) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.pointerOn else { return }
                    self.append("» Laser nhẹ tự tắt")
                    self.setPointer(false)
                }
            }
        } else {
            send("M5 S0")
            if pointerOn { append("» Laser nhẹ TẮT") }
            pointerOn = false
        }
    }

    /// Đánh dấu laser nhẹ đã tắt (do reset, job, ngắt kết nối…) mà không gửi lệnh.
    private func pointerWasTurnedOff() {
        pointerTimer?.invalidate(); pointerTimer = nil
        if pointerOn { pointerOn = false }
    }

    /// Reset X0 Y0 về góc trước-trái bàn cắt (= toạ độ máy 0,0, chỗ đầu laser lúc bật máy):
    /// tắt laser, xoá gốc tạm G92, rồi chạy nhanh về toạ độ máy 0,0.
    func resetToBedCorner() {
        pointerWasTurnedOff()
        ["M5 S0", "G92.1", "G90 G53 G0 X0 Y0"].forEach(send)
        append("» Reset X0 Y0 về góc trước-trái bàn cắt")
    }

    /// Chạy viền khung bao quanh thiết kế với công suất rất thấp.
    func frame(minX: Double, minY: Double, maxX: Double, maxY: Double, powerPercent: Double, feed: Double = 3000) {
        let s = Int(max(0, min(100, powerPercent)) * 10)
        let lines = [
            "G21 G90",
            String(format: "G0 X%.3f Y%.3f", minX, minY),
            "M4 S\(s)",
            String(format: "G1 X%.3f Y%.3f F%.0f", maxX, minY, feed),
            String(format: "G1 X%.3f Y%.3f", maxX, maxY),
            String(format: "G1 X%.3f Y%.3f", minX, maxY),
            String(format: "G1 X%.3f Y%.3f", minX, minY),
            "M5 S0"
        ]
        lines.forEach(send)
    }

    // MARK: Job

    func startJob(_ gcode: [String], name: String = "job") {
        guard isConnected, !jobRunning else { return }
        if pointerOn { send("M5 S0"); pointerWasTurnedOff() }
        let lines = gcode.map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix(";") }
        // lưu G-code + tiến trình ra đĩa để chạy tiếp được nếu bị dừng bất ngờ
        let info = ResumeInfo(fileName: name, started: Date(), updated: Date(), total: lines.count, done: 0,
                              wcoX: wcoX, wcoY: wcoY, stopReason: nil)
        JobRecovery.begin(lines: lines, info: info)
        recovery = info; recoveryBase = 0; recoveryPre = 0
        resumeInfo = nil
        run(lines)
    }

    private func run(_ lines: [String]) {
        recoveryTick = 0
        jobID += 1
        adjustLive(.power, 0); adjustLive(.speed, 0)            // mức chỉnh của job trước không dính sang job này
        measureJob(lines)
        jobTotal = lines.count
        progress = 0
        jobRunning = true
        jobPaused = false
        // không cho Mac ngủ và không cho macOS làm chậm app khi đang chạy job
        endJobActivity()
        jobActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled, .latencyCritical],
            reason: "Đang chạy job laser")
        append("» Bắt đầu job: \(jobTotal) dòng")
        streamer.startJob(lines)
    }

    func pauseJob() {
        guard jobRunning else { return }
        port.write(Data("!".utf8)); jobPaused = true
    }

    func resumeJob() {
        guard jobRunning else { return }
        port.write(Data("~".utf8)); jobPaused = false
    }

    /// Dừng khẩn: xoá hàng đợi, tắt laser.
    /// Reset (Ctrl-X) khi trục đang chạy làm GRBL mất vị trí (ALARM:3) → gốc lệch cho các job sau.
    /// Vì vậy khi đang chạy: hãm (!) trước – ở chế độ laser M4 công suất về 0 khi dừng – rồi reset khi đã đứng yên.
    func stopJob(immediate: Bool = false) {
        guard isConnected else { return }
        jobInterrupted("Bấm DỪNG")
        streamer.clearQueued()
        if pointerOn && !(state == .run || state == .hold || state == .jog) {
            port.writeLine("M5 S0")                 // laser nhẹ đang bật lúc đứng yên → tắt ngay
        }
        pointerWasTurnedOff()
        let moving = state == .run || state == .hold
        if state == .jog && !immediate {
            port.write(Data([0x85]))                 // huỷ jog: dừng êm, không mất vị trí
        } else if moving && !immediate {
            port.write(Data("!".utf8))
            resetAfterHold = true
            // dự phòng: nếu sau 3 s vẫn chưa thấy "Hold:0" thì reset luôn
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                Task { @MainActor in
                    guard let self, self.resetAfterHold else { return }
                    self.resetAfterHold = false
                    self.streamer.softReset()
                }
            }
        } else {
            streamer.softReset()
        }
        if jobRunning { append("■ Đã dừng job") }
        jobRunning = false; jobPaused = false
        endJobActivity()
    }

    // MARK: Phản hồi

    private func handle(_ line: String) {
        if line.hasPrefix("<") { parseStatus(line); return }
        if line == "ok" || line.hasPrefix("error") { return }      // đã xử lý trong LineStreamer
        if line.hasPrefix("ALARM") {
            append("⚠︎ \(line) – bấm Mở khoá ($X)")
            state = .alarm
            pointerWasTurnedOff()
            jobInterrupted("Máy báo lỗi: \(line)")
            streamer.clearQueued()
            if jobRunning { append("■ Job dừng do máy báo lỗi") }
            jobRunning = false; jobPaused = false
            endJobActivity()
            return
        }
        if line.hasPrefix("Grbl") {
            append("» \(line)")
            // máy tự khởi động lại giữa job (mất nguồn, nhiễu…): KHÔNG gửi tiếp phần còn lại
            if jobRunning {
                jobInterrupted("Máy tự khởi động lại")
                streamer.clearQueued()
                jobRunning = false; jobPaused = false
                endJobActivity()
                append("⚠︎ Máy laser tự khởi động lại giữa job – đã dừng job. Kiểm tra nguồn / cáp USB rồi chạy lại.")
            }
            streamer.machineWasReset()
            airFlood = false; airMist = false      // reset → GRBL tắt khí thổi
            pointerWasTurnedOff()                   // reset → GRBL tắt laser
            checkStoredOrigin()
            return
        }
        if line.hasPrefix("$30=") || line.hasPrefix("$31=") || line.hasPrefix("$32=") {
            append("← \(line)")
            let v = Double(line.split(separator: "=").last?.split(separator: " ").first ?? "") ?? -1
            if line.hasPrefix("$30=") {
                grblMaxS = v
                if v != 1000 { append(String(format: "⚠︎ $30=%g: máy tính công suất tối đa là S%g, app gửi theo thang S1000 → công suất thật sai lệch. Gõ $30=1000 rồi Gửi.", v, v)) }
            } else if line.hasPrefix("$32=") {
                grblLaserMode = v == 1
                if v != 1 { append("⚠︎ $32=0: máy đang TẮT chế độ laser – laser không tự tắt khi chạy không và có thể không phát đúng. Gõ $32=1 rồi Gửi.") }
            } else if v > 0 {
                append(String(format: "⚠︎ $31=%g: công suất tối thiểu khác 0 – laser luôn bật tối thiểu S%g khi đang khắc.", v, v))
            }
            return
        }
        // tốc độ tối đa / gia tốc trục X: dùng để tính quãng chạy đà và tối ưu đường chạy
        for (id, key) in [("$110=", "grblRapidX"), ("$120=", "grblAccelX")] where line.hasPrefix(id) {
            if let v = Double(line.dropFirst(id.count).prefix { $0.isNumber || $0 == "." }), v > 0 {
                UserDefaults.standard.set(v, forKey: key)
                append("← \(line)")
            }
        }
        if line.hasPrefix("$") && line.contains("=") { return }      // các cài đặt khác của $$: không cần hiện
        if line.hasPrefix("[G54:") {
            append("← \(line)")
            let nums = line.dropFirst(5).dropLast().split(separator: ",").compactMap { Double($0) }
            if nums.count >= 2, abs(nums[0]) > 0.001 || abs(nums[1]) > 0.001 {
                append(String(format: "⚠︎ Máy đang lưu gốc G54 cũ (X %.1f Y %.1f) – nguyên nhân gốc bị lệch. Đưa về 0.", nums[0], nums[1]))
                send("G10 L2 P1 X0 Y0")
            }
            return
        }
        append("← \(line)")
    }

    private func parseStatus(_ s: String) {
        let body = s.trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
        let parts = body.split(separator: "|")
        if let st = parts.first {
            let ns: MachineState
            switch st.split(separator: ":").first ?? "" {
            case "Idle": ns = .idle
            case "Run": ns = .run
            case "Hold": ns = .hold
            case "Jog": ns = .jog
            case "Alarm": ns = .alarm
            case "Door": ns = .door
            case "Home": ns = .home
            default: ns = .unknown
            }
            if ns != state { state = ns }          // chỉ cập nhật khi đổi để giao diện không vẽ lại liên tục
            // DỪNG đã hãm xong (Hold:0) → reset an toàn, không mất vị trí
            if resetAfterHold && st == "Hold:0" {
                resetAfterHold = false
                streamer.softReset()
            }
        }
        for p in parts {
            if p.hasPrefix("FS:") {
                let v = p.dropFirst(3).split(separator: ",").compactMap { Double($0) }
                if v.count >= 2 { if v[0] != liveFeed { liveFeed = v[0] }; if v[1] != liveS { liveS = v[1] } }
            } else if p.hasPrefix("Ov:") {
                let v = p.dropFirst(3).split(separator: ",").compactMap { Int($0) }
                if v.count >= 3, v[0] != ovFeed { ovFeed = v[0] }
                if v.count >= 3, v[2] != ovSpindle {
                    ovSpindle = v[2]
                    if v[2] != 100, !jobRunning { append("⚠︎ Công suất đang bị chỉnh còn \(v[2]) % trên máy (Ov) – bấm \"Đặt lại 100 %\"") }
                }
            }
        }
        // Trường A: chỉ có khi có phụ kiện đang bật; Ov: gửi định kỳ cùng A: → có Ov mà không có A = tắt hết
        let accessory = parts.first { $0.hasPrefix("A:") }
        if let a = accessory {
            let flags = a.dropFirst(2)
            let f = flags.contains("F"), m = flags.contains("M")
            if airFlood != f { airFlood = f }
            if airMist != m { airMist = m }
        } else if parts.contains(where: { $0.hasPrefix("Ov:") }) {
            if airFlood != false { airFlood = false }
            if airMist != false { airMist = false }
        }
        // GRBL báo MPos (toạ độ máy) hoặc WPos (toạ độ làm việc); WCO = độ lệch giữa hai loại
        var mpos: [Double]?, wpos: [Double]?
        for p in parts {
            let nums = p.split(separator: ":").last.map { $0.split(separator: ",").compactMap { Double($0) } } ?? []
            if p.hasPrefix("MPos:") { mpos = nums }
            else if p.hasPrefix("WPos:") { wpos = nums }
            else if p.hasPrefix("WCO:"), nums.count >= 2 {
                wco = nums
                if abs(wcoX - nums[0]) > 0.001 { wcoX = nums[0] }
                if abs(wcoY - nums[1]) > 0.001 { wcoY = nums[1] }
            }
        }
        var xy: [Double]?
        if let w = wpos { xy = w } else if let m = mpos, m.count >= 2 { xy = [m[0] - wco[0], m[1] - wco[1]] }
        if let v = xy, v.count >= 2 {
            if abs(v[0] - posX) > 0.01 { posX = v[0] }
            if abs(v[1] - posY) > 0.01 { posY = v[1] }
        }
    }

    private func append(_ s: String) {
        log.append(s)
        if log.count > 500 { log.removeFirst(log.count - 500) }
    }
}
