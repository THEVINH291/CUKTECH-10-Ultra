import Foundation
import CryptoKit
import CommonCrypto

// MARK: - MiBLE Protocol Constants (CUKTECH 10 Ultra / njcuk.fitting.ad1204)

enum MiBLEConstants {
    /// Xiaomi MiBLE Advertisement & GATT Service UUID (0xFE95)
    static let miBLEServiceUUID = "FE95"
    /// CUKTECH 10 Ultra Product ID (26126 / 0x660E)
    static let cuktech10UltraProductID: UInt16 = 0x660E

    // Exact MiBLE GATT Characteristics under 0xFE95 (normalized 4-char short UUIDs for CoreBluetooth)
    static let charFirmwareUUID   = "0004"
    static let charAuthCtrlUUID   = "0010"
    static let charAuthDataUUID   = "0019"
    static let charSpecCmdUUID    = "001A"
    static let charSpecNotifyUUID = "001B"

    /// Normalize either "0010" or "00000010-0000-1000-8000-00805F9B34FB" -> "0010"
    static func normalizeUUID(_ uuidString: String) -> String {
        let up = uuidString.uppercased()
        if up.count == 36, up.hasPrefix("0000"), up.hasSuffix("-0000-1000-8000-00805F9B34FB") {
            let start = up.index(up.startIndex, offsetBy: 4)
            let end = up.index(up.startIndex, offsetBy: 8)
            return String(up[start..<end])
        }
        return up
    }

    // Standard Auth control bytes on 0010
    static let authCmdLoginStart = Data([0x24, 0x00, 0x00, 0x00])
    static let authRspLoginOKPrefix: UInt8 = 0x21

    // Standard Auth parcel types on 0019
    static let parcelTypeSpec: UInt8       = 0x00
    static let parcelTypeAppConfirm: UInt8 = 0x0A
    static let parcelTypeAppRand: UInt8    = 0x0B
    static let parcelTypeDevConfirm: UInt8 = 0x0C
    static let parcelTypeDevRand: UInt8    = 0x0D

    // MIoT Service IDs
    static let siidDeviceInfo: UInt8 = 1
    static let siidCharger: UInt8 = 2

    // Service 1 PIIDs
    static let piidManufacturer: UInt16 = 1
    static let piidModel: UInt16 = 2
    static let piidSerialNumber: UInt16 = 3
    static let piidFirmwareRevision: UInt16 = 4

    // Service 2 PIIDs (CUKTECH 10 Ultra)
    static let piidPortInfoC1: UInt16 = 1
    static let piidPortInfoC2: UInt16 = 2
    static let piidPortInfoC3: UInt16 = 3
    static let piidPortInfoA: UInt16 = 4
    static let piidSceneMode: UInt16 = 5
    static let piidScreenSaveTime: UInt16 = 6
    static let piidProtocolCtrlV1: UInt16 = 7
    static let piidDelayDownSetting: UInt16 = 8
    static let piidDelayTimeC1: UInt16 = 9
    static let piidDelayTimeC2: UInt16 = 10
    static let piidDelayTimeC3: UInt16 = 11
    static let piidDelayTimeA: UInt16 = 12
    static let piidScreenLanguage: UInt16 = 13
    static let piidEnter: UInt16 = 14
    static let piidUSBAAlwaysOn: UInt16 = 15
    static let piidPortCtrl: UInt16 = 16
    static let piidC1C2Protocol: UInt16 = 17
    static let piidC3AProtocol: UInt16 = 18
    static let piidScreenOffWhileIdle: UInt16 = 19
    static let piidScreenDirectionLock: UInt16 = 20
    static let piidProtocolCtlExtend: UInt16 = 21

    static let aiidResetSetting: UInt8 = 1
}

// MARK: - MiBeacon 0xFE95 Advertisement Parser

struct MiBeaconAdvertisement {
    let frameControl: UInt16
    let productID: UInt16
    let frameCounter: UInt8
    let macAddress: String?
    let isCuktech10Ultra: Bool

    static func parse(serviceData: Data) -> MiBeaconAdvertisement? {
        guard serviceData.count >= 5 else { return nil }
        let bytes = [UInt8](serviceData)
        let frameControl = UInt16(bytes[0]) | (UInt16(bytes[1]) << 8)
        let productID = UInt16(bytes[2]) | (UInt16(bytes[3]) << 8)
        let frameCounter = bytes[4]

        let hasMAC = (frameControl & 0x0010) != 0
        var macString: String? = nil
        if hasMAC && bytes.count >= 11 {
            let macBytes = bytes[5..<11].reversed()
            macString = macBytes.map { String(format: "%02X", $0) }.joined(separator: ":")
        }

        return MiBeaconAdvertisement(
            frameControl: frameControl,
            productID: productID,
            frameCounter: frameCounter,
            macAddress: macString,
            isCuktech10Ultra: productID == MiBLEConstants.cuktech10UltraProductID
        )
    }
}

// MARK: - RFC 3610 AES-128-CCM (Hardware-accelerated via CommonCrypto AES-128)

enum AESCCMError: Error, LocalizedError {
    case invalidKeyLength
    case invalidNonceLength
    case invalidTagLength
    case cryptoFailure(CCCryptorStatus)
    case authenticationFailed

    var errorDescription: String? {
        switch self {
        case .invalidKeyLength: return "AES-128 key phải đúng 16 bytes."
        case .invalidNonceLength: return "AES-CCM nonce phải từ 7 đến 13 bytes."
        case .invalidTagLength: return "AES-CCM tag phải 4..16 bytes chẵn."
        case .cryptoFailure(let status): return "CommonCrypto lỗi mã \(status)."
        case .authenticationFailed: return "Xác thực AES-CCM MIC thất bại."
        }
    }
}

struct AES128CCM {
    private static func encryptBlock(_ block: [UInt8], key: [UInt8]) throws -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 16)
        var outLen: Int = 0
        let status = CCCrypt(
            CCOperation(kCCEncrypt),
            CCAlgorithm(kCCAlgorithmAES128),
            CCOptions(kCCOptionECBMode),
            key,
            kCCKeySizeAES128,
            nil,
            block,
            16,
            &out,
            16,
            &outLen
        )
        guard status == kCCSuccess else { throw AESCCMError.cryptoFailure(status) }
        return out
    }

    private static func xorBlock(_ a: [UInt8], _ b: [UInt8]) -> [UInt8] {
        var result = [UInt8](repeating: 0, count: 16)
        for i in 0..<16 { result[i] = a[i] ^ b[i] }
        return result
    }

    private static func computeCBCMAC(
        key: [UInt8],
        nonce: [UInt8],
        aad: [UInt8],
        plaintext: [UInt8],
        tagLength: Int
    ) throws -> [UInt8] {
        let l = 15 - nonce.count
        var flags: UInt8 = 0
        if !aad.isEmpty { flags |= 0x40 }
        flags |= UInt8(((tagLength - 2) / 2) << 3)
        flags |= UInt8(l - 1)

        var b0 = [UInt8](repeating: 0, count: 16)
        b0[0] = flags
        for i in 0..<nonce.count { b0[1 + i] = nonce[i] }
        var msgLen = plaintext.count
        for i in 0..<l {
            b0[15 - i] = UInt8(msgLen & 0xFF)
            msgLen >>= 8
        }

        var x = try encryptBlock(b0, key: key)

        if !aad.isEmpty {
            var aadEncoded: [UInt8] = []
            if aad.count < 0xFF00 {
                aadEncoded.append(UInt8((aad.count >> 8) & 0xFF))
                aadEncoded.append(UInt8(aad.count & 0xFF))
            } else {
                aadEncoded.append(contentsOf: [0xFF, 0xFE])
                aadEncoded.append(UInt8((aad.count >> 24) & 0xFF))
                aadEncoded.append(UInt8((aad.count >> 16) & 0xFF))
                aadEncoded.append(UInt8((aad.count >> 8) & 0xFF))
                aadEncoded.append(UInt8(aad.count & 0xFF))
            }
            aadEncoded.append(contentsOf: aad)
            while aadEncoded.count % 16 != 0 { aadEncoded.append(0) }

            for offset in stride(from: 0, to: aadEncoded.count, by: 16) {
                let block = Array(aadEncoded[offset..<(offset + 16)])
                x = try encryptBlock(xorBlock(x, block), key: key)
            }
        }

        var offset = 0
        while offset < plaintext.count {
            var block = [UInt8](repeating: 0, count: 16)
            let count = min(16, plaintext.count - offset)
            for i in 0..<count { block[i] = plaintext[offset + i] }
            x = try encryptBlock(xorBlock(x, block), key: key)
            offset += 16
        }

        return Array(x.prefix(tagLength))
    }

    private static func ctrBlock(nonce: [UInt8], counter: Int) -> [UInt8] {
        let l = 15 - nonce.count
        var a = [UInt8](repeating: 0, count: 16)
        a[0] = UInt8(l - 1)
        for i in 0..<nonce.count { a[1 + i] = nonce[i] }
        var ctr = counter
        for i in 0..<l {
            a[15 - i] = UInt8(ctr & 0xFF)
            ctr >>= 8
        }
        return a
    }

    static func seal(
        plaintext: Data,
        key: Data,
        nonce: Data,
        aad: Data = Data(),
        tagLength: Int = 4
    ) throws -> (ciphertext: Data, tag: Data) {
        guard key.count == 16 else { throw AESCCMError.invalidKeyLength }
        guard (7...13).contains(nonce.count) else { throw AESCCMError.invalidNonceLength }
        guard [4, 6, 8, 10, 12, 14, 16].contains(tagLength) else { throw AESCCMError.invalidTagLength }

        let keyBytes = [UInt8](key)
        let nonceBytes = [UInt8](nonce)
        let ptBytes = [UInt8](plaintext)

        let rawTag = try computeCBCMAC(
            key: keyBytes,
            nonce: nonceBytes,
            aad: [UInt8](aad),
            plaintext: ptBytes,
            tagLength: tagLength
        )

        let s0 = try encryptBlock(ctrBlock(nonce: nonceBytes, counter: 0), key: keyBytes)
        var tag = [UInt8](repeating: 0, count: tagLength)
        for i in 0..<tagLength { tag[i] = rawTag[i] ^ s0[i] }

        var ct = [UInt8](repeating: 0, count: ptBytes.count)
        var counter = 1
        var offset = 0
        while offset < ptBytes.count {
            let si = try encryptBlock(ctrBlock(nonce: nonceBytes, counter: counter), key: keyBytes)
            let count = min(16, ptBytes.count - offset)
            for i in 0..<count { ct[offset + i] = ptBytes[offset + i] ^ si[i] }
            offset += 16
            counter += 1
        }

        return (Data(ct), Data(tag))
    }

    static func open(
        ciphertext: Data,
        tag: Data,
        key: Data,
        nonce: Data,
        aad: Data = Data()
    ) throws -> Data {
        guard key.count == 16 else { throw AESCCMError.invalidKeyLength }
        guard (7...13).contains(nonce.count) else { throw AESCCMError.invalidNonceLength }
        guard [4, 6, 8, 10, 12, 14, 16].contains(tag.count) else { throw AESCCMError.invalidTagLength }

        let keyBytes = [UInt8](key)
        let nonceBytes = [UInt8](nonce)
        let ctBytes = [UInt8](ciphertext)
        let tagBytes = [UInt8](tag)

        var pt = [UInt8](repeating: 0, count: ctBytes.count)
        var counter = 1
        var offset = 0
        while offset < ctBytes.count {
            let si = try encryptBlock(ctrBlock(nonce: nonceBytes, counter: counter), key: keyBytes)
            let count = min(16, ctBytes.count - offset)
            for i in 0..<count { pt[offset + i] = ctBytes[offset + i] ^ si[i] }
            offset += 16
            counter += 1
        }

        let s0 = try encryptBlock(ctrBlock(nonce: nonceBytes, counter: 0), key: keyBytes)
        let expectedRaw = try computeCBCMAC(
            key: keyBytes,
            nonce: nonceBytes,
            aad: [UInt8](aad),
            plaintext: pt,
            tagLength: tagBytes.count
        )

        var diff: UInt8 = 0
        for i in 0..<tagBytes.count {
            diff |= (expectedRaw[i] ^ s0[i]) ^ tagBytes[i]
        }
        guard diff == 0 else { throw AESCCMError.authenticationFailed }

        return Data(pt)
    }
}

// MARK: - MiBLE Standard Auth Session Keys & MscCipher

struct MiBLESessionKeys {
    let devKey: Data   // okm[0..<16]
    let appKey: Data   // okm[16..<32]
    let devIV: Data    // okm[32..<36]
    let appIV: Data    // okm[36..<40]
}

final class MiBLESession {
    private(set) var keys: MiBLESessionKeys?
    private var appCounter: UInt32 = 0

    static func parseHexToken(_ hex: String) -> Data? {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")
        guard cleaned.count == 24 || cleaned.count == 32 else { return nil }
        let byteCount = cleaned.count / 2
        var data = Data(capacity: byteCount)
        var idx = cleaned.startIndex
        for _ in 0..<byteCount {
            let next = cleaned.index(idx, offsetBy: 2)
            guard let byte = UInt8(cleaned[idx..<next], radix: 16) else { return nil }
            data.append(byte)
            idx = next
        }
        return data
    }

    static func generateAppRand() -> Data {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, 16, &bytes)
        return Data(bytes)
    }

    func deriveKeys(token: Data, appRand: Data, devRand: Data) -> MiBLESessionKeys {
        let salt = appRand + devRand
        let info = Data("mible-login-info".utf8)
        let derived = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: token),
            salt: salt,
            info: info,
            outputByteCount: 64
        )
        let okm = derived.withUnsafeBytes { Data($0) }
        let k = MiBLESessionKeys(
            devKey: Data(okm[0..<16]),
            appKey: Data(okm[16..<32]),
            devIV: Data(okm[32..<36]),
            appIV: Data(okm[36..<40])
        )
        self.keys = k
        self.appCounter = 0
        return k
    }

    static func computeHMAC(key: Data, message: Data) -> Data {
        let mac = HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: key))
        return Data(mac)
    }

    static func verifyDevConfirm(devKey: Data, devRand: Data, appRand: Data, devConfirm: Data) -> Bool {
        let expected = computeHMAC(key: devKey, message: devRand + appRand)
        guard expected.count == devConfirm.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<expected.count { diff |= expected[i] ^ devConfirm[i] }
        return diff == 0
    }

    static func computeAppConfirm(appKey: Data, appRand: Data, devRand: Data) -> Data {
        computeHMAC(key: appKey, message: appRand + devRand)
    }

    /// Outbound encryption: Nonce = app_iv(4B) || 00000000(4B) || counter(u32_LE)
    /// Output = counter_lo2(u16_LE) || ciphertext || tag(4B)
    func encryptToDevice(_ plaintext: Data) throws -> Data {
        guard let keys else { throw AESCCMError.authenticationFailed }
        let counter = appCounter
        appCounter &+= 1

        var nonce = Data(count: 12)
        nonce.replaceSubrange(0..<4, with: keys.appIV)
        var leCounter = counter.littleEndian
        withUnsafeBytes(of: &leCounter) { nonce.replaceSubrange(8..<12, with: $0) }

        let (ct, tag) = try AES128CCM.seal(plaintext: plaintext, key: keys.appKey, nonce: nonce, tagLength: 4)
        var out = Data()
        var seq16 = UInt16(counter & 0xFFFF).littleEndian
        withUnsafeBytes(of: &seq16) { out.append(contentsOf: $0) }
        out.append(ct)
        out.append(tag)
        return out
    }

    /// Inbound decryption: Input = counter_lo2(2B) || ciphertext || tag(4B)
    /// Nonce = dev_iv(4B) || 00000000(4B) || counter_lo2(2B) || 0000(2B)
    func decryptFromDevice(_ payload: Data) throws -> Data {
        guard let keys else { throw AESCCMError.authenticationFailed }
        guard payload.count > 6 else { throw AESCCMError.authenticationFailed }

        let counterLo2 = payload[0..<2]
        let ct = payload[2..<(payload.count - 4)]
        let tag = payload[(payload.count - 4)..<payload.count]

        var nonce = Data(count: 12)
        nonce.replaceSubrange(0..<4, with: keys.devIV)
        nonce.replaceSubrange(8..<10, with: counterLo2)

        return try AES128CCM.open(ciphertext: Data(ct), tag: Data(tag), key: keys.devKey, nonce: nonce)
    }
}

// MARK: - MiBLE Parcel Framing Layer (0019 / 001A / 001B)

struct ReceivedParcel {
    let dataType: UInt8
    let payload: Data
}

enum MiBLEParcelCodec {
    static let dmtu = 18
    static let ackSuccess       = Data([0x00, 0x00, 0x01, 0x00])
    static let ackReady         = Data([0x00, 0x00, 0x01, 0x01])
    static let ackBusy          = Data([0x00, 0x00, 0x01, 0x02])
    static let ackTimeout       = Data([0x00, 0x00, 0x01, 0x03])
    static let ackCancel        = Data([0x00, 0x00, 0x01, 0x04])
    static let ackRetransmitPre = Data([0x00, 0x00, 0x01, 0x05])
    static let ackSingleSuccess = Data([0x00, 0x00, 0x03, 0x00])

    static func encodeCmdStart(dataType: UInt8, totalFrames: UInt16) -> Data {
        var d = Data([0x00, 0x00, 0x00, dataType])
        var le = totalFrames.littleEndian
        withUnsafeBytes(of: &le) { d.append(contentsOf: $0) }
        return d
    }

    static func splitFrames(_ payload: Data, dmtu: Int = dmtu) -> [Data] {
        if payload.isEmpty {
            return [Data([0x01, 0x00])]
        }
        var frames: [Data] = []
        var offset = 0
        var seq: UInt16 = 1
        while offset < payload.count {
            let end = min(offset + dmtu, payload.count)
            var pkt = Data()
            var leSeq = seq.littleEndian
            withUnsafeBytes(of: &leSeq) { pkt.append(contentsOf: $0) }
            pkt.append(payload[offset..<end])
            frames.append(pkt)
            offset = end
            seq += 1
        }
        return frames
    }
}

final class MiBLEParcelAssembler {
    private var active = false
    private var dataType: UInt8 = 0
    private var expectedFrames: UInt16 = 0
    private var chunks: [UInt16: Data] = [:]

    func reset() {
        active = false
        dataType = 0
        expectedFrames = 0
        chunks.removeAll()
    }

    func feed(_ packet: Data) -> (ack: Data?, parcel: ReceivedParcel?) {
        guard packet.count >= 2 else { return (nil, nil) }
        let bytes = [UInt8](packet)
        let seq = UInt16(bytes[0]) | (UInt16(bytes[1]) << 8)

        if seq == 0 {
            guard bytes.count >= 4 else { return (nil, nil) }
            let cmd = bytes[2]
            if cmd == 0x00 {
                guard bytes.count >= 6 else { return (nil, nil) }
                dataType = bytes[3]
                expectedFrames = UInt16(bytes[4]) | (UInt16(bytes[5]) << 8)
                chunks.removeAll()
                active = expectedFrames > 0
                if !active {
                    return (MiBLEParcelCodec.ackSuccess, ReceivedParcel(dataType: dataType, payload: Data()))
                }
                return (MiBLEParcelCodec.ackReady, nil)
            }
            if cmd == 0x02 {
                let dt = bytes[3]
                let payload = Data(bytes[4...])
                reset()
                return (MiBLEParcelCodec.ackSingleSuccess, ReceivedParcel(dataType: dt, payload: payload))
            }
            return (nil, nil)
        }

        guard active else { return (nil, nil) }
        chunks[seq] = Data(bytes[2...])
        if chunks.count >= Int(expectedFrames) {
            for i in 1...expectedFrames {
                if chunks[i] == nil {
                    var req = MiBLEParcelCodec.ackRetransmitPre
                    var le = i.littleEndian
                    withUnsafeBytes(of: &le) { req.append(contentsOf: $0) }
                    return (req, nil)
                }
            }
            var full = Data()
            for i in 1...expectedFrames {
                if let c = chunks[i] { full.append(c) }
            }
            let parcel = ReceivedParcel(dataType: dataType, payload: full)
            reset()
            return (MiBLEParcelCodec.ackSuccess, parcel)
        }
        return (nil, nil)
    }
}

/// Async MiBLE Parcel Channel for a single BLE GATT characteristic
@MainActor
final class MiBLEParcelChannel {
    let name: String
    private let writeFn: (Data) -> Void
    private let onParcel: ((ReceivedParcel) -> Void)?
    private let assembler = MiBLEParcelAssembler()

    private var ackWaiter: CheckedContinuation<Data, Error>?
    private var ackTimeoutTask: Task<Void, Never>?
    private var bufferedAcks: [Data] = []

    private var rxWaiters: [(id: UUID, expectedType: UInt8?, cont: CheckedContinuation<ReceivedParcel, Error>, timeout: Task<Void, Never>)] = []
    private var bufferedParcels: [ReceivedParcel] = []

    init(name: String, writeFn: @escaping (Data) -> Void, onParcel: ((ReceivedParcel) -> Void)? = nil) {
        self.name = name
        self.writeFn = writeFn
        self.onParcel = onParcel
    }

    func reset() {
        assembler.reset()
        bufferedAcks.removeAll()
        bufferedParcels.removeAll()
        ackTimeoutTask?.cancel()
        ackTimeoutTask = nil
        if let w = ackWaiter {
            ackWaiter = nil
            w.resume(throwing: CancellationError())
        }
        let waiters = rxWaiters
        rxWaiters.removeAll()
        for item in waiters {
            item.timeout.cancel()
            item.cont.resume(throwing: CancellationError())
        }
    }

    func handleNotification(_ raw: Data) {
        let bytes = [UInt8](raw)
        if bytes.count >= 4 && bytes[0] == 0x00 && bytes[1] == 0x00 && (bytes[2] == 0x01 || bytes[2] == 0x03) {
            if let waiter = ackWaiter {
                ackWaiter = nil
                ackTimeoutTask?.cancel()
                ackTimeoutTask = nil
                waiter.resume(returning: raw)
            } else {
                bufferedAcks.append(raw)
            }
            return
        }

        let (ack, parcel) = assembler.feed(raw)
        if let ack {
            writeFn(ack)
        }
        if let parcel {
            if let onParcel {
                onParcel(parcel)
            } else if let idx = rxWaiters.firstIndex(where: { $0.expectedType == nil || $0.expectedType == parcel.dataType }) {
                let waiter = rxWaiters.remove(at: idx)
                waiter.timeout.cancel()
                waiter.cont.resume(returning: parcel)
            } else {
                bufferedParcels.append(parcel)
            }
        }
    }

    private func waitForAck(timeoutSeconds: Double = 5.0) async throws -> Data {
        if !bufferedAcks.isEmpty {
            return bufferedAcks.removeFirst()
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                // Cancel any stray previous waiter
                if let prev = self.ackWaiter {
                    self.ackWaiter = nil
                    self.ackTimeoutTask?.cancel()
                    prev.resume(throwing: CancellationError())
                }
                self.ackWaiter = cont
                self.ackTimeoutTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(timeoutSeconds))
                    guard let self, let pending = self.ackWaiter else { return }
                    self.ackWaiter = nil
                    self.ackTimeoutTask = nil
                    pending.resume(throwing: NSError(
                        domain: "MiBLEParcel",
                        code: -1001,
                        userInfo: [NSLocalizedDescriptionKey: "[\(self.name)] Hết thời gian chờ ACK từ củ sạc (\(Int(timeoutSeconds))s)."]
                    ))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, let pending = self.ackWaiter else { return }
                self.ackWaiter = nil
                self.ackTimeoutTask?.cancel()
                self.ackTimeoutTask = nil
                pending.resume(throwing: CancellationError())
            }
        }
    }

    func receive(expectedType: UInt8? = nil, timeoutSeconds: Double = 8.0) async throws -> ReceivedParcel {
        if let idx = bufferedParcels.firstIndex(where: { expectedType == nil || $0.dataType == expectedType }) {
            return bufferedParcels.remove(at: idx)
        }
        let waiterID = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                let timeout = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(timeoutSeconds))
                    guard let self, let idx = self.rxWaiters.firstIndex(where: { $0.id == waiterID }) else { return }
                    let entry = self.rxWaiters.remove(at: idx)
                    entry.cont.resume(throwing: NSError(
                        domain: "MiBLEParcel",
                        code: -1002,
                        userInfo: [NSLocalizedDescriptionKey: "[\(self.name)] Hết thời gian chờ gói dữ liệu từ củ sạc (\(Int(timeoutSeconds))s)."]
                    ))
                }
                self.rxWaiters.append((waiterID, expectedType, cont, timeout))
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, let idx = self.rxWaiters.firstIndex(where: { $0.id == waiterID }) else { return }
                let entry = self.rxWaiters.remove(at: idx)
                entry.timeout.cancel()
                entry.cont.resume(throwing: CancellationError())
            }
        }
    }

    func send(dataType: UInt8, payload: Data, ackTimeout: Double = 5.0) async throws {
        bufferedAcks.removeAll()
        let frames = MiBLEParcelCodec.splitFrames(payload)
        let cmd = MiBLEParcelCodec.encodeCmdStart(dataType: dataType, totalFrames: UInt16(frames.count))
        writeFn(cmd)

        let readyAck = try await waitForAck(timeoutSeconds: ackTimeout)
        guard readyAck == MiBLEParcelCodec.ackReady else {
            throw NSError(domain: "MiBLEParcel", code: 1, userInfo: [NSLocalizedDescriptionKey: "[\(name)] Chờ READY (00000101), nhận \(readyAck.hexString)"])
        }

        var startIdx = 0
        var retries = 0
        while true {
            for frame in frames[startIdx...] {
                writeFn(frame)
                try await Task.sleep(for: .milliseconds(12))
            }
            let doneAck = try await waitForAck(timeoutSeconds: ackTimeout)
            if doneAck == MiBLEParcelCodec.ackSuccess {
                return
            }
            if doneAck.starts(with: MiBLEParcelCodec.ackRetransmitPre) && doneAck.count >= 6 {
                retries += 1
                if retries > 3 {
                    throw NSError(domain: "MiBLEParcel", code: 2, userInfo: [NSLocalizedDescriptionKey: "[\(name)] Vượt quá số lần gửi lại."])
                }
                let bytes = [UInt8](doneAck)
                let reqSeq = Int(UInt16(bytes[4]) | (UInt16(bytes[5]) << 8))
                startIdx = max(0, reqSeq - 1)
                continue
            }
            throw NSError(domain: "MiBLEParcel", code: 3, userInfo: [NSLocalizedDescriptionKey: "[\(name)] ACK không mong đợi: \(doneAck.hexString)"])
        }
    }
}

// MARK: - MIoT-BLE Spec v2 Binary Codec

enum SpecOpcode: UInt8 {
    case setProperties = 0x00
    case setPropertiesRsp = 0x01
    case getProperties = 0x02
    case getPropertiesRsp = 0x03
    case propertiesChanged = 0x04
    case action = 0x05
    case actionRsp = 0x06
    case eventOccured = 0x07
    case protocolExchange = 0xF0
}

enum SpecValueType: UInt8 {
    case bool = 0
    case uint8 = 1
    case int8 = 2
    case uint16 = 3
    case int16 = 4
    case uint32 = 5
    case int32 = 6
    case uint64 = 7
    case int64 = 8
    case float = 9
    case string = 10
    case raw = 15
}

enum SpecValue {
    case bool(Bool)
    case uint8(UInt8)
    case uint16(UInt16)
    case uint32(UInt32)
    case int32(Int32)
    case string(String)
    case raw(Data)

    var asUInt64: UInt64? {
        switch self {
        case .bool(let b): return b ? 1 : 0
        case .uint8(let v): return UInt64(v)
        case .uint16(let v): return UInt64(v)
        case .uint32(let v): return UInt64(v)
        case .int32(let v): return UInt64(bitPattern: Int64(v))
        default: return nil
        }
    }

    var asBool: Bool? {
        switch self {
        case .bool(let b): return b
        case .uint8(let v): return v != 0
        case .uint16(let v): return v != 0
        case .uint32(let v): return v != 0
        default: return nil
        }
    }

    var asString: String? {
        if case .string(let s) = self { return s }
        return nil
    }
}

struct PropertyReadReq {
    let siid: UInt8
    let piid: UInt16
}

struct PropertyWriteReq {
    let siid: UInt8
    let piid: UInt16
    let type: SpecValueType
    let encodedBytes: Data

    static func bool(_ siid: UInt8, _ piid: UInt16, _ value: Bool) -> PropertyWriteReq {
        PropertyWriteReq(siid: siid, piid: piid, type: .bool, encodedBytes: Data([value ? 1 : 0]))
    }

    static func uint8(_ siid: UInt8, _ piid: UInt16, _ value: UInt8) -> PropertyWriteReq {
        PropertyWriteReq(siid: siid, piid: piid, type: .uint8, encodedBytes: Data([value]))
    }

    static func uint16(_ siid: UInt8, _ piid: UInt16, _ value: UInt16) -> PropertyWriteReq {
        var le = value.littleEndian
        return PropertyWriteReq(siid: siid, piid: piid, type: .uint16, encodedBytes: Data(bytes: &le, count: 2))
    }

    static func uint32(_ siid: UInt8, _ piid: UInt16, _ value: UInt32) -> PropertyWriteReq {
        var le = value.littleEndian
        return PropertyWriteReq(siid: siid, piid: piid, type: .uint32, encodedBytes: Data(bytes: &le, count: 4))
    }
}

struct DecodedPropertyValue {
    let siid: UInt8
    let piid: UInt16
    let code: Int16
    let value: SpecValue?
}

struct DecodedSpecFrame {
    let version: UInt8
    let tid: UInt16
    let opcode: SpecOpcode
    let properties: [DecodedPropertyValue]
}

enum MIoTSpecCodec {
    private static func buildFrame(version: UInt8, tid: UInt16, opcode: SpecOpcode, body: Data) -> Data {
        let totalLen = UInt16(5 + body.count)
        let header: UInt16 = ((UInt16(version & 0x0F)) << 12) | (totalLen & 0x0FFF)
        var d = Data()
        var hLE = header.littleEndian
        var tLE = tid.littleEndian
        withUnsafeBytes(of: &hLE) { d.append(contentsOf: $0) }
        withUnsafeBytes(of: &tLE) { d.append(contentsOf: $0) }
        d.append(opcode.rawValue)
        d.append(body)
        return d
    }

    static func encodeProtocolExchange(tid: UInt16, version: UInt8 = 2) -> Data {
        buildFrame(version: version, tid: tid, opcode: .protocolExchange, body: Data())
    }

    static func encodeGetProperties(tid: UInt16, reqs: [PropertyReadReq], version: UInt8 = 2) -> Data {
        var body = Data([UInt8(reqs.count)])
        for req in reqs {
            body.append(req.siid)
            var pLE = req.piid.littleEndian
            withUnsafeBytes(of: &pLE) { body.append(contentsOf: $0) }
        }
        return buildFrame(version: version, tid: tid, opcode: .getProperties, body: body)
    }

    static func encodeSetProperties(tid: UInt16, reqs: [PropertyWriteReq], version: UInt8 = 2) -> Data {
        var body = Data([UInt8(reqs.count)])
        for req in reqs {
            body.append(req.siid)
            var pLE = req.piid.littleEndian
            withUnsafeBytes(of: &pLE) { body.append(contentsOf: $0) }
            let typeLen: UInt16 = (UInt16(req.type.rawValue & 0x0F) << 12) | UInt16(req.encodedBytes.count & 0x0FFF)
            var tlLE = typeLen.littleEndian
            withUnsafeBytes(of: &tlLE) { body.append(contentsOf: $0) }
            body.append(req.encodedBytes)
        }
        return buildFrame(version: version, tid: tid, opcode: .setProperties, body: body)
    }

    static func encodeAction(tid: UInt16, siid: UInt8, aiid: UInt8, version: UInt8 = 2) -> Data {
        let body = Data([siid, aiid, 0x00])
        return buildFrame(version: version, tid: tid, opcode: .action, body: body)
    }

    private static func decodeValue(type: SpecValueType, bytes: [UInt8]) -> SpecValue {
        switch type {
        case .bool:
            return .bool((bytes.first ?? 0) != 0)
        case .uint8:
            return .uint8(bytes.first ?? 0)
        case .uint16:
            let b0 = UInt16(bytes.count > 0 ? bytes[0] : 0)
            let b1 = UInt16(bytes.count > 1 ? bytes[1] : 0)
            return .uint16(b0 | (b1 << 8))
        case .uint32:
            var v: UInt32 = 0
            for i in 0..<min(4, bytes.count) { v |= UInt32(bytes[i]) << (8 * i) }
            return .uint32(v)
        case .int32:
            var v: UInt32 = 0
            for i in 0..<min(4, bytes.count) { v |= UInt32(bytes[i]) << (8 * i) }
            return .int32(Int32(bitPattern: v))
        case .string:
            return .string(String(decoding: bytes, as: UTF8.self))
        default:
            return .raw(Data(bytes))
        }
    }

    static func decodeFrame(_ data: Data) -> DecodedSpecFrame? {
        let bytes = [UInt8](data)
        guard bytes.count >= 5 else { return nil }
        let header = UInt16(bytes[0]) | (UInt16(bytes[1]) << 8)
        let tid = UInt16(bytes[2]) | (UInt16(bytes[3]) << 8)
        guard let opcode = SpecOpcode(rawValue: bytes[4]) else { return nil }

        let version = UInt8((header >> 12) & 0x0F)
        let declaredLen = Int(header & 0x0FFF)
        let endIdx = min(declaredLen, bytes.count)
        let body = Array(bytes[5..<endIdx])

        switch opcode {
        case .protocolExchange, .actionRsp, .eventOccured:
            return DecodedSpecFrame(version: version, tid: tid, opcode: opcode, properties: [])

        case .setPropertiesRsp:
            guard !body.isEmpty else { return DecodedSpecFrame(version: version, tid: tid, opcode: opcode, properties: []) }
            let count = Int(body[0])
            var offset = 1
            var props: [DecodedPropertyValue] = []
            for _ in 0..<count {
                guard offset + 5 <= body.count else { break }
                let siid = body[offset]
                let piid = UInt16(body[offset + 1]) | (UInt16(body[offset + 2]) << 8)
                let codeRaw = UInt16(body[offset + 3]) | (UInt16(body[offset + 4]) << 8)
                let code = Int16(bitPattern: codeRaw)
                offset += 5
                props.append(DecodedPropertyValue(siid: siid, piid: piid, code: code, value: nil))
            }
            return DecodedSpecFrame(version: version, tid: tid, opcode: opcode, properties: props)

        case .getPropertiesRsp:
            guard !body.isEmpty else { return DecodedSpecFrame(version: version, tid: tid, opcode: opcode, properties: []) }
            let count = Int(body[0])
            var offset = 1
            var props: [DecodedPropertyValue] = []
            for _ in 0..<count {
                guard offset + 5 <= body.count else { break }
                let siid = body[offset]
                let piid = UInt16(body[offset + 1]) | (UInt16(body[offset + 2]) << 8)
                let codeRaw = UInt16(body[offset + 3]) | (UInt16(body[offset + 4]) << 8)
                let code = Int16(bitPattern: codeRaw)
                offset += 5
                if code != 0 {
                    props.append(DecodedPropertyValue(siid: siid, piid: piid, code: code, value: nil))
                    continue
                }
                guard offset + 2 <= body.count else { break }
                let tl = UInt16(body[offset]) | (UInt16(body[offset + 1]) << 8)
                offset += 2
                let vtype = SpecValueType(rawValue: UInt8((tl >> 12) & 0x0F)) ?? .raw
                let vlen = Int(tl & 0x0FFF)
                guard offset + vlen <= body.count else { break }
                let val = decodeValue(type: vtype, bytes: Array(body[offset..<(offset + vlen)]))
                offset += vlen
                props.append(DecodedPropertyValue(siid: siid, piid: piid, code: 0, value: val))
            }
            return DecodedSpecFrame(version: version, tid: tid, opcode: opcode, properties: props)

        case .propertiesChanged:
            guard !body.isEmpty else { return DecodedSpecFrame(version: version, tid: tid, opcode: opcode, properties: []) }
            let count = Int(body[0])
            var offset = 1
            var props: [DecodedPropertyValue] = []
            for _ in 0..<count {
                guard offset + 5 <= body.count else { break }
                let siid = body[offset]
                let piid = UInt16(body[offset + 1]) | (UInt16(body[offset + 2]) << 8)
                let tl = UInt16(body[offset + 3]) | (UInt16(body[offset + 4]) << 8)
                offset += 5
                let vtype = SpecValueType(rawValue: UInt8((tl >> 12) & 0x0F)) ?? .raw
                let vlen = Int(tl & 0x0FFF)
                guard offset + vlen <= body.count else { break }
                let val = decodeValue(type: vtype, bytes: Array(body[offset..<(offset + vlen)]))
                offset += vlen
                props.append(DecodedPropertyValue(siid: siid, piid: piid, code: 0, value: val))
            }
            return DecodedSpecFrame(version: version, tid: tid, opcode: opcode, properties: props)

        default:
            return DecodedSpecFrame(version: version, tid: tid, opcode: opcode, properties: [])
        }
    }
}

// MARK: - CUKTECH 10 Ultra Bitfield Codecs

enum CuktechBitfieldCodec {
    static let protocolIDNames: [UInt8: String] = [
        0: "NONE", 1: "5V", 2: "5V", 3: "QC", 4: "AFC",
        5: "FCP", 6: "SCP", 7: "PD", 8: "PPS", 9: "PPS", 10: "UFCS"
    ]

    static func decodePortInfo(_ raw: UInt32, port: PortID) -> (v: Double, a: Double, w: Double, status: UInt8, sharedC3A: Bool) {
        let v = Double((raw >> 24) & 0xFF) / 10.0
        let a = Double((raw >> 16) & 0xFF) / 10.0
        let status = UInt8(raw & 0xFF)
        let w = (v * a * 10.0).rounded() / 10.0
        return (v, a, w, status, port == .c3 && status == 0x11)
    }

    static func decodeDualProtocol(_ raw: UInt32) -> ((ChargingProtocol, Int), (ChargingProtocol, Int)) {
        let p1ID = UInt8((raw >> 24) & 0xFF)
        let p1W = Int((raw >> 16) & 0xFF)
        let p2ID = UInt8((raw >> 8) & 0xFF)
        let p2W = Int(raw & 0xFF)
        let p1 = ChargingProtocol.fromHardwareName(protocolIDNames[p1ID] ?? "NONE")
        let p2 = ChargingProtocol.fromHardwareName(protocolIDNames[p2ID] ?? "NONE")
        return ((p1, p1W), (p2, p2W))
    }

    static func encodePortMask(c1: Bool, c2: Bool, c3: Bool, a: Bool) -> UInt8 {
        (c1 ? 0x01 : 0) | (c2 ? 0x02 : 0) | (c3 ? 0x04 : 0) | (a ? 0x08 : 0)
    }

    static func decodeProtocolCtlExtend(_ raw: UInt32) -> ExtendedProtocolSwitches {
        let c1 = raw & 0xFF
        let c2 = (raw >> 8) & 0xFF
        let c3 = (raw >> 16) & 0xFF
        let a = (raw >> 24) & 0xFF
        return ExtendedProtocolSwitches(
            c1PD: (c1 & 0x01) != 0,
            c1PPS: (c1 & 0x02) != 0,
            c1UFCS: (c1 & 0x04) != 0,
            c2PD: (c2 & 0x01) != 0,
            c2PPS: (c2 & 0x02) != 0,
            c2UFCS: (c2 & 0x04) != 0,
            c3SCP: (c3 & 0x02) != 0,
            c3UFCS: (c3 & 0x01) != 0,
            aSCP: (a & 0x02) != 0,
            aUFCS: (a & 0x01) != 0
        )
    }

    static func encodeProtocolCtlExtend(_ s: ExtendedProtocolSwitches) -> UInt32 {
        let c1: UInt32 = 0x08 | (s.c1UFCS ? 0x04 : 0) | (s.c1PPS ? 0x02 : 0) | (s.c1PD ? 0x01 : 0)
        let c2: UInt32 = 0x08 | (s.c2UFCS ? 0x04 : 0) | (s.c2PPS ? 0x02 : 0) | (s.c2PD ? 0x01 : 0)
        let c3: UInt32 = (s.c3SCP ? 0x02 : 0) | (s.c3UFCS ? 0x01 : 0)
        let a: UInt32  = (s.aSCP ? 0x02 : 0) | (s.aUFCS ? 0x01 : 0)
        return (a << 24) | (c3 << 16) | (c2 << 8) | c1
    }
}

extension Data {
    var hexString: String {
        map { String(format: "%02x", $0) }.joined()
    }
}
