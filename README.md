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

**Icon:** hình gốc ở `Tools/icon/hinh-goc.png`, huy hiệu chữ H do script thêm. Đổi hình thì chạy lại rồi build:
```bash
swift Tools/icon/tao-icon.swift Tools/icon/hinh-goc.png Tools/icon/AppIcon.icns
```

## 3. Kết nối máy
1. Cắm USB, bật nguồn máy S10.
2. Chọn cổng có chữ **usbserial** hoặc **wch** → **Kết nối**.
   Không thấy cổng: bấm ⟳; vẫn không có → cài driver CH340 rồi khởi động lại Mac.
3. Trạng thái **Alarm** → bấm **Mở khoá ($X)**.

## 4. Chạy một job
1. **Mở file** (SVG, EPS, AI, PDF, DXF, PLT, CDR… hoặc ảnh, xem mục 4a) – app tự tách lớp theo màu nét:

   | Màu trong file | Lớp | Mặc định |
   |---|---|---|
   | Ảnh nhúng / PNG | Khắc ảnh | 30 %, 3500 mm/phút, 254 dpi, Jarvis |
   | Đen `#000000` | Khắc nét | 20 %, 2000 mm/phút |
   | Xanh dương `#0000FF` | Hằn / đường may | 18 %, 3000 mm/phút |
   | Đỏ `#FF0000` | Cắt (chạy cuối, hình trong trước – viền ngoài sau) | 95 %, 900 mm/phút |
   | Xanh lá `#00E000` | Căn chỉnh | **tắt** |

   - **Sửa:** ↶ Hoàn tác (⌘Z) / ↷ Làm lại (⇧⌘Z) và 🗑 Đóng file ở đầu cột *Lớp gia công*. Nút ⋯ hoặc chuột phải vào lớp: lên/xuống, nhân đôi, khôi phục thông số mặc định, xoá lớp. Mọi thay đổi lớp, lề, mở file đều hoàn tác được (tối đa 50 bước).
2. Ở đầu cột phải chọn **Vật liệu**: nhóm (Da / Giấy / Gỗ / Khác) rồi loại. Chọn xong là app áp ngay số chuẩn cho mọi lớp. Cần thì đổi **Kiểu** của từng lớp (xem mục 5).
3. Di chuyển đầu laser tới góc dưới-trái tấm da → **Đặt gốc tại đây**.
   Ô *Lề từ gốc* (trong mục *Lề và gốc khác*) = khoảng cách từ gốc tới góc dưới-trái thiết kế (mặc định 0 / 0 mm). Mục *Hướng dẫn 5 bước* có đủ các bước đặt gốc; phím ← ↑ → ↓ di chuyển đầu laser, giữ Shift = 0.1 mm.
   - **Laser nhẹ** – phím tắt **L**: chấm laser 0.5–3 % để thấy vị trí trên bàn, tự tắt sau 60 giây (Esc / DỪNG tắt ngay). Đeo kính bảo hộ.
   - **Về góc trước-trái bàn** (trong *Lề và gốc khác*): xoá gốc đã đặt, đưa đầu laser (tắt) về chỗ lúc bật máy.
   - Các mục *Hướng dẫn 5 bước*, *Lề và gốc khác*, *Khí thổi* bấm để mở / đóng, app nhớ trạng thái. Lề khác 0 và lỗi khí thổi vẫn hiện khi mục đang đóng.
4. Lấy nét bằng cột lấy nét của máy.
5. **Khung** – laser 1 % chạy viền bao để kiểm tra vị trí.
6. **Bắt đầu** → xác nhận an toàn. Có **Tạm dừng / Tiếp tục**; **DỪNG** (hoặc `Esc`) reset GRBL và tắt laser ngay.

Có thể **xuất G-code** (nút ⇪) để chạy bằng phần mềm khác.

## 4a. Định dạng file đọc được

| Định dạng | Cách đọc | Cần cài thêm |
|---|---|---|
| SVG, SVGZ | đọc thẳng (kể cả màu theo lớp CSS của Illustrator) | không |
| PDF, AI (lưu có "PDF compatible") | đọc thẳng trang 1 | không; PDF còn chữ thì cần Ghostscript để đổi chữ thành nét |
| DXF (dạng ASCII) | đọc thẳng: line, polyline, circle, arc, ellipse, spline, khối | không |
| PLT, HPGL | đọc thẳng | không |
| EPS, PS, AI đời cũ | Ghostscript đổi sang PDF | Inkscape (có kèm Ghostscript) hoặc Ghostscript |
| CDR, EMF, WMF | Inkscape đổi sang PDF | Inkscape |

- Màu gần đỏ / xanh dương / tím hồng / xanh lá / đen được đưa về đúng màu quy ước ở mục 5. Hơn 6 màu khác thì gộp thành đen.
- Ngoài SVG, hình **chỉ tô màu, không viền** mở ra thành lớp **Khắc mảng**; muốn cắt theo viền thì đổi Kiểu sang Cắt đứt. Mảng trắng và nền kín trang được bỏ.
- File tải trên mạng thường có cỡ rất nhỏ: sửa ô **Kích thước** trên danh sách lớp, cả hình phóng / thu theo tỉ lệ.
- Chưa đọc: DWG (lưu lại thành DXF), DXF nhị phân, HATCH và chữ trong DXF, PLT nén (PE), mảng chuyển màu. Hình bị mặt nạ (clip) che được giữ nguyên cả hình, app có báo.

## 4c. Công cụ nâng cao
Nút 🔧 **Công cụ** trên thanh trên, và mục **Tinh chỉnh → Nâng cao** trong từng lớp. Không cần thì tắt *Hiện tuỳ chọn cắt nâng cao* trong Công cụ cho gọn.

**Cả thiết kế**

| Công cụ | Dùng để |
|---|---|
| Chữ, số thứ tự | Chữ từ phông trên máy. `{n}` / `{nnn}` tự tăng số theo từng bản nhân bản, `{ngay}` = ngày hôm nay. Sửa lại được ở menu ⋯ của lớp |
| Hình chữ nhật, hình tròn | Vẽ nhanh nhãn, thẻ, kèm đường khâu quanh mép |
| Đường song song mép | Tạo đường khâu / hằn cách mép cắt một khoảng đều |
| Nhân bản thành lưới | Nhiều bản trên một tấm, có *Xếp kín tấm*. Bản gốc vẫn là một, sửa một lần đổi hết |
| Xoay, lật | Xoay 90° / 45°, lật gương để cắt từ mặt sau da (lỗ xiên tự đổi chiều) |
| Xoá nét vẽ trùng | Bỏ nét chồng lên nhau, tránh cắt hai lần một chỗ |
| Mô phỏng | Xem trước đường chạy, chỗ đốt, thời gian |
| In rồi cắt | Căn theo 2 dấu xanh lá `#00E000` đã in cùng hình: đưa chấm laser vào từng dấu, app tự bù góc lệch và vị trí |
| Dò nét thành đường cắt | Menu ⋯ của lớp ảnh: logo, hình bóng → đường cắt |

**Từng lớp** (mặc định tắt hết)

| Tuỳ chọn | Dùng để |
|---|---|
| Bù vết cắt | Miếng cắt ra đúng kích thước. Đo ở Thử vật liệu → *Vết cắt* |
| Cầu nối | Chừa vài chỗ để miếng không rơi, xê dịch. Các lần cắt lặp lại chừa đúng chỗ cũ |
| Đường chấm | Bấm gấp giấy rô ki, đường xé |
| Cắt lố | Chạy quá điểm đầu để chỗ nối chắc chắn đứt |
| Vào dao | Bắt đầu từ phần bỏ đi, không để chấm cháy trên mép. Chừa chỗ quanh hình |
| Hướng quét, quét 2 lượt | Khắc mảng nghiêng theo góc, hoặc hai lượt vuông góc cho nền đều |
| Vị trí lớp | Dời riêng một lớp |

**Khi máy đang chạy**: thanh *Công suất / Tốc độ* chỉnh ±1 %, ±10 % ngay lập tức (10–200 %), bấm số % để về 100 %. Mỗi job mới tự về 100 %. Thời gian còn lại hiện cạnh số %.

**Khác**: lưu dự án `.laserapp` kèm mọi thông số (⌘S), mở (⌘O hoặc kéo thả file vào bàn); *Khung* có kiểu ôm sát hình; *Lề và gốc khác* có 9 điểm đặt tại gốc (vd. tâm hình); *Lệnh nhanh* cạnh ô lệnh để lưu lệnh G-code hay dùng.

## 4b. Tạm dừng & chạy tiếp sau sự cố
- **Tạm dừng / Tiếp tục**: nút cam/xanh trên thanh công cụ hoặc phím **Space**. Máy hãm êm, laser tắt, giữ nguyên vị trí.
- **Lưu tiến trình**: lúc bắt đầu job app lưu G-code ra `~/Library/Application Support/LaserDa/resume.gcode`, rồi mỗi giây ghi tiến trình vào `resume.json`. Job xong thì tự xoá.
- Nếu job bị dừng giữa chừng (bấm DỪNG, mất kết nối USB, máy báo lỗi, máy tự khởi động lại, app tắt đột ngột) → thanh cam **Job chạy dở** hiện lên → **Chạy tiếp…**:
  - App lùi 30 dòng (phần có thể còn trong bộ đệm máy), đầu laser tắt chạy tới đúng điểm đó, rồi đốt tiếp với công suất / tốc độ cũ. Có thể sửa số dòng.
  - **Đặt lại gốc X0 Y0 như lúc chạy job cũ**: nếu máy đã tắt/bật lại, phải bật máy khi đầu laser ở đúng chỗ như lần trước (góc trước-trái) và không xê dịch vật liệu.

## 5. Quy chuẩn vật liệu và kiểu gia công
Mỗi lớp thuộc đúng một **kiểu**. Vật liệu + kiểu → công suất, tốc độ, số lần.

| Kiểu | Màu nét trong SVG | Dùng để |
|---|---|---|
| Khắc ảnh | ảnh PNG / JPG | Khắc ảnh, đậm nhạt theo ảnh |
| Khắc mảng | (chọn trong lớp) | Tô kín bên trong hình khép kín |
| Khắc nét | Đen `#000000` và các màu khác | Vẽ nét lên bề mặt |
| Hằn gấp | Xanh dương `#0000FF` | Đốt nông để gấp, kẻ dấu |
| Đục lỗ khâu | Tím `#FF00FF` | Tự chia nét thành lỗ cách đều; dùng số của Cắt đứt |
| Cắt đứt | Đỏ `#FF0000` | Cắt xuyên |
| Không chạy | Xanh lá `#00E000` | Chỉ để căn hình |

Thứ tự chạy đúng như bảng: khắc trước, cắt đứt sau cùng.

Số khởi điểm (công suất % / tốc độ mm/phút, thêm × số lần nếu hơn 1), laser diode 10 W:

| Vật liệu | Cắt đứt / lỗ khâu | Hằn gấp | Khắc nét | Khắc mảng | Khắc ảnh |
|---|---|---|---|---|---|
| Da mỏng 0.4–0.5 mm | 85 / 1200 | 14 / 3000 | 16 / 2200 | 16 / 3500 | 25 / 3500 |
| Da bò lạng 0.6–0.8 mm | 95 / 900 | 18 / 3000 | 20 / 2000 | 20 / 3500 | 30 / 3500 |
| Da 1.0–1.2 mm | 100 / 550 × 2 | 20 / 3000 | 22 / 2000 | 22 / 3500 | 32 / 3500 |
| Da 1.5–2.0 mm | 100 / 350 × 3 | 22 / 2500 | 25 / 1800 | 25 / 3000 | 35 / 3000 |
| Giấy rô ki 0.2–0.3 mm | 80 / 1500 | 10 / 4000 | 12 / 4000 | 12 / 5000 | 15 / 5000 |
| Giấy kraft / giấy màu 0.2 mm | 60 / 2500 | 8 / 4000 | 12 / 4000 | 10 / 5000 | 15 / 5000 |
| Giấy bìa / carton 1–2 mm | 100 / 700 | 12 / 3500 | 18 / 3000 | 16 / 4500 | 22 / 4500 |
| Bìa cứng (cắt thử) | 80 / 800 | 10 / 3000 | 12 / 2500 | 15 / 4000 | 20 / 4000 |
| Gỗ basswood (bồ đề) 3 mm | 100 / 300 × 2 | 25 / 3000 | 40 / 3000 | 35 / 3500 | 35 / 3500 |
| Ván ép (plywood) 3 mm | 100 / 280 × 3 | 25 / 3000 | 40 / 3000 | 35 / 3500 | 35 / 3500 |
| MDF 3 mm | 100 / 220 × 3 | 25 / 3000 | 35 / 3000 | 30 / 3500 | 30 / 3500 |
| Gỗ thông / gỗ tự nhiên (chỉ khắc) | 100 / 250 × 3 | 25 / 3000 | 40 / 3000 | 35 / 3000 | 35 / 3000 |
| Nhôm anod hoá (chỉ khắc, không cắt) | không | không | 90 / 1500 | 90 / 1500 | 90 / 1500 |
| Inox + thuốc đánh dấu (chỉ khắc) | không | không | 100 / 600 | 100 / 800 | 100 / 800 |

- **Đây là số khởi điểm, chưa phải số đã thử.** Lớp ghi *Chưa thử* cho tới khi bạn thử đạt trên máy.
- Quy trình cho vật liệu mới: chọn vật liệu gần nhất → **Thử vật liệu này…** (khoảng thử điền sẵn quanh số chuẩn) → nhập ô đẹp nhất vào **Tinh chỉnh** của lớp → **Thử đạt – lưu làm chuẩn**. Lớp chuyển thành *Đã thử*, lần sau dùng đúng số đó.
- *Đã chỉnh* = số đang dùng khác chuẩn. **Về số chuẩn** để trả lại.
- Nút ⋯ cạnh Vật liệu: áp lại số chuẩn, lưu thành vật liệu mới, trả về số khởi điểm của app, xoá vật liệu tự lưu.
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
Cột phải, dưới Vật liệu → **Thử vật liệu này…**: chọn khắc hoặc cắt, khoảng công suất, khoảng tốc độ, số hàng/cột.
App chạy lưới ô vuông tại vị trí *Vị trí thiết kế trên bàn*. Cột trái → phải = công suất tăng; hàng dưới → trên = tốc độ tăng;
số khắc cạnh lưới là công suất (trên) và tốc độ (phải). Chọn ô đẹp nhất rồi nhập vào lớp / lưu preset.

Hai bài thử khác: **Khoảng dòng** (chọn dpi) và **Vết cắt** (cắt thanh 100 mm thành 10 miếng, xếp khít rồi đo để ra bề rộng vết cắt).

**An toàn với gỗ & giấy:** app cảnh báo 🔥 khi lớp cắt chạy dưới 200 mm/phút ở công suất cao – gỗ, giấy dễ bắt lửa.
Luôn bật khí thổi khi cắt gỗ, để sẵn bình chữa cháy và không rời máy.

## 7. Giới hạn bản 0.1
- Chữ (`<text>`) trong SVG bị bỏ qua → đổi chữ sang đường cong (Object to Path) trước.
- Chưa có: camera, trục xoay, trục Z, vẽ tự do và sửa từng điểm trong app.
- Thời gian là mô phỏng theo gia tốc của máy, chưa tính độ trễ cổng USB.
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
| `VectorImport.swift` | Đọc PDF / AI / EPS / DXF / PLT / CDR, đưa về cùng dạng với SVG |
| `SVGParser.swift` | Đọc SVG: path/rect/circle/ellipse/line/polyline/polygon, transform, ảnh base64 |
| `Job.swift` | Lớp, preset, sinh G-code (nét, lỗ may, khắc phủ, khắc ảnh) |
| `ProjectModel.swift` | Mở file, áp preset, lưu preset, xuất G-code |
| `Geometry.swift` | Bù vết cắt, đường song song, chữ, dò nét ảnh, bỏ nét trùng |
| `GCodeSim.swift` | Mô phỏng G-code, thời gian |
| `ProjectTools.swift`, `ProjectFile.swift` | Nhân bản, xoay lật, căn 2 dấu; file `.laserapp` |
| `AdvancedViews.swift` | Giao diện các công cụ nâng cao |
| `Points.swift` | Đi tới toạ độ tuyệt đối, điểm đã lưu |
| `Theme.swift` | Bộ giao diện chung: màu, nút, thẻ, ô nhập, dải chọn (phong cách [HeroUI](https://heroui.com)) |
| `ContentView.swift` | Giao diện: bảng máy, xem trước bàn 410×400, danh sách lớp, console |

Mở sẵn một file khi chạy app: `open LASERAPP.app --args /đường/dẫn/file.svg`

**Thước mm trên bàn cắt**: cạnh trên (X) và cạnh trái (Y) theo toạ độ máy, vạch tự dày/thưa theo mức phóng (tới 0.5 mm). Dải xanh = vùng thiết kế, vạch xanh = gốc X0 Y0, tam giác cam = đầu laser.

**Đi tới toạ độ** (thẻ ở cột trái): nhập X / Y rồi bấm *Đi tới*, đầu laser chạy thẳng tới điểm đó.
- **Từ góc bàn**: số đúng như trên thước, không đổi khi đặt gốc lại. **Từ gốc X0 Y0**: tính từ gốc đang đặt, được dùng số âm.
- Lấy số nhanh: nút chuột để bấm chọn trên bàn (tự bắt dính góc, đỉnh nét, tâm lỗ), hoặc *Chọn nhanh* (giữa bàn, góc bàn, góc thiết kế, chỗ đầu laser đang đứng). Hai cách này chỉ điền số, không tự chạy.
- *Lưu điểm này…* để đặt tên điểm hay dùng; nút ↗ bên cạnh tên là đi tới luôn. Chuột phải để đổi tên, ghi lại, xoá.
- App không cho đi ra ngoài bàn 410 × 400 mm. Toạ độ bàn chỉ đúng khi bật máy lúc đầu laser ở góc trước-trái (S10 không có công tắc hành trình).

**Đo khoảng cách**: bấm nút **Đo** ở góc trên bên phải bàn rồi kéo chuột (hoặc giữ ⌥ rồi kéo bất cứ lúc nào). Hai đầu tự bắt dính vào điểm của thiết kế (đỉnh nét, góc ảnh, tâm lỗ may, gốc X0 Y0); giữ ⇧ để đo thẳng ngang / dọc / 45°. Hiện khoảng cách, ΔX, ΔY, góc.

**Đục lỗ khâu**: chọn Kiểu *Đục lỗ khâu* (hoặc vẽ nét màu tím `#FF00FF`) → laser cắt từng lỗ cách đều dọc nét. Có ô xem trước mũi chỉ ngay trong lớp.

| Đường khâu | Dùng cho |
|---|---|
| Một hàng | Khâu yên ngựa, khâu luồn: hầu hết đường may |
| Hai hàng | Hai đường song song: quai, đai, chỗ chịu lực |
| Chữ X | Hai hàng lỗ thẳng nhau, chỉ bắt chéo; cũng dùng cho khâu kiểu bóng chày |
| Zíc zắc | Hai hàng lỗ so le nửa bước |

| Hình lỗ | Đặc điểm |
|---|---|
| Tròn | Dễ xỏ kim, mũi chỉ nằm thẳng |
| Xiên ⟋ ⟍ | Vạch 45° như bộ đục kiểu Pháp |
| Thoi ⟋ ⟍ | Thoi xiên 45° như bộ đục kiểu Nhật |
| Khe dọc | Khe nằm theo đường may |
| Khe ngang | Khe vuông góc đường may, luồn dây da hoặc vắt mép |

- **Hai hàng cách**: nét trong file nằm giữa hai hàng, nên chừa đủ mép da ở cả hai bên.
- **Luôn có lỗ ở góc**: chia đều riêng từng cạnh để góc vuông / góc nhọn nào cũng có lỗ.
- Mặt sau lật gương vẫn trùng tâm lỗ với mặt trước. Lỗ xiên / thoi: mặt sau chọn hướng ngược lại. Zíc zắc bị so le (thường ở nét thẳng đứng, hở): bật *Đổi bên bắt đầu* ở một mặt.
- App cảnh báo khi phần da giữa hai lỗ còn dưới 0.8 mm.
- Bước chuẩn có sẵn: 2.7 / 3 / 3.38 / 3.85 / 4 / 5 mm. Lớp này dùng số Cắt đứt của vật liệu.

**Cách chạy của lớp nét** (chọn ở menu "Kiểu" của lớp; Nét dày nằm trong Tinh chỉnh của Khắc nét):
- **Đường** – chạy theo nét như trước (cắt, hằn, vẽ nét).
- **Khắc mảng** (khắc phủ) – quét kín bên trong các hình khép kín (quy tắc chẵn-lẻ: hình trong hình thì để trống), như Fill của LightBurn.
- **Nét dày** – quét một dải rộng (chỉnh bề rộng, mm) dọc theo mỗi nét, cả nét hở → nét đậm, rõ.
- **Đục lỗ may** – xem phần trên.
Khắc phủ / Nét dày dùng bộ khắc ảnh: khoảng dòng theo dpi, chạy đà tự tính, khắc 2 chiều, bù lệch; có thể chạy thêm đường viền sau khi phủ cho mép sắc.

**Công suất cố định (M3)** – bật sẵn cho lớp nét (đường, cắt, hằn, đục lỗ). Ở M4 (công suất động) GRBL giảm công suất theo tốc độ thực tế; nét cong gồm nhiều đoạn ngắn và lỗ may nhỏ làm máy chạy chậm nên ở công suất thấp laser có thể không phát tia. Khi dùng M3, mọi lệnh chạy không (G0) kèm S0 nên laser luôn tắt lúc di chuyển, kể cả khi máy tắt chế độ laser ($32=0).

Lưu ý: G-code được tạo lúc bấm Bắt đầu – sửa lớp trong lúc máy đang chạy không ảnh hưởng tới job đang chạy. Muốn chỉnh job đang chạy thì dùng thanh Công suất / Tốc độ (mục 4c).


**Tối ưu đường chạy** (tự động, không đổi hình / công suất / tốc độ khắc):
- Nét, cắt: nối các nét liền nhau, luôn chạy tới nét gần nhất, chọn điểm bắt đầu gần nhất; hình bên trong vẫn chạy trước viền ngoài.
- Khắc ảnh, khắc phủ, nét dày: vượt khoảng trắng từ 5 mm bằng chạy nhanh (laser tắt), về đúng tốc độ khắc 1 mm trước khi đốt tiếp; các vùng cách xa nhau được quét riêng từng vùng nếu nhanh hơn.
- Khi kết nối, app đọc `$110` (tốc độ tối đa) và `$120` (gia tốc) của máy để tính quãng chạy đà và chọn cách chạy; chưa đọc được thì dùng 6000 mm/phút và 1000 mm/s².

**Đóng cửa sổ**: nút X (hoặc ⌘W) chỉ ẩn cửa sổ – job và kết nối máy vẫn chạy. Bấm biểu tượng trên Dock để hiện lại; ⌘Q để thoát hẳn.
