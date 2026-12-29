using System.Globalization;
using CuktechControl.Models;

namespace CuktechControl.Services;

public sealed class AppLocalization : ObservableObject
{
    private AppLanguage _language = AppLanguage.System;

    public AppLanguage Language
    {
        get => _language;
        set
        {
            if (SetProperty(ref _language, value))
            {
                OnPropertyChanged(string.Empty); // Notify all localized string bindings
            }
        }
    }

    public bool IsVietnamese => _language switch
    {
        AppLanguage.Vietnamese => true,
        AppLanguage.English => false,
        _ => CultureInfo.CurrentUICulture.TwoLetterISOLanguageName.Equals("vi", StringComparison.OrdinalIgnoreCase)
    };

    public string T(string vi, string en) => IsVietnamese ? vi : en;

    // Navigation
    public string NavOverview => T("Tổng quan", "Overview");
    public string NavPorts => T("Cổng & Giao thức", "Ports & Protocols");
    public string NavDisplay => T("Màn hình TFT", "TFT Display");
    public string NavBluetooth => T("Kết nối BLE", "BLE Connection");

    // Tabs & Chrome
    public string NewTab => T("Tab củ sạc mới", "New Charger Tab");
    public string AddViaQR => T("Quét QR Mi Home (tài khoản mới)", "Scan Mi Home QR (new account)");
    public string AddManual => T("Thêm Token thủ công…", "Add Token Manually…");
    public string OpenBlankTab => T("Mở tab trống mới (Ctrl+T)", "New Blank Tab (Ctrl+T)");
    public string LanguageLabel => T("Ngôn ngữ", "Language");
    public string LangSystem => T("Theo hệ thống", "System");
    public string LangVi => "Tiếng Việt";
    public string LangEn => "English";
    public string LiveFooterTitle => T("TRỰC TIẾP", "LIVE");
    public string TurnOffAll => T("Ngắt tất cả", "Turn Off All");
    public string TurnOnAll => T("Bật tất cả", "Turn On All");
    public string RefreshNow => T("Làm mới", "Refresh");
    public string Connect => T("Kết nối", "Connect");
    public string Disconnect => T("Ngắt kết nối", "Disconnect");

    // Overview
    public string StartRecording => T("Ghi phiên đo", "Record Session");
    public string StopRecording => T("Dừng ghi", "Stop Recording");
    public string ExportCsv => T("Xuất CSV / Excel", "Export CSV / Excel");
    public string ResetSession => T("Đặt lại phiên", "Reset Session");
    public string KpiTotalPower => T("Tổng công suất", "Total Power");
    public string KpiVoltageCurrent => T("Điện áp & Dòng điện", "Voltage & Current");
    public string KpiSessionEnergy => T("Phiên đo tích lũy", "Session Energy");
    public string KpiDeviceInfo => T("Thiết bị & Firmware", "Device & Firmware");
    public string ScenariosTitle => T("Kịch bản", "Scenarios");
    public string UsbATrickleTitle => T("Sạc nhỏ giọt USB-A", "USB-A trickle charging");
    public string UsbATrickleSub => T("USB-A bật trong 4 giờ", "USB-A on for 4 hours");
    public string PortsLiveTitle => T("Chi tiết từng cổng & Giao thức sạc", "Live Per-Port Telemetry & Protocols");
    public string ChartsTitle => T("Biểu đồ thời gian thực", "Real-Time Charts");
    public string ChartPowerTitle => T("Công suất tổng (W)", "Total Power (W)");
    public string ChartVoltAmpTitle => T("Điện áp (V) & Dòng điện (A)", "Voltage (V) & Current (A)");
    public string Win1m => T("1 phút", "1 min");
    public string Win5m => T("5 phút", "5 min");
    public string WinAll => T("Tất cả", "All");

    // Ports & Protocols
    public string DelayedPowerOff => T("Tắt nguồn trễ", "Delayed power-off");
    public string AutoOffTime => T("Thời gian tắt", "Auto-off time");
    public string ProtocolSection => T("Chuẩn sạc xả", "Charging protocols");
    public string PdOffNote => T("Tắt PD cũng sẽ tắt PPS", "Turning off PD also disables PPS");
    public string ReplugNote => T("Có hiệu lực sau khi cắm lại", "Takes effect after replugging");
    public string ResetPortBtn => T("Reset PD", "Reset PD");

    // Screen Settings (Exact Mi Home labels)
    public string ScreenSettingsTitle => T("Cài đặt màn hình", "Screen Settings");
    public string ScreenOnTimeTitle => T("Thời gian sáng màn hình", "Screen-on time");
    public string AutoScreenOffTitle => T("Tự động tắt màn hình", "Auto screen off");
    public string AutoScreenOffSub => T("Màn hình sẽ tắt sau 5 phút không hoạt động", "Screen turns off after 5 min of inactivity");
    public string ScreenLockTitle => T("Khóa màn hình", "Screen lock");
    public string ScreenLockSub => T("Khóa xoay màn hình", "Lock screen rotation");
    public string TftLanguageTitle => T("Ngôn ngữ màn hình TFT", "TFT Display Language");
    public string FactoryResetTitle => T("Khôi phục cài đặt mặc định", "Factory Reset Settings");
    public string FactoryResetBtn => T("Khôi phục mặc định", "Factory Reset");

    // BLE Setup
    public string ScannerTitle => T("Quét Bluetooth LE (WinRT · 0xFE95)", "Bluetooth LE Scanner (WinRT · 0xFE95)");
    public string ScanBtn => T("Quét thiết bị", "Scan Devices");
    public string StopScanBtn => T("Dừng quét", "Stop Scan");
    public string SavedChargersTitle => T("Củ sạc & BLE Token đã lưu (đa tài khoản)", "Saved Chargers & BLE Tokens (Multi-Account)");
    public string LogsTitle => T("Nhật ký giao thức BLE / MIoT", "BLE / MIoT Protocol Log");
    public string ClearLogs => T("Xóa nhật ký", "Clear Logs");

    public string SceneTitle(SceneMode mode) => mode switch
    {
        SceneMode.AiSmart => T("Chế độ AI", "AI Mode"),
        SceneMode.Hybrid => T("Kết hợp", "Hybrid"),
        SceneMode.Single => T("Đơn", "Single"),
        SceneMode.Dual => T("Đôi", "Dual"),
        _ => "AI"
    };

    public string ScreenTimeoutLabel(ScreenTimeoutOption opt) => opt switch
    {
        ScreenTimeoutOption.Min1 => T("1 phút", "1 min"),
        ScreenTimeoutOption.Min5 => T("5 phút", "5 min"),
        ScreenTimeoutOption.Min10 => T("10 phút", "10 min"),
        ScreenTimeoutOption.Min30 => T("30 phút", "30 min"),
        ScreenTimeoutOption.AlwaysOn => T("Luôn bật", "Always on"),
        _ => "5m"
    };
}
