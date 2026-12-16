import Foundation

/// Cổng serial USB (POSIX termios) – dùng cho chip CH340 của Sculpfun S10.
final class SerialPort {
    private var fd: Int32 = -1
    private var readSource: DispatchSourceRead?
    private let queue = DispatchQueue(label: "laserda.serial")
    private var buffer = Data()

    /// Gọi mỗi khi nhận đủ một dòng (không gồm \r\n).
    var onLine: ((String) -> Void)?
    var onClose: (() -> Void)?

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
        buffer.removeAll()
        onClose?()
    }

    /// Ghi dữ liệu thô (dùng cho lệnh thời gian thực như "?" "!" "~" 0x18).
    func write(_ data: Data) {
        guard fd >= 0 else { return }
        data.withUnsafeBytes { raw in
            var off = 0
            while off < raw.count {
                let n = Darwin.write(fd, raw.baseAddress!.advanced(by: off), raw.count - off)
                if n > 0 { off += n }
                else if errno == EAGAIN { usleep(500) }
                else { break }
            }
        }
    }

    func writeLine(_ line: String) {
        write(Data((line + "\n").utf8))
    }

    private func readAvailable() {
        var tmp = [UInt8](repeating: 0, count: 1024)
        let n = Darwin.read(fd, &tmp, tmp.count)
        if n <= 0 {
            if n == 0 || (errno != EAGAIN && errno != EINTR) {
                DispatchQueue.main.async { [weak self] in self?.close() }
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
