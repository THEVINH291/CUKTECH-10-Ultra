using System.ComponentModel;
using System.Runtime.CompilerServices;
using System.Text.Json.Serialization;

namespace CuktechControl.Models;

public abstract class ObservableObject : INotifyPropertyChanged
{
    public event PropertyChangedEventHandler? PropertyChanged;

    protected bool SetProperty<T>(ref T field, T value, [CallerMemberName] string? propertyName = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return false;
        field = value;
        OnPropertyChanged(propertyName);
        return true;
    }

    protected void OnPropertyChanged([CallerMemberName] string? propertyName = null)
        => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(propertyName));
}

public enum SidebarSection
{
    Overview,
    Ports,
    Display,
    Bluetooth
}

public enum BLEConnectionStatus
{
    Idle,
    Scanning,
    Connecting,
    Authenticating,
    Connected,
    Error
}

public enum PortID
{
    C1 = 0,
    C2 = 1,
    C3 = 2,
    UsbA = 3
}

public static class PortIDExtensions
{
    public static string DisplayName(this PortID port) => port switch
    {
        PortID.C1 => "USB-C 1",
        PortID.C2 => "USB-C 2",
        PortID.C3 => "USB-C 3",
        PortID.UsbA => "USB-A",
        _ => "Port"
    };

    public static string ShortName(this PortID port) => port switch
    {
        PortID.C1 => "C1",
        PortID.C2 => "C2",
        PortID.C3 => "C3",
        PortID.UsbA => "A",
        _ => "?"
    };

    public static int MaxRatedWatts(this PortID port) => port switch
    {
        PortID.C1 => 100,
        PortID.C2 => 100,
        PortID.C3 => 33,
        PortID.UsbA => 33,
        _ => 0
    };

    public static ushort DelayTimePiid(this PortID port) => port switch
    {
        PortID.C1 => 9,
        PortID.C2 => 10,
        PortID.C3 => 11,
        PortID.UsbA => 12,
        _ => 9
    };

    public static string AccentHex(this PortID port) => port switch
    {
        PortID.C1 => "#38BDF8",
        PortID.C2 => "#34D399",
        PortID.C3 => "#818CF8",
        PortID.UsbA => "#FBBF24",
        _ => "#38BDF8"
    };
}

public enum SceneMode : byte
{
    AiSmart = 1,
    Hybrid = 2,
    Single = 3,
    Dual = 4
}

public enum ScreenTimeoutOption : byte
{
    Min1 = 5,
    Min5 = 1,
    Min10 = 2,
    Min30 = 3,
    AlwaysOn = 4
}

public enum ScreenLanguageOption : byte
{
    English = 0,
    Chinese = 1
}

public enum ChartTimeWindow
{
    OneMinute,
    FiveMinutes,
    All
}

public enum AppLanguage
{
    System,
    Vietnamese,
    English
}

public sealed class PortState : ObservableObject
{
    private bool _isEnabled = true;
    private bool _isPluggedIn;
    private bool _isResetting;
    private bool _delayEnabled;
    private int _timerMinutes;
    private double _voltage;
    private double _current;
    private double _watts;
    private double _energyWh;
    private double _energyMah;
    private string _activeProtocol = "NONE";
    private int _negotiatedMaxWatts;
    private bool _sharedC3A;
    private string _deviceLabel = "";

    public PortID Id { get; }
    public string DisplayName => Id.DisplayName();
    public string ShortName => Id.ShortName();
    public int MaxRatedWatts => Id.MaxRatedWatts();
    public string AccentHex => Id.AccentHex();

    public PortState(PortID id)
    {
        Id = id;
    }

    public bool IsEnabled { get => _isEnabled; set => SetProperty(ref _isEnabled, value); }
    public bool IsPluggedIn { get => _isPluggedIn; set { if (SetProperty(ref _isPluggedIn, value)) OnPropertyChanged(nameof(ProtocolBadge)); } }
    public bool IsResetting { get => _isResetting; set => SetProperty(ref _isResetting, value); }
    public bool DelayEnabled { get => _delayEnabled; set => SetProperty(ref _delayEnabled, value); }
    public int TimerMinutes { get => _timerMinutes; set { if (SetProperty(ref _timerMinutes, value)) OnPropertyChanged(nameof(TimerDisplay)); } }
    public double Voltage { get => _voltage; set { if (SetProperty(ref _voltage, value)) OnPropertyChanged(nameof(VoltageDisplay)); } }
    public double Current { get => _current; set { if (SetProperty(ref _current, value)) OnPropertyChanged(nameof(CurrentDisplay)); } }
    public double Watts
    {
        get => _watts;
        set
        {
            if (SetProperty(ref _watts, value))
            {
                OnPropertyChanged(nameof(WattsDisplay));
                OnPropertyChanged(nameof(UtilizationPercent));
            }
        }
    }
    public double EnergyWh { get => _energyWh; set { if (SetProperty(ref _energyWh, value)) OnPropertyChanged(nameof(EnergyDisplay)); } }
    public double EnergyMah { get => _energyMah; set { if (SetProperty(ref _energyMah, value)) OnPropertyChanged(nameof(EnergyDisplay)); } }
    public string ActiveProtocol { get => _activeProtocol; set { if (SetProperty(ref _activeProtocol, value)) OnPropertyChanged(nameof(ProtocolBadge)); } }
    public int NegotiatedMaxWatts { get => _negotiatedMaxWatts; set { if (SetProperty(ref _negotiatedMaxWatts, value)) OnPropertyChanged(nameof(ProtocolBadge)); } }
    public bool SharedC3A { get => _sharedC3A; set => SetProperty(ref _sharedC3A, value); }
    public string DeviceLabel { get => _deviceLabel; set => SetProperty(ref _deviceLabel, value); }

    public string WattsDisplay => $"{Watts:F1} W";
    public string VoltageDisplay => $"{Voltage:F2} V";
    public string CurrentDisplay => $"{Current:F2} A";
    public string EnergyDisplay => $"{EnergyMah:F1} mAh · {EnergyWh:F2} Wh";
    public double UtilizationPercent => MaxRatedWatts > 0 ? Math.Min(100.0, (Watts / MaxRatedWatts) * 100.0) : 0;

    public string ProtocolBadge
    {
        get
        {
            if (!IsPluggedIn || string.IsNullOrEmpty(ActiveProtocol) || ActiveProtocol == "NONE")
                return "Idle";
            return NegotiatedMaxWatts > 0 ? $"{ActiveProtocol} · {NegotiatedMaxWatts}W" : ActiveProtocol;
        }
    }

    public string TimerDisplay => TimerMinutes <= 0
        ? "—"
        : TimerMinutes >= 60 && TimerMinutes % 60 == 0
            ? $"{TimerMinutes / 60}h"
            : $"{TimerMinutes}m";
}

public sealed class ExtendedProtocolSwitches : ObservableObject
{
    private bool _c1Pd = true;
    private bool _c1Pps = true;
    private bool _c1Ufcs = true;
    private bool _c2Pd = true;
    private bool _c2Pps = true;
    private bool _c2Ufcs = true;
    private bool _c3Ufcs = true;
    private bool _c3Scp;
    private bool _aUfcs = true;
    private bool _aScp = true;

    public bool C1PD { get => _c1Pd; set => SetProperty(ref _c1Pd, value); }
    public bool C1PPS { get => _c1Pps; set => SetProperty(ref _c1Pps, value); }
    public bool C1UFCS { get => _c1Ufcs; set => SetProperty(ref _c1Ufcs, value); }
    public bool C2PD { get => _c2Pd; set => SetProperty(ref _c2Pd, value); }
    public bool C2PPS { get => _c2Pps; set => SetProperty(ref _c2Pps, value); }
    public bool C2UFCS { get => _c2Ufcs; set => SetProperty(ref _c2Ufcs, value); }
    public bool C3UFCS { get => _c3Ufcs; set => SetProperty(ref _c3Ufcs, value); }
    public bool C3SCP { get => _c3Scp; set => SetProperty(ref _c3Scp, value); }
    public bool AUFCS { get => _aUfcs; set => SetProperty(ref _aUfcs, value); }
    public bool ASCP { get => _aScp; set => SetProperty(ref _aScp, value); }

    public ExtendedProtocolSwitches Clone() => new()
    {
        C1PD = C1PD, C1PPS = C1PPS, C1UFCS = C1UFCS,
        C2PD = C2PD, C2PPS = C2PPS, C2UFCS = C2UFCS,
        C3UFCS = C3UFCS, C3SCP = C3SCP,
        AUFCS = AUFCS, ASCP = ASCP
    };
}

public sealed class ChargerSettings : ObservableObject
{
    private SceneMode _sceneMode = SceneMode.AiSmart;
    private ScreenTimeoutOption _screenTimeout = ScreenTimeoutOption.Min5;
    private ScreenLanguageOption _screenLanguage = ScreenLanguageOption.English;
    private bool _usbAAlwaysOn;
    private bool _screenOffWhileIdle;
    private bool _screenDirectionLock;
    private string _manufacturer = "CUKTECH";
    private string _hardwareModel = "njcuk.fitting.ad1204";
    private string _serialNumber = "—";
    private string _firmwareVersion = "—";

    public SceneMode SceneMode { get => _sceneMode; set => SetProperty(ref _sceneMode, value); }
    public ScreenTimeoutOption ScreenTimeout { get => _screenTimeout; set => SetProperty(ref _screenTimeout, value); }
    public ScreenLanguageOption ScreenLanguage { get => _screenLanguage; set => SetProperty(ref _screenLanguage, value); }
    public bool UsbAAlwaysOn { get => _usbAAlwaysOn; set => SetProperty(ref _usbAAlwaysOn, value); }
    public bool ScreenOffWhileIdle { get => _screenOffWhileIdle; set => SetProperty(ref _screenOffWhileIdle, value); }
    public bool ScreenDirectionLock { get => _screenDirectionLock; set => SetProperty(ref _screenDirectionLock, value); }
    public string Manufacturer { get => _manufacturer; set => SetProperty(ref _manufacturer, value); }
    public string HardwareModel { get => _hardwareModel; set => SetProperty(ref _hardwareModel, value); }
    public string SerialNumber { get => _serialNumber; set => SetProperty(ref _serialNumber, value); }
    public string FirmwareVersion { get => _firmwareVersion; set => SetProperty(ref _firmwareVersion, value); }
    public ExtendedProtocolSwitches ProtocolSwitches { get; } = new();
}

public sealed record PowerSample(
    DateTime Timestamp,
    double TotalWatts,
    double PrimaryVoltageV,
    double TotalCurrentA,
    double C1Watts,
    double C2Watts,
    double C3Watts,
    double AWatts
);

public sealed record CloudDeviceInfo(
    string Did,
    string Name,
    string Model,
    string Mac,
    string Token,
    string BeaconKey)
{
    public string BestBleToken => !string.IsNullOrWhiteSpace(BeaconKey) && BeaconKey.Length is 24 or 32
        ? BeaconKey
        : Token;
}

public sealed class SavedChargerProfile
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Name { get; set; } = "CUKTECH 10 Ultra";
    public string AccountLabel { get; set; } = "";
    public string Mac { get; set; } = "";
    public ulong BluetoothAddress { get; set; }
    public string TokenHex { get; set; } = "";
    public DateTime? LastConnectedAt { get; set; }

    [JsonIgnore]
    public string NormalizedMac => NormalizeMac(Mac);

    [JsonIgnore]
    public string MaskedToken
    {
        get
        {
            var clean = TokenHex.Trim();
            if (clean.Length <= 8) return clean;
            return $"{clean[..4]}••••{clean[^4..]}";
        }
    }

    public static string NormalizeMac(string? mac)
    {
        if (string.IsNullOrWhiteSpace(mac)) return "";
        var hex = new string(mac.Where(Uri.IsHexDigit).ToArray()).ToUpperInvariant();
        if (hex.Length != 12) return mac.Trim().ToUpperInvariant();
        return string.Join(":", Enumerable.Range(0, 6).Select(i => hex.Substring(i * 2, 2)));
    }

    public static ulong MacToUInt64(string? mac)
    {
        var hex = new string((mac ?? "").Where(Uri.IsHexDigit).ToArray());
        if (hex.Length != 12) return 0;
        return ulong.TryParse(hex, System.Globalization.NumberStyles.HexNumber, null, out var val) ? val : 0;
    }

    public static string UInt64ToMac(ulong address)
    {
        if (address == 0) return "";
        var bytes = new byte[6];
        for (int i = 0; i < 6; i++)
            bytes[5 - i] = (byte)((address >> (i * 8)) & 0xFF);
        return string.Join(":", bytes.Select(b => b.ToString("X2")));
    }
}

public sealed class DiscoveredBLEDevice : ObservableObject
{
    private int _rssi;
    private string _name = "";
    private string? _advertisedMac;
    private string? _matchedProfileName;

    public ulong BluetoothAddress { get; init; }
    public string MacAddress => !string.IsNullOrWhiteSpace(AdvertisedMac)
        ? AdvertisedMac!
        : SavedChargerProfile.UInt64ToMac(BluetoothAddress);
    public string Name { get => _name; set => SetProperty(ref _name, value); }
    public int Rssi { get => _rssi; set { if (SetProperty(ref _rssi, value)) OnPropertyChanged(nameof(RssiDisplay)); } }
    public bool IsCuktechCandidate { get; set; }
    public string? ProductIdHex { get; set; }
    public string? AdvertisedMac { get => _advertisedMac; set { if (SetProperty(ref _advertisedMac, value)) OnPropertyChanged(nameof(MacAddress)); } }
    public string? MatchedProfileName { get => _matchedProfileName; set => SetProperty(ref _matchedProfileName, value); }
    public DateTime LastSeen { get; set; } = DateTime.Now;

    public string RssiDisplay => $"{Rssi} dBm";
}

public sealed record BLELogEntry(DateTime Timestamp, string Level, string Message)
{
    public string Formatted => $"[{Timestamp:HH:mm:ss}] [{Level}] {Message}";
}
