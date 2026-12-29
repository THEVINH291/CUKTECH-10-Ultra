using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Shapes;
using CuktechControl.Dialogs;
using CuktechControl.Models;
using CuktechControl.Services;

namespace CuktechControl;

public partial class MainWindow : Window
{
    private readonly ChargerFleetManager _fleet;
    private CuktechBLEManager? _observedTab;
    private bool _isSyncingUi;
    private bool _reallyExiting;
    private System.Windows.Forms.NotifyIcon? _trayIcon;

    private static readonly (int Minutes, string Label)[] TimerOptions =
    {
        (0, "Tắt / Off"),
        (15, "15m"),
        (30, "30m"),
        (60, "1h"),
        (120, "2h"),
        (240, "4h"),
        (360, "6h"),
        (480, "8h")
    };

    private static readonly (ScreenTimeoutOption Opt, string Label)[] ScreenTimeoutOptions =
    {
        (ScreenTimeoutOption.Min1, "1 phút / 1 min"),
        (ScreenTimeoutOption.Min5, "5 phút / 5 min"),
        (ScreenTimeoutOption.Min10, "10 phút / 10 min"),
        (ScreenTimeoutOption.Min30, "30 phút / 30 min"),
        (ScreenTimeoutOption.AlwaysOn, "Luôn bật / Always on")
    };

    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

    public MainWindow()
    {
        InitializeComponent();
        _fleet = new ChargerFleetManager(Dispatcher);

        TabsList.ItemsSource = _fleet.Tabs;
        SavedProfilesList.ItemsSource = _fleet.SavedProfiles;

        InitTimerCombos();
        InitScreenTimeoutCombo();
        SyncLanguageCombo();

        _fleet.PropertyChanged += Fleet_PropertyChanged;
        _fleet.L10n.PropertyChanged += (_, _) => ApplyLocalization();

        SourceInitialized += (_, _) => ApplyWindows11MicaDarkChrome();
        InitSystemTray();

        AttachToTab(_fleet.SelectedTab);
        ApplyLocalization();
        UpdateActiveSectionUi();
    }

    private void ApplyWindows11MicaDarkChrome()
    {
        try
        {
            var hwnd = new WindowInteropHelper(this).Handle;
            int dark = 1;
            _ = DwmSetWindowAttribute(hwnd, 20, ref dark, sizeof(int)); // DWMWA_USE_IMMERSIVE_DARK_MODE
            int mica = 2;
            _ = DwmSetWindowAttribute(hwnd, 38, ref mica, sizeof(int)); // DWMWA_SYSTEMBACKDROP_TYPE (DWMSBT_MAINWINDOW)
        }
        catch { /* Gracefully ignored on Windows 10 */ }
    }

    private void InitSystemTray()
    {
        try
        {
            using var bmp = new System.Drawing.Bitmap(32, 32);
            using (var g = System.Drawing.Graphics.FromImage(bmp))
            {
                g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
                using var bgBrush = new System.Drawing.SolidBrush(System.Drawing.Color.FromArgb(255, 14, 165, 233));
                g.FillEllipse(bgBrush, 2, 2, 28, 28);
                var bolt = new[]
                {
                    new System.Drawing.PointF(18, 5),
                    new System.Drawing.PointF(10, 17),
                    new System.Drawing.PointF(16, 17),
                    new System.Drawing.PointF(14, 27),
                    new System.Drawing.PointF(22, 15),
                    new System.Drawing.PointF(16, 15)
                };
                g.FillPolygon(System.Drawing.Brushes.White, bolt);
            }
            var hIcon = bmp.GetHicon();
            var icon = System.Drawing.Icon.FromHandle(hIcon);

            _trayIcon = new System.Windows.Forms.NotifyIcon
            {
                Icon = icon,
                Text = "CUKTECH 10 Ultra (Beta)",
                Visible = true
            };
            _trayIcon.DoubleClick += (_, _) => Dispatcher.BeginInvoke(RestoreFromTray);

            var menu = new System.Windows.Forms.ContextMenuStrip();
            menu.Items.Add("Mở cửa sổ / Show", null, (_, _) => Dispatcher.BeginInvoke(RestoreFromTray));
            menu.Items.Add("Thoát / Exit", null, (_, _) => Dispatcher.BeginInvoke(() =>
            {
                _reallyExiting = true;
                Close();
            }));
            _trayIcon.ContextMenuStrip = menu;
        }
        catch { }
    }

    private void RestoreFromTray()
    {
        Show();
        WindowState = WindowState.Normal;
        Activate();
    }

    private void Window_Closing(object? sender, CancelEventArgs e)
    {
        if (!_reallyExiting && _trayIcon is not null)
        {
            e.Cancel = true;
            Hide();
            return;
        }
        if (_trayIcon is not null)
        {
            _trayIcon.Visible = false;
            _trayIcon.Dispose();
            _trayIcon = null;
        }
        _fleet.Dispose();
    }

    private void InitTimerCombos()
    {
        var items = TimerOptions.Select(x => x.Label).ToList();
        foreach (var cb in new[] { PortC1TimerCombo, PortC2TimerCombo, PortC3TimerCombo, PortATimerCombo })
        {
            cb.ItemsSource = items;
            cb.SelectedIndex = 0;
        }
    }

    private void InitScreenTimeoutCombo()
    {
        ScreenTimeoutCombo.ItemsSource = ScreenTimeoutOptions.Select(x => x.Label).ToList();
        ScreenTimeoutCombo.SelectedIndex = 1;
    }

    private void SyncLanguageCombo()
    {
        _isSyncingUi = true;
        LanguageCombo.SelectedIndex = _fleet.AppLanguage switch
        {
            AppLanguage.Vietnamese => 1,
            AppLanguage.English => 2,
            _ => 0
        };
        _isSyncingUi = false;
    }

    private void Fleet_PropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName == nameof(ChargerFleetManager.SelectedTab))
        {
            AttachToTab(_fleet.SelectedTab);
            HighlightSelectedTabVisuals();
        }
        else if (e.PropertyName == nameof(ChargerFleetManager.SelectedSection))
        {
            UpdateActiveSectionUi();
        }
    }

    private void AttachToTab(CuktechBLEManager? tab)
    {
        if (_observedTab is not null)
        {
            _observedTab.PropertyChanged -= ObservedTab_PropertyChanged;
            _observedTab.Settings.PropertyChanged -= ObservedSettings_PropertyChanged;
            _observedTab.Settings.ProtocolSwitches.PropertyChanged -= ObservedSettings_PropertyChanged;
            _observedTab.TelemetryUpdated -= RedrawCharts;
            foreach (var p in _observedTab.Ports) p.PropertyChanged -= ObservedPort_PropertyChanged;
        }

        _observedTab = tab;
        if (tab is null) return;

        tab.PropertyChanged += ObservedTab_PropertyChanged;
        tab.Settings.PropertyChanged += ObservedSettings_PropertyChanged;
        tab.Settings.ProtocolSwitches.PropertyChanged += ObservedSettings_PropertyChanged;
        tab.TelemetryUpdated += RedrawCharts;
        foreach (var p in tab.Ports) p.PropertyChanged += ObservedPort_PropertyChanged;

        OverviewPortsList.ItemsSource = tab.Ports;
        DiscoveredList.ItemsSource = tab.DiscoveredDevices;
        LogsList.ItemsSource = tab.Logs;

        SyncAllControlsFromActiveTab();
        RedrawCharts();
        HighlightSelectedTabVisuals();
    }

    private void ObservedTab_PropertyChanged(object? sender, PropertyChangedEventArgs e) => SyncAllControlsFromActiveTab();
    private void ObservedSettings_PropertyChanged(object? sender, PropertyChangedEventArgs e) => SyncAllControlsFromActiveTab();
    private void ObservedPort_PropertyChanged(object? sender, PropertyChangedEventArgs e) => SyncAllControlsFromActiveTab();

    private void HighlightSelectedTabVisuals()
    {
        TabsList.UpdateLayout();
        for (int i = 0; i < TabsList.Items.Count; i++)
        {
            if (TabsList.ItemContainerGenerator.ContainerFromIndex(i) is ContentPresenter cp
                && VisualTreeHelper.GetChildrenCount(cp) > 0
                && VisualTreeHelper.GetChild(cp, 0) is Border bd)
            {
                bool isSel = ReferenceEquals(TabsList.Items[i], _fleet.SelectedTab);
                bd.Background = new SolidColorBrush((Color)ColorConverter.ConvertFromString(isSel ? "#1F3354" : "#131F33"));
                bd.BorderBrush = new SolidColorBrush((Color)ColorConverter.ConvertFromString(isSel ? "#38BDF8" : "#253550"));
            }
        }
    }

    private void SyncAllControlsFromActiveTab()
    {
        var tab = _observedTab;
        if (tab is null) return;

        _isSyncingUi = true;
        try
        {
            // Header & Footer
            var dotBrush = new SolidColorBrush((Color)ColorConverter.ConvertFromString(tab.StatusColorHex));
            HeaderStatusDot.Fill = dotBrush;
            FooterDot.Fill = dotBrush;
            HeaderStatusTxt.Text = tab.StatusLabel;
            HeaderConnectBtn.Content = tab.IsConnected ? _fleet.L10n.Disconnect : _fleet.L10n.Connect;

            FooterWattsTxt.Text = tab.TotalWattsDisplay;
            FooterPortsTxt.Text = $"{tab.ActivePortCount}/4";
            FooterPowerBar.Value = tab.TotalUtilizationPercent;
            FooterToggleAllBtn.Content = tab.AnyPortEnabled ? _fleet.L10n.TurnOffAll : _fleet.L10n.TurnOnAll;

            if (_trayIcon is not null)
                _trayIcon.Text = $"CUKTECH 10 Ultra (Beta) · {tab.TotalWattsDisplay}";

            // Overview KPIs
            RecordBtn.Content = tab.IsRecordingSession ? $"⏹ {_fleet.L10n.StopRecording}" : $"● {_fleet.L10n.StartRecording}";
            SessionSummaryTxt.Text = $"{tab.SessionMahDisplay} · {tab.SessionEnergyDisplay}";
            KpiTotalWatts.Text = tab.TotalWattsDisplay;
            KpiPeakSub.Text = $"{_fleet.L10n.T("Đỉnh", "Peak")}: {tab.PeakWattsDisplay}";
            KpiVoltTxt.Text = tab.PrimaryVoltageDisplay;
            KpiCurrentSub.Text = $"{_fleet.L10n.T("Tổng dòng", "Current")}: {tab.TotalCurrentDisplay} · {tab.ActivePortsDisplay}";
            KpiWhTxt.Text = tab.SessionEnergyDisplay;
            KpiMahSub.Text = $"{tab.SessionMahDisplay} · {tab.SampleCount} {_fleet.L10n.T("mẫu", "pts")}";
            KpiFwTxt.Text = tab.Settings.FirmwareVersion;
            KpiMacSub.Text = string.IsNullOrEmpty(tab.ConnectedMac) ? "MAC: —" : $"MAC: {tab.ConnectedMac}";

            ChartPowerBadge.Text = tab.TotalWattsDisplay;
            ChartVoltBadge.Text = $"{tab.PrimaryVoltageDisplay} · {tab.TotalCurrentDisplay}";

            // Scenarios highlight
            HighlightButton(SceneAiBtn, tab.Settings.SceneMode == SceneMode.AiSmart);
            HighlightButton(SceneHybridBtn, tab.Settings.SceneMode == SceneMode.Hybrid);
            HighlightButton(SceneSingleBtn, tab.Settings.SceneMode == SceneMode.Single);
            HighlightButton(SceneDualBtn, tab.Settings.SceneMode == SceneMode.Dual);
            UsbATrickleToggle.IsChecked = tab.Settings.UsbAAlwaysOn;

            // Chart window buttons
            HighlightButton(Win1mBtn, tab.ChartWindow == ChartTimeWindow.OneMinute);
            HighlightButton(Win5mBtn, tab.ChartWindow == ChartTimeWindow.FiveMinutes);
            HighlightButton(WinAllBtn, tab.ChartWindow == ChartTimeWindow.All);

            // Ports & Protocols
            PortC1LiveTxt.Text = $" · {tab.Ports[0].WattsDisplay}";
            PortC2LiveTxt.Text = $" · {tab.Ports[1].WattsDisplay}";
            PortC3LiveTxt.Text = $" · {tab.Ports[2].WattsDisplay}";
            PortALiveTxt.Text = $" · {tab.Ports[3].WattsDisplay}";

            PortC1PowerToggle.IsChecked = tab.Ports[0].IsEnabled;
            PortC2PowerToggle.IsChecked = tab.Ports[1].IsEnabled;
            PortC3PowerToggle.IsChecked = tab.Ports[2].IsEnabled;
            PortAPowerToggle.IsChecked = tab.Ports[3].IsEnabled;

            PortC1DelayToggle.IsChecked = tab.Ports[0].DelayEnabled;
            PortC2DelayToggle.IsChecked = tab.Ports[1].DelayEnabled;
            PortC3DelayToggle.IsChecked = tab.Ports[2].DelayEnabled;
            PortADelayToggle.IsChecked = tab.Ports[3].DelayEnabled;

            SelectTimerCombo(PortC1TimerCombo, tab.Ports[0].TimerMinutes);
            SelectTimerCombo(PortC2TimerCombo, tab.Ports[1].TimerMinutes);
            SelectTimerCombo(PortC3TimerCombo, tab.Ports[2].TimerMinutes);
            SelectTimerCombo(PortATimerCombo, tab.Ports[3].TimerMinutes);

            var ps = tab.Settings.ProtocolSwitches;
            ProtoC1Ufcs.IsChecked = ps.C1UFCS;
            ProtoC1Pd.IsChecked = ps.C1PD;
            ProtoC1Pps.IsChecked = ps.C1PPS;
            ProtoC1Pps.IsEnabled = ps.C1PD;
            ProtoC2Ufcs.IsChecked = ps.C2UFCS;
            ProtoC2Pd.IsChecked = ps.C2PD;
            ProtoC2Pps.IsChecked = ps.C2PPS;
            ProtoC2Pps.IsEnabled = ps.C2PD;
            ProtoC3Ufcs.IsChecked = ps.C3UFCS;
            ProtoC3Scp.IsChecked = ps.C3SCP;
            ProtoAUfcs.IsChecked = ps.AUFCS;
            ProtoAScp.IsChecked = ps.ASCP;

            // Display Settings
            int stIdx = Array.FindIndex(ScreenTimeoutOptions, x => x.Opt == tab.Settings.ScreenTimeout);
            if (stIdx >= 0) ScreenTimeoutCombo.SelectedIndex = stIdx;
            ScreenAutoOffToggle.IsChecked = tab.Settings.ScreenOffWhileIdle;
            ScreenLockToggle.IsChecked = tab.Settings.ScreenDirectionLock;
            HighlightButton(TftLangEnBtn, tab.Settings.ScreenLanguage == ScreenLanguageOption.English);
            HighlightButton(TftLangZhBtn, tab.Settings.ScreenLanguage == ScreenLanguageOption.Chinese);

            // BLE Scanner button
            ScanBtn.Content = tab.IsScanning ? _fleet.L10n.StopScanBtn : _fleet.L10n.ScanBtn;
        }
        finally
        {
            _isSyncingUi = false;
        }
    }

    private static void SelectTimerCombo(ComboBox combo, int minutes)
    {
        int idx = Array.FindIndex(TimerOptions, x => x.Minutes == minutes);
        combo.SelectedIndex = idx >= 0 ? idx : 0;
    }

    private static void HighlightButton(Button btn, bool active)
    {
        btn.Background = new SolidColorBrush((Color)ColorConverter.ConvertFromString(active ? "#0284C7" : "#1E2C44"));
        btn.BorderBrush = new SolidColorBrush((Color)ColorConverter.ConvertFromString(active ? "#38BDF8" : "#33486B"));
    }

    private void ApplyLocalization()
    {
        var l = _fleet.L10n;
        NavOverviewBtn.Content = $"⚡  {l.NavOverview}";
        NavPortsBtn.Content = $"🔌  {l.NavPorts}";
        NavDisplayBtn.Content = $"🖥️  {l.NavDisplay}";
        NavBluetoothBtn.Content = $"📡  {l.NavBluetooth}";
        MenuAddQR.Header = l.AddViaQR;
        MenuAddManual.Header = l.AddManual;
        MenuAddBlank.Header = l.OpenBlankTab;

        FooterLiveLabel.Text = l.LiveFooterTitle;
        ExportCsvBtn.Content = l.ExportCsv;
        ResetSessionBtn.Content = l.ResetSession;
        Kpi1Title.Text = l.KpiTotalPower;
        Kpi2Title.Text = l.KpiVoltageCurrent;
        Kpi3Title.Text = l.KpiSessionEnergy;
        Kpi4Title.Text = l.KpiDeviceInfo;
        ScenariosHeaderTxt.Text = l.ScenariosTitle;
        SceneAiBtn.Content = l.SceneTitle(SceneMode.AiSmart);
        SceneHybridBtn.Content = l.SceneTitle(SceneMode.Hybrid);
        SceneSingleBtn.Content = l.SceneTitle(SceneMode.Single);
        SceneDualBtn.Content = l.SceneTitle(SceneMode.Dual);
        TrickleTitleTxt.Text = l.UsbATrickleTitle;
        TrickleSubTxt.Text = l.UsbATrickleSub;
        PortsLiveHeaderTxt.Text = l.PortsLiveTitle;
        ChartsHeaderTxt.Text = l.ChartsTitle;
        ChartPowerTitleTxt.Text = l.ChartPowerTitle;
        ChartVoltTitleTxt.Text = l.ChartVoltAmpTitle;
        Win1mBtn.Content = l.Win1m;
        Win5mBtn.Content = l.Win5m;
        WinAllBtn.Content = l.WinAll;

        ScreenCardTitle.Text = l.ScreenSettingsTitle;
        ScreenOnTimeLbl.Text = l.ScreenOnTimeTitle;
        AutoScreenOffLbl.Text = l.AutoScreenOffTitle;
        AutoScreenOffSubLbl.Text = l.AutoScreenOffSub;
        ScreenLockLbl.Text = l.ScreenLockTitle;
        ScreenLockSubLbl.Text = l.ScreenLockSub;
        TftLangLbl.Text = l.TftLanguageTitle;
        FactoryResetLbl.Text = l.FactoryResetTitle;
        FactoryResetBtn.Content = l.FactoryResetBtn;

        ScannerTitleTxt.Text = l.ScannerTitle;
        SavedTitleTxt.Text = l.SavedChargersTitle;
        LogsTitleTxt.Text = l.LogsTitle;

        UpdateActiveSectionUi();
        SyncAllControlsFromActiveTab();
    }

    private void UpdateActiveSectionUi()
    {
        var s = _fleet.SelectedSection;
        OverviewPanel.Visibility = s == SidebarSection.Overview ? Visibility.Visible : Visibility.Collapsed;
        PortsPanel.Visibility = s == SidebarSection.Ports ? Visibility.Visible : Visibility.Collapsed;
        DisplayPanel.Visibility = s == SidebarSection.Display ? Visibility.Visible : Visibility.Collapsed;
        BluetoothPanel.Visibility = s == SidebarSection.Bluetooth ? Visibility.Visible : Visibility.Collapsed;

        HighlightButton(NavOverviewBtn, s == SidebarSection.Overview);
        HighlightButton(NavPortsBtn, s == SidebarSection.Ports);
        HighlightButton(NavDisplayBtn, s == SidebarSection.Display);
        HighlightButton(NavBluetoothBtn, s == SidebarSection.Bluetooth);

        PageTitleTxt.Text = s switch
        {
            SidebarSection.Overview => _fleet.L10n.NavOverview,
            SidebarSection.Ports => _fleet.L10n.NavPorts,
            SidebarSection.Display => _fleet.L10n.NavDisplay,
            SidebarSection.Bluetooth => _fleet.L10n.NavBluetooth,
            _ => "CUKTECH 10 Ultra"
        };
    }

    // MARK: - Lightweight 60fps Canvas Charts (Zero Heavy Dependencies)

    private void ChartCanvas_SizeChanged(object sender, SizeChangedEventArgs e) => RedrawCharts();

    private void RedrawCharts()
    {
        var tab = _observedTab;
        if (tab is null) return;
        var samples = Downsample(tab.GetFilteredHistory(), 120);
        DrawPowerChart(samples);
        DrawVoltAmpChart(samples);
    }

    private static List<PowerSample> Downsample(List<PowerSample> input, int maxPoints)
    {
        if (input.Count <= maxPoints) return input;
        var result = new List<PowerSample>(maxPoints);
        double step = (double)(input.Count - 1) / (maxPoints - 1);
        for (int i = 0; i < maxPoints; i++)
            result.Add(input[(int)Math.Round(i * step)]);
        return result;
    }

    private void DrawPowerChart(List<PowerSample> samples)
    {
        PowerChartCanvas.Children.Clear();
        double w = PowerChartCanvas.ActualWidth;
        double h = PowerChartCanvas.ActualHeight;
        if (w < 20 || h < 20) return;

        DrawGridLines(PowerChartCanvas, w, h, 4);
        if (samples.Count < 2) return;

        double maxW = Math.Max(20.0, samples.Max(s => s.TotalWatts) * 1.15);
        var linePts = new PointCollection();
        var areaPts = new PointCollection { new Point(0, h) };

        for (int i = 0; i < samples.Count; i++)
        {
            double x = (double)i / (samples.Count - 1) * w;
            double y = h - (samples[i].TotalWatts / maxW) * (h - 16) - 6;
            linePts.Add(new Point(x, y));
            areaPts.Add(new Point(x, y));
        }
        areaPts.Add(new Point(w, h));

        var area = new Polygon
        {
            Points = areaPts,
            Fill = new LinearGradientBrush(
                Color.FromArgb(110, 251, 191, 36),
                Color.FromArgb(8, 251, 191, 36),
                90)
        };
        var line = new Polyline
        {
            Points = linePts,
            Stroke = new SolidColorBrush(Color.FromRgb(251, 191, 36)),
            StrokeThickness = 2
        };

        PowerChartCanvas.Children.Add(area);
        PowerChartCanvas.Children.Add(line);
    }

    private void DrawVoltAmpChart(List<PowerSample> samples)
    {
        VoltAmpChartCanvas.Children.Clear();
        double w = VoltAmpChartCanvas.ActualWidth;
        double h = VoltAmpChartCanvas.ActualHeight;
        if (w < 20 || h < 20) return;

        DrawGridLines(VoltAmpChartCanvas, w, h, 4);
        if (samples.Count < 2) return;

        double maxY = Math.Max(24.0, samples.Max(s => Math.Max(s.PrimaryVoltageV, s.TotalCurrentA)) * 1.15);
        var vPts = new PointCollection();
        var aPts = new PointCollection();

        for (int i = 0; i < samples.Count; i++)
        {
            double x = (double)i / (samples.Count - 1) * w;
            double yV = h - (samples[i].PrimaryVoltageV / maxY) * (h - 16) - 6;
            double yA = h - (samples[i].TotalCurrentA / maxY) * (h - 16) - 6;
            vPts.Add(new Point(x, yV));
            aPts.Add(new Point(x, yA));
        }

        VoltAmpChartCanvas.Children.Add(new Polyline
        {
            Points = vPts,
            Stroke = new SolidColorBrush(Color.FromRgb(56, 189, 248)),
            StrokeThickness = 2
        });
        VoltAmpChartCanvas.Children.Add(new Polyline
        {
            Points = aPts,
            Stroke = new SolidColorBrush(Color.FromRgb(52, 211, 153)),
            StrokeThickness = 2,
            StrokeDashArray = new DoubleCollection { 4, 2 }
        });
    }

    private static void DrawGridLines(Canvas canvas, double w, double h, int rows)
    {
        var stroke = new SolidColorBrush(Color.FromArgb(40, 148, 163, 184));
        for (int i = 1; i < rows; i++)
        {
            double y = h * i / rows;
            canvas.Children.Add(new Line { X1 = 0, X2 = w, Y1 = y, Y2 = y, Stroke = stroke, StrokeThickness = 1 });
        }
    }

    // MARK: - Keyboard Shortcuts (Finder/Browser Style)

    private void Window_PreviewKeyDown(object sender, KeyEventArgs e)
    {
        if (Keyboard.Modifiers == ModifierKeys.Control)
        {
            if (e.Key == Key.T) { _fleet.OpenNewUnboundTab(); e.Handled = true; }
            else if (e.Key == Key.Tab) { _fleet.SelectNextTab(); e.Handled = true; }
            else if (e.Key >= Key.D1 && e.Key <= Key.D9)
            {
                _fleet.SelectTabAt(e.Key - Key.D1);
                e.Handled = true;
            }
        }
        else if (Keyboard.Modifiers == (ModifierKeys.Control | ModifierKeys.Shift) && e.Key == Key.Tab)
        {
            _fleet.SelectPreviousTab();
            e.Handled = true;
        }
    }

    // MARK: - UI Event Handlers

    private void TabItem_Click(object sender, MouseButtonEventArgs e)
    {
        if (sender is FrameworkElement fe && fe.DataContext is CuktechBLEManager tab)
            _fleet.SelectedTab = tab;
    }

    private void CloseTabBtn_Click(object sender, RoutedEventArgs e)
    {
        e.Handled = true;
        if (sender is FrameworkElement fe && fe.DataContext is CuktechBLEManager tab)
            _fleet.CloseTab(tab);
    }

    private void TabMenuConnect_Click(object sender, RoutedEventArgs e)
    {
        if (sender is MenuItem mi && mi.DataContext is CuktechBLEManager tab)
            _ = tab.ConnectToBoundProfileAsync();
    }

    private void TabMenuDisconnect_Click(object sender, RoutedEventArgs e)
    {
        if (sender is MenuItem mi && mi.DataContext is CuktechBLEManager tab)
            _ = tab.DisconnectAsync();
    }

    private void TabMenuClose_Click(object sender, RoutedEventArgs e)
    {
        if (sender is MenuItem mi && mi.DataContext is CuktechBLEManager tab)
            _fleet.CloseTab(tab);
    }

    private void AddTabBtn_Click(object sender, RoutedEventArgs e)
    {
        if (AddTabBtn.ContextMenu is not null)
        {
            AddTabBtn.ContextMenu.PlacementTarget = AddTabBtn;
            AddTabBtn.ContextMenu.IsOpen = true;
        }
    }

    private void OpenBlankTab_Click(object sender, RoutedEventArgs e) => _fleet.OpenNewUnboundTab();

    private void OpenQRLogin_Click(object sender, RoutedEventArgs e)
    {
        var dlg = new QRLoginDialog(_fleet.L10n) { Owner = this };
        if (dlg.ShowDialog() == true && dlg.FetchedDevices.Count > 0)
        {
            _fleet.ImportCloudDevices(dlg.FetchedDevices, dlg.AccountLabel);
        }
    }

    private void OpenManualToken_Click(object sender, RoutedEventArgs e)
    {
        var dlg = new ManualTokenDialog { Owner = this };
        if (dlg.ShowDialog() == true && dlg.ResultProfile is not null)
        {
            var saved = _fleet.UpsertProfile(dlg.ResultProfile);
            _fleet.OpenOrSelectTabForProfile(saved, autoConnect: true);
        }
    }

    private void NavOverview_Click(object sender, RoutedEventArgs e) => _fleet.SelectedSection = SidebarSection.Overview;
    private void NavPorts_Click(object sender, RoutedEventArgs e) => _fleet.SelectedSection = SidebarSection.Ports;
    private void NavDisplay_Click(object sender, RoutedEventArgs e) => _fleet.SelectedSection = SidebarSection.Display;
    private void NavBluetooth_Click(object sender, RoutedEventArgs e) => _fleet.SelectedSection = SidebarSection.Bluetooth;

    private void LanguageCombo_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_isSyncingUi) return;
        if (LanguageCombo.SelectedItem is ComboBoxItem item && item.Tag is string tag
            && Enum.TryParse<AppLanguage>(tag, out var lang))
        {
            _fleet.AppLanguage = lang;
        }
    }

    private void HeaderConnectBtn_Click(object sender, RoutedEventArgs e)
    {
        if (_observedTab is null) return;
        if (_observedTab.IsConnected) _ = _observedTab.DisconnectAsync();
        else if (_observedTab.BoundProfile is not null) _ = _observedTab.ConnectToBoundProfileAsync();
        else _fleet.SelectedSection = SidebarSection.Bluetooth;
    }

    private void ToggleAllPorts_Click(object sender, RoutedEventArgs e)
    {
        if (_observedTab is null) return;
        _observedTab.ToggleAllPorts(!_observedTab.AnyPortEnabled);
    }

    private void ManualRefresh_Click(object sender, RoutedEventArgs e)
    {
        if (_observedTab is not null) _ = _observedTab.RefreshAllFromHardwareAsync();
    }

    private void RecordBtn_Click(object sender, RoutedEventArgs e) => _observedTab?.ToggleRecordingSession();
    private void ResetSessionBtn_Click(object sender, RoutedEventArgs e) => _observedTab?.ResetSessionEnergy();

    private void ExportCsvBtn_Click(object sender, RoutedEventArgs e)
    {
        if (_observedTab is null) return;
        var dlg = new Microsoft.Win32.SaveFileDialog
        {
            Title = "Xuất dữ liệu đo CUKTECH 10 Ultra (CSV)",
            Filter = "CSV files (*.csv)|*.csv",
            FileName = $"CUKTECH-10-Ultra-{DateTime.Now:yyyyMMdd-HHmmss}.csv"
        };
        if (dlg.ShowDialog() == true)
            _observedTab.ExportCsv(dlg.FileName);
    }

    private void SceneMode_Click(object sender, RoutedEventArgs e)
    {
        if (_observedTab is null || sender is not Button btn || !byte.TryParse(btn.Tag?.ToString(), out var v)) return;
        _observedTab.SetSceneMode((SceneMode)v);
    }

    private void UsbATrickleToggle_Click(object sender, RoutedEventArgs e)
    {
        if (_isSyncingUi || _observedTab is null) return;
        _observedTab.SetUsbAAlwaysOn(UsbATrickleToggle.IsChecked == true);
    }

    private void ChartWindow_Click(object sender, RoutedEventArgs e)
    {
        if (_observedTab is null || sender is not Button btn || !Enum.TryParse<ChartTimeWindow>(btn.Tag?.ToString(), out var w)) return;
        _observedTab.ChartWindow = w;
        SyncAllControlsFromActiveTab();
    }

    private void ResetPortBtn_Click(object sender, RoutedEventArgs e)
    {
        if (_observedTab is null || sender is not Button btn || btn.Tag is not PortID pid) return;
        _ = _observedTab.SoftResetPortAsync(pid);
    }

    private void PortPowerToggle_Click(object sender, RoutedEventArgs e)
    {
        if (_isSyncingUi || _observedTab is null || sender is not CheckBox cb) return;
        if (cb.Tag is PortID pid) _observedTab.TogglePort(pid);
        else if (Enum.TryParse<PortID>(cb.Tag?.ToString(), out var parsed)) _observedTab.TogglePort(parsed);
    }

    private void PortDelayToggle_Click(object sender, RoutedEventArgs e)
    {
        if (_isSyncingUi || _observedTab is null || sender is not CheckBox cb) return;
        if (Enum.TryParse<PortID>(cb.Tag?.ToString(), out var pid))
            _observedTab.SetPortDelayEnabled(pid, cb.IsChecked == true);
    }

    private void PortTimerCombo_Changed(object sender, SelectionChangedEventArgs e)
    {
        if (_isSyncingUi || _observedTab is null || sender is not ComboBox cb || cb.SelectedIndex < 0) return;
        if (Enum.TryParse<PortID>(cb.Tag?.ToString(), out var pid))
            _observedTab.SetPortTimer(pid, TimerOptions[cb.SelectedIndex].Minutes);
    }

    private void ProtoSwitch_Click(object sender, RoutedEventArgs e)
    {
        if (_isSyncingUi || _observedTab is null) return;
        var ps = _observedTab.Settings.ProtocolSwitches;
        ps.C1UFCS = ProtoC1Ufcs.IsChecked == true;
        ps.C1PD = ProtoC1Pd.IsChecked == true;
        ps.C1PPS = ps.C1PD && ProtoC1Pps.IsChecked == true;
        ps.C2UFCS = ProtoC2Ufcs.IsChecked == true;
        ps.C2PD = ProtoC2Pd.IsChecked == true;
        ps.C2PPS = ps.C2PD && ProtoC2Pps.IsChecked == true;
        ps.C3UFCS = ProtoC3Ufcs.IsChecked == true;
        ps.C3SCP = ProtoC3Scp.IsChecked == true;
        ps.AUFCS = ProtoAUfcs.IsChecked == true;
        ps.ASCP = ProtoAScp.IsChecked == true;
        _observedTab.ApplyProtocolSwitches();
    }

    private void ScreenTimeoutCombo_Changed(object sender, SelectionChangedEventArgs e)
    {
        if (_isSyncingUi || _observedTab is null || ScreenTimeoutCombo.SelectedIndex < 0) return;
        _observedTab.SetScreenTimeout(ScreenTimeoutOptions[ScreenTimeoutCombo.SelectedIndex].Opt);
    }

    private void ScreenAutoOff_Click(object sender, RoutedEventArgs e)
    {
        if (_isSyncingUi || _observedTab is null) return;
        _observedTab.SetScreenOffWhileIdle(ScreenAutoOffToggle.IsChecked == true);
    }

    private void ScreenLock_Click(object sender, RoutedEventArgs e)
    {
        if (_isSyncingUi || _observedTab is null) return;
        _observedTab.SetScreenDirectionLock(ScreenLockToggle.IsChecked == true);
    }

    private void TftLang_Click(object sender, RoutedEventArgs e)
    {
        if (_observedTab is null || sender is not Button btn || !byte.TryParse(btn.Tag?.ToString(), out var v)) return;
        _observedTab.SetScreenLanguage((ScreenLanguageOption)v);
    }

    private void FactoryResetBtn_Click(object sender, RoutedEventArgs e)
    {
        if (_observedTab is null) return;
        var res = System.Windows.MessageBox.Show(
            _fleet.L10n.T("Khôi phục toàn bộ cài đặt củ sạc về mặc định?", "Reset all charger settings to factory defaults?"),
            "CUKTECH 10 Ultra",
            MessageBoxButton.YesNo,
            MessageBoxImage.Warning);
        if (res == MessageBoxResult.Yes)
            _ = _observedTab.FactoryResetSettingsAsync();
    }

    private void ScanBtn_Click(object sender, RoutedEventArgs e)
    {
        if (_observedTab is null) return;
        if (_observedTab.IsScanning) _observedTab.StopScanning();
        else _observedTab.StartScanning();
    }

    private void ConnectDiscovered_Click(object sender, RoutedEventArgs e)
    {
        if (_observedTab is null || sender is not FrameworkElement fe || fe.DataContext is not DiscoveredBLEDevice dev) return;
        var matched = _fleet.FindProfileByMac(dev.MacAddress);
        _ = _observedTab.ConnectToDeviceAsync(dev, matched);
    }

    private void ConnectProfileBtn_Click(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement fe && fe.DataContext is SavedChargerProfile profile)
            _fleet.OpenOrSelectTabForProfile(profile, autoConnect: true);
    }

    private void EditProfileBtn_Click(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement fe && fe.DataContext is SavedChargerProfile profile)
        {
            var dlg = new ManualTokenDialog(profile) { Owner = this };
            if (dlg.ShowDialog() == true && dlg.ResultProfile is not null)
                _fleet.UpsertProfile(dlg.ResultProfile);
        }
    }

    private void DeleteProfileBtn_Click(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement fe && fe.DataContext is SavedChargerProfile profile)
            _fleet.DeleteProfile(profile.Id);
    }

    private void ClearLogs_Click(object sender, RoutedEventArgs e) => _observedTab?.ClearLogs();
}
