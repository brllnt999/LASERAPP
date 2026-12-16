import Foundation

/// Cổng serial USB (POSIX termios) – dùng cho chip CH340 của Sculpfun S10.
/// Đọc và gửi G-code chạy trên một hàng đợi riêng ưu tiên cao, không phụ thuộc giao diện.
final class SerialPort: @unchecked Sendable {
    private var fd: Int32 = -1
    private var readSource: DispatchSourceRead?
    /// Hàng đợi đọc/ghi cổng. Bộ gửi G-code (LineStreamer) cũng chạy trên hàng đợi này.
    let queue = DispatchQueue(label: "laserapp.serial", qos: .userInteractive)
    private var buffer = Data()
    private var failing = false

    /// Gọi trên `queue` mỗi khi nhận đủ một dòng (không gồm \r\n).
    var onLine: ((String) -> Void)?
    /// Gọi trên luồng chính khi cổng đóng.
    var onClose: (() -> Void)?
    /// Gọi trên luồng chính khi cổng bị lỗi (rút cáp, máy ngừng nhận dữ liệu…).
    var onFailure: ((String) -> Void)?

    var isOpen: Bool { fd >= 0 }

    /// Liệt kê các cổng có thể là máy laser.
    static func availablePorts() -> [String] {
        let dev = (try? FileManager.default.contentsOfDirectory(atPath: "/dev")) ?? []
        return dev.filter { $0.hasPrefix("cu.") && !$0.contains("Bluetooth") && !$0.contains("debug") }
            .sorted { a, b in
                // ưu tiên cổng usbserial / wch lên đầu
                let ka = a.contains("usbserial") || a.contains("wch") ? 0 : 1
                let kb = b.contains("usbserial") || b.contains("wch") ? 0 : 1
                return ka == kb ? a < b : ka < kb
            }
            .map { "/dev/" + $0 }
    }

    func open(path: String, baud: speed_t = 115200) throws {
        close()
        let f = Darwin.open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard f >= 0 else { throw SerialError.openFailed(String(cString: strerror(errno))) }

        var t = termios()
        tcgetattr(f, &t)
        cfmakeraw(&t)
        cfsetspeed(&t, baud)
        t.c_cflag |= tcflag_t(CLOCAL | CREAD)
        t.c_cflag &= ~tcflag_t(CSTOPB | PARENB | CRTSCTS)
        t.c_cflag = (t.c_cflag & ~tcflag_t(CSIZE)) | tcflag_t(CS8)
        guard tcsetattr(f, TCSANOW, &t) == 0 else {
            Darwin.close(f)
            throw SerialError.configFailed
        }
        tcflush(f, TCIOFLUSH)
        queue.sync { buffer.removeAll(); failing = false }
        fd = f

        let src = DispatchSource.makeReadSource(fileDescriptor: f, queue: queue)
        src.setEventHandler { [weak self] in self?.readAvailable() }
        src.setCancelHandler { Darwin.close(f) }
        readSource = src
        src.resume()
    }

    func close() {
        guard fd >= 0 else { return }
        readSource?.cancel()
        readSource = nil
        fd = -1
        queue.async { [weak self] in self?.buffer.removeAll() }
        onClose?()
    }

    /// Ghi dữ liệu thô. Trả về false nếu không ghi được (cổng đã đóng, lỗi, hoặc máy không nhận dữ liệu quá ~0.5 s).
    /// Trước đây chờ vô hạn khi bộ đệm đầy → app đứng hình; giờ có giới hạn thời gian.
    @discardableResult
    func write(_ data: Data) -> Bool {
        let f = fd
        guard f >= 0 else { return false }
        var ok = true
        data.withUnsafeBytes { raw in
            var off = 0, waited = 0
            while off < raw.count {
                let n = Darwin.write(f, raw.baseAddress!.advanced(by: off), raw.count - off)
                if n > 0 { off += n; waited = 0 }
                else if n < 0 && (errno == EAGAIN || errno == EINTR) && waited < 1000 {
                    usleep(500); waited += 1          // tối đa ~0.5 s
                } else { ok = false; break }
            }
        }
        if !ok { fail("Máy laser không nhận dữ liệu (cáp USB lỏng, mất nguồn hoặc bo mạch bị treo)") }
        return ok
    }

    @discardableResult
    func writeLine(_ line: String) -> Bool {
        write(Data((line + "\n").utf8))
    }

    private func readAvailable() {
        var tmp = [UInt8](repeating: 0, count: 1024)
        let n = Darwin.read(fd, &tmp, tmp.count)
        if n <= 0 {
            if n == 0 || (errno != EAGAIN && errno != EINTR) {
                fail("Mất kết nối USB với máy laser")
            }
            return
        }
        buffer.append(contentsOf: tmp[0..<n])
        while let idx = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer[buffer.startIndex..<idx]
            buffer.removeSubrange(buffer.startIndex...idx)
            let line = String(decoding: lineData, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !line.isEmpty { onLine?(line) }
        }
        // rác không có xuống dòng (nhiễu): không để bộ đệm phình mãi
        if buffer.count > 4096 { buffer.removeAll() }
    }

    /// Báo lỗi đúng MỘT lần rồi dừng nguồn đọc ngay.
    /// Trước đây nguồn đọc vẫn chạy liên tục khi cổng lỗi, mỗi lần lại xếp thêm một việc cho luồng chính
    /// → hàng triệu việc tồn đọng, bộ nhớ tăng vọt và app treo.
    private func fail(_ message: String) {
        queue.async { [weak self] in
            guard let self, !self.failing else { return }
            self.failing = true
            self.readSource?.cancel()
            DispatchQueue.main.async {
                self.onFailure?(message)
                self.close()
            }
        }
    }

    deinit { close() }
}

enum SerialError: LocalizedError {
    case openFailed(String)
    case configFailed
    var errorDescription: String? {
        switch self {
        case .openFailed(let m): return "Không mở được cổng: \(m)"
        case .configFailed: return "Không cấu hình được cổng serial"
        }
    }
}
