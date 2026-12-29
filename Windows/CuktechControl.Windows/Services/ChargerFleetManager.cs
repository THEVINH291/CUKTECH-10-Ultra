using System.Collections.ObjectModel;
using System.IO;
using System.Text.Json;
using System.Windows.Threading;
using CuktechControl.Crypto;
using CuktechControl.Models;

namespace CuktechControl.Services;

/// <summary>
/// Multi-tab, multi-account coordinator matching the macOS Finder-style tab architecture.
/// Persists saved profiles cleanly under %LOCALAPPDATA%\CuktechControl\.
/// </summary>
public sealed class ChargerFleetManager : ObservableObject, IDisposable
{
    private readonly Dispatcher _dispatcher;
    private readonly string _storageDir;
    private readonly string _profilesPath;
    private readonly string _prefsPath;

    public AppLocalization L10n { get; } = new();
    public ObservableCollection<SavedChargerProfile> SavedProfiles { get; } = new();
    public ObservableCollection<CuktechBLEManager> Tabs { get; } = new();

    private CuktechBLEManager? _selectedTab;
    private SidebarSection _selectedSection = SidebarSection.Overview;

    public CuktechBLEManager? SelectedTab
    {
        get => _selectedTab;
        set
        {
            if (SetProperty(ref _selectedTab, value))
                OnPropertyChanged(nameof(HasSelectedTab));
        }
    }

    public bool HasSelectedTab => SelectedTab is not null;

    public SidebarSection SelectedSection
    {
        get => _selectedSection;
        set => SetProperty(ref _selectedSection, value);
    }

    public AppLanguage AppLanguage
    {
        get => L10n.Language;
        set
        {
            if (L10n.Language == value) return;
            L10n.Language = value;
            OnPropertyChanged();
            foreach (var tab in Tabs) tab.NotifyLocalizationChanged();
            SavePrefs();
        }
    }

    public ChargerFleetManager(Dispatcher dispatcher)
    {
        _dispatcher = dispatcher;
        _storageDir = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "CuktechControl");
        Directory.CreateDirectory(_storageDir);
        _profilesPath = Path.Combine(_storageDir, "profiles.json");
        _prefsPath = Path.Combine(_storageDir, "prefs.json");

        LoadPrefs();
        LoadProfiles();

        if (SavedProfiles.Count > 0)
        {
            foreach (var p in SavedProfiles)
            {
                var tab = CreateTab(p);
                Tabs.Add(tab);
            }
            SelectedTab = Tabs[0];
            // Auto-connect first saved charger on startup
            _ = Tabs[0].ConnectToBoundProfileAsync();
        }
        else
        {
            var blank = CreateTab(null);
            Tabs.Add(blank);
            SelectedTab = blank;
            SelectedSection = SidebarSection.Bluetooth;
        }
    }

    private CuktechBLEManager CreateTab(SavedChargerProfile? profile)
    {
        var tab = new CuktechBLEManager(profile, L10n, _dispatcher)
        {
            FleetProfileMatcher = FindProfileByMac
        };
        tab.ProfileUpdated += updated =>
        {
            var existing = SavedProfiles.FirstOrDefault(p => p.Id == updated.Id);
            if (existing is not null)
            {
                existing.BluetoothAddress = updated.BluetoothAddress;
                existing.Mac = updated.Mac;
                existing.LastConnectedAt = updated.LastConnectedAt;
                SaveProfiles();
            }
        };
        return tab;
    }

    public SavedChargerProfile? FindProfileByMac(string? mac)
    {
        var norm = SavedChargerProfile.NormalizeMac(mac);
        if (string.IsNullOrEmpty(norm)) return null;
        return SavedProfiles.FirstOrDefault(p => p.NormalizedMac == norm);
    }

    public CuktechBLEManager OpenNewUnboundTab()
    {
        var tab = CreateTab(null);
        Tabs.Add(tab);
        SelectedTab = tab;
        SelectedSection = SidebarSection.Bluetooth;
        return tab;
    }

    public CuktechBLEManager OpenOrSelectTabForProfile(SavedChargerProfile profile, bool autoConnect = true)
    {
        var existing = Tabs.FirstOrDefault(t => t.BoundProfile?.Id == profile.Id);
        if (existing is not null)
        {
            SelectedTab = existing;
            if (autoConnect && !existing.IsConnected)
                _ = existing.ConnectToBoundProfileAsync();
            return existing;
        }

        // Reuse an empty unbound tab if currently selected
        if (SelectedTab is not null && SelectedTab.BoundProfile is null && !SelectedTab.IsConnected)
        {
            SelectedTab.ApplyBoundProfile(profile);
            if (autoConnect) _ = SelectedTab.ConnectToBoundProfileAsync();
            return SelectedTab;
        }

        var tab = CreateTab(profile);
        Tabs.Add(tab);
        SelectedTab = tab;
        if (autoConnect) _ = tab.ConnectToBoundProfileAsync();
        return tab;
    }

    public void CloseTab(CuktechBLEManager tab)
    {
        int idx = Tabs.IndexOf(tab);
        if (idx < 0) return;

        tab.Dispose();
        Tabs.RemoveAt(idx);

        if (Tabs.Count == 0)
        {
            var blank = CreateTab(null);
            Tabs.Add(blank);
            SelectedTab = blank;
        }
        else if (SelectedTab == tab)
        {
            SelectedTab = Tabs[Math.Min(idx, Tabs.Count - 1)];
        }
    }

    public void SelectTabAt(int index)
    {
        if (index >= 0 && index < Tabs.Count)
            SelectedTab = Tabs[index];
    }

    public void SelectNextTab()
    {
        if (Tabs.Count <= 1 || SelectedTab is null) return;
        int idx = Tabs.IndexOf(SelectedTab);
        SelectedTab = Tabs[(idx + 1) % Tabs.Count];
    }

    public void SelectPreviousTab()
    {
        if (Tabs.Count <= 1 || SelectedTab is null) return;
        int idx = Tabs.IndexOf(SelectedTab);
        SelectedTab = Tabs[(idx - 1 + Tabs.Count) % Tabs.Count];
    }

    public SavedChargerProfile UpsertProfile(SavedChargerProfile profile)
    {
        profile.Mac = SavedChargerProfile.NormalizeMac(profile.Mac);
        profile.TokenHex = profile.TokenHex.Trim().Replace(" ", "");
        if (profile.BluetoothAddress == 0 && !string.IsNullOrEmpty(profile.NormalizedMac))
            profile.BluetoothAddress = SavedChargerProfile.MacToUInt64(profile.NormalizedMac);
        if (string.IsNullOrWhiteSpace(profile.Name))
            profile.Name = $"CUKTECH 10 Ultra #{SavedProfiles.Count + 1}";

        var byId = SavedProfiles.FirstOrDefault(p => p.Id == profile.Id);
        var byMac = !string.IsNullOrEmpty(profile.NormalizedMac)
            ? SavedProfiles.FirstOrDefault(p => p.NormalizedMac == profile.NormalizedMac)
            : null;
        var target = byId ?? byMac;

        if (target is not null)
        {
            int idx = SavedProfiles.IndexOf(target);
            profile.Id = target.Id;
            if (profile.BluetoothAddress == 0) profile.BluetoothAddress = target.BluetoothAddress;
            SavedProfiles[idx] = profile;
            foreach (var t in Tabs.Where(t => t.BoundProfile?.Id == profile.Id))
                t.ApplyBoundProfile(profile);
        }
        else
        {
            SavedProfiles.Add(profile);
        }

        SaveProfiles();
        return profile;
    }

    public List<SavedChargerProfile> ImportCloudDevices(IReadOnlyList<CloudDeviceInfo> devices, string accountLabel)
    {
        var imported = new List<SavedChargerProfile>();
        var cleanLabel = accountLabel.Trim();
        foreach (var dev in devices)
        {
            var token = dev.BestBleToken;
            if (MiBLESession.ParseHexToken(token) is null) continue;
            var mac = SavedChargerProfile.NormalizeMac(dev.Mac);
            var existing = !string.IsNullOrEmpty(mac)
                ? SavedProfiles.FirstOrDefault(p => p.NormalizedMac == mac)
                : null;
            var profile = new SavedChargerProfile
            {
                Id = existing?.Id ?? Guid.NewGuid(),
                Name = string.IsNullOrWhiteSpace(dev.Name) ? "CUKTECH 10 Ultra" : dev.Name,
                AccountLabel = string.IsNullOrEmpty(cleanLabel) ? (existing?.AccountLabel ?? "") : cleanLabel,
                Mac = mac,
                BluetoothAddress = existing?.BluetoothAddress is > 0 ? existing.BluetoothAddress : SavedChargerProfile.MacToUInt64(mac),
                TokenHex = token,
                LastConnectedAt = existing?.LastConnectedAt
            };
            var saved = UpsertProfile(profile);
            imported.Add(saved);
        }

        if (imported.Count > 0)
            OpenOrSelectTabForProfile(imported[0], autoConnect: true);

        return imported;
    }

    public void DeleteProfile(Guid id)
    {
        var existing = SavedProfiles.FirstOrDefault(p => p.Id == id);
        if (existing is null) return;
        SavedProfiles.Remove(existing);
        SaveProfiles();

        var boundTabs = Tabs.Where(t => t.BoundProfile?.Id == id).ToList();
        foreach (var t in boundTabs) CloseTab(t);
    }

    private void LoadProfiles()
    {
        if (!File.Exists(_profilesPath)) return;
        try
        {
            var json = File.ReadAllText(_profilesPath);
            var list = JsonSerializer.Deserialize<List<SavedChargerProfile>>(json);
            if (list is null) return;
            foreach (var p in list) SavedProfiles.Add(p);
        }
        catch { }
    }

    private void SaveProfiles()
    {
        try
        {
            var json = JsonSerializer.Serialize(SavedProfiles, new JsonSerializerOptions { WriteIndented = true });
            File.WriteAllText(_profilesPath, json);
        }
        catch { }
    }

    private sealed class AppPrefs
    {
        public string Language { get; set; } = "System";
    }

    private void LoadPrefs()
    {
        if (!File.Exists(_prefsPath)) return;
        try
        {
            var prefs = JsonSerializer.Deserialize<AppPrefs>(File.ReadAllText(_prefsPath));
            if (prefs is not null && Enum.TryParse<AppLanguage>(prefs.Language, out var lang))
                L10n.Language = lang;
        }
        catch { }
    }

    private void SavePrefs()
    {
        try
        {
            var json = JsonSerializer.Serialize(new AppPrefs { Language = L10n.Language.ToString() });
            File.WriteAllText(_prefsPath, json);
        }
        catch { }
    }

    public void Dispose()
    {
        foreach (var t in Tabs) t.Dispose();
    }
}
