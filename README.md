# ⚡ CUKTECH 10 Ultra Control (macOS & Windows Beta)

> Ứng dụng desktop bản địa cho **macOS** (SwiftUI Liquid Glass) và **Windows 10/11 (Beta)** (.NET 8 WPF Mica + WinRT BLE) giúp theo dõi công suất thời gian thực và điều khiển trực tiếp củ sạc **CUKTECH 10 Ultra 120W GaN (`AD1204U`)** qua **Bluetooth Low Energy (BLE)** — không cần mở điện thoại sau lần lấy token đầu tiên.

![macOS](https://img.shields.io/badge/macOS-26.0%2B%20%7C%20v1.2.0%20Stable-007AFF?style=flat-square&logo=apple&logoColor=white)
![Windows](https://img.shields.io/badge/Windows%2010%2F11-v1.2.0--beta.1%20Beta-F59E0B?style=flat-square&logo=windows&logoColor=white)
![Protocol](https://img.shields.io/badge/BLE-MiBLE%200xFE95%20%7C%20MIoT--BLE%20v2-00C7BE?style=flat-square)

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
  - Đăng nhập quét mã QR Mi Home ngay trong app để tự động lấy 12-byte BLE Token (hỗ trợ quét thêm nhiều tài khoản khác nhau).
  - Sau khi có token, app kết nối và mã hóa trực tiếp cục bộ qua BLE (**HKDF-SHA256 + HMAC-SHA256 + AES-128-CCM**), không phụ thuộc cloud và tự động kết nối lại thiết bị đã lưu.
- **🧭 Menu Bar (macOS) / System Tray (Windows) & Song ngữ**
  - Theo dõi công suất trực tiếp trên thanh menu / khay hệ thống.
  - Chuyển đổi ngôn ngữ linh hoạt giữa **Theo hệ thống**, **Tiếng Việt**, và **English**.

---

## 📦 Tải về & Cài đặt

### 🍎 macOS (`v1.2.0` — Ổn định)

- **Yêu cầu**: macOS 26.0 trở lên (Intel hoặc Apple Silicon), Bluetooth BLE.
- **Cài đặt từ DMG**:
  1. Tải `CUKTECH-10-Ultra-1.2.0.dmg` (hoặc `CUKTECH-10-Ultra-1.2.0-app.zip`) tại **[Releases](https://github.com/THEVINH291/CUKTECH-10-Ultra/releases)**.
  2. Kéo **CUKTECH 10 Ultra.app** vào thư mục **Applications**.
  3. Vì app được ký **ad-hoc**, nếu macOS chặn mở ở lần đầu, chạy lệnh sau trong Terminal rồi mở lại:
     ```bash
     xattr -cr "/Applications/CUKTECH 10 Ultra.app"
     ```
- **Tự build từ mã nguồn (chỉ cần Xcode Command Line Tools)**:
  ```bash
  git clone https://github.com/THEVINH291/CUKTECH-10-Ultra.git
  cd CUKTECH-10-Ultra/macOS
  chmod +x build.sh
  ./build.sh
  ```

---

### 🪟 Windows 10 / 11 (`v1.2.0-beta.1` — Beta)

> ⚠️ **Phiên bản Beta**: Dùng **C# / .NET 8 WPF (Windows 11 Mica)** + **WinRT Bluetooth LE** bản địa, đóng gói single-file tự chạy không cần cài thêm .NET Runtime. Nếu gặp lỗi kết nối trên adapter Bluetooth cụ thể, vui lòng mở Issue kèm nhật ký BLE trong app.

- **Yêu cầu**: Windows 10 (build 19041+) hoặc Windows 11 64-bit có Bluetooth Low Energy (BLE 4.0+).
- **Cài đặt nhanh**:
  1. Tải `CUKTECH-10-Ultra-1.2.0-beta.1-win-x64.exe` tại mục **[Releases (Pre-release Beta)](https://github.com/THEVINH291/CUKTECH-10-Ultra/releases)**.
  2. Chạy trực tiếp file `.exe`. Nếu Windows SmartScreen cảnh báo, chọn **More info → Run anyway**.
- **Tự build từ mã nguồn (.NET 8 SDK trên Windows)**:
  ```powershell
  cd Windows/CuktechControl.Windows
  dotnet publish -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -o publish
  ```

---

## 🚀 Hướng dẫn sử dụng

1. **Cấp quyền / Bật Bluetooth** trên máy Mac hoặc Windows.
2. **Lấy BLE Token** (chỉ làm 1 lần cho mỗi củ sạc):
   - Vào mục **Kết nối BLE** → nhấn **Quét QR Mi Home** (hoặc nút **`+`** trên thanh tab).
   - Dùng app **Mi Home** trên điện thoại quét mã QR → app tự lưu **MAC + 12-byte BLE Token**.
   - Nếu có củ sạc ở tài khoản Xiaomi khác, chỉ cần quét QR thêm lần nữa — dữ liệu cũ được giữ nguyên.
3. **Quét & Kết nối**:
   - Nhấn **Quét thiết bị** → nhấn **Kết nối** bên cạnh củ sạc `CUKTECH 10 Ultra` (`0x660E`).
   - Từ các lần mở sau, app sẽ **tự động kết nối lại** củ sạc đã lưu.
   - *(Lưu ý: Củ sạc chỉ nhận 1 kết nối BLE tại một thời điểm — hãy đóng trang điều khiển trong Mi Home trên điện thoại trước khi kết nối từ máy tính.)*
4. **Dùng nhiều củ sạc dạng Tab**:
   - Nhấn **`+`** ở thanh tab để thêm củ sạc hoặc mở tab mới; chuột phải vào tab để Kết nối / Ngắt kết nối / Đóng tab.

---

## ⌨️ Phím tắt

| Thao tác | macOS | Windows (Beta) |
| :--- | :---: | :---: |
| Mở tab củ sạc mới | `⌘T` | `Ctrl+T` |
| Chuyển nhanh tới tab 1 – 9 | `⌘1` – `⌘9` | `Ctrl+1` – `Ctrl+9` |
| Chuyển tab trước / tiếp theo | `⇧⌘[` / `⇧⌘]` | `Ctrl+Shift+Tab` / `Ctrl+Tab` |

---

## 🗂️ Cấu trúc dự án

```text
CUKTECH-10-Ultra/
├── .github/workflows/
│   └── build-windows.yml        # GitHub Actions tự build .exe Windows Beta & phát hành Pre-release
├── macOS/                       # Bản macOS 26+ (Swift 6 / SwiftUI Liquid Glass / CoreBluetooth)
│   ├── build.sh
│   ├── Resources/Info.plist
│   └── Sources/*.swift
└── Windows/                     # Bản Windows 10/11 Beta (.NET 8 WPF Mica / WinRT BLE)
    └── CuktechControl.Windows/
        ├── CuktechControl.Windows.csproj
        ├── Crypto/MiBLECrypto.cs
        ├── Models/Models.cs
        ├── Services/            # WinRT BLE, Fleet Tab Manager, Xiaomi QR Login, Localization
        ├── Dialogs/             # QR Login & Manual Token dialogs
        └── MainWindow.xaml(.cs)
```

---

## 👥 Nhóm phát triển (Developers)

- **Chủ dự án & Kiểm thử phần cứng**: [@THEVINH291](https://github.com/THEVINH291) — Ý tưởng, định hướng tính năng, kiểm thử trực tiếp trên phần cứng CUKTECH 10 Ultra.
- **Đồng phát triển (Co-Developer)**: **Antigravity (Google DeepMind)** — Thiết kế kiến trúc đa nền tảng, hiện thực hóa giao thức MiBLE / MIoT-BLE v2, tối ưu hiệu năng, giao diện macOS Liquid Glass & Windows Beta.

---

## 🙏 Ghi công & Tham khảo

- Tài liệu tham khảo giao thức phần cứng CUKTECH 10 Ultra từ cộng đồng mã nguồn mở:
  - [`echoyang666/CUKTECH-10-Ultra`](https://github.com/echoyang666/CUKTECH-10-Ultra)
  - [`kairui1108/cuktech-ble-server`](https://github.com/kairui1108/cuktech-ble-server)

> **Miễn trừ trách nhiệm**: Đây là dự án mã nguồn mở độc lập do cộng đồng phát triển, không trực thuộc hay được bảo trợ bởi CUKTECH hoặc Xiaomi. Dữ liệu BLE Token chỉ lưu cục bộ trên máy của bạn (`UserDefaults` trên macOS / `%LOCALAPPDATA%\CuktechControl` trên Windows).
