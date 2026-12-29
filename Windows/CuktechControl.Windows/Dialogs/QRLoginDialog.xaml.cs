using System.Windows;
using CuktechControl.Models;
using CuktechControl.Services;

namespace CuktechControl.Dialogs;

public partial class QRLoginDialog : Window
{
    private readonly XiaomiCloudQRClient _client = new();
    private CancellationTokenSource? _cts;

    public List<CloudDeviceInfo> FetchedDevices { get; private set; } = new();
    public string AccountLabel => AccountLabelBox.Text.Trim();

    public QRLoginDialog(AppLocalization l10n)
    {
        InitializeComponent();
        ServerCombo.ItemsSource = XiaomiServerOption.All;
        ServerCombo.SelectedIndex = 0;

        TitleTxt.Text = l10n.T("Lấy BLE Token bằng mã QR Mi Home", "Fetch BLE Token via Mi Home QR");
        SubtitleTxt.Text = l10n.T("Đăng nhập 1 lần để lấy Token — hỗ trợ quét nhiều tài khoản Xiaomi khác nhau.",
            "One-time sign-in to fetch BLE Token — supports multiple Xiaomi accounts.");
        StartBtn.Content = l10n.T("Tạo mã QR đăng nhập", "Generate QR Code");
    }

    private async void StartBtn_Click(object sender, RoutedEventArgs e)
    {
        _cts?.Cancel();
        _cts?.Dispose();
        _cts = new CancellationTokenSource();
        var ct = _cts.Token;

        var server = ServerCombo.SelectedItem as XiaomiServerOption ?? XiaomiServerOption.All[0];
        StartBtn.IsEnabled = false;
        QrFrame.Visibility = Visibility.Collapsed;
        PlaceholderTxt.Visibility = Visibility.Visible;
        PlaceholderTxt.Text = "Đang tạo mã QR…";
        StatusTxt.Text = "Đang kết nối máy chủ đăng nhập Xiaomi…";

        try
        {
            var session = await _client.RequestQRSessionAsync(ct);
            QrImage.Source = session.QrImage;
            QrFrame.Visibility = Visibility.Visible;
            PlaceholderTxt.Visibility = Visibility.Collapsed;
            StatusTxt.Text = "Mở app Mi Home trên điện thoại quét mã QR và xác nhận đăng nhập…";

            var devices = await _client.WaitForConfirmationAndFetchAsync(
                session.LpUrl,
                server,
                msg => Dispatcher.BeginInvoke(() => StatusTxt.Text = msg),
                ct);

            FetchedDevices = devices;
            if (devices.Count == 0)
            {
                StatusTxt.Text = $"Không thấy củ sạc CUKTECH trên máy chủ {server.Code}. Thử đổi máy chủ (thường là cn).";
                StartBtn.IsEnabled = true;
            }
            else
            {
                StatusTxt.Text = $"Tìm thấy {devices.Count} thiết bị! Đang nhập vào danh sách…";
                DialogResult = true;
                Close();
            }
        }
        catch (OperationCanceledException)
        {
            StatusTxt.Text = "Đã hủy phiên quét QR.";
            StartBtn.IsEnabled = true;
        }
        catch (Exception ex)
        {
            StatusTxt.Text = $"Lỗi: {ex.Message}";
            StartBtn.IsEnabled = true;
        }
    }

    private void CloseBtn_Click(object sender, RoutedEventArgs e)
    {
        _cts?.Cancel();
        DialogResult = false;
        Close();
    }

    protected override void OnClosed(EventArgs e)
    {
        _cts?.Cancel();
        _cts?.Dispose();
        _client.Dispose();
        base.OnClosed(e);
    }
}
