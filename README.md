# ⚡ CUKTECH 10 Ultra Control for macOS

> Ứng dụng macOS bản địa (native SwiftUI) giao diện **Liquid Glass** giúp theo dõi công suất thời gian thực và điều khiển trực tiếp củ sạc **CUKTECH 10 Ultra 120W GaN (`AD1204U`)** qua **Bluetooth Low Energy (BLE)** — không cần mở điện thoại sau lần lấy token đầu tiên.

![macOS](https://img.shields.io/badge/macOS-26.0%2B-007AFF?style=flat-square&logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white)
![Protocol](https://img.shields.io/badge/BLE-MiBLE%200xFE95%20%7C%20MIoT--BLE%20v2-00C7BE?style=flat-square)
![Version](https://img.shields.io/badge/Version-1.2.0-34C759?style=flat-square)

---

## ✨ Tính năng nổi bật

- **🗂️ Quản lý nhiều củ sạc dạng Tab giống Finder**
  - Mở song song nhiều củ sạc CUKTECH 10 Ultra trong cùng một cửa sổ; mỗi tab chạy một phiên BLE độc lập kèm chấm trạng thái, tên thiết bị, nhãn tài khoản và công suất thời gian thực (`W`).
  - Hỗ trợ lưu **nhiều BLE Token từ nhiều tài khoản Xiaomi / Mi Home khác nhau**.
- **📊 Giám sát thời gian thực & Xuất dữ liệu**
  - Hiển thị tổng công suất (`W`), điện áp (`V`), dòng điện (`A`), dung lượng phiên đo (`mAh`, `Wh`) và chi tiết từng cổng (`C1`, `C2`, `C3`, `USB-A`).
  - Biểu đồ công suất & điện áp/dòng điện theo thời gian thực (`1 phút` / `5 phút` / `Tất cả`).
  - Ghi phiên đo dung lượng thực và xuất file **CSV / Excel**.
- **🎛️ Điều khiển đầy đủ như Mi Home**
  - **Kịch bản sạc (Scenarios)**: `AI Mode` (Chế độ AI), `Hybrid` (Kết hợp), `Single` (Đơn), `Dual` (Đôi), kèm công tắc **Sạc nhỏ giọt USB-A** (bật trong 4 giờ).
  - **Cổng & Giao thức sạc**: Bật/tắt nguồn từng cổng, Reset PD, Tắt nguồn trễ, hẹn giờ tự động tắt, bật/tắt giao thức **UFCS / PD / PPS** (C1, C2) và **UFCS / SCP** (C3, USB-A).
  - **Màn hình TFT**: Chỉnh thời gian sáng màn hình (`1 / 5 / 10 / 30 phút`, `Luôn bật`), Tự động tắt màn hình, Khóa xoay màn hình, đổi ngôn ngữ TFT (`English` / `中文`), và Khôi phục cài đặt gốc.
- **🔐 Lấy BLE Token tích hợp sẵn bằng mã QR**
  - Đăng nhập quét mã QR Mi Home ngay trong app để tự động lấy 12-byte BLE Token (có thể quét thêm tài khoản mới bất kỳ lúc nào).
  - Sau khi có token, app kết nối và mã hóa trực tiếp cục bộ qua BLE (**ECDH P-256 + HKDF-SHA256 + AES-128-CCM**), không phụ thuộc cloud và tự động kết nối lại thiết bị đã lưu.
- **🧭 Menu Bar & Song ngữ**
  - Theo dõi công suất trực tiếp trên thanh Menu Bar macOS kèm dải chuyển tab nhanh.
  - Hỗ trợ chuyển ngôn ngữ ứng dụng: **Theo hệ thống**, **Tiếng Việt**, hoặc **English**.

---

## 📋 Yêu cầu hệ thống

- **Hệ điều hành**: macOS 26.0 trở lên (Intel hoặc Apple Silicon).
- **Phần cứng**: Máy Mac có Bluetooth BLE & củ sạc **CUKTECH 10 Ultra 120W GaN** (`AD1204U`, model MIoT `njcuk.fitting.ad1204`, Product ID `0x660E`) đã từng ghép nối với ứng dụng Mi Home.
- **Nếu tự build từ mã nguồn**: Chỉ cần **Xcode Command Line Tools** (`swiftc`), không bắt buộc cài full Xcode.

---

## 📦 Cài đặt

### Cách 1: Cài từ file DMG (Khuyên dùng)

1. Tải file `CUKTECH-10-Ultra-1.2.0.dmg` tại mục **[Releases](https://github.com/THEVINH291/CUKTECH-10-Ultra-macOS/releases)**.
2. Mở file `.dmg` và kéo **CUKTECH 10 Ultra.app** vào thư mục **Applications**.
3. Vì ứng dụng được ký **ad-hoc** (chưa công chứng Apple Developer ID), ở lần mở đầu tiên nếu macOS chặn mở, hãy chạy lệnh sau trong Terminal rồi mở lại app:

```bash
xattr -cr "/Applications/CUKTECH 10 Ultra.app"
```

### Cách 2: Tự build từ mã nguồn

```bash
git clone https://github.com/THEVINH291/CUKTECH-10-Ultra-macOS.git
cd CUKTECH-10-Ultra-macOS
chmod +x build.sh
./build.sh
```

Sau khi build xong, file ứng dụng và bộ cài sẽ nằm trong thư mục `build/`:
- `build/CUKTECH 10 Ultra.app`
- `build/CUKTECH-10-Ultra-1.2.0.dmg`

*(Có thể chạy `./build.sh --skip-dmg` nếu chỉ muốn biên dịch `.app` mà không nén `.dmg`.)*

---

## 🚀 Hướng dẫn sử dụng

### Bước 1: Cấp quyền Bluetooth
Khi mở app lần đầu, chọn **Cho phép (Allow)** khi macOS yêu cầu quyền truy cập Bluetooth.

### Bước 2: Lấy BLE Token (chỉ cần làm 1 lần cho mỗi củ sạc)
Chuyển sang mục **Kết nối BLE** ở thanh bên trái:
- **Cách A — Quét mã QR Mi Home (nhanh nhất)**:
  1. Nhấn **Lấy Token bằng mã QR Mi Home** (hoặc nút `+` trên thanh tab).
  2. Mở ứng dụng **Mi Home** trên điện thoại và quét mã QR hiển thị trên màn hình Mac.
  3. Ứng dụng sẽ tự tải danh sách củ sạc CUKTECH trong tài khoản đó và lưu sẵn **MAC + 12-byte BLE Token**.
  4. Nếu bạn có củ sạc ở tài khoản Xiaomi khác, chỉ cần bấm quét QR lần nữa để đăng nhập tài khoản mới — danh sách cũ vẫn được giữ nguyên.
- **Cách B — Nhập thủ công**:
  - Dán trực tiếp chuỗi **BLE Token** (24 hoặc 32 ký tự hex) và lưu vào hồ sơ thiết bị.

### Bước 3: Quét & Kết nối
1. Nhấn **Quét thiết bị** để tìm củ sạc CUKTECH 10 Ultra ở gần (nhận diện tự động qua dịch vụ `0xFE95` / Product ID `0x660E`).
2. Nhấn **Kết nối** bên cạnh thiết bị. Ứng dụng sẽ thực hiện xác thực MiBLE Standard Auth và tự đồng bộ toàn bộ thông số từ phần cứng.
3. Từ các lần mở sau, ứng dụng sẽ **tự động kết nối lại** củ sạc đã dùng trước đó.

> **Lưu ý:** Mỗi củ sạc chỉ chấp nhận **1 kết nối BLE tại một thời điểm**. Nếu điện thoại đang mở trang điều khiển củ sạc trong Mi Home, hãy đóng Mi Home trước khi kết nối từ máy Mac.

### Bước 4: Dùng nhiều củ sạc dạng Tab giống Finder
- Nhấn nút **`+`** ở góc phải thanh tab để thêm củ sạc bằng QR, thêm thủ công, hoặc mở tab mới.
- Di chuột lên tab để hiện nút `×` đóng tab, hoặc **chuột phải vào tab** để Kết nối / Ngắt kết nối / Đóng tab nhanh.
- Trên **Menu Bar**, bấm biểu tượng công suất để xem nhanh và chuyển đổi giữa các tab củ sạc.

### Bước 5: Ghi phiên đo & Xuất CSV
- Tại màn hình **Tổng quan**, nhấn **Ghi phiên đo** để bắt đầu ghi lại lịch sử `W / V / A / mAh / Wh` theo thời gian thực.
- Nhấn **Xuất CSV / Excel** để lưu file dữ liệu phục vụ phân tích hoặc vẽ biểu đồ.

---

## ⌨️ Phím tắt

| Phím tắt | Chức năng |
| :--- | :--- |
| `⌘T` | Mở tab củ sạc mới |
| `⌘1` – `⌘9` | Chuyển nhanh tới tab từ 1 đến 9 |
| `⇧⌘[` | Chuyển sang tab trước |
| `⇧⌘]` | Chuyển sang tab tiếp theo |

---

## 🗂️ Cấu trúc mã nguồn

```text
.
├── build.sh                     # Script biên dịch Swift, tạo AppIcon.icns, ký ad-hoc & đóng gói DMG
├── Resources/
│   └── Info.plist               # Cấu hình bundle & mô tả quyền Bluetooth
└── Sources/
    ├── CuktechControlApp.swift  # Entry point SwiftUI, cửa sổ chính, phím tắt & MenuBarExtra
    ├── ChargerFleetManager.swift# Quản lý đa thiết bị, đa tài khoản & hệ thống tab độc lập
    ├── CuktechBLEManager.swift  # CoreBluetooth, MiBLE Standard Auth, mutex hàng đợi & đồng bộ MIoT
    ├── MiBLECrypto.swift        # Giải mã 0xFE95, AES-128-CCM (RFC 3610), HKDF-SHA256, MIoT Spec v2
    ├── XiaomiCloudQR.swift      # Đăng nhập QR Xiaomi & lấy beaconkey / BLE Token cục bộ
    ├── Models.swift             # Mô hình dữ liệu cổng, chế độ sạc, màn hình & hồ sơ thiết bị
    ├── AppLocalization.swift    # Hệ thống song ngữ (Theo hệ thống / Tiếng Việt / English)
    ├── GlassComponents.swift    # Thành phần giao diện macOS 26 Liquid Glass & biểu đồ tối ưu GPU
    ├── DashboardViews.swift     # Thanh tab Finder, Tổng quan, Cổng & Giao thức, Màn hình TFT, BLE
    └── MenuBarView.swift        # Popover Menu Bar & nhãn công suất trực tiếp
```

---

## 🛠️ Khắc phục sự cố

- **Mắc ở bước xác thực (Auth Step 1) hoặc không kết nối được**:
  - Đảm bảo ứng dụng **Mi Home** trên điện thoại không đang kết nối với củ sạc.
  - Kiểm tra đúng **BLE Token** của củ sạc tương ứng (nếu bạn mới reset củ sạc và ghép nối lại trong Mi Home, token sẽ thay đổi — hãy quét QR lấy lại token mới).
- **Bật/tắt giao thức PPS**:
  - Theo quy tắc firmware CUKTECH, khi tắt **PD** trên cổng C1/C2 thì **PPS** sẽ tự động tắt theo. Thay đổi giao thức trên C3/USB-A có hiệu lực sau khi cắm lại cáp.
- **Bảo mật dữ liệu**:
  - BLE Token và cấu hình thiết bị chỉ được lưu cục bộ trên máy Mac của bạn (`UserDefaults`), không gửi ra bất kỳ máy chủ bên thứ ba nào. Khi dùng tính năng lấy Token bằng QR, ứng dụng chỉ giao tiếp trực tiếp với máy chủ đăng nhập chính thức của Xiaomi.

---

## 👥 Nhóm phát triển (Developers)

- **Chủ dự án & Kiểm thử phần cứng**: [@THEVINH291](https://github.com/THEVINH291) — Ý tưởng, định hướng tính năng, kiểm thử trực tiếp trên phần cứng CUKTECH 10 Ultra & trải nghiệm macOS.
- **Đồng phát triển (Co-Developer)**: **Antigravity (Google DeepMind)** — Thiết kế kiến trúc, hiện thực hóa giao thức MiBLE / MIoT-BLE v2, tối ưu hiệu năng & giao diện macOS Liquid Glass.

---

## 🙏 Ghi công & Tham khảo

- Tài liệu tham khảo giao thức phần cứng CUKTECH 10 Ultra từ cộng đồng mã nguồn mở:
  - [`echoyang666/CUKTECH-10-Ultra`](https://github.com/echoyang666/CUKTECH-10-Ultra)
  - [`kairui1108/cuktech-ble-server`](https://github.com/kairui1108/cuktech-ble-server)

> **Miễn trừ trách nhiệm**: Đây là dự án mã nguồn mở độc lập do cộng đồng phát triển, không trực thuộc hay được bảo trợ bởi CUKTECH hoặc Xiaomi.
