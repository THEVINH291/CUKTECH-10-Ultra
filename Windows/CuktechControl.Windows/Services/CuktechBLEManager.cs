using System.Collections.ObjectModel;
using System.IO;
using System.Text;
using System.Windows.Threading;
using CuktechControl.Crypto;
using CuktechControl.Models;
using Windows.Devices.Bluetooth;
using Windows.Devices.Bluetooth.Advertisement;
using Windows.Devices.Bluetooth.GenericAttributeProfile;
using Windows.Security.Cryptography;

namespace CuktechControl.Services;

/// <summary>
/// Per-tab native WinRT Bluetooth LE controller for one CUKTECH 10 Ultra (AD1204U) charger.
/// Supports full MiBLE Standard Auth + AES-128-CCM + MIoT-BLE Spec v2 + auto-retry + CSV export.
/// </summary>
public sealed class CuktechBLEManager : ObservableObject, IDisposable
{
    public Guid TabId { get; } = Guid.NewGuid();
    public AppLocalization L10n { get; }

    public ObservableCollection<PortState> Ports { get; } = new()
    {
        new PortState(PortID.C1),
        new PortState(PortID.C2),
        new PortState(PortID.C3),
        new PortState(PortID.UsbA)
    };

    public ChargerSettings Settings { get; } = new();
    public ObservableCollection<DiscoveredBLEDevice> DiscoveredDevices { get; } = new();
    public ObservableCollection<BLELogEntry> Logs { get; } = new();
    public List<PowerSample> History { get; } = new();
    public List<PowerSample> RecordedSamples { get; } = new();

    public event Action? TelemetryUpdated;
    public event Action<SavedChargerProfile>? ProfileUpdated;
    public Func<string, SavedChargerProfile?>? FleetProfileMatcher { get; set; }

    private SavedChargerProfile? _boundProfile;
    private BLEConnectionStatus _connectionStatus = BLEConnectionStatus.Idle;
    private string _statusMessage = "";
    private bool _isScanning;
    private bool _isRecordingSession;
    private ChartTimeWindow _chartWindow = ChartTimeWindow.FiveMinutes;
    private double _peakWatts;
    private int _sampleCount;
    private int _uptimeSeconds;
    private string _connectedMac = "";
    private string _connectedDeviceName = "";

    private readonly Dispatcher _dispatcher;
    private readonly DispatcherTimer _pollTimer;
    private readonly SemaphoreSlim _specLock = new(1, 1);

    private BluetoothLEAdvertisementWatcher? _watcher;
    private CancellationTokenSource? _scanCts;
    private CancellationTokenSource? _bleCts;
    private BluetoothLEDevice? _bleDevice;
    private GattDeviceService? _fe95Service;
    private readonly Dictionary<string, GattCharacteristic> _chars = new();

    private MiBLESession? _miBleSession;
    private MiBLEParcelChannel? _authChannel;
    private MiBLEParcelChannel? _specCmdChannel;
    private MiBLEParcelChannel? _specNotifyChannel;

    private readonly object _authCtrlGate = new();
    private TaskCompletionSource<byte[]>? _authCtrlWaiter;
    private readonly Dictionary<ushort, TaskCompletionSource<DecodedSpecFrame>> _pendingSpecRequests = new();
    private readonly object _pendingSpecGate = new();

    private ushort _nextTid = 1;
    private byte _specVersion = 2;
    private DateTime _pollHoldUntil = DateTime.MinValue;
    private bool _userInitiatedDisconnect;
    private int _authRetryCount;
    private ulong _lastTargetAddress;
    private string _lastTargetName = "";
    private string _lastTargetMac = "";

    public CuktechBLEManager(SavedChargerProfile? boundProfile, AppLocalization l10n, Dispatcher dispatcher)
    {
        L10n = l10n;
        _dispatcher = dispatcher;
        _boundProfile = boundProfile;
        if (boundProfile is not null)
        {
            _connectedMac = boundProfile.NormalizedMac;
            _connectedDeviceName = boundProfile.Name;
            AddLog("INFO", $"Tab \"{boundProfile.Name}\"{(string.IsNullOrEmpty(boundProfile.AccountLabel) ? "" : $" ({boundProfile.AccountLabel})")} · Token {boundProfile.MaskedToken}");
        }
        else
        {
            AddLog("INFO", "Tab củ sạc mới — quét QR Mi Home hoặc thêm BLE Token để kết nối.");
        }

        _pollTimer = new DispatcherTimer(DispatcherPriority.Normal, _dispatcher)
        {
            Interval = TimeSpan.FromSeconds(2.5)
        };
        _pollTimer.Tick += async (_, _) => await OnPollTickAsync();
    }

    public SavedChargerProfile? BoundProfile
    {
        get => _boundProfile;
        private set
        {
            if (SetProperty(ref _boundProfile, value))
            {
                OnPropertyChanged(nameof(TabDisplayName));
                OnPropertyChanged(nameof(AccountBadge));
                OnPropertyChanged(nameof(HasAccountBadge));
            }
        }
    }

    public string TabDisplayName => !string.IsNullOrWhiteSpace(BoundProfile?.Name)
        ? BoundProfile!.Name
        : (!string.IsNullOrWhiteSpace(_connectedDeviceName) ? _connectedDeviceName : L10n.NewTab);

    public string AccountBadge => BoundProfile?.AccountLabel ?? "";
    public bool HasAccountBadge => !string.IsNullOrWhiteSpace(AccountBadge);

    public BLEConnectionStatus ConnectionStatus
    {
        get => _connectionStatus;
        private set
        {
            if (SetProperty(ref _connectionStatus, value))
            {
                OnPropertyChanged(nameof(IsConnected));
                OnPropertyChanged(nameof(StatusLabel));
                OnPropertyChanged(nameof(StatusColorHex));
            }
        }
    }

    public string StatusMessage
    {
        get => _statusMessage;
        private set
        {
            if (SetProperty(ref _statusMessage, value))
                OnPropertyChanged(nameof(StatusLabel));
        }
    }

    public bool IsConnected => ConnectionStatus == BLEConnectionStatus.Connected && _miBleSession is not null;

    public string StatusLabel => ConnectionStatus switch
    {
        BLEConnectionStatus.Idle => L10n.T("Chưa kết nối", "Not connected"),
        BLEConnectionStatus.Scanning => L10n.T("Đang quét BLE…", "Scanning BLE…"),
        BLEConnectionStatus.Connecting => string.IsNullOrEmpty(StatusMessage) ? L10n.T("Đang kết nối…", "Connecting…") : StatusMessage,
        BLEConnectionStatus.Authenticating => string.IsNullOrEmpty(StatusMessage) ? L10n.T("Đang xác thực MiBLE…", "Authenticating MiBLE…") : StatusMessage,
        BLEConnectionStatus.Connected => $"BLE · {TabDisplayName}",
        BLEConnectionStatus.Error => string.IsNullOrEmpty(StatusMessage) ? L10n.T("Lỗi kết nối", "Connection error") : StatusMessage,
        _ => ""
    };

    public string StatusColorHex => ConnectionStatus switch
    {
        BLEConnectionStatus.Connected => "#34D399",
        BLEConnectionStatus.Scanning or BLEConnectionStatus.Connecting or BLEConnectionStatus.Authenticating => "#FBBF24",
        BLEConnectionStatus.Error => "#F87171",
        _ => "#64748B"
    };

    public bool IsScanning { get => _isScanning; private set => SetProperty(ref _isScanning, value); }
    public bool IsRecordingSession { get => _isRecordingSession; private set => SetProperty(ref _isRecordingSession, value); }
    public ChartTimeWindow ChartWindow
    {
        get => _chartWindow;
        set
        {
            if (SetProperty(ref _chartWindow, value))
                TelemetryUpdated?.Invoke();
        }
    }

    public double TotalWatts => Math.Round(Ports.Sum(p => p.Watts), 1);
    public string TotalWattsDisplay => $"{TotalWatts:F1} W";
    public double TotalUtilizationPercent => Math.Min(100.0, (TotalWatts / 120.0) * 100.0);
    public double PrimaryVoltageV => Ports.Where(p => p.Watts > 0.1).OrderByDescending(p => p.Watts).FirstOrDefault()?.Voltage ?? 0;
    public double TotalCurrentA => Math.Round(Ports.Sum(p => p.Current), 2);
    public double TotalEnergyWh => Ports.Sum(p => p.EnergyWh);
    public double TotalEnergyMah => Ports.Sum(p => p.EnergyMah);
    public int ActivePortCount => Ports.Count(p => p.IsPluggedIn);
    public bool AnyPortEnabled => Ports.Any(p => p.IsEnabled);
    public double PeakWatts { get => _peakWatts; private set => SetProperty(ref _peakWatts, value); }
    public int SampleCount { get => _sampleCount; private set => SetProperty(ref _sampleCount, value); }
    public int UptimeSeconds { get => _uptimeSeconds; private set => SetProperty(ref _uptimeSeconds, value); }
    public string ConnectedMac { get => _connectedMac; private set => SetProperty(ref _connectedMac, value); }
    public string PrimaryVoltageDisplay => $"{PrimaryVoltageV:F2} V";
    public string TotalCurrentDisplay => $"{TotalCurrentA:F2} A";
    public string SessionEnergyDisplay => $"{TotalEnergyWh:F2} Wh";
    public string SessionMahDisplay => $"{TotalEnergyMah:F1} mAh";
    public string PeakWattsDisplay => $"{PeakWatts:F1} W / 120 W";
    public string ActivePortsDisplay => $"{ActivePortCount}/4";

    public void NotifyLocalizationChanged()
    {
        OnPropertyChanged(nameof(TabDisplayName));
        OnPropertyChanged(nameof(StatusLabel));
    }

    public void ApplyBoundProfile(SavedChargerProfile profile)
    {
        BoundProfile = profile;
        if (!string.IsNullOrWhiteSpace(profile.NormalizedMac))
            ConnectedMac = profile.NormalizedMac;
        AddLog("AUTH", $"Đã gắn hồ sơ \"{profile.Name}\" · Token {profile.MaskedToken}");
    }

    public void AddLog(string level, string message)
    {
        void Insert()
        {
            Logs.Insert(0, new BLELogEntry(DateTime.Now, level, message));
            while (Logs.Count > 160) Logs.RemoveAt(Logs.Count - 1);
        }

        if (_dispatcher.CheckAccess()) Insert();
        else _dispatcher.BeginInvoke(Insert);
    }

    public void ClearLogs() => Logs.Clear();

    // MARK: - WinRT BLE Scanning

    public void StartScanning()
    {
        StopScanning();
        DiscoveredDevices.Clear();

        try
        {
            _watcher = new BluetoothLEAdvertisementWatcher
            {
                ScanningMode = BluetoothLEScanningMode.Active
            };
            _watcher.Received += OnAdvertisementReceived;
            _watcher.Stopped += (_, _) => _dispatcher.BeginInvoke(() =>
            {
                IsScanning = false;
                if (ConnectionStatus == BLEConnectionStatus.Scanning)
                    ConnectionStatus = BLEConnectionStatus.Idle;
            });
            _watcher.Start();
            IsScanning = true;
            if (!IsConnected)
            {
                ConnectionStatus = BLEConnectionStatus.Scanning;
                StatusMessage = L10n.T("Đang quét thiết bị BLE 0xFE95…", "Scanning BLE 0xFE95…");
            }
            AddLog("BLE", "Bắt đầu quét WinRT BLE tìm CUKTECH 10 Ultra (0xFE95 / 0x660E)…");

            _scanCts = new CancellationTokenSource();
            var token = _scanCts.Token;
            _ = Task.Run(async () =>
            {
                try
                {
                    await Task.Delay(TimeSpan.FromSeconds(15), token);
                    await _dispatcher.InvokeAsync(() =>
                    {
                        if (IsScanning)
                        {
                            StopScanning();
                            AddLog("BLE", "Đã tự động dừng quét BLE sau 15 giây để tiết kiệm tài nguyên.");
                        }
                    });
                }
                catch (OperationCanceledException) { }
            });
        }
        catch (Exception ex)
        {
            ConnectionStatus = BLEConnectionStatus.Error;
            StatusMessage = $"Bluetooth lỗi: {ex.Message}";
            AddLog("WARN", $"Không thể bật quét BLE WinRT: {ex.Message}");
        }
    }

    public void StopScanning()
    {
        _scanCts?.Cancel();
        _scanCts?.Dispose();
        _scanCts = null;

        if (_watcher is not null)
        {
            try
            {
                _watcher.Received -= OnAdvertisementReceived;
                _watcher.Stop();
            }
            catch { }
            _watcher = null;
        }
        IsScanning = false;
        if (ConnectionStatus == BLEConnectionStatus.Scanning)
            ConnectionStatus = BLEConnectionStatus.Idle;
    }

    private void OnAdvertisementReceived(BluetoothLEAdvertisementWatcher sender, BluetoothLEAdvertisementReceivedEventArgs args)
    {
        MiBeaconAdvertisement? beacon = null;
        foreach (var section in args.Advertisement.DataSections)
        {
            if (section.DataType == 0x16)
            {
                CryptographicBuffer.CopyToByteArray(section.Data, out var raw);
                if (raw.Length >= 7 && raw[0] == 0x95 && raw[1] == 0xFE)
                {
                    beacon = MiBeaconAdvertisement.Parse(raw.AsSpan(2));
                    break;
                }
            }
        }

        string localName = (args.Advertisement.LocalName ?? "").Trim();
        bool hasFe95Uuid = args.Advertisement.ServiceUuids.Contains(MiBLEConstants.ServiceFe95Guid);
        bool isCuktech = (beacon?.IsCuktech10Ultra == true)
                         || localName.Contains("CUKTECH", StringComparison.OrdinalIgnoreCase)
                         || localName.Contains("AD1204", StringComparison.OrdinalIgnoreCase);

        if (!isCuktech && beacon is null && !hasFe95Uuid)
            return;

        string addrMac = SavedChargerProfile.UInt64ToMac(args.BluetoothAddress);
        string displayMac = !string.IsNullOrWhiteSpace(beacon?.MacAddress) ? beacon!.MacAddress! : addrMac;
        string displayName = !string.IsNullOrWhiteSpace(localName)
            ? localName
            : (isCuktech ? "CUKTECH 10 Ultra (AD1204U)" : $"MiBLE Device ({displayMac})");
        string? pidHex = beacon is not null ? $"0x{beacon.ProductId:X4}" : (hasFe95Uuid ? "0xFE95" : null);

        _dispatcher.BeginInvoke(() =>
        {
            var matchedProfile = FleetProfileMatcher?.Invoke(displayMac);
            var existing = DiscoveredDevices.FirstOrDefault(d => d.BluetoothAddress == args.BluetoothAddress);
            if (existing is not null)
            {
                existing.Rssi = args.RawSignalStrengthInDBm;
                existing.LastSeen = DateTime.Now;
                if (!string.IsNullOrWhiteSpace(beacon?.MacAddress)) existing.AdvertisedMac = beacon.MacAddress;
                if (isCuktech) existing.IsCuktechCandidate = true;
                if (matchedProfile is not null) existing.MatchedProfileName = matchedProfile.Name;
            }
            else
            {
                var dev = new DiscoveredBLEDevice
                {
                    BluetoothAddress = args.BluetoothAddress,
                    Name = displayName,
                    Rssi = args.RawSignalStrengthInDBm,
                    IsCuktechCandidate = isCuktech,
                    ProductIdHex = pidHex,
                    AdvertisedMac = displayMac,
                    MatchedProfileName = matchedProfile?.Name,
                    LastSeen = DateTime.Now
                };
                if (isCuktech) DiscoveredDevices.Insert(0, dev);
                else DiscoveredDevices.Add(dev);

                if (isCuktech)
                    AddLog("BLE", $"Phát hiện CUKTECH 10 Ultra · MAC={displayMac} · RSSI={args.RawSignalStrengthInDBm} dBm");
            }
        });
    }

    // MARK: - Connect / Auto-Reconnect / Disconnect

    public Task ConnectToBoundProfileAsync()
    {
        if (BoundProfile is null)
        {
            AddLog("WARN", "Tab này chưa gắn hồ sơ củ sạc nào.");
            return Task.CompletedTask;
        }
        ulong addr = BoundProfile.BluetoothAddress != 0
            ? BoundProfile.BluetoothAddress
            : SavedChargerProfile.MacToUInt64(BoundProfile.NormalizedMac);

        if (addr == 0)
        {
            AddLog("BLE", "Chưa có địa chỉ MAC Bluetooth — bắt đầu quét thiết bị…");
            StartScanning();
            return Task.CompletedTask;
        }
        return ConnectByAddressAsync(addr, BoundProfile.Name, BoundProfile.NormalizedMac, BoundProfile);
    }

    public Task ConnectToDeviceAsync(DiscoveredBLEDevice device, SavedChargerProfile? profileOverride = null)
        => ConnectByAddressAsync(device.BluetoothAddress, device.Name, device.MacAddress, profileOverride ?? BoundProfile);

    public async Task ConnectByAddressAsync(ulong bluetoothAddress, string deviceName, string mac, SavedChargerProfile? profileOverride = null)
    {
        StopScanning();
        await DisconnectInternalAsync(userInitiated: false);

        if (profileOverride is not null)
            BoundProfile = profileOverride;

        var tokenHex = BoundProfile?.TokenHex ?? "";
        var tokenBytes = MiBLESession.ParseHexToken(tokenHex);
        if (tokenBytes is null)
        {
            // Try matching profile across fleet by MAC
            var matched = FleetProfileMatcher?.Invoke(mac);
            if (matched is not null && MiBLESession.ParseHexToken(matched.TokenHex) is { } matchedToken)
            {
                BoundProfile = matched;
                tokenBytes = matchedToken;
            }
            else
            {
                ConnectionStatus = BLEConnectionStatus.Error;
                StatusMessage = L10n.T("Thiếu BLE Token 12 bytes", "Missing 12-byte BLE Token");
                AddLog("WARN", "Chưa có BLE Token hợp lệ cho thiết bị này. Hãy quét QR Mi Home hoặc nhập Token thủ công.");
                return;
            }
        }

        _userInitiatedDisconnect = false;
        _lastTargetAddress = bluetoothAddress;
        _lastTargetName = string.IsNullOrWhiteSpace(BoundProfile?.Name) ? deviceName : BoundProfile!.Name;
        _lastTargetMac = SavedChargerProfile.NormalizeMac(string.IsNullOrWhiteSpace(mac) ? SavedChargerProfile.UInt64ToMac(bluetoothAddress) : mac);
        ConnectedMac = _lastTargetMac;
        _connectedDeviceName = _lastTargetName;

        _bleCts = new CancellationTokenSource();
        var ct = _bleCts.Token;

        ConnectionStatus = BLEConnectionStatus.Connecting;
        StatusMessage = L10n.T($"Đang kết nối {_lastTargetName}…", $"Connecting {_lastTargetName}…");
        AddLog("BLE", $"Đang kết nối WinRT GATT tới {_lastTargetName} [{_lastTargetMac}]…");

        try
        {
            var device = await BluetoothLEDevice.FromBluetoothAddressAsync(bluetoothAddress).AsTask(ct);
            if (device is null)
                throw new IOException("Windows không tìm thấy thiết bị BLE này (hãy bật nguồn củ sạc và đưa lại gần).");

            _bleDevice = device;
            _bleDevice.ConnectionStatusChanged += OnDeviceConnectionStatusChanged;

            var svcResult = await device.GetGattServicesForUuidAsync(MiBLEConstants.ServiceFe95Guid, BluetoothCacheMode.Uncached).AsTask(ct);
            if (svcResult.Status != GattCommunicationStatus.Success || svcResult.Services.Count == 0)
                throw new IOException($"Không tìm thấy dịch vụ MiBLE 0xFE95 (status={svcResult.Status}). Đảm bảo Mi Home trên điện thoại đã đóng.");

            _fe95Service = svcResult.Services[0];
            var charsResult = await _fe95Service.GetCharacteristicsAsync(BluetoothCacheMode.Uncached).AsTask(ct);
            if (charsResult.Status != GattCommunicationStatus.Success)
                throw new IOException($"Không đọc được GATT characteristics (status={charsResult.Status}).");

            _chars.Clear();
            foreach (var ch in charsResult.Characteristics)
            {
                _chars[MiBLEConstants.NormalizeUuid(ch.Uuid)] = ch;
            }

            if (!_chars.TryGetValue(MiBLEConstants.CharAuthCtrlUuid, out var chAuthCtrl)
                || !_chars.TryGetValue(MiBLEConstants.CharAuthDataUuid, out var chAuthData)
                || !_chars.TryGetValue(MiBLEConstants.CharSpecCmdUuid, out var chSpecCmd)
                || !_chars.TryGetValue(MiBLEConstants.CharSpecNotifyUuid, out var chSpecNtf))
            {
                throw new IOException("Thiếu characteristics 0010/0019/001A/001B trong dịch vụ 0xFE95.");
            }

            _authChannel = new MiBLEParcelChannel("0019", data => WriteGattAsync(MiBLEConstants.CharAuthDataUuid, data, ct));
            _specCmdChannel = new MiBLEParcelChannel("001A", data => WriteGattAsync(MiBLEConstants.CharSpecCmdUuid, data, ct), HandleSpecParcel);
            _specNotifyChannel = new MiBLEParcelChannel("001B", data => WriteGattAsync(MiBLEConstants.CharSpecNotifyUuid, data, ct), HandleSpecParcel);

            ConnectionStatus = BLEConnectionStatus.Authenticating;
            StatusMessage = L10n.T($"Đang xác thực MiBLE ({_lastTargetName})…", $"Authenticating MiBLE ({_lastTargetName})…");

            // Step 1: Subscribe 0019 & 0010 notifications with confirmed CCCD
            AddLog("BLE", "Đang bật Notify cho 0019 & 0010…");
            await EnableNotifyAsync(chAuthData, ct);
            await EnableNotifyAsync(chAuthCtrl, ct);
            await Task.Delay(120, ct);

            // Step 2: Login start (24000000 -> 0010) + AppRand (0x0B -> 0019)
            AddLog("AUTH", "Bước 1/4: Gửi Login Start (24000000) tới 0010 & AppRand (0x0B) qua 0019…");
            await WriteGattAsync(MiBLEConstants.CharAuthCtrlUuid, MiBLEConstants.AuthCmdLoginStart, ct);
            await Task.Delay(120, ct);

            var appRand = MiBLESession.GenerateAppRand();
            await _authChannel.SendAsync(MiBLEConstants.ParcelTypeAppRand, appRand, TimeSpan.FromSeconds(5), ct);

            // Step 3: Receive DevRand (0x0D) and DevConfirm (0x0C)
            byte[]? devRand = null;
            byte[]? devConfirm = null;
            while (devRand is null || devConfirm is null)
            {
                var parcel = await _authChannel.ReceiveAsync(null, TimeSpan.FromSeconds(8), ct);
                if (parcel.DataType == MiBLEConstants.ParcelTypeDevRand) devRand = parcel.Payload;
                else if (parcel.DataType == MiBLEConstants.ParcelTypeDevConfirm) devConfirm = parcel.Payload;
            }

            // Step 4: HKDF-SHA256 + Verify DevConfirm HMAC
            AddLog("AUTH", "Bước 2/4: Dẫn xuất khóa HKDF-SHA256 & xác minh HMAC DevConfirm…");
            var session = new MiBLESession();
            var keys = session.DeriveKeys(tokenBytes, appRand, devRand);
            if (!MiBLESession.VerifyDevConfirm(keys.DevKey, devRand, appRand, devConfirm))
                throw new UnauthorizedAccessException("Sai BLE Token! HMAC DevConfirm không khớp với củ sạc này.");

            // Step 5: Send AppConfirm (0x0A) & wait 0x21 on 0010
            AddLog("AUTH", "Bước 3/4: HMAC hợp lệ! Gửi AppConfirm (0x0A) & chờ phản hồi 0x21…");
            var appConfirm = MiBLESession.ComputeAppConfirm(keys.AppKey, appRand, devRand);
            await _authChannel.SendAsync(MiBLEConstants.ParcelTypeAppConfirm, appConfirm, TimeSpan.FromSeconds(5), ct);

            var authRsp = await WaitForAuthCtrlResultAsync(TimeSpan.FromSeconds(6), ct);
            if (authRsp.Length == 0 || authRsp[0] != MiBLEConstants.AuthRspLoginOkPrefix)
                throw new IOException($"Củ sạc từ chối đăng nhập trên 0010: {Convert.ToHexString(authRsp)}");

            _miBleSession = session;
            _authRetryCount = 0;
            AddLog("AUTH", "Bước 4/4: StandardAuth thành công! Bật kênh mã hóa AES-128-CCM (001A/001B)…");

            // Step 6: Subscribe 001A & 001B
            await EnableNotifyAsync(chSpecCmd, ct);
            await EnableNotifyAsync(chSpecNtf, ct);

            if (_chars.TryGetValue(MiBLEConstants.CharFirmwareUuid, out var chFw))
            {
                try
                {
                    var fwRes = await chFw.ReadValueAsync(BluetoothCacheMode.Uncached).AsTask(ct);
                    if (fwRes.Status == GattCommunicationStatus.Success)
                    {
                        CryptographicBuffer.CopyToByteArray(fwRes.Value, out var fwBytes);
                        var fwStr = Encoding.UTF8.GetString(fwBytes).Trim('\0', ' ', '\r', '\n');
                        if (!string.IsNullOrEmpty(fwStr)) Settings.FirmwareVersion = fwStr;
                    }
                }
                catch { }
            }
            await Task.Delay(120, ct);

            // Step 7: MIoT-BLE Spec protocol_exchange (0xF0)
            var exTid = AllocateTid();
            var exFrame = MIoTSpecCodec.EncodeProtocolExchange(exTid, 2);
            try
            {
                var exRsp = await SendSpecRequestAsync(exFrame, exTid, ct);
                if (exRsp.Version >= 2) _specVersion = exRsp.Version;
            }
            catch { }

            AddLog("MIOT", $"Đã thiết lập MIoT-BLE Spec v{_specVersion}. Đang đồng bộ thông số phần cứng…");

            // Update profile metadata
            if (BoundProfile is not null)
            {
                BoundProfile.BluetoothAddress = bluetoothAddress;
                if (!string.IsNullOrWhiteSpace(_lastTargetMac)) BoundProfile.Mac = _lastTargetMac;
                BoundProfile.LastConnectedAt = DateTime.Now;
                ProfileUpdated?.Invoke(BoundProfile);
            }

            ResetTelemetryCounters();
            ConnectionStatus = BLEConnectionStatus.Connected;
            StatusMessage = $"BLE · {_lastTargetName}";

            // Step 8: Enter foreground (2.14 = 2) + full initial refresh + start polling
            try { await SetPropertiesAsync(new[] { PropertyWriteReq.UInt8(MiBLEConstants.SiidCharger, MiBLEConstants.PiidEnter, 2) }, ct); } catch { }
            await RefreshAllFromHardwareAsync(ct);
            _pollTimer.Start();
        }
        catch (OperationCanceledException)
        {
            return;
        }
        catch (Exception ex)
        {
            AddLog("WARN", $"Lỗi kết nối / xác thực: {ex.Message}");
            await CleanupGattAsync();

            bool isWrongToken = ex is UnauthorizedAccessException;
            if (!isWrongToken && !_userInitiatedDisconnect && _authRetryCount < 2 && _lastTargetAddress != 0)
            {
                _authRetryCount++;
                int attempt = _authRetryCount;
                ConnectionStatus = BLEConnectionStatus.Authenticating;
                StatusMessage = L10n.T($"{_lastTargetName} (thử lại {attempt}/2)…", $"{_lastTargetName} (retry {attempt}/2)…");
                AddLog("BLE", $"Reset phiên BLE cũ — tự động thử lại lần {attempt}/2 sau 1 giây…");
                _ = Task.Run(async () =>
                {
                    await Task.Delay(1000);
                    await _dispatcher.InvokeAsync(async () =>
                    {
                        if (!_userInitiatedDisconnect)
                            await ConnectByAddressAsync(_lastTargetAddress, _lastTargetName, _lastTargetMac, BoundProfile);
                    });
                });
            }
            else
            {
                ConnectionStatus = BLEConnectionStatus.Error;
                StatusMessage = ex.Message;
            }
        }
    }

    public Task DisconnectAsync() => DisconnectInternalAsync(userInitiated: true);

    private async Task DisconnectInternalAsync(bool userInitiated)
    {
        _userInitiatedDisconnect = userInitiated;
        _pollTimer.Stop();
        _bleCts?.Cancel();
        _bleCts?.Dispose();
        _bleCts = null;

        await CleanupGattAsync();
        if (userInitiated)
        {
            ConnectionStatus = BLEConnectionStatus.Idle;
            StatusMessage = "";
            AddLog("BLE", "Đã ngắt kết nối BLE.");
        }
    }

    private async Task CleanupGattAsync()
    {
        _miBleSession = null;
        _authChannel?.Reset();
        _specCmdChannel?.Reset();
        _specNotifyChannel?.Reset();

        lock (_authCtrlGate)
        {
            _authCtrlWaiter?.TrySetCanceled();
            _authCtrlWaiter = null;
        }
        lock (_pendingSpecGate)
        {
            foreach (var kv in _pendingSpecRequests.Values) kv.TrySetCanceled();
            _pendingSpecRequests.Clear();
        }

        foreach (var ch in _chars.Values)
        {
            try { ch.ValueChanged -= OnCharacteristicValueChanged; } catch { }
        }
        _chars.Clear();

        try { _fe95Service?.Dispose(); } catch { }
        _fe95Service = null;

        if (_bleDevice is not null)
        {
            try { _bleDevice.ConnectionStatusChanged -= OnDeviceConnectionStatusChanged; } catch { }
            try { _bleDevice.Dispose(); } catch { }
            _bleDevice = null;
        }
        await Task.CompletedTask;
    }

    private void OnDeviceConnectionStatusChanged(BluetoothLEDevice sender, object args)
    {
        if (sender.ConnectionStatus == BluetoothConnectionStatus.Disconnected && !_userInitiatedDisconnect)
        {
            _dispatcher.BeginInvoke(async () =>
            {
                if (_bleDevice != sender) return;
                AddLog("WARN", "Kết nối BLE bị ngắt từ phía củ sạc.");
                _pollTimer.Stop();
                await CleanupGattAsync();
                ConnectionStatus = BLEConnectionStatus.Idle;
                StatusMessage = L10n.T("Mất kết nối BLE", "BLE disconnected");
            });
        }
    }

    private async Task EnableNotifyAsync(GattCharacteristic ch, CancellationToken ct)
    {
        ch.ValueChanged -= OnCharacteristicValueChanged;
        ch.ValueChanged += OnCharacteristicValueChanged;
        var status = await ch.WriteClientCharacteristicConfigurationDescriptorAsync(
            GattClientCharacteristicConfigurationDescriptorValue.Notify).AsTask(ct);
        if (status != GattCommunicationStatus.Success)
            throw new IOException($"Không bật được Notify cho {MiBLEConstants.NormalizeUuid(ch.Uuid)} (status={status}).");
    }

    private async Task WriteGattAsync(string shortUuid, byte[] data, CancellationToken ct)
    {
        if (!_chars.TryGetValue(MiBLEConstants.NormalizeUuid(shortUuid), out var ch)) return;
        var buf = CryptographicBuffer.CreateFromByteArray(data);
        var opt = ch.CharacteristicProperties.HasFlag(GattCharacteristicProperties.WriteWithoutResponse)
            ? GattWriteOption.WriteWithoutResponse
            : GattWriteOption.WriteWithResponse;
        await ch.WriteValueAsync(buf, opt).AsTask(ct);
    }

    private void OnCharacteristicValueChanged(GattCharacteristic sender, GattValueChangedEventArgs args)
    {
        CryptographicBuffer.CopyToByteArray(args.CharacteristicValue, out var data);
        var key = MiBLEConstants.NormalizeUuid(sender.Uuid);

        if (key == MiBLEConstants.CharAuthCtrlUuid)
        {
            TaskCompletionSource<byte[]>? waiter;
            lock (_authCtrlGate)
            {
                waiter = _authCtrlWaiter;
                _authCtrlWaiter = null;
            }
            waiter?.TrySetResult(data);
        }
        else if (key == MiBLEConstants.CharAuthDataUuid)
        {
            _authChannel?.HandleNotification(data);
        }
        else if (key == MiBLEConstants.CharSpecCmdUuid)
        {
            _specCmdChannel?.HandleNotification(data);
        }
        else if (key == MiBLEConstants.CharSpecNotifyUuid)
        {
            _specNotifyChannel?.HandleNotification(data);
        }
    }

    private async Task<byte[]> WaitForAuthCtrlResultAsync(TimeSpan timeout, CancellationToken ct)
    {
        var tcs = new TaskCompletionSource<byte[]>(TaskCreationOptions.RunContinuationsAsynchronously);
        lock (_authCtrlGate)
        {
            _authCtrlWaiter?.TrySetCanceled();
            _authCtrlWaiter = tcs;
        }
        using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        cts.CancelAfter(timeout);
        using var reg = cts.Token.Register(() =>
        {
            lock (_authCtrlGate) { if (_authCtrlWaiter == tcs) _authCtrlWaiter = null; }
            if (ct.IsCancellationRequested) tcs.TrySetCanceled(ct);
            else tcs.TrySetException(new TimeoutException($"Hết thời gian chờ phản hồi 0010 ({timeout.TotalSeconds:F0}s)."));
        });
        return await tcs.Task.ConfigureAwait(false);
    }

    // MARK: - MIoT Spec Request / Response

    private ushort AllocateTid()
    {
        ushort tid = _nextTid;
        _nextTid = (ushort)((_nextTid % 0xFFFE) + 1);
        return tid;
    }

    private async Task<DecodedSpecFrame> SendSpecRequestAsync(byte[] frameBytes, ushort tid, CancellationToken ct)
    {
        await _specLock.WaitAsync(ct).ConfigureAwait(false);
        try
        {
            if (_miBleSession is null || _specCmdChannel is null)
                throw new InvalidOperationException("Chưa kết nối phiên mã hóa.");

            var encrypted = _miBleSession.EncryptToDevice(frameBytes);
            var tcs = new TaskCompletionSource<DecodedSpecFrame>(TaskCreationOptions.RunContinuationsAsynchronously);
            lock (_pendingSpecGate) { _pendingSpecRequests[tid] = tcs; }

            using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            cts.CancelAfter(TimeSpan.FromSeconds(8));
            using var reg = cts.Token.Register(() =>
            {
                lock (_pendingSpecGate) { _pendingSpecRequests.Remove(tid); }
                if (ct.IsCancellationRequested) tcs.TrySetCanceled(ct);
                else tcs.TrySetException(new TimeoutException($"Hết thời gian chờ phản hồi MIoT (tid={tid})."));
            });

            await _specCmdChannel.SendAsync(MiBLEConstants.ParcelTypeSpec, encrypted, TimeSpan.FromSeconds(5), ct).ConfigureAwait(false);
            return await tcs.Task.ConfigureAwait(false);
        }
        finally
        {
            _specLock.Release();
        }
    }

    private void HandleSpecParcel(ReceivedParcel parcel)
    {
        if (_miBleSession is null) return;
        try
        {
            var plain = _miBleSession.DecryptFromDevice(parcel.Payload);
            var frame = MIoTSpecCodec.DecodeFrame(plain);
            if (frame is null) return;

            if (frame.Opcode == SpecOpcode.PropertiesChanged)
            {
                _dispatcher.BeginInvoke(() =>
                {
                    ApplyHardwarePropertiesBatch(frame.Properties);
                    AppendHistoryPoint();
                });
                return;
            }

            TaskCompletionSource<DecodedSpecFrame>? matched = null;
            lock (_pendingSpecGate)
            {
                if (_pendingSpecRequests.TryGetValue(frame.Tid, out var exact))
                {
                    _pendingSpecRequests.Remove(frame.Tid);
                    matched = exact;
                }
                else if (frame.Opcode == SpecOpcode.ProtocolExchange && _pendingSpecRequests.Count > 0)
                {
                    var firstKey = _pendingSpecRequests.Keys.First();
                    matched = _pendingSpecRequests[firstKey];
                    _pendingSpecRequests.Remove(firstKey);
                }
            }
            matched?.TrySetResult(frame);
        }
        catch (Exception ex)
        {
            AddLog("WARN", $"Giải mã MIoT AES-CCM lỗi: {ex.Message}");
        }
    }

    private async Task GetPropertiesAsync(IReadOnlyList<PropertyReadReq> reqs, CancellationToken ct)
    {
        var collected = new List<DecodedPropertyValue>();
        for (int start = 0; start < reqs.Count; start += 6)
        {
            var chunk = reqs.Skip(start).Take(6).ToList();
            var tid = AllocateTid();
            var frame = MIoTSpecCodec.EncodeGetProperties(tid, chunk, _specVersion);
            var rsp = await SendSpecRequestAsync(frame, tid, ct).ConfigureAwait(false);
            collected.AddRange(rsp.Properties);
        }
        if (collected.Count > 0)
        {
            await _dispatcher.InvokeAsync(() => ApplyHardwarePropertiesBatch(collected));
        }
    }

    private async Task<DecodedSpecFrame> SetPropertiesAsync(IReadOnlyList<PropertyWriteReq> reqs, CancellationToken ct)
    {
        var tid = AllocateTid();
        var frame = MIoTSpecCodec.EncodeSetProperties(tid, reqs, _specVersion);
        return await SendSpecRequestAsync(frame, tid, ct).ConfigureAwait(false);
    }

    private async Task<DecodedSpecFrame> SendActionAsync(byte siid, byte aiid, CancellationToken ct)
    {
        var tid = AllocateTid();
        var frame = MIoTSpecCodec.EncodeAction(tid, siid, aiid, _specVersion);
        return await SendSpecRequestAsync(frame, tid, ct).ConfigureAwait(false);
    }

    public async Task RefreshAllFromHardwareAsync(CancellationToken ct = default)
    {
        if (!IsConnected && _miBleSession is null) return;
        await GetPropertiesAsync(new PropertyReadReq[]
        {
            new(MiBLEConstants.SiidDeviceInfo, MiBLEConstants.PiidManufacturer),
            new(MiBLEConstants.SiidDeviceInfo, MiBLEConstants.PiidModel),
            new(MiBLEConstants.SiidDeviceInfo, MiBLEConstants.PiidSerialNumber),
            new(MiBLEConstants.SiidDeviceInfo, MiBLEConstants.PiidFirmwareRevision)
        }, ct);

        await GetPropertiesAsync(new PropertyReadReq[]
        {
            new(MiBLEConstants.SiidCharger, MiBLEConstants.PiidPortInfoC1),
            new(MiBLEConstants.SiidCharger, MiBLEConstants.PiidPortInfoC2),
            new(MiBLEConstants.SiidCharger, MiBLEConstants.PiidPortInfoC3),
            new(MiBLEConstants.SiidCharger, MiBLEConstants.PiidPortInfoA),
            new(MiBLEConstants.SiidCharger, MiBLEConstants.PiidC1C2Protocol),
            new(MiBLEConstants.SiidCharger, MiBLEConstants.PiidC3AProtocol)
        }, ct);

        await GetPropertiesAsync(new PropertyReadReq[]
        {
            new(MiBLEConstants.SiidCharger, MiBLEConstants.PiidSceneMode),
            new(MiBLEConstants.SiidCharger, MiBLEConstants.PiidScreenSaveTime),
            new(MiBLEConstants.SiidCharger, MiBLEConstants.PiidDelayDownSetting),
            new(MiBLEConstants.SiidCharger, MiBLEConstants.PiidDelayTimeC1),
            new(MiBLEConstants.SiidCharger, MiBLEConstants.PiidDelayTimeC2),
            new(MiBLEConstants.SiidCharger, MiBLEConstants.PiidDelayTimeC3),
            new(MiBLEConstants.SiidCharger, MiBLEConstants.PiidDelayTimeA),
            new(MiBLEConstants.SiidCharger, MiBLEConstants.PiidScreenLanguage),
            new(MiBLEConstants.SiidCharger, MiBLEConstants.PiidUsbAAlwaysOn),
            new(MiBLEConstants.SiidCharger, MiBLEConstants.PiidPortCtrl),
            new(MiBLEConstants.SiidCharger, MiBLEConstants.PiidScreenOffWhileIdle),
            new(MiBLEConstants.SiidCharger, MiBLEConstants.PiidScreenDirectionLock),
            new(MiBLEConstants.SiidCharger, MiBLEConstants.PiidProtocolCtlExtend)
        }, ct);

        await _dispatcher.InvokeAsync(AppendHistoryPoint);
    }

    private async Task OnPollTickAsync()
    {
        if (!IsConnected) return;
        UptimeSeconds += 2;
        foreach (var p in Ports)
        {
            if (p.Watts > 0.01)
            {
                p.EnergyWh += p.Watts * (2.5 / 3600.0);
                p.EnergyMah += (p.Current * 1000.0) * (2.5 / 3600.0);
            }
        }
        NotifyTotalsChanged();

        if (DateTime.Now < _pollHoldUntil || _specLock.CurrentCount == 0) return;

        try
        {
            var ct = _bleCts?.Token ?? CancellationToken.None;
            await GetPropertiesAsync(new PropertyReadReq[]
            {
                new(MiBLEConstants.SiidCharger, MiBLEConstants.PiidPortInfoC1),
                new(MiBLEConstants.SiidCharger, MiBLEConstants.PiidPortInfoC2),
                new(MiBLEConstants.SiidCharger, MiBLEConstants.PiidPortInfoC3),
                new(MiBLEConstants.SiidCharger, MiBLEConstants.PiidPortInfoA),
                new(MiBLEConstants.SiidCharger, MiBLEConstants.PiidC1C2Protocol),
                new(MiBLEConstants.SiidCharger, MiBLEConstants.PiidC3AProtocol)
            }, ct);
            AppendHistoryPoint();
        }
        catch { }
    }

    private void ApplyHardwarePropertiesBatch(List<DecodedPropertyValue> props)
    {
        foreach (var prop in props)
        {
            if (prop.Code != 0 || prop.Value is null) continue;

            if (prop.Siid == MiBLEConstants.SiidDeviceInfo)
            {
                var s = prop.Value.AsString;
                if (string.IsNullOrEmpty(s)) continue;
                switch (prop.Piid)
                {
                    case MiBLEConstants.PiidManufacturer: Settings.Manufacturer = s; break;
                    case MiBLEConstants.PiidModel: Settings.HardwareModel = s; break;
                    case MiBLEConstants.PiidSerialNumber: Settings.SerialNumber = s; break;
                    case MiBLEConstants.PiidFirmwareRevision: Settings.FirmwareVersion = s; break;
                }
                continue;
            }

            if (prop.Siid != MiBLEConstants.SiidCharger) continue;

            switch (prop.Piid)
            {
                case >= MiBLEConstants.PiidPortInfoC1 and <= MiBLEConstants.PiidPortInfoA:
                    if (prop.Value.AsUInt64 is { } rawPort)
                    {
                        int idx = prop.Piid - 1;
                        var port = Ports[idx];
                        var d = CuktechBitfieldCodec.DecodePortInfo((uint)rawPort, port.Id);
                        port.Voltage = d.V;
                        port.Current = d.A;
                        port.Watts = d.W;
                        port.IsPluggedIn = d.Status == 1 || d.Status == 0x11 || d.W > 0;
                        port.SharedC3A = d.SharedC3A;
                        port.DeviceLabel = port.IsPluggedIn ? $"{d.V:F1}V · {d.A:F1}A" : L10n.T("Chờ tải", "Idle");
                        if (!port.IsPluggedIn) port.ActiveProtocol = "NONE";
                    }
                    break;

                case MiBLEConstants.PiidC1C2Protocol:
                    if (prop.Value.AsUInt64 is { } rawC12)
                    {
                        var (c1, c2) = CuktechBitfieldCodec.DecodeDualProtocol((uint)rawC12);
                        Ports[0].ActiveProtocol = c1.Proto;
                        Ports[0].NegotiatedMaxWatts = c1.MaxW;
                        Ports[1].ActiveProtocol = c2.Proto;
                        Ports[1].NegotiatedMaxWatts = c2.MaxW;
                    }
                    break;

                case MiBLEConstants.PiidC3AProtocol:
                    if (prop.Value.AsUInt64 is { } rawC3A)
                    {
                        var (c3, a) = CuktechBitfieldCodec.DecodeDualProtocol((uint)rawC3A);
                        Ports[2].ActiveProtocol = c3.Proto;
                        Ports[2].NegotiatedMaxWatts = c3.MaxW;
                        Ports[3].ActiveProtocol = a.Proto;
                        Ports[3].NegotiatedMaxWatts = a.MaxW;
                    }
                    break;

                case MiBLEConstants.PiidSceneMode:
                    if (prop.Value.AsUInt64 is { } rawScene && Enum.IsDefined(typeof(SceneMode), (byte)rawScene))
                        Settings.SceneMode = (SceneMode)(byte)rawScene;
                    break;

                case MiBLEConstants.PiidScreenSaveTime:
                    if (prop.Value.AsUInt64 is { } rawTimeout && Enum.IsDefined(typeof(ScreenTimeoutOption), (byte)rawTimeout))
                        Settings.ScreenTimeout = (ScreenTimeoutOption)(byte)rawTimeout;
                    break;

                case MiBLEConstants.PiidScreenLanguage:
                    if (prop.Value.AsUInt64 is { } rawLang && Enum.IsDefined(typeof(ScreenLanguageOption), (byte)rawLang))
                        Settings.ScreenLanguage = (ScreenLanguageOption)(byte)rawLang;
                    break;

                case MiBLEConstants.PiidUsbAAlwaysOn:
                    if (prop.Value.AsBool is { } b) Settings.UsbAAlwaysOn = b;
                    break;

                case MiBLEConstants.PiidPortCtrl:
                    if (prop.Value.AsUInt64 is { } rawMask)
                    {
                        byte m = (byte)rawMask;
                        Ports[0].IsEnabled = (m & 0x01) != 0;
                        Ports[1].IsEnabled = (m & 0x02) != 0;
                        Ports[2].IsEnabled = (m & 0x04) != 0;
                        Ports[3].IsEnabled = (m & 0x08) != 0;
                    }
                    break;

                case MiBLEConstants.PiidDelayDownSetting:
                    if (prop.Value.AsUInt64 is { } rawDelayMask)
                    {
                        byte m = (byte)rawDelayMask;
                        Ports[0].DelayEnabled = (m & 0x01) != 0;
                        Ports[1].DelayEnabled = (m & 0x02) != 0;
                        Ports[2].DelayEnabled = (m & 0x04) != 0;
                        Ports[3].DelayEnabled = (m & 0x08) != 0;
                    }
                    break;

                case >= MiBLEConstants.PiidDelayTimeC1 and <= MiBLEConstants.PiidDelayTimeA:
                    if (prop.Value.AsUInt64 is { } rawMins)
                    {
                        int idx = prop.Piid - MiBLEConstants.PiidDelayTimeC1;
                        Ports[idx].TimerMinutes = (int)rawMins;
                        if (rawMins > 0) Ports[idx].DelayEnabled = true;
                    }
                    break;

                case MiBLEConstants.PiidScreenOffWhileIdle:
                    if (prop.Value.AsBool is { } idleOff) Settings.ScreenOffWhileIdle = idleOff;
                    break;

                case MiBLEConstants.PiidScreenDirectionLock:
                    if (prop.Value.AsBool is { } dirLock) Settings.ScreenDirectionLock = dirLock;
                    break;

                case MiBLEConstants.PiidProtocolCtlExtend:
                    if (prop.Value.AsUInt64 is { } rawExt)
                        CuktechBitfieldCodec.ApplyProtocolCtlExtend((uint)rawExt, Settings.ProtocolSwitches);
                    break;
            }
        }
        NotifyTotalsChanged();
    }

    private void NotifyTotalsChanged()
    {
        OnPropertyChanged(nameof(TotalWatts));
        OnPropertyChanged(nameof(TotalWattsDisplay));
        OnPropertyChanged(nameof(TotalUtilizationPercent));
        OnPropertyChanged(nameof(PrimaryVoltageV));
        OnPropertyChanged(nameof(PrimaryVoltageDisplay));
        OnPropertyChanged(nameof(TotalCurrentA));
        OnPropertyChanged(nameof(TotalCurrentDisplay));
        OnPropertyChanged(nameof(TotalEnergyWh));
        OnPropertyChanged(nameof(TotalEnergyMah));
        OnPropertyChanged(nameof(SessionEnergyDisplay));
        OnPropertyChanged(nameof(SessionMahDisplay));
        OnPropertyChanged(nameof(ActivePortCount));
        OnPropertyChanged(nameof(ActivePortsDisplay));
        OnPropertyChanged(nameof(AnyPortEnabled));
        OnPropertyChanged(nameof(PeakWattsDisplay));
    }

    private void ResetTelemetryCounters()
    {
        History.Clear();
        UptimeSeconds = 0;
        PeakWatts = 0;
        SampleCount = 0;
        foreach (var p in Ports)
        {
            p.Watts = 0; p.Voltage = 0; p.Current = 0;
            p.EnergyWh = 0; p.EnergyMah = 0;
            p.ActiveProtocol = "NONE"; p.IsPluggedIn = false;
        }
        NotifyTotalsChanged();
        TelemetryUpdated?.Invoke();
    }

    private void AppendHistoryPoint()
    {
        var w = TotalWatts;
        if (w > PeakWatts) { PeakWatts = w; OnPropertyChanged(nameof(PeakWattsDisplay)); }
        SampleCount++;
        var sample = new PowerSample(
            DateTime.Now, w, PrimaryVoltageV, TotalCurrentA,
            Ports[0].Watts, Ports[1].Watts, Ports[2].Watts, Ports[3].Watts);
        History.Add(sample);
        if (History.Count > 1800) History.RemoveRange(0, History.Count - 1800);
        if (IsRecordingSession) RecordedSamples.Add(sample);
        TelemetryUpdated?.Invoke();
    }

    public List<PowerSample> GetFilteredHistory()
    {
        if (History.Count == 0) return new List<PowerSample>();
        if (ChartWindow == ChartTimeWindow.All) return History.ToList();
        var cutoff = DateTime.Now - (ChartWindow == ChartTimeWindow.OneMinute ? TimeSpan.FromMinutes(1) : TimeSpan.FromMinutes(5));
        return History.Where(s => s.Timestamp >= cutoff).ToList();
    }

    // MARK: - High-Level Controls

    public void ToggleRecordingSession()
    {
        if (IsRecordingSession)
        {
            IsRecordingSession = false;
            AddLog("INFO", $"Đã dừng ghi phiên đo ({RecordedSamples.Count} mẫu).");
        }
        else
        {
            RecordedSamples.Clear();
            ResetSessionEnergy();
            IsRecordingSession = true;
            AddLog("INFO", "Bắt đầu ghi phiên đo công suất / dung lượng thực tế…");
        }
    }

    public void ResetSessionEnergy()
    {
        foreach (var p in Ports) { p.EnergyWh = 0; p.EnergyMah = 0; }
        PeakWatts = TotalWatts;
        SampleCount = 0;
        NotifyTotalsChanged();
        AddLog("INFO", "Đã đặt lại bộ đếm phiên đo (0.00 Wh · 0.0 mAh).");
    }

    public void ExportCsv(string filePath)
    {
        var dataset = RecordedSamples.Count > 0 ? RecordedSamples : History;
        if (dataset.Count == 0)
        {
            AddLog("WARN", "Chưa có dữ liệu mẫu để xuất CSV.");
            return;
        }
        var sb = new StringBuilder();
        sb.AppendLine("Timestamp,Total_W,Primary_V,Total_A,C1_W,C2_W,C3_W,A_W");
        foreach (var s in dataset)
        {
            sb.AppendLine(string.Format(
                System.Globalization.CultureInfo.InvariantCulture,
                "{0:yyyy-MM-dd HH:mm:ss},{1:F2},{2:F2},{3:F2},{4:F2},{5:F2},{6:F2},{7:F2}",
                s.Timestamp, s.TotalWatts, s.PrimaryVoltageV, s.TotalCurrentA,
                s.C1Watts, s.C2Watts, s.C3Watts, s.AWatts));
        }
        File.WriteAllText(filePath, sb.ToString(), new UTF8Encoding(encoderShouldEmitUTF8Identifier: true));
        AddLog("INFO", $"Đã xuất {dataset.Count} mẫu ra file {Path.GetFileName(filePath)}.");
    }

    private void SendWriteAsync(IReadOnlyList<PropertyWriteReq> reqs, ushort? verifyPiid = null)
    {
        if (!IsConnected) return;
        _pollHoldUntil = DateTime.Now.AddSeconds(2.5);
        var ct = _bleCts?.Token ?? CancellationToken.None;
        _ = Task.Run(async () =>
        {
            try
            {
                var rsp = await SetPropertiesAsync(reqs, ct);
                var summary = string.Join(" ", rsp.Properties.Select(p => $"({p.Siid}.{p.Piid}:code={p.Code})"));
                if (!string.IsNullOrEmpty(summary)) AddLog("MIOT", $"ACK ghi thuộc tính: {summary}");
                if (verifyPiid is { } piid)
                {
                    await Task.Delay(350, ct);
                    await GetPropertiesAsync(new[] { new PropertyReadReq(MiBLEConstants.SiidCharger, piid) }, ct);
                }
            }
            catch (Exception ex)
            {
                AddLog("WARN", $"Gửi lệnh MIoT thất bại: {ex.Message}");
            }
        });
    }

    public void TogglePort(PortID portId)
    {
        if (!IsConnected) return;
        var p = Ports[(int)portId];
        p.IsEnabled = !p.IsEnabled;
        byte mask = CuktechBitfieldCodec.EncodePortMask(Ports[0].IsEnabled, Ports[1].IsEnabled, Ports[2].IsEnabled, Ports[3].IsEnabled);
        AddLog("MIOT", $"Cổng {p.DisplayName} → {(p.IsEnabled ? "BẬT" : "TẮT")}");
        SendWriteAsync(new[] { PropertyWriteReq.UInt8(MiBLEConstants.SiidCharger, MiBLEConstants.PiidPortCtrl, mask) }, MiBLEConstants.PiidPortCtrl);
        OnPropertyChanged(nameof(AnyPortEnabled));
    }

    public void ToggleAllPorts(bool enabled)
    {
        if (!IsConnected) return;
        foreach (var p in Ports) p.IsEnabled = enabled;
        byte mask = enabled ? (byte)0x0F : (byte)0x00;
        AddLog("MIOT", enabled ? "Bật toàn bộ 4 cổng." : "Ngắt toàn bộ 4 cổng.");
        SendWriteAsync(new[] { PropertyWriteReq.UInt8(MiBLEConstants.SiidCharger, MiBLEConstants.PiidPortCtrl, mask) }, MiBLEConstants.PiidPortCtrl);
        OnPropertyChanged(nameof(AnyPortEnabled));
    }

    public async Task SoftResetPortAsync(PortID portId)
    {
        if (!IsConnected) return;
        var p = Ports[(int)portId];
        p.IsResetting = true;
        AddLog("MIOT", $"Khởi động lại {p.DisplayName} để tái thương lượng PD/PPS…");
        var ct = _bleCts?.Token ?? CancellationToken.None;
        try
        {
            byte offMask = CuktechBitfieldCodec.EncodePortMask(
                portId != PortID.C1 && Ports[0].IsEnabled,
                portId != PortID.C2 && Ports[1].IsEnabled,
                portId != PortID.C3 && Ports[2].IsEnabled,
                portId != PortID.UsbA && Ports[3].IsEnabled);
            await SetPropertiesAsync(new[] { PropertyWriteReq.UInt8(MiBLEConstants.SiidCharger, MiBLEConstants.PiidPortCtrl, offMask) }, ct);
            await Task.Delay(1200, ct);
            byte onMask = CuktechBitfieldCodec.EncodePortMask(
                portId == PortID.C1 || Ports[0].IsEnabled,
                portId == PortID.C2 || Ports[1].IsEnabled,
                portId == PortID.C3 || Ports[2].IsEnabled,
                portId == PortID.UsbA || Ports[3].IsEnabled);
            await SetPropertiesAsync(new[] { PropertyWriteReq.UInt8(MiBLEConstants.SiidCharger, MiBLEConstants.PiidPortCtrl, onMask) }, ct);
            p.IsEnabled = true;
            AddLog("MIOT", $"{p.DisplayName} đã bật lại.");
        }
        catch (Exception ex)
        {
            AddLog("WARN", $"Reset {p.DisplayName} lỗi: {ex.Message}");
        }
        finally
        {
            p.IsResetting = false;
        }
    }

    public void SetSceneMode(SceneMode mode)
    {
        if (!IsConnected) return;
        Settings.SceneMode = mode;
        AddLog("MIOT", $"Kịch bản (PIID 5) → {L10n.SceneTitle(mode)} ({(byte)mode})");
        SendWriteAsync(new[] { PropertyWriteReq.UInt8(MiBLEConstants.SiidCharger, MiBLEConstants.PiidSceneMode, (byte)mode) }, MiBLEConstants.PiidSceneMode);
    }

    public void SetUsbAAlwaysOn(bool enabled)
    {
        if (!IsConnected) return;
        Settings.UsbAAlwaysOn = enabled;
        AddLog("MIOT", $"Sạc nhỏ giọt USB-A (4h) → {(enabled ? "BẬT" : "TẮT")} (PIID 15)");
        SendWriteAsync(new[] { PropertyWriteReq.Bool(MiBLEConstants.SiidCharger, MiBLEConstants.PiidUsbAAlwaysOn, enabled) }, MiBLEConstants.PiidUsbAAlwaysOn);
    }

    public void SetPortTimer(PortID portId, int minutes)
    {
        if (!IsConnected) return;
        var p = Ports[(int)portId];
        int clamped = Math.Clamp(minutes, 0, 1440);
        p.TimerMinutes = clamped;
        p.DelayEnabled = clamped > 0;
        byte mask = CuktechBitfieldCodec.EncodePortMask(Ports[0].DelayEnabled, Ports[1].DelayEnabled, Ports[2].DelayEnabled, Ports[3].DelayEnabled);
        AddLog("MIOT", $"Tắt nguồn trễ {p.DisplayName} → {(clamped == 0 ? "Tắt" : $"{clamped} phút")}");
        SendWriteAsync(new[]
        {
            PropertyWriteReq.UInt8(MiBLEConstants.SiidCharger, MiBLEConstants.PiidDelayDownSetting, mask),
            PropertyWriteReq.UInt16(MiBLEConstants.SiidCharger, portId.DelayTimePiid(), (ushort)clamped)
        });
    }

    public void SetPortDelayEnabled(PortID portId, bool enabled)
    {
        var p = Ports[(int)portId];
        SetPortTimer(portId, enabled ? (p.TimerMinutes > 0 ? p.TimerMinutes : 60) : 0);
    }

    public void ApplyProtocolSwitches()
    {
        if (!IsConnected) return;
        if (!Settings.ProtocolSwitches.C1PD) Settings.ProtocolSwitches.C1PPS = false;
        if (!Settings.ProtocolSwitches.C2PD) Settings.ProtocolSwitches.C2PPS = false;
        uint encoded = CuktechBitfieldCodec.EncodeProtocolCtlExtend(Settings.ProtocolSwitches);
        AddLog("MIOT", $"Ghi chuẩn sạc xả (PIID 21 = 0x{encoded:X8})");
        SendWriteAsync(new[] { PropertyWriteReq.UInt32(MiBLEConstants.SiidCharger, MiBLEConstants.PiidProtocolCtlExtend, encoded) }, MiBLEConstants.PiidProtocolCtlExtend);
    }

    public void SetScreenTimeout(ScreenTimeoutOption opt)
    {
        if (!IsConnected) return;
        Settings.ScreenTimeout = opt;
        AddLog("MIOT", $"Thời gian sáng màn hình → {L10n.ScreenTimeoutLabel(opt)} (PIID 6={(byte)opt})");
        SendWriteAsync(new[] { PropertyWriteReq.UInt8(MiBLEConstants.SiidCharger, MiBLEConstants.PiidScreenSaveTime, (byte)opt) }, MiBLEConstants.PiidScreenSaveTime);
    }

    public void SetScreenOffWhileIdle(bool enabled)
    {
        if (!IsConnected) return;
        Settings.ScreenOffWhileIdle = enabled;
        AddLog("MIOT", $"Tự động tắt màn hình → {(enabled ? "BẬT" : "TẮT")} (PIID 19)");
        SendWriteAsync(new[] { PropertyWriteReq.UInt8(MiBLEConstants.SiidCharger, MiBLEConstants.PiidScreenOffWhileIdle, enabled ? (byte)1 : (byte)0) }, MiBLEConstants.PiidScreenOffWhileIdle);
    }

    public void SetScreenDirectionLock(bool locked)
    {
        if (!IsConnected) return;
        Settings.ScreenDirectionLock = locked;
        AddLog("MIOT", $"Khóa xoay màn hình → {(locked ? "KHÓA" : "TỰ XOAY")} (PIID 20)");
        SendWriteAsync(new[] { PropertyWriteReq.UInt8(MiBLEConstants.SiidCharger, MiBLEConstants.PiidScreenDirectionLock, locked ? (byte)1 : (byte)0) }, MiBLEConstants.PiidScreenDirectionLock);
    }

    public void SetScreenLanguage(ScreenLanguageOption lang)
    {
        if (!IsConnected) return;
        Settings.ScreenLanguage = lang;
        AddLog("MIOT", $"Ngôn ngữ TFT → {lang} (PIID 13={(byte)lang})");
        SendWriteAsync(new[] { PropertyWriteReq.UInt8(MiBLEConstants.SiidCharger, MiBLEConstants.PiidScreenLanguage, (byte)lang) }, MiBLEConstants.PiidScreenLanguage);
    }

    public async Task FactoryResetSettingsAsync()
    {
        if (!IsConnected) return;
        AddLog("MIOT", "Gửi lệnh khôi phục cài đặt mặc định (Action 2.1)…");
        var ct = _bleCts?.Token ?? CancellationToken.None;
        try
        {
            await SendActionAsync(MiBLEConstants.SiidCharger, MiBLEConstants.AiidResetSetting, ct);
            await RefreshAllFromHardwareAsync(ct);
            AddLog("MIOT", "Đã khôi phục cài đặt gốc thành công.");
        }
        catch (Exception ex)
        {
            AddLog("WARN", $"Khôi phục thất bại: {ex.Message}");
        }
    }

    public void Dispose()
    {
        StopScanning();
        _pollTimer.Stop();
        _bleCts?.Cancel();
        _bleCts?.Dispose();
        _ = CleanupGattAsync();
        _specLock.Dispose();
    }
}
