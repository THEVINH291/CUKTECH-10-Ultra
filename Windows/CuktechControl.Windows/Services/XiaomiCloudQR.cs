using System.Buffers.Binary;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Windows.Media.Imaging;
using CuktechControl.Models;
using QRCoder;

namespace CuktechControl.Services;

public sealed record XiaomiServerOption(string Code, string Label)
{
    public string BaseUrl => Code == "cn" ? "https://api.io.mi.com/app" : $"https://{Code}.api.io.mi.com/app";
    public override string ToString() => Label;

    public static IReadOnlyList<XiaomiServerOption> All { get; } = new[]
    {
        new XiaomiServerOption("cn", "Trung Quốc (cn)"),
        new XiaomiServerOption("sg", "Singapore (sg)"),
        new XiaomiServerOption("de", "Châu Âu (de)"),
        new XiaomiServerOption("us", "Mỹ (us)"),
        new XiaomiServerOption("ru", "Nga (ru)"),
        new XiaomiServerOption("i2", "Ấn Độ (i2)")
    };
}

public sealed record XiaomiQRSession(string LoginUrl, string LpUrl, BitmapImage QrImage);

public sealed class XiaomiCloudQRClient : IDisposable
{
    private const string UserAgent = "Android-7.1.1-1.0.0-ONEPLUS A3010-136-7891234567890 APP/xiaomi.smarthome APPV/62830";
    private CookieContainer _cookies = new();
    private HttpClient _http;

    public XiaomiCloudQRClient()
    {
        _http = CreateFreshClient(_cookies);
    }

    private static HttpClient CreateFreshClient(CookieContainer cookies)
    {
        var handler = new HttpClientHandler
        {
            CookieContainer = cookies,
            UseCookies = true,
            AllowAutoRedirect = true,
            AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate
        };
        var client = new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(35) };
        client.DefaultRequestHeaders.TryAddWithoutValidation("User-Agent", UserAgent);
        return client;
    }

    public void ResetForNewAccount()
    {
        _http.Dispose();
        _cookies = new CookieContainer();
        _http = CreateFreshClient(_cookies);
    }

    public async Task<XiaomiQRSession> RequestQRSessionAsync(CancellationToken ct)
    {
        ResetForNewAccount();
        long dc = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
        var url = "https://account.xiaomi.com/longPolling/loginUrl"
                  + "?_qrsize=240"
                  + "&qs=%253Fsid%253Dxiaomiio%2526_json%253Dtrue"
                  + "&callback=https%3A%2F%2Fsts.api.io.mi.com%2Fsts"
                  + "&_hasLogo=false"
                  + "&sid=xiaomiio"
                  + "&serviceParam="
                  + "&_locale=zh_CN"
                  + $"&_dc={dc}";

        var raw = await _http.GetStringAsync(url, ct).ConfigureAwait(false);
        using var doc = ParseXiaomiJson(raw);
        var root = doc.RootElement;
        if (!root.TryGetProperty("code", out var codeEl) || codeEl.GetInt32() != 0)
            throw new InvalidOperationException("Không tạo được phiên QR Xiaomi.");

        var loginUrl = root.GetProperty("loginUrl").GetString() ?? throw new InvalidOperationException("Missing loginUrl.");
        var lpUrl = root.GetProperty("lp").GetString() ?? throw new InvalidOperationException("Missing lp URL.");
        var img = GenerateQrBitmap(loginUrl);
        return new XiaomiQRSession(loginUrl, lpUrl, img);
    }

    private sealed record XiaomiCreds(string UserId, string Ssecurity, string ServiceToken);

    public async Task<List<CloudDeviceInfo>> WaitForConfirmationAndFetchAsync(
        string lpUrl,
        XiaomiServerOption server,
        Action<string>? onStatus,
        CancellationToken ct)
    {
        var creds = await WaitForQrConfirmationAsync(lpUrl, ct).ConfigureAwait(false);
        onStatus?.Invoke($"Đăng nhập thành công! Đang tải danh sách thiết bị từ máy chủ {server.Code}…");
        return await FetchDevicesAsync(creds, server, ct).ConfigureAwait(false);
    }

    private async Task<XiaomiCreds> WaitForQrConfirmationAsync(string lpUrl, CancellationToken ct)
    {
        var deadline = DateTimeOffset.UtcNow.AddSeconds(180);
        while (DateTimeOffset.UtcNow < deadline)
        {
            ct.ThrowIfCancellationRequested();
            try
            {
                using var reqCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
                reqCts.CancelAfter(TimeSpan.FromSeconds(30));
                using var resp = await _http.GetAsync(lpUrl, reqCts.Token).ConfigureAwait(false);
                if (!resp.IsSuccessStatusCode) continue;

                var text = await resp.Content.ReadAsStringAsync(reqCts.Token).ConfigureAwait(false);
                using var doc = ParseXiaomiJson(text);
                var root = doc.RootElement;
                if (root.TryGetProperty("code", out var codeEl) && codeEl.GetInt32() == 0
                    && root.TryGetProperty("location", out var locEl))
                {
                    var location = locEl.GetString() ?? "";
                    var userId = root.TryGetProperty("userId", out var uidEl)
                        ? (uidEl.ValueKind == JsonValueKind.Number ? uidEl.GetInt64().ToString() : uidEl.GetString() ?? "")
                        : "";
                    var ssecurity = root.TryGetProperty("ssecurity", out var ssEl) ? ssEl.GetString() ?? "" : "";

                    using var locResp = await _http.GetAsync(location, ct).ConfigureAwait(false);
                    string? serviceToken = null;
                    foreach (Cookie c in _cookies.GetAllCookies())
                    {
                        if (c.Name == "serviceToken" && !string.IsNullOrEmpty(c.Value))
                        {
                            serviceToken = c.Value;
                            break;
                        }
                    }

                    if (string.IsNullOrEmpty(serviceToken))
                        throw new InvalidOperationException("Đăng nhập xong nhưng thiếu cookie serviceToken.");

                    return new XiaomiCreds(userId, ssecurity, serviceToken);
                }
            }
            catch (OperationCanceledException) when (!ct.IsCancellationRequested)
            {
                // Normal long-poll 30s timeout -> retry
            }
        }
        throw new TimeoutException("Hết thời gian chờ quét mã QR (180 giây).");
    }

    private async Task<List<CloudDeviceInfo>> FetchDevicesAsync(XiaomiCreds creds, XiaomiServerOption server, CancellationToken ct)
    {
        using var doc = await MiotPostAsync(
            "/home/device_list",
            new { getVirtualModel = false, getHuamiDevices = 0 },
            creds,
            server,
            ct).ConfigureAwait(false);

        if (!doc.RootElement.TryGetProperty("result", out var resultEl)
            || !resultEl.TryGetProperty("list", out var listEl)
            || listEl.ValueKind != JsonValueKind.Array)
            return new List<CloudDeviceInfo>();

        var cuktech = new List<CloudDeviceInfo>();
        var others = new List<CloudDeviceInfo>();

        foreach (var item in listEl.EnumerateArray())
        {
            var model = item.TryGetProperty("model", out var m) ? m.GetString() ?? "" : "";
            var did = item.TryGetProperty("did", out var d) ? d.GetString() ?? "" : "";
            var name = item.TryGetProperty("name", out var n) ? n.GetString() ?? model : model;
            var mac = (item.TryGetProperty("mac", out var mc) ? mc.GetString() ?? "" : "").ToUpperInvariant();
            var token = item.TryGetProperty("token", out var tk) ? tk.GetString() ?? "" : "";

            bool isCuktech = model.Contains("njcuk", StringComparison.OrdinalIgnoreCase)
                             || model.Contains("ad1204", StringComparison.OrdinalIgnoreCase)
                             || name.Contains("cuktech", StringComparison.OrdinalIgnoreCase);

            string beaconkey = "";
            if (isCuktech)
            {
                try
                {
                    using var bkDoc = await MiotPostAsync(
                        "/v2/device/blt_get_beaconkey",
                        new { did, pdid = 1 },
                        creds,
                        server,
                        ct).ConfigureAwait(false);
                    if (bkDoc.RootElement.TryGetProperty("result", out var bkRes)
                        && bkRes.TryGetProperty("beaconkey", out var bkEl))
                    {
                        beaconkey = bkEl.GetString() ?? "";
                    }
                }
                catch { /* fallback to token */ }
            }

            var info = new CloudDeviceInfo(did, name, model, mac, token, beaconkey);
            if (isCuktech) cuktech.Add(info);
            else if (!string.IsNullOrWhiteSpace(token)) others.Add(info);
        }

        return cuktech.Count > 0 ? cuktech : others;
    }

    private async Task<JsonDocument> MiotPostAsync(string path, object payload, XiaomiCreds creds, XiaomiServerOption server, CancellationToken ct)
    {
        var url = $"{server.BaseUrl}{path}";
        var nonce = GenerateNonce();
        var snonce = SignedNonce(creds.Ssecurity, nonce);
        var jsonStr = JsonSerializer.Serialize(payload);
        var encParams = GenerateEncParams(url, "POST", snonce, nonce, new Dictionary<string, string> { ["data"] = jsonStr });

        using var req = new HttpRequestMessage(HttpMethod.Post, url);
        req.Headers.TryAddWithoutValidation("User-Agent", UserAgent);
        req.Headers.TryAddWithoutValidation("x-xiaomi-protocal-flag-cli", "PROTOCAL-HTTP2");
        req.Headers.TryAddWithoutValidation("MIOT-ENCRYPT-ALGORITHM", "ENCRYPT-RC4");
        req.Headers.TryAddWithoutValidation("Accept-Encoding", "identity");

        var cookieHeader = string.Join("; ", new[]
        {
            $"userId={creds.UserId}",
            $"yetAnotherServiceToken={creds.ServiceToken}",
            $"serviceToken={creds.ServiceToken}",
            "locale=zh_CN",
            "timezone=GMT+08:00",
            "is_daylight=0",
            "dst_offset=0",
            "channel=MI_APP_STORE"
        });
        req.Headers.TryAddWithoutValidation("Cookie", cookieHeader);

        var bodyStr = string.Join("&", encParams.Select(kv => $"{Uri.EscapeDataString(kv.Key)}={Uri.EscapeDataString(kv.Value)}"));
        req.Content = new StringContent(bodyStr, Encoding.UTF8, "application/x-www-form-urlencoded");

        using var resp = await _http.SendAsync(req, ct).ConfigureAwait(false);
        var respText = (await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false)).Trim();

        var encBytes = Convert.FromBase64String(respText);
        var keyBytes = Convert.FromBase64String(snonce);
        var plain = Rc4Crypt(keyBytes, encBytes);
        return JsonDocument.Parse(plain);
    }

    private static JsonDocument ParseXiaomiJson(string text)
    {
        var clean = text.Trim();
        if (clean.StartsWith("&&&START&&&", StringComparison.Ordinal))
            clean = clean["&&&START&&&".Length..];
        return JsonDocument.Parse(clean);
    }

    private static string GenerateNonce()
    {
        var raw = new byte[12];
        RandomNumberGenerator.Fill(raw.AsSpan(0, 8));
        uint mins = (uint)(DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 60000);
        BinaryPrimitives.WriteUInt32BigEndian(raw.AsSpan(8, 4), mins);
        return Convert.ToBase64String(raw);
    }

    private static string SignedNonce(string ssecurity, string nonce)
    {
        var s = Convert.FromBase64String(ssecurity);
        var n = Convert.FromBase64String(nonce);
        var combined = new byte[s.Length + n.Length];
        s.CopyTo(combined, 0);
        n.CopyTo(combined, s.Length);
        return Convert.ToBase64String(SHA256.HashData(combined));
    }

    private static byte[] Rc4Crypt(byte[] key, byte[] data)
    {
        if (key.Length == 0) return data;
        var s = new byte[256];
        for (int idx = 0; idx < 256; idx++) s[idx] = (byte)idx;
        int j = 0;
        for (int idx = 0; idx < 256; idx++)
        {
            j = (j + s[idx] + key[idx % key.Length]) & 0xFF;
            (s[idx], s[j]) = (s[j], s[idx]);
        }

        int i = 0;
        j = 0;
        // Drop first 1024 keystream bytes (MiOT RC4-1024)
        for (int drop = 0; drop < 1024; drop++)
        {
            i = (i + 1) & 0xFF;
            j = (j + s[i]) & 0xFF;
            (s[i], s[j]) = (s[j], s[i]);
        }

        var output = new byte[data.Length];
        for (int k = 0; k < data.Length; k++)
        {
            i = (i + 1) & 0xFF;
            j = (j + s[i]) & 0xFF;
            (s[i], s[j]) = (s[j], s[i]);
            output[k] = (byte)(data[k] ^ s[(s[i] + s[j]) & 0xFF]);
        }
        return output;
    }

    private static string GenerateEncSignature(string uri, string method, string signedNonce, Dictionary<string, string> parameters)
    {
        var idx = uri.IndexOf("/app", StringComparison.Ordinal);
        var uriPath = idx >= 0 ? uri[(idx + 4)..] : uri;
        var parts = new List<string> { method.ToUpperInvariant(), uriPath };
        foreach (var k in parameters.Keys.OrderBy(x => x, StringComparer.Ordinal))
            parts.Add($"{k}={parameters[k]}");
        parts.Add(signedNonce);
        var joined = string.Join("&", parts);
        return Convert.ToBase64String(SHA1.HashData(Encoding.UTF8.GetBytes(joined)));
    }

    private static Dictionary<string, string> GenerateEncParams(string uri, string method, string signedNonce, string nonce, Dictionary<string, string> parameters)
    {
        var key = Convert.FromBase64String(signedNonce);
        var p = new Dictionary<string, string>(parameters);
        p["rc4_hash__"] = GenerateEncSignature(uri, method, signedNonce, p);

        var enc = new Dictionary<string, string>();
        foreach (var kv in p)
            enc[kv.Key] = Convert.ToBase64String(Rc4Crypt(key, Encoding.UTF8.GetBytes(kv.Value)));

        enc["signature"] = GenerateEncSignature(uri, method, signedNonce, enc);
        enc["ssecurity"] = "";
        enc["_nonce"] = nonce;
        return enc;
    }

    public static BitmapImage GenerateQrBitmap(string content)
    {
        using var gen = new QRCodeGenerator();
        using var data = gen.CreateQrCode(content, QRCodeGenerator.ECCLevel.M);
        using var qr = new PngByteQRCode(data);
        var pngBytes = qr.GetGraphic(8);

        var bmp = new BitmapImage();
        using var ms = new MemoryStream(pngBytes);
        bmp.BeginInit();
        bmp.CacheOption = BitmapCacheOption.OnLoad;
        bmp.StreamSource = ms;
        bmp.EndInit();
        bmp.Freeze();
        return bmp;
    }

    public void Dispose() => _http.Dispose();
}
