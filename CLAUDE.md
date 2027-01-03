# LASERAPP – hướng dẫn cho Claude Code

App macOS (SwiftUI, SwiftPM, macOS 13+) điều khiển laser diode Sculpfun S10 (GRBL 1.1, USB 115200).
Mô tả tính năng cho người dùng: `README.md`. Lý do từng thay đổi: `git log`.

## Quy ước
- Trả lời người dùng, viết giao diện, chú thích mã và commit bằng **tiếng Việt**.
- Tên cũ là LaserDa. **Giữ nguyên** target `LaserDa`, bundle id `vn.hung.laserda` và thư mục `~/Library/Application Support/LaserDa` để không mất preset và cài đặt.
- Dùng `@LState` thay `@State` (bản Command Line Tools có thể thiếu plugin macro SwiftUI).
- Giao diện dùng thành phần trong `Theme.swift`, không dùng kiểu hệ thống: `.hero(.primary/.neutral/.ghost/.danger…)`, `HeroSelect`, `HeroTabs`, `HeroStepper`, `HeroSlider`, `Chip`, `Line`, `.card()`. Mỗi thẻ chỉ một nút `.primary`. Hộp thoại mới phải có `.heroStyle()`. Nhãn của `Menu` bọc trong `HeroFace` rồi gọi `.heroMenu()` vì menu macOS không nhận kiểu nút tự vẽ.
- Target macOS 13: không dùng `onKeyPress` và API mới hơn.
- Thông số lớp đi theo quy chuẩn vật liệu + `LaserOp` (`MaterialPreset.standard`), không gán theo màu. Màu chỉ dùng để đoán kiểu lúc mở file (`LaserOp.forColor`). Đổi số trong `builtIn` thì sửa bảng ở README mục 5.
- Thêm trường vào `LaserLayer` thì sửa luôn `same()` trong `ProjectModel.swift`, nếu không Hoàn tác bỏ sót thay đổi. Trường mới của `MaterialPreset` phải là optional để đọc được `presets.json` cũ.
- Repo công khai: không commit SVG, preset hay thông tin riêng của người dùng.

## Build và chạy
```bash
./build.sh
open LASERAPP.app --args /đường/dẫn/file.svg
```
Nếu Xcode đòi giấy phép: đặt `DEVELOPER_DIR=/Library/Developer/CommandLineTools`, và để người dùng tự chấp nhận giấy phép.

## An toàn (máy thật, tia laser thật)
- **Không khởi động lại app khi chưa hỏi.** Ngắt kết nối làm dừng job và có thể mất gốc: S10 không có công tắc hành trình, gốc đặt bằng G92.
- Không tự bấm Bắt đầu, Khung, Laser nhẹ, jog hay gửi lệnh tới máy; đó là việc của người dùng.
- Muốn thử giao diện: chép dự án sang thư mục tạm, đổi bundle id và tên app rồi chạy bản đó.

## Bản đồ mã (`Sources/LaserDa`)
| File | Nội dung |
|---|---|
| `Job.swift` | `LaserLayer`, `MaterialPreset`, `GCodeBuilder`: nét, lỗ may, khắc phủ, quét ảnh, dither, chỉnh tông, bảng thử, ước tính thời gian |
| `PathOptimizer.swift` | Nối nét, xếp thứ tự gần nhất, chia dải quét, vượt khoảng trắng |
| `ProjectModel.swift` | Mở file, lớp, Hoàn tác, preset, tạo `builder` |
| `GrblController.swift` | Kết nối, trạng thái, jog, khung, laser nhẹ, chạy / dừng job, đọc `$$` |
| `LineStreamer.swift` | Gửi kiểu đếm ký tự (bộ đệm 128 byte), chạy trên `port.queue` |
| `JobRecovery.swift` | Lưu tiến trình, dựng G-code chạy tiếp |
| `VectorImport.swift` | Đọc PDF, AI, EPS, DXF, PLT, CDR → `SVGDocument`; gọi Ghostscript / Inkscape nếu có, chạy ở luồng nền |
| `Geometry.swift` | `CutOptions`, `ArraySpec`, `TextSpec`; bù vết cắt, đường song song, chữ, dò nét |
| `GCodeSim.swift` | Mô phỏng GRBL: thời gian, xem trước, thời gian còn lại |
| `ProjectTools.swift`, `ProjectFile.swift` | Nhân bản, biến đổi, căn 2 dấu; đọc / ghi `.laserapp` |
| `AdvancedViews.swift` | Giao diện công cụ nâng cao (`so-sanh.sh` bỏ qua file này) |
| `SVGParser.swift`, `SerialPort.swift` | Đọc SVG, cổng USB |
| `ContentView.swift` | Toàn bộ giao diện chính |
| `Points.swift` | `Spot`: điểm theo góc bàn hoặc theo gốc (thẻ giao diện `GoToCard` ở `AdvancedViews.swift`); di chuyển bằng `$J=G90` (có `G53` khi tính từ góc bàn) |
| `Theme.swift` | Màu và thành phần chung theo phong cách HeroUI v3 (`so-sanh.sh` bỏ qua file này) |
| `MainWindow.swift` | Nút X chỉ ẩn cửa sổ, bấm Dock hiện lại |

## Điều phải giữ đúng khi sửa G-code
- Toạ độ tài liệu có Y đi xuống; `builder.m()` đổi sang toạ độ máy (Y đi lên, cộng lề).
- Lớp nét dùng **M3** (công suất cố định), mọi G0 kèm `S0`, G1 đầu tiên của mỗi nét phải có `S` và `F`. Quét ảnh dùng **M4**.
- Hình bên trong cắt trước viền ngoài.
- Lỗ may bắt đầu ở điểm cao nhất và chia đều chu vi, để mặt trước và mặt sau đối xứng gương trùng lỗ. Tối ưu chỉ được đổi điểm bắt đầu của từng lỗ, không đổi vị trí lỗ.
- `JobRecovery.resumeLines` chỉ hiểu dòng bắt đầu bằng `G`/`M`; đổi cú pháp G-code thì phải sửa theo.
- Chạy, khung, xem trước phải dùng `project.job` (đã nhân bản, có căn), không dùng thẳng `project.layers`.
- `CutOptions` mặc định phải cho G-code y như trước; trường mới của lớp có giá trị mặc định thì file `.laserapp` cũ tự đọc được.
- G-code tạo lúc bấm Bắt đầu; đổi thông số khi đang chạy không ảnh hưởng job đó.

## Kiểm tra
Sau khi sửa phần sinh G-code, so với bản cũ trên file SVG thật:
```bash
Tools/kiem-tra/so-sanh.sh <commit cũ> file1.svg file2.svg
```
Script in thời gian mô phỏng từng lớp, kiểm tra thứ tự trong/ngoài, chạy tiếp giữa chừng và so từng đoạn đốt. Thời gian chỉ để so sánh giữa hai bản. Dự án chưa có unit test.

## Giới hạn đã biết
- "≈ phút" lấy từ `GCodeSim`, chưa tính độ trễ USB và bộ đệm 16 đoạn của GRBL.
- Chưa thử đóng cửa sổ khi đang toàn màn hình.
- Tạm dừng với M3: GRBL gốc mặc định tắt laser khi hãm (`DISABLE_LASER_DURING_HOLD`), nhưng chưa xác nhận trên firmware S10. Chú thích trong `stopJob` còn viết theo M4.
- `<text>` trong SVG bị bỏ qua.
