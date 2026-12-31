# LASERAPP — app Mac điều khiển máy laser Sculpfun S10

App macOS viết bằng SwiftUI, điều khiển máy laser GRBL (Sculpfun S10) qua USB:
kết nối, di chuyển đầu laser, đóng khung, cắt/hằn từ SVG theo màu, khắc ảnh (dither), lưu thông số vật liệu.

> ⚠️ **Bản 0.1.** Lần đầu, hoặc sau mỗi lần cập nhật app, hãy chạy thử với **công suất 1–2 %** trên bìa cứng,
> luôn đứng cạnh máy và để tay gần nút **DỪNG** (phím `Esc`).

## 1. Yêu cầu
- macOS **13 Ventura** trở lên (chạy được cả MacBook Pro 2017 và Mac mini).
- **Command Line Tools** của Apple (không cần cài cả Xcode):
  ```bash
  xcode-select --install
  ```

## 2. Build app
```bash
./build.sh
open LASERAPP.app
```
Kéo `LASERAPP.app` vào thư mục **Applications** để dùng lâu dài.
Lần đầu mở nếu macOS chặn: **chuột phải vào app → Open → Open**.

## 3. Kết nối máy
1. Cắm USB, bật nguồn máy S10.
2. Chọn cổng có chữ **usbserial** hoặc **wch** → **Kết nối**.
   Không thấy cổng: bấm ⟳; vẫn không có → cài driver CH340 rồi khởi động lại Mac.
3. Trạng thái **Alarm** → bấm **Mở khoá ($X)**.

## 4. Chạy một job
1. **Mở SVG / ảnh** – app tự tách lớp theo màu nét:

   | Màu trong file | Lớp | Mặc định |
   |---|---|---|
   | Ảnh nhúng / PNG | Khắc ảnh | 30 %, 3500 mm/phút, 254 dpi, Jarvis |
   | Đen `#000000` | Khắc nét | 20 %, 2000 mm/phút |
   | Xanh dương `#0000FF` | Hằn / đường may | 18 %, 3000 mm/phút |
   | Đỏ `#FF0000` | Cắt (chạy cuối, hình trong trước – viền ngoài sau) | 95 %, 900 mm/phút |
   | Xanh lá `#00E000` | Căn chỉnh | **tắt** |

   - **Sửa:** ↶ Hoàn tác (⌘Z) / ↷ Làm lại (⇧⌘Z) và 🗑 Đóng file ở đầu cột *Lớp gia công*. Nút ⋯ hoặc chuột phải vào lớp: lên/xuống, nhân đôi, khôi phục thông số mặc định, xoá lớp. Mọi thay đổi lớp, lề, mở file đều hoàn tác được (tối đa 50 bước).
2. Chọn **preset vật liệu** → **Áp dụng** (hoặc chỉnh tay từng lớp: công suất, tốc độ, số lần, thứ tự).
3. Di chuyển đầu laser tới góc dưới-trái tấm da → **Đặt gốc tại đầu laser**.
   Ô *Lề từ gốc tới thiết kế* = khoảng cách từ gốc tới góc dưới-trái thiết kế (mặc định 0 / 0 mm). Mục *Đặt gốc X0 Y0* hướng dẫn từng bước; phím ← ↑ → ↓ di chuyển đầu laser, giữ Shift = 0.1 mm.
   - **Bật laser nhẹ (quan sát)** – phím tắt **L**: chấm laser 0.5–3 % để thấy vị trí trên bàn, tự tắt sau 60 giây (Esc / DỪNG tắt ngay). Đeo kính bảo hộ.
   - **Reset X0 Y0 về góc trước-trái bàn**: xoá gốc đã đặt, đưa đầu laser (tắt) về chỗ lúc bật máy.
4. Lấy nét bằng cột lấy nét của máy.
5. **Khung** – laser 1 % chạy viền bao để kiểm tra vị trí.
6. **Bắt đầu** → xác nhận an toàn. Có **Tạm dừng / Tiếp tục**; **DỪNG** (hoặc `Esc`) reset GRBL và tắt laser ngay.

Có thể **xuất G-code** (nút ⇪) để chạy bằng phần mềm khác.

## 4b. Tạm dừng & chạy tiếp sau sự cố
- **Tạm dừng / Tiếp tục**: nút cam/xanh trên thanh công cụ hoặc phím **Space**. Máy hãm êm, laser tắt, giữ nguyên vị trí.
- **Lưu tiến trình**: lúc bắt đầu job app lưu G-code ra `~/Library/Application Support/LaserDa/resume.gcode`, rồi mỗi giây ghi tiến trình vào `resume.json`. Job xong thì tự xoá.
- Nếu job bị dừng giữa chừng (bấm DỪNG, mất kết nối USB, máy báo lỗi, máy tự khởi động lại, app tắt đột ngột) → thanh cam **Job chạy dở** hiện lên → **Chạy tiếp…**:
  - App lùi 30 dòng (phần có thể còn trong bộ đệm máy), đầu laser tắt chạy tới đúng điểm đó, rồi đốt tiếp với công suất / tốc độ cũ. Có thể sửa số dòng.
  - **Đặt lại gốc X0 Y0 như lúc chạy job cũ**: nếu máy đã tắt/bật lại, phải bật máy khi đầu laser ở đúng chỗ như lần trước (góc trước-trái) và không xê dịch vật liệu.

## 5. Preset vật liệu
- Có sẵn:
  - **Da**: 0.6–0.8 mm, 1.0–1.2 mm, 1.5–2.0 mm
  - **Giấy**: kraft / giấy màu 0.2 mm, giấy bìa / carton 1–2 mm, bìa cứng
  - **Gỗ**: basswood 3 mm, ván ép 3 mm, MDF 3 mm, gỗ thông / gỗ tự nhiên
- Đây là số **khởi điểm** cho laser diode 10 W – mỗi loại vật liệu cháy khác nhau, hãy chạy **Bảng thử vật liệu** trước.
- **Lưu thành preset…** lưu thông số các lớp đang chỉnh.
- File lưu tại `~/Library/Application Support/LaserDa/presets.json` (giữ tên thư mục cũ LaserDa để không mất preset).

## 5b. Khắc ảnh thang xám
Ở lớp ảnh, chọn Dither **Thang xám (đổi công suất)**: công suất đổi theo độ đậm nhạt của ảnh (mịn tới 0.2 %).
- **Bảng 5 mức**: công suất (%) cho Rất nhạt / Nhạt / Giữa / Đậm / Đen; giữa các mức nội suy thẳng. Da không sẫm màu đều theo công suất, nên chỉnh bảng này để tông ảnh ra đúng.
- **Chạy dải thử 10 mức xám…**: khắc 10 ô 8 × 8 mm từ nhạt tới đen tại gốc + lề, bằng thông số của lớp. So từng ô với ảnh: mức nào quá nhạt thì tăng, các ô dính màu nhau thì giãn khoảng cách giữa các mức.
- Da: thử 127–170 dpi, khoảng 5–35 %.

## 5c. Chất lượng khắc ảnh (tham khảo cách LightBurn làm)
- **Công suất**: kéo thanh trượt hoặc gõ số vào ô bên cạnh (bước 0.5 %).
- **Dither**: Thang xám, Jarvis, Stucki, Atkinson, Floyd–Steinberg, Ngưỡng. Khuếch tán sai số chạy kiểu rắn bò nên không bị vệt chéo. Atkinson tương phản cao, hợp ảnh nét; Jarvis/Stucki mịn cho ảnh chụp.
- **Chỉnh ảnh**: độ sáng, tương phản, gamma, âm bản – áp trước khi khắc.
- **Quét**: khắc 2 chiều (nhanh) hoặc 1 chiều (nét hơn); **Bù lệch 2 chiều** (mm) khi cạnh dọc bị răng cưa/bóng mờ.
- **Chạy đà** tự tính theo tốc độ (v²/2a + 20 %, gia tốc ước lượng 1000 mm/s²) để đốt đúng tốc độ ở mép ảnh.
- **Xem & chỉnh ảnh sẽ khắc** (mở khung lớn giữa cửa sổ, Esc để đóng): xem đúng các điểm / mức công suất sẽ đốt, chỉnh **tương phản (%)**, độ sáng, gamma, âm bản, dither và thấy kết quả ngay; so với ảnh gốc. **Lưu vào preset** đang chọn hoặc **Lưu thành preset mới** (lưu cả công suất, tốc độ, dpi, dither, chỉnh ảnh, bảng thang xám). Dòng chú thích dưới lớp ảnh cho biết khoảng dòng (mm) theo dpi.
  - **Biểu đồ công suất**: bao nhiêu phần ảnh sẽ đốt ở mỗi mức công suất (vạch cam = 5 mức của bảng). Cột dồn một chỗ = ảnh ra gần như một màu.
  - **Tương phản công suất (%)**: giãn 3 mức Nhạt / Giữa / Đậm ra xa mức Giữa (âm = dồn lại). Rất nhạt và Đen giữ nguyên nên không vượt khoảng đã thử.
  - **Ngưỡng trắng (%)**: chỗ ảnh gốc sáng từ mức này trở lên thì không đốt (100 = tắt), giữ nền sạch.
  - **Tự cân tông / Điểm đen – Điểm trắng**: kéo tông tối nhất của ảnh về mức Đen, tông sáng nhất (trừ nền trắng) về mức Rất nhạt.
  - **TP cục bộ (%)** – tương phản cục bộ (kiểu CLAHE): tách tông trong từng vùng ~6 mm, vùng xám phẳng hiện vân / lông. Thử 30–60 %.
  - **Làm rõ (%)** – làm nét chi tiết (unsharp mask, bán kính ~0.25 mm). Thử 20–50 %; cao quá lộ nhiễu.
  - Tất cả lưu vào preset cùng các chỉnh ảnh khác. Dải thử 10 mức luôn khắc theo bảng 5 mức gốc.

## 6. Bảng thử vật liệu
Cột bên trái → **Tạo bảng thử công suất / tốc độ…**: chọn khắc hoặc cắt, khoảng công suất, khoảng tốc độ, số hàng/cột.
App chạy lưới ô vuông tại vị trí *Vị trí thiết kế trên bàn*. Cột trái → phải = công suất tăng; hàng dưới → trên = tốc độ tăng;
vạch chữ L đánh dấu góc gốc. Chọn ô đẹp nhất rồi nhập vào lớp / lưu preset.

**An toàn với gỗ & giấy:** app cảnh báo 🔥 khi lớp cắt chạy dưới 200 mm/phút ở công suất cao – gỗ, giấy dễ bắt lửa.
Luôn bật khí thổi khi cắt gỗ, để sẵn bình chữa cháy và không rời máy.

## 7. Giới hạn bản 0.1
- Chữ (`<text>`) trong SVG bị bỏ qua → đổi chữ sang đường cong (Object to Path) trước.
- Chưa có: camera, trục xoay, sửa hình trong app.
- S10 không có công tắc hành trình → không dùng lệnh Home; gốc = vị trí khi bật máy hoặc nút *Đặt gốc*.

## 8. Cấu trúc mã
| File | Nội dung |
|---|---|
| `SerialPort.swift` | Cổng USB serial (termios 115200) |
| `LineStreamer.swift` | Gửi G-code kiểu đếm ký tự, giữ bộ đệm GRBL luôn đầy |
| `JobRecovery.swift` | Lưu tiến trình, chạy tiếp job dở |
| `PathOptimizer.swift` | Tối ưu đường chạy |
| `MainWindow.swift` | Ẩn / hiện lại cửa sổ |
| `GrblController.swift` | Giao tiếp GRBL: trạng thái `?`, jog, khung, tạm dừng `!`, tiếp `~`, dừng `Ctrl-X` |
| `SVGParser.swift` | Đọc SVG: path/rect/circle/ellipse/line/polyline/polygon, transform, ảnh base64 |
| `Job.swift` | Lớp, preset, sinh G-code (nét, lỗ may, khắc phủ, khắc ảnh) |
| `ProjectModel.swift` | Mở file, áp preset, lưu preset, xuất G-code |
| `ContentView.swift` | Giao diện: bảng máy, xem trước bàn 410×400, danh sách lớp, console |

Mở sẵn một file khi chạy app: `open LASERAPP.app --args /đường/dẫn/file.svg`

**Thước mm trên bàn cắt**: cạnh trên (X) và cạnh trái (Y) theo toạ độ máy, vạch tự dày/thưa theo mức phóng (tới 0.5 mm). Dải xanh = vùng thiết kế, vạch xanh = gốc X0 Y0, tam giác cam = đầu laser.

**Đo khoảng cách**: bấm nút **Đo** dưới khung bàn rồi kéo chuột (hoặc giữ ⌥ rồi kéo bất cứ lúc nào). Hai đầu tự bắt dính vào điểm của thiết kế (đỉnh nét, góc ảnh, tâm lỗ may, gốc X0 Y0); giữ ⇧ để đo thẳng ngang / dọc / 45°. Hiện khoảng cách, ΔX, ΔY, góc.

**Đục lỗ may**: lớp nét bật **Đục lỗ may** → laser cắt xuyên từng lỗ cách đều dọc đường thay cho đường liền. Chỉnh bước lỗ (có sẵn bước của bộ đục 2.7 / 3 / 3.38 / 3.85 / 4 mm), cỡ lỗ, kiểu tròn hoặc xiên 45°. Lỗ bắt đầu từ điểm cao nhất của đường và chia đều chu vi → mặt trước và mặt sau (đối xứng gương) trùng lỗ khi úp vào nhau. Nét màu tím `#FF00FF` trong SVG tự thành lớp "Đục lỗ may"; Áp dụng preset sẽ dùng thông số Cắt cho lớp này.

**Kiểu chạy của lớp nét** (menu "Kiểu chạy" trong mỗi lớp nét):
- **Đường** – chạy theo nét như trước (cắt, hằn, vẽ nét).
- **Khắc phủ** – quét kín bên trong các hình khép kín (quy tắc chẵn-lẻ: hình trong hình thì để trống), như Fill của LightBurn.
- **Nét dày** – quét một dải rộng (chỉnh bề rộng, mm) dọc theo mỗi nét, cả nét hở → nét đậm, rõ.
- **Đục lỗ may** – xem phần trên.
Khắc phủ / Nét dày dùng bộ khắc ảnh: khoảng dòng theo dpi, chạy đà tự tính, khắc 2 chiều, bù lệch; có thể chạy thêm đường viền sau khi phủ cho mép sắc.

**Công suất cố định (M3)** – bật sẵn cho lớp nét (đường, cắt, hằn, đục lỗ). Ở M4 (công suất động) GRBL giảm công suất theo tốc độ thực tế; nét cong gồm nhiều đoạn ngắn và lỗ may nhỏ làm máy chạy chậm nên ở công suất thấp laser có thể không phát tia. Khi dùng M3, mọi lệnh chạy không (G0) kèm S0 nên laser luôn tắt lúc di chuyển, kể cả khi máy tắt chế độ laser ($32=0).

Lưu ý: G-code được tạo lúc bấm Bắt đầu – đổi công suất trong lúc máy đang chạy không ảnh hưởng tới job đang chạy.


**Tối ưu đường chạy** (tự động, không đổi hình / công suất / tốc độ khắc):
- Nét, cắt: nối các nét liền nhau, luôn chạy tới nét gần nhất, chọn điểm bắt đầu gần nhất; hình bên trong vẫn chạy trước viền ngoài.
- Khắc ảnh, khắc phủ, nét dày: vượt khoảng trắng từ 5 mm bằng chạy nhanh (laser tắt), về đúng tốc độ khắc 1 mm trước khi đốt tiếp; các vùng cách xa nhau được quét riêng từng vùng nếu nhanh hơn.
- Khi kết nối, app đọc `$110` (tốc độ tối đa) và `$120` (gia tốc) của máy để tính quãng chạy đà và chọn cách chạy; chưa đọc được thì dùng 6000 mm/phút và 1000 mm/s².

**Đóng cửa sổ**: nút X (hoặc ⌘W) chỉ ẩn cửa sổ – job và kết nối máy vẫn chạy. Bấm biểu tượng trên Dock để hiện lại; ⌘Q để thoát hẳn.
