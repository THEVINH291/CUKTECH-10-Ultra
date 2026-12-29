using System.Buffers.Binary;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using CuktechControl.Models;

namespace CuktechControl.Crypto;

public static class MiBLEConstants
{
    public static readonly Guid ServiceFe95Guid = new("0000FE95-0000-1000-8000-00805F9B34FB");
    public const ushort Cuktech10UltraProductId = 0x660E;

    public const string CharFirmwareUuid = "0004";
    public const string CharAuthCtrlUuid = "0010";
    public const string CharAuthDataUuid = "0019";
    public const string CharSpecCmdUuid = "001A";
    public const string CharSpecNotifyUuid = "001B";

    public static string NormalizeUuid(Guid guid) => NormalizeUuid(guid.ToString());

    public static string NormalizeUuid(string uuidString)
    {
        var up = uuidString.Trim().ToUpperInvariant();
        if (up.Length == 36 && up.StartsWith("0000") && up.EndsWith("-0000-1000-8000-00805F9B34FB"))
            return up.Substring(4, 4);
        return up;
    }

    public static readonly byte[] AuthCmdLoginStart = { 0x24, 0x00, 0x00, 0x00 };
    public const byte AuthRspLoginOkPrefix = 0x21;

    public const byte ParcelTypeSpec = 0x00;
    public const byte ParcelTypeAppConfirm = 0x0A;
    public const byte ParcelTypeAppRand = 0x0B;
    public const byte ParcelTypeDevConfirm = 0x0C;
    public const byte ParcelTypeDevRand = 0x0D;

    public const byte SiidDeviceInfo = 1;
    public const byte SiidCharger = 2;

    public const ushort PiidManufacturer = 1;
    public const ushort PiidModel = 2;
    public const ushort PiidSerialNumber = 3;
    public const ushort PiidFirmwareRevision = 4;

    public const ushort PiidPortInfoC1 = 1;
    public const ushort PiidPortInfoC2 = 2;
    public const ushort PiidPortInfoC3 = 3;
    public const ushort PiidPortInfoA = 4;
    public const ushort PiidSceneMode = 5;
    public const ushort PiidScreenSaveTime = 6;
    public const ushort PiidDelayDownSetting = 8;
    public const ushort PiidDelayTimeC1 = 9;
    public const ushort PiidDelayTimeC2 = 10;
    public const ushort PiidDelayTimeC3 = 11;
    public const ushort PiidDelayTimeA = 12;
    public const ushort PiidScreenLanguage = 13;
    public const ushort PiidEnter = 14;
    public const ushort PiidUsbAAlwaysOn = 15;
    public const ushort PiidPortCtrl = 16;
    public const ushort PiidC1C2Protocol = 17;
    public const ushort PiidC3AProtocol = 18;
    public const ushort PiidScreenOffWhileIdle = 19;
    public const ushort PiidScreenDirectionLock = 20;
    public const ushort PiidProtocolCtlExtend = 21;

    public const byte AiidResetSetting = 1;
}

public sealed record MiBeaconAdvertisement(
    ushort FrameControl,
    ushort ProductId,
    byte FrameCounter,
    string? MacAddress,
    bool IsCuktech10Ultra)
{
    public static MiBeaconAdvertisement? Parse(ReadOnlySpan<byte> serviceData)
    {
        if (serviceData.Length < 5) return null;
        ushort frameControl = BinaryPrimitives.ReadUInt16LittleEndian(serviceData.Slice(0, 2));
        ushort productId = BinaryPrimitives.ReadUInt16LittleEndian(serviceData.Slice(2, 2));
        byte frameCounter = serviceData[4];

        bool hasMac = (frameControl & 0x0010) != 0;
        string? mac = null;
        if (hasMac && serviceData.Length >= 11)
        {
            var macBytes = serviceData.Slice(5, 6).ToArray();
            Array.Reverse(macBytes);
            mac = string.Join(":", macBytes.Select(b => b.ToString("X2")));
        }

        return new MiBeaconAdvertisement(
            frameControl,
            productId,
            frameCounter,
            mac,
            productId == MiBLEConstants.Cuktech10UltraProductId);
    }
}

/// <summary>
/// RFC 3610 AES-128-CCM supporting 4-byte MiBLE MIC tags reliably on all Windows 10/11 builds.
/// </summary>
public static class Aes128Ccm
{
    private static byte[] EncryptBlock(Aes aes, ReadOnlySpan<byte> block)
        => aes.EncryptEcb(block, PaddingMode.None);

    private static byte[] XorBlock(ReadOnlySpan<byte> a, ReadOnlySpan<byte> b)
    {
        var r = new byte[16];
        for (int i = 0; i < 16; i++) r[i] = (byte)(a[i] ^ b[i]);
        return r;
    }

    private static byte[] ComputeCbcMac(Aes aes, ReadOnlySpan<byte> nonce, ReadOnlySpan<byte> aad, ReadOnlySpan<byte> plaintext, int tagLength)
    {
        int l = 15 - nonce.Length;
        byte flags = 0;
        if (aad.Length > 0) flags |= 0x40;
        flags |= (byte)(((tagLength - 2) / 2) << 3);
        flags |= (byte)(l - 1);

        var b0 = new byte[16];
        b0[0] = flags;
        nonce.CopyTo(b0.AsSpan(1));
        int msgLen = plaintext.Length;
        for (int i = 0; i < l; i++)
        {
            b0[15 - i] = (byte)(msgLen & 0xFF);
            msgLen >>= 8;
        }

        var x = EncryptBlock(aes, b0);

        if (aad.Length > 0)
        {
            var aadEnc = new List<byte>(aad.Length + 18);
            if (aad.Length < 0xFF00)
            {
                aadEnc.Add((byte)((aad.Length >> 8) & 0xFF));
                aadEnc.Add((byte)(aad.Length & 0xFF));
            }
            else
            {
                aadEnc.Add(0xFF);
                aadEnc.Add(0xFE);
                aadEnc.Add((byte)((aad.Length >> 24) & 0xFF));
                aadEnc.Add((byte)((aad.Length >> 16) & 0xFF));
                aadEnc.Add((byte)((aad.Length >> 8) & 0xFF));
                aadEnc.Add((byte)(aad.Length & 0xFF));
            }
            aadEnc.AddRange(aad.ToArray());
            while (aadEnc.Count % 16 != 0) aadEnc.Add(0);

            var arr = aadEnc.ToArray();
            for (int offset = 0; offset < arr.Length; offset += 16)
            {
                x = EncryptBlock(aes, XorBlock(x, arr.AsSpan(offset, 16)));
            }
        }

        var block = new byte[16];
        for (int offset = 0; offset < plaintext.Length; offset += 16)
        {
            Array.Clear(block);
            int count = Math.Min(16, plaintext.Length - offset);
            plaintext.Slice(offset, count).CopyTo(block);
            x = EncryptBlock(aes, XorBlock(x, block));
        }

        return x[..tagLength];
    }

    private static byte[] CtrBlock(ReadOnlySpan<byte> nonce, int counter)
    {
        int l = 15 - nonce.Length;
        var a = new byte[16];
        a[0] = (byte)(l - 1);
        nonce.CopyTo(a.AsSpan(1));
        int ctr = counter;
        for (int i = 0; i < l; i++)
        {
            a[15 - i] = (byte)(ctr & 0xFF);
            ctr >>= 8;
        }
        return a;
    }

    public static (byte[] Ciphertext, byte[] Tag) Seal(byte[] plaintext, byte[] key, byte[] nonce, byte[]? aad = null, int tagLength = 4)
    {
        if (key.Length != 16) throw new ArgumentException("AES-128 key must be 16 bytes.");
        if (nonce.Length < 7 || nonce.Length > 13) throw new ArgumentException("Invalid CCM nonce length.");
        if (tagLength < 4 || tagLength > 16 || tagLength % 2 != 0) throw new ArgumentException("Invalid CCM tag length.");

        using var aes = Aes.Create();
        aes.Key = key;

        var rawTag = ComputeCbcMac(aes, nonce, aad ?? Array.Empty<byte>(), plaintext, tagLength);
        var s0 = EncryptBlock(aes, CtrBlock(nonce, 0));
        var tag = new byte[tagLength];
        for (int i = 0; i < tagLength; i++) tag[i] = (byte)(rawTag[i] ^ s0[i]);

        var ct = new byte[plaintext.Length];
        int counter = 1;
        for (int offset = 0; offset < plaintext.Length; offset += 16, counter++)
        {
            var si = EncryptBlock(aes, CtrBlock(nonce, counter));
            int count = Math.Min(16, plaintext.Length - offset);
            for (int i = 0; i < count; i++) ct[offset + i] = (byte)(plaintext[offset + i] ^ si[i]);
        }
        return (ct, tag);
    }

    public static byte[] Open(byte[] ciphertext, byte[] tag, byte[] key, byte[] nonce, byte[]? aad = null)
    {
        if (key.Length != 16) throw new ArgumentException("AES-128 key must be 16 bytes.");
        if (nonce.Length < 7 || nonce.Length > 13) throw new ArgumentException("Invalid CCM nonce length.");

        using var aes = Aes.Create();
        aes.Key = key;

        var pt = new byte[ciphertext.Length];
        int counter = 1;
        for (int offset = 0; offset < ciphertext.Length; offset += 16, counter++)
        {
            var si = EncryptBlock(aes, CtrBlock(nonce, counter));
            int count = Math.Min(16, ciphertext.Length - offset);
            for (int i = 0; i < count; i++) pt[offset + i] = (byte)(ciphertext[offset + i] ^ si[i]);
        }

        var s0 = EncryptBlock(aes, CtrBlock(nonce, 0));
        var expectedRaw = ComputeCbcMac(aes, nonce, aad ?? Array.Empty<byte>(), pt, tag.Length);

        int diff = 0;
        for (int i = 0; i < tag.Length; i++)
            diff |= (expectedRaw[i] ^ s0[i]) ^ tag[i];

        if (diff != 0) throw new CryptographicException("AES-128-CCM MIC authentication failed.");
        return pt;
    }
}

public sealed record MiBLESessionKeys(byte[] DevKey, byte[] AppKey, byte[] DevIv, byte[] AppIv);

public sealed class MiBLESession
{
    public MiBLESessionKeys? Keys { get; private set; }
    private uint _appCounter;

    public static byte[]? ParseHexToken(string? hex)
    {
        if (string.IsNullOrWhiteSpace(hex)) return null;
        var clean = hex.Trim().Replace(" ", "").Replace(":", "").Replace("-", "");
        if (clean.Length is not (24 or 32)) return null;
        try
        {
            return Convert.FromHexString(clean);
        }
        catch
        {
            return null;
        }
    }

    public static byte[] GenerateAppRand()
    {
        var bytes = new byte[16];
        RandomNumberGenerator.Fill(bytes);
        return bytes;
    }

    public MiBLESessionKeys DeriveKeys(byte[] token, byte[] appRand, byte[] devRand)
    {
        var salt = new byte[appRand.Length + devRand.Length];
        appRand.CopyTo(salt, 0);
        devRand.CopyTo(salt, appRand.Length);
        var info = Encoding.UTF8.GetBytes("mible-login-info");

        var okm = HKDF.DeriveKey(HashAlgorithmName.SHA256, token, 64, salt, info);
        Keys = new MiBLESessionKeys(
            okm[0..16],
            okm[16..32],
            okm[32..36],
            okm[36..40]);
        _appCounter = 0;
        return Keys;
    }

    public static byte[] ComputeHmac(byte[] key, byte[] message)
        => HMACSHA256.HashData(key, message);

    public static bool VerifyDevConfirm(byte[] devKey, byte[] devRand, byte[] appRand, byte[] devConfirm)
    {
        var msg = new byte[devRand.Length + appRand.Length];
        devRand.CopyTo(msg, 0);
        appRand.CopyTo(msg, devRand.Length);
        var expected = ComputeHmac(devKey, msg);
        return CryptographicOperations.FixedTimeEquals(expected, devConfirm);
    }

    public static byte[] ComputeAppConfirm(byte[] appKey, byte[] appRand, byte[] devRand)
    {
        var msg = new byte[appRand.Length + devRand.Length];
        appRand.CopyTo(msg, 0);
        devRand.CopyTo(msg, appRand.Length);
        return ComputeHmac(appKey, msg);
    }

    public byte[] EncryptToDevice(byte[] plaintext)
    {
        if (Keys is null) throw new InvalidOperationException("MiBLE session not initialized.");
        uint counter = unchecked(_appCounter++);

        var nonce = new byte[12];
        Keys.AppIv.CopyTo(nonce, 0);
        BinaryPrimitives.WriteUInt32LittleEndian(nonce.AsSpan(8, 4), counter);

        var (ct, tag) = Aes128Ccm.Seal(plaintext, Keys.AppKey, nonce, tagLength: 4);
        var outBuf = new byte[2 + ct.Length + tag.Length];
        BinaryPrimitives.WriteUInt16LittleEndian(outBuf.AsSpan(0, 2), (ushort)(counter & 0xFFFF));
        ct.CopyTo(outBuf, 2);
        tag.CopyTo(outBuf, 2 + ct.Length);
        return outBuf;
    }

    public byte[] DecryptFromDevice(byte[] payload)
    {
        if (Keys is null) throw new InvalidOperationException("MiBLE session not initialized.");
        if (payload.Length <= 6) throw new CryptographicException("Encrypted payload too short.");

        var nonce = new byte[12];
        Keys.DevIv.CopyTo(nonce, 0);
        nonce[8] = payload[0];
        nonce[9] = payload[1];

        var ct = payload[2..^4];
        var tag = payload[^4..];
        return Aes128Ccm.Open(ct, tag, Keys.DevKey, nonce);
    }
}

public sealed record ReceivedParcel(byte DataType, byte[] Payload);

public static class MiBLEParcelCodec
{
    public const int Dmtu = 18;
    public static readonly byte[] AckSuccess = { 0x00, 0x00, 0x01, 0x00 };
    public static readonly byte[] AckReady = { 0x00, 0x00, 0x01, 0x01 };
    public static readonly byte[] AckRetransmitPre = { 0x00, 0x00, 0x01, 0x05 };
    public static readonly byte[] AckSingleSuccess = { 0x00, 0x00, 0x03, 0x00 };

    public static byte[] EncodeCmdStart(byte dataType, ushort totalFrames)
    {
        var d = new byte[6];
        d[3] = dataType;
        BinaryPrimitives.WriteUInt16LittleEndian(d.AsSpan(4, 2), totalFrames);
        return d;
    }

    public static List<byte[]> SplitFrames(byte[] payload, int dmtu = Dmtu)
    {
        if (payload.Length == 0) return new List<byte[]> { new byte[] { 0x01, 0x00 } };
        var frames = new List<byte[]>();
        ushort seq = 1;
        for (int offset = 0; offset < payload.Length; offset += dmtu, seq++)
        {
            int len = Math.Min(dmtu, payload.Length - offset);
            var pkt = new byte[2 + len];
            BinaryPrimitives.WriteUInt16LittleEndian(pkt.AsSpan(0, 2), seq);
            Buffer.BlockCopy(payload, offset, pkt, 2, len);
            frames.Add(pkt);
        }
        return frames;
    }
}

public sealed class MiBLEParcelAssembler
{
    private bool _active;
    private byte _dataType;
    private ushort _expectedFrames;
    private readonly Dictionary<ushort, byte[]> _chunks = new();

    public void Reset()
    {
        _active = false;
        _dataType = 0;
        _expectedFrames = 0;
        _chunks.Clear();
    }

    public (byte[]? Ack, ReceivedParcel? Parcel) Feed(byte[] packet)
    {
        if (packet.Length < 2) return (null, null);
        ushort seq = BinaryPrimitives.ReadUInt16LittleEndian(packet.AsSpan(0, 2));

        if (seq == 0)
        {
            if (packet.Length < 4) return (null, null);
            byte cmd = packet[2];
            if (cmd == 0x00)
            {
                if (packet.Length < 6) return (null, null);
                _dataType = packet[3];
                _expectedFrames = BinaryPrimitives.ReadUInt16LittleEndian(packet.AsSpan(4, 2));
                _chunks.Clear();
                _active = _expectedFrames > 0;
                if (!_active) return (MiBLEParcelCodec.AckSuccess, new ReceivedParcel(_dataType, Array.Empty<byte>()));
                return (MiBLEParcelCodec.AckReady, null);
            }
            if (cmd == 0x02)
            {
                byte dt = packet[3];
                var payload = packet[4..];
                Reset();
                return (MiBLEParcelCodec.AckSingleSuccess, new ReceivedParcel(dt, payload));
            }
            return (null, null);
        }

        if (!_active) return (null, null);
        _chunks[seq] = packet[2..];
        if (_chunks.Count >= _expectedFrames)
        {
            for (ushort i = 1; i <= _expectedFrames; i++)
            {
                if (!_chunks.ContainsKey(i))
                {
                    var req = new byte[6];
                    MiBLEParcelCodec.AckRetransmitPre.CopyTo(req, 0);
                    BinaryPrimitives.WriteUInt16LittleEndian(req.AsSpan(4, 2), i);
                    return (req, null);
                }
            }
            using var ms = new MemoryStream();
            for (ushort i = 1; i <= _expectedFrames; i++)
            {
                var c = _chunks[i];
                ms.Write(c, 0, c.Length);
            }
            var parcel = new ReceivedParcel(_dataType, ms.ToArray());
            Reset();
            return (MiBLEParcelCodec.AckSuccess, parcel);
        }
        return (null, null);
    }
}

public sealed class MiBLEParcelChannel
{
    private readonly string _name;
    private readonly Func<byte[], Task> _writeFn;
    private readonly Action<ReceivedParcel>? _onParcel;
    private readonly MiBLEParcelAssembler _assembler = new();
    private readonly object _gate = new();

    private TaskCompletionSource<byte[]>? _ackWaiter;
    private readonly Queue<byte[]> _bufferedAcks = new();

    private readonly List<(byte? ExpectedType, TaskCompletionSource<ReceivedParcel> Tcs)> _rxWaiters = new();
    private readonly List<ReceivedParcel> _bufferedParcels = new();

    public MiBLEParcelChannel(string name, Func<byte[], Task> writeFn, Action<ReceivedParcel>? onParcel = null)
    {
        _name = name;
        _writeFn = writeFn;
        _onParcel = onParcel;
    }

    public void Reset()
    {
        lock (_gate)
        {
            _assembler.Reset();
            _bufferedAcks.Clear();
            _bufferedParcels.Clear();
            _ackWaiter?.TrySetCanceled();
            _ackWaiter = null;
            foreach (var w in _rxWaiters) w.Tcs.TrySetCanceled();
            _rxWaiters.Clear();
        }
    }

    public void HandleNotification(byte[] raw)
    {
        if (raw.Length >= 4 && raw[0] == 0x00 && raw[1] == 0x00 && (raw[2] == 0x01 || raw[2] == 0x03))
        {
            TaskCompletionSource<byte[]>? waiter;
            lock (_gate)
            {
                waiter = _ackWaiter;
                _ackWaiter = null;
                if (waiter is null) _bufferedAcks.Enqueue(raw);
            }
            waiter?.TrySetResult(raw);
            return;
        }

        byte[]? ack;
        ReceivedParcel? parcel;
        lock (_gate)
        {
            (ack, parcel) = _assembler.Feed(raw);
        }

        if (ack is not null)
        {
            _ = _writeFn(ack);
        }

        if (parcel is not null)
        {
            if (_onParcel is not null)
            {
                _onParcel(parcel);
                return;
            }

            TaskCompletionSource<ReceivedParcel>? matched = null;
            lock (_gate)
            {
                int idx = _rxWaiters.FindIndex(w => w.ExpectedType is null || w.ExpectedType == parcel.DataType);
                if (idx >= 0)
                {
                    matched = _rxWaiters[idx].Tcs;
                    _rxWaiters.RemoveAt(idx);
                }
                else
                {
                    _bufferedParcels.Add(parcel);
                }
            }
            matched?.TrySetResult(parcel);
        }
    }

    private async Task<byte[]> WaitForAckAsync(TimeSpan timeout, CancellationToken ct)
    {
        TaskCompletionSource<byte[]> tcs;
        lock (_gate)
        {
            if (_bufferedAcks.Count > 0) return _bufferedAcks.Dequeue();
            _ackWaiter?.TrySetCanceled();
            tcs = new TaskCompletionSource<byte[]>(TaskCreationOptions.RunContinuationsAsynchronously);
            _ackWaiter = tcs;
        }

        using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        cts.CancelAfter(timeout);
        using var reg = cts.Token.Register(() =>
        {
            lock (_gate)
            {
                if (_ackWaiter == tcs) _ackWaiter = null;
            }
            if (ct.IsCancellationRequested) tcs.TrySetCanceled(ct);
            else tcs.TrySetException(new TimeoutException($"[{_name}] Timeout waiting for ACK ({timeout.TotalSeconds:F0}s)."));
        });

        return await tcs.Task.ConfigureAwait(false);
    }

    public async Task<ReceivedParcel> ReceiveAsync(byte? expectedType = null, TimeSpan? timeout = null, CancellationToken ct = default)
    {
        var dur = timeout ?? TimeSpan.FromSeconds(8);
        TaskCompletionSource<ReceivedParcel> tcs;
        lock (_gate)
        {
            int idx = _bufferedParcels.FindIndex(p => expectedType is null || p.DataType == expectedType);
            if (idx >= 0)
            {
                var found = _bufferedParcels[idx];
                _bufferedParcels.RemoveAt(idx);
                return found;
            }
            tcs = new TaskCompletionSource<ReceivedParcel>(TaskCreationOptions.RunContinuationsAsynchronously);
            _rxWaiters.Add((expectedType, tcs));
        }

        using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        cts.CancelAfter(dur);
        using var reg = cts.Token.Register(() =>
        {
            lock (_gate)
            {
                _rxWaiters.RemoveAll(w => w.Tcs == tcs);
            }
            if (ct.IsCancellationRequested) tcs.TrySetCanceled(ct);
            else tcs.TrySetException(new TimeoutException($"[{_name}] Timeout waiting for parcel ({dur.TotalSeconds:F0}s)."));
        });

        return await tcs.Task.ConfigureAwait(false);
    }

    public async Task SendAsync(byte dataType, byte[] payload, TimeSpan? ackTimeout = null, CancellationToken ct = default)
    {
        var dur = ackTimeout ?? TimeSpan.FromSeconds(5);
        lock (_gate) { _bufferedAcks.Clear(); }

        var frames = MiBLEParcelCodec.SplitFrames(payload);
        var cmd = MiBLEParcelCodec.EncodeCmdStart(dataType, (ushort)frames.Count);
        await _writeFn(cmd).ConfigureAwait(false);

        var readyAck = await WaitForAckAsync(dur, ct).ConfigureAwait(false);
        if (!readyAck.AsSpan().SequenceEqual(MiBLEParcelCodec.AckReady))
            throw new IOException($"[{_name}] Expected READY (00000101), got {Convert.ToHexString(readyAck)}");

        int startIdx = 0;
        int retries = 0;
        while (true)
        {
            for (int i = startIdx; i < frames.Count; i++)
            {
                await _writeFn(frames[i]).ConfigureAwait(false);
                await Task.Delay(12, ct).ConfigureAwait(false);
            }

            var doneAck = await WaitForAckAsync(dur, ct).ConfigureAwait(false);
            if (doneAck.AsSpan().SequenceEqual(MiBLEParcelCodec.AckSuccess))
                return;

            if (doneAck.Length >= 6 && doneAck.AsSpan(0, 4).SequenceEqual(MiBLEParcelCodec.AckRetransmitPre))
            {
                if (++retries > 3) throw new IOException($"[{_name}] Exceeded retransmit limit.");
                ushort reqSeq = BinaryPrimitives.ReadUInt16LittleEndian(doneAck.AsSpan(4, 2));
                startIdx = Math.Max(0, reqSeq - 1);
                continue;
            }
            throw new IOException($"[{_name}] Unexpected ACK: {Convert.ToHexString(doneAck)}");
        }
    }
}

public enum SpecOpcode : byte
{
    SetProperties = 0x00,
    SetPropertiesRsp = 0x01,
    GetProperties = 0x02,
    GetPropertiesRsp = 0x03,
    PropertiesChanged = 0x04,
    Action = 0x05,
    ActionRsp = 0x06,
    EventOccurred = 0x07,
    ProtocolExchange = 0xF0
}

public enum SpecValueType : byte
{
    Bool = 0,
    UInt8 = 1,
    Int8 = 2,
    UInt16 = 3,
    Int16 = 4,
    UInt32 = 5,
    Int32 = 6,
    UInt64 = 7,
    Int64 = 8,
    Float = 9,
    String = 10,
    Raw = 15
}

public sealed record SpecValue(SpecValueType Type, object Value)
{
    public ulong? AsUInt64 => Value switch
    {
        bool b => b ? 1UL : 0UL,
        byte v => v,
        ushort v => v,
        uint v => v,
        int v => unchecked((ulong)v),
        _ => null
    };

    public bool? AsBool => Value switch
    {
        bool b => b,
        byte v => v != 0,
        ushort v => v != 0,
        uint v => v != 0,
        _ => null
    };

    public string? AsString => Value as string;
}

public sealed record PropertyReadReq(byte Siid, ushort Piid);

public sealed record PropertyWriteReq(byte Siid, ushort Piid, SpecValueType Type, byte[] EncodedBytes)
{
    public static PropertyWriteReq Bool(byte siid, ushort piid, bool value)
        => new(siid, piid, SpecValueType.Bool, new byte[] { value ? (byte)1 : (byte)0 });

    public static PropertyWriteReq UInt8(byte siid, ushort piid, byte value)
        => new(siid, piid, SpecValueType.UInt8, new byte[] { value });

    public static PropertyWriteReq UInt16(byte siid, ushort piid, ushort value)
    {
        var buf = new byte[2];
        BinaryPrimitives.WriteUInt16LittleEndian(buf, value);
        return new(siid, piid, SpecValueType.UInt16, buf);
    }

    public static PropertyWriteReq UInt32(byte siid, ushort piid, uint value)
    {
        var buf = new byte[4];
        BinaryPrimitives.WriteUInt32LittleEndian(buf, value);
        return new(siid, piid, SpecValueType.UInt32, buf);
    }
}

public sealed record DecodedPropertyValue(byte Siid, ushort Piid, short Code, SpecValue? Value);

public sealed record DecodedSpecFrame(byte Version, ushort Tid, SpecOpcode Opcode, List<DecodedPropertyValue> Properties);

public static class MIoTSpecCodec
{
    private static byte[] BuildFrame(byte version, ushort tid, SpecOpcode opcode, ReadOnlySpan<byte> body)
    {
        ushort totalLen = (ushort)(5 + body.Length);
        ushort header = (ushort)(((version & 0x0F) << 12) | (totalLen & 0x0FFF));
        var d = new byte[totalLen];
        BinaryPrimitives.WriteUInt16LittleEndian(d.AsSpan(0, 2), header);
        BinaryPrimitives.WriteUInt16LittleEndian(d.AsSpan(2, 2), tid);
        d[4] = (byte)opcode;
        body.CopyTo(d.AsSpan(5));
        return d;
    }

    public static byte[] EncodeProtocolExchange(ushort tid, byte version = 2)
        => BuildFrame(version, tid, SpecOpcode.ProtocolExchange, ReadOnlySpan<byte>.Empty);

    public static byte[] EncodeGetProperties(ushort tid, IReadOnlyList<PropertyReadReq> reqs, byte version = 2)
    {
        using var ms = new MemoryStream();
        ms.WriteByte((byte)reqs.Count);
        var pBuf = new byte[2];
        foreach (var r in reqs)
        {
            ms.WriteByte(r.Siid);
            BinaryPrimitives.WriteUInt16LittleEndian(pBuf, r.Piid);
            ms.Write(pBuf, 0, 2);
        }
        return BuildFrame(version, tid, SpecOpcode.GetProperties, ms.ToArray());
    }

    public static byte[] EncodeSetProperties(ushort tid, IReadOnlyList<PropertyWriteReq> reqs, byte version = 2)
    {
        using var ms = new MemoryStream();
        ms.WriteByte((byte)reqs.Count);
        var u16 = new byte[2];
        foreach (var r in reqs)
        {
            ms.WriteByte(r.Siid);
            BinaryPrimitives.WriteUInt16LittleEndian(u16, r.Piid);
            ms.Write(u16, 0, 2);
            ushort tl = (ushort)((((byte)r.Type & 0x0F) << 12) | (r.EncodedBytes.Length & 0x0FFF));
            BinaryPrimitives.WriteUInt16LittleEndian(u16, tl);
            ms.Write(u16, 0, 2);
            ms.Write(r.EncodedBytes, 0, r.EncodedBytes.Length);
        }
        return BuildFrame(version, tid, SpecOpcode.SetProperties, ms.ToArray());
    }

    public static byte[] EncodeAction(ushort tid, byte siid, byte aiid, byte version = 2)
        => BuildFrame(version, tid, SpecOpcode.Action, new byte[] { siid, aiid, 0x00 });

    private static SpecValue DecodeValue(SpecValueType type, ReadOnlySpan<byte> bytes) => type switch
    {
        SpecValueType.Bool => new(type, bytes.Length > 0 && bytes[0] != 0),
        SpecValueType.UInt8 => new(type, bytes.Length > 0 ? bytes[0] : (byte)0),
        SpecValueType.UInt16 => new(type, bytes.Length >= 2 ? BinaryPrimitives.ReadUInt16LittleEndian(bytes) : (ushort)(bytes.Length > 0 ? bytes[0] : 0)),
        SpecValueType.UInt32 => new(type, ReadLeUInt32(bytes)),
        SpecValueType.Int32 => new(type, unchecked((int)ReadLeUInt32(bytes))),
        SpecValueType.String => new(type, Encoding.UTF8.GetString(bytes)),
        _ => new(SpecValueType.Raw, bytes.ToArray())
    };

    private static uint ReadLeUInt32(ReadOnlySpan<byte> bytes)
    {
        uint v = 0;
        for (int i = 0; i < Math.Min(4, bytes.Length); i++) v |= (uint)bytes[i] << (8 * i);
        return v;
    }

    public static DecodedSpecFrame? DecodeFrame(byte[] data)
    {
        if (data.Length < 5) return null;
        ushort header = BinaryPrimitives.ReadUInt16LittleEndian(data.AsSpan(0, 2));
        ushort tid = BinaryPrimitives.ReadUInt16LittleEndian(data.AsSpan(2, 2));
        if (!Enum.IsDefined(typeof(SpecOpcode), data[4])) return null;
        var opcode = (SpecOpcode)data[4];

        byte version = (byte)((header >> 12) & 0x0F);
        int declaredLen = header & 0x0FFF;
        int endIdx = Math.Min(declaredLen, data.Length);
        var body = data.AsSpan(5, Math.Max(0, endIdx - 5));
        var props = new List<DecodedPropertyValue>();

        switch (opcode)
        {
            case SpecOpcode.ProtocolExchange:
            case SpecOpcode.ActionRsp:
            case SpecOpcode.EventOccurred:
                return new DecodedSpecFrame(version, tid, opcode, props);

            case SpecOpcode.SetPropertiesRsp:
                if (body.Length == 0) return new DecodedSpecFrame(version, tid, opcode, props);
                {
                    int count = body[0];
                    int offset = 1;
                    for (int i = 0; i < count && offset + 5 <= body.Length; i++)
                    {
                        byte siid = body[offset];
                        ushort piid = BinaryPrimitives.ReadUInt16LittleEndian(body.Slice(offset + 1, 2));
                        short code = BinaryPrimitives.ReadInt16LittleEndian(body.Slice(offset + 3, 2));
                        offset += 5;
                        props.Add(new DecodedPropertyValue(siid, piid, code, null));
                    }
                    return new DecodedSpecFrame(version, tid, opcode, props);
                }

            case SpecOpcode.GetPropertiesRsp:
                if (body.Length == 0) return new DecodedSpecFrame(version, tid, opcode, props);
                {
                    int count = body[0];
                    int offset = 1;
                    for (int i = 0; i < count && offset + 5 <= body.Length; i++)
                    {
                        byte siid = body[offset];
                        ushort piid = BinaryPrimitives.ReadUInt16LittleEndian(body.Slice(offset + 1, 2));
                        short code = BinaryPrimitives.ReadInt16LittleEndian(body.Slice(offset + 3, 2));
                        offset += 5;
                        if (code != 0)
                        {
                            props.Add(new DecodedPropertyValue(siid, piid, code, null));
                            continue;
                        }
                        if (offset + 2 > body.Length) break;
                        ushort tl = BinaryPrimitives.ReadUInt16LittleEndian(body.Slice(offset, 2));
                        offset += 2;
                        var vtype = Enum.IsDefined(typeof(SpecValueType), (byte)((tl >> 12) & 0x0F))
                            ? (SpecValueType)((tl >> 12) & 0x0F)
                            : SpecValueType.Raw;
                        int vlen = tl & 0x0FFF;
                        if (offset + vlen > body.Length) break;
                        var val = DecodeValue(vtype, body.Slice(offset, vlen));
                        offset += vlen;
                        props.Add(new DecodedPropertyValue(siid, piid, 0, val));
                    }
                    return new DecodedSpecFrame(version, tid, opcode, props);
                }

            case SpecOpcode.PropertiesChanged:
                if (body.Length == 0) return new DecodedSpecFrame(version, tid, opcode, props);
                {
                    int count = body[0];
                    int offset = 1;
                    for (int i = 0; i < count && offset + 5 <= body.Length; i++)
                    {
                        byte siid = body[offset];
                        ushort piid = BinaryPrimitives.ReadUInt16LittleEndian(body.Slice(offset + 1, 2));
                        ushort tl = BinaryPrimitives.ReadUInt16LittleEndian(body.Slice(offset + 3, 2));
                        offset += 5;
                        var vtype = Enum.IsDefined(typeof(SpecValueType), (byte)((tl >> 12) & 0x0F))
                            ? (SpecValueType)((tl >> 12) & 0x0F)
                            : SpecValueType.Raw;
                        int vlen = tl & 0x0FFF;
                        if (offset + vlen > body.Length) break;
                        var val = DecodeValue(vtype, body.Slice(offset, vlen));
                        offset += vlen;
                        props.Add(new DecodedPropertyValue(siid, piid, 0, val));
                    }
                    return new DecodedSpecFrame(version, tid, opcode, props);
                }

            default:
                return new DecodedSpecFrame(version, tid, opcode, props);
        }
    }
}

public static class CuktechBitfieldCodec
{
    private static readonly Dictionary<byte, string> ProtocolNames = new()
    {
        [0] = "NONE", [1] = "5V", [2] = "5V", [3] = "QC", [4] = "AFC",
        [5] = "FCP", [6] = "SCP", [7] = "PD", [8] = "PPS", [9] = "PPS", [10] = "UFCS"
    };

    public static (double V, double A, double W, byte Status, bool SharedC3A) DecodePortInfo(uint raw, PortID port)
    {
        double v = ((raw >> 24) & 0xFF) / 10.0;
        double a = ((raw >> 16) & 0xFF) / 10.0;
        byte status = (byte)(raw & 0xFF);
        double w = Math.Round(v * a, 1);
        return (v, a, w, status, port == PortID.C3 && status == 0x11);
    }

    public static ((string Proto, int MaxW) First, (string Proto, int MaxW) Second) DecodeDualProtocol(uint raw)
    {
        byte p1Id = (byte)((raw >> 24) & 0xFF);
        int p1W = (int)((raw >> 16) & 0xFF);
        byte p2Id = (byte)((raw >> 8) & 0xFF);
        int p2W = (int)(raw & 0xFF);
        return ((ProtocolNames.GetValueOrDefault(p1Id, "NONE"), p1W),
                (ProtocolNames.GetValueOrDefault(p2Id, "NONE"), p2W));
    }

    public static byte EncodePortMask(bool c1, bool c2, bool c3, bool a)
        => (byte)((c1 ? 0x01 : 0) | (c2 ? 0x02 : 0) | (c3 ? 0x04 : 0) | (a ? 0x08 : 0));

    public static void ApplyProtocolCtlExtend(uint raw, ExtendedProtocolSwitches target)
    {
        uint c1 = raw & 0xFF;
        uint c2 = (raw >> 8) & 0xFF;
        uint c3 = (raw >> 16) & 0xFF;
        uint a = (raw >> 24) & 0xFF;

        target.C1PD = (c1 & 0x01) != 0;
        target.C1PPS = (c1 & 0x02) != 0;
        target.C1UFCS = (c1 & 0x04) != 0;
        target.C2PD = (c2 & 0x01) != 0;
        target.C2PPS = (c2 & 0x02) != 0;
        target.C2UFCS = (c2 & 0x04) != 0;
        target.C3UFCS = (c3 & 0x01) != 0;
        target.C3SCP = (c3 & 0x02) != 0;
        target.AUFCS = (a & 0x01) != 0;
        target.ASCP = (a & 0x02) != 0;
    }

    public static uint EncodeProtocolCtlExtend(ExtendedProtocolSwitches s)
    {
        uint c1 = 0x08u | (s.C1UFCS ? 0x04u : 0u) | (s.C1PPS ? 0x02u : 0u) | (s.C1PD ? 0x01u : 0u);
        uint c2 = 0x08u | (s.C2UFCS ? 0x04u : 0u) | (s.C2PPS ? 0x02u : 0u) | (s.C2PD ? 0x01u : 0u);
        uint c3 = (s.C3SCP ? 0x02u : 0u) | (s.C3UFCS ? 0x01u : 0u);
        uint a = (s.ASCP ? 0x02u : 0u) | (s.AUFCS ? 0x01u : 0u);
        return (a << 24) | (c3 << 16) | (c2 << 8) | c1;
    }
}
