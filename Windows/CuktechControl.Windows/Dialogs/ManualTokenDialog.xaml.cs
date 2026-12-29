using System.Windows;
using System.Windows.Media;
using CuktechControl.Crypto;
using CuktechControl.Models;

namespace CuktechControl.Dialogs;

public partial class ManualTokenDialog : Window
{
    public SavedChargerProfile? ResultProfile { get; private set; }
    private readonly Guid _editingId;

    public ManualTokenDialog(SavedChargerProfile? existing = null)
    {
        InitializeComponent();
        _editingId = existing?.Id ?? Guid.NewGuid();
        if (existing is not null)
        {
            HeaderTxt.Text = "Chỉnh sửa hồ sơ củ sạc";
            NameBox.Text = existing.Name;
            AccountBox.Text = existing.AccountLabel;
            MacBox.Text = existing.NormalizedMac;
            TokenBox.Text = existing.TokenHex;
        }
        else
        {
            NameBox.Text = "CUKTECH 10 Ultra";
        }
        Validate();
    }

    private void TokenBox_TextChanged(object sender, System.Windows.Controls.TextChangedEventArgs e) => Validate();

    private void Validate()
    {
        bool ok = MiBLESession.ParseHexToken(TokenBox.Text) is not null;
        SaveBtn.IsEnabled = ok;
        ValidationTxt.Text = ok
            ? "Token hợp lệ (sẵn sàng xác thực MiBLE StandardAuth)."
            : "Cần đúng 24 hoặc 32 ký tự hex (12 hoặc 16 bytes).";
        ValidationTxt.Foreground = new SolidColorBrush(ok
            ? (Color)ColorConverter.ConvertFromString("#34D399")
            : (Color)ColorConverter.ConvertFromString("#FBBF24"));
    }

    private void Save_Click(object sender, RoutedEventArgs e)
    {
        var mac = SavedChargerProfile.NormalizeMac(MacBox.Text);
        ResultProfile = new SavedChargerProfile
        {
            Id = _editingId,
            Name = string.IsNullOrWhiteSpace(NameBox.Text) ? "CUKTECH 10 Ultra" : NameBox.Text.Trim(),
            AccountLabel = AccountBox.Text.Trim(),
            Mac = mac,
            BluetoothAddress = SavedChargerProfile.MacToUInt64(mac),
            TokenHex = TokenBox.Text.Trim().Replace(" ", "")
        };
        DialogResult = true;
        Close();
    }

    private void Cancel_Click(object sender, RoutedEventArgs e)
    {
        DialogResult = false;
        Close();
    }
}
