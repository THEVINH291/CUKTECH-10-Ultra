import Foundation
import AppKit
import CoreImage
import CryptoKit

// MARK: - Native Xiaomi Cloud QR Code Login (One-Time BLE Token Fetcher)

enum XiaomiServer: String, CaseIterable, Identifiable {
    case cn = "cn"
    case sg = "sg"
    case de = "de"
    case us = "us"
    case ru = "ru"
    case i2 = "i2"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .cn: return "Trung Quốc (cn)"
        case .sg: return "Singapore (sg)"
        case .de: return "Châu Âu (de)"
        case .us: return "Mỹ (us)"
        case .ru: return "Nga (ru)"
        case .i2: return "Ấn Độ (i2)"
        }
    }

    var baseURL: String {
        switch self {
        case .cn: return "https://api.io.mi.com/app"
        default:  return "https://\(rawValue).api.io.mi.com/app"
        }
    }
}

struct XiaomiQRSession {
    let loginURL: String
    let lpURL: String
    let qrImage: NSImage?
}

@MainActor
final class XiaomiCloudQRClient: ObservableObject {
    @Published var isLoadingQR = false
    @Published var isWaitingScan = false
    @Published var qrSession: XiaomiQRSession?
    @Published var statusText: String = "Chọn máy chủ Mi Home rồi nhấn Tạo mã QR để lấy BLE Token tự động."
    @Published var errorMessage: String?
    @Published var fetchedDevices: [CloudDeviceInfo] = []
    @Published var selectedServer: XiaomiServer = .cn

    private let userAgent = "Android-7.1.1-1.0.0-ONEPLUS A3010-136-7891234567890 APP/xiaomi.smarthome APPV/62830"
    private var pollTask: Task<Void, Never>?
    private var session: URLSession

    init() {
        self.session = Self.makeFreshSession()
    }

    private static func makeFreshSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .always
        config.httpShouldSetCookies = true
        config.timeoutIntervalForRequest = 35
        return URLSession(configuration: config)
    }

    func resetForNewAccount() {
        cancel()
        qrSession = nil
        fetchedDevices = []
        errorMessage = nil
        session.invalidateAndCancel()
        session = Self.makeFreshSession()
    }

    func cancel() {
        pollTask?.cancel()
        pollTask = nil
        isWaitingScan = false
        isLoadingQR = false
    }

    func startQRLogin(onSuccess: @escaping ([CloudDeviceInfo]) -> Void) {
        cancel()
        session.invalidateAndCancel()
        session = Self.makeFreshSession()
        errorMessage = nil
        fetchedDevices = []
        isLoadingQR = true
        statusText = "Đang tạo phiên đăng nhập QR với tài khoản Xiaomi…"

        pollTask = Task {
            do {
                let qr = try await requestQRSession()
                self.qrSession = qr
                self.isLoadingQR = false
                self.isWaitingScan = true
                self.statusText = "Mở app Mi Home (hoặc Camera Xiaomi) quét mã QR bên trên rồi xác nhận đăng nhập…"

                let creds = try await waitForQRConfirmation(lpURL: qr.lpURL)
                self.statusText = "Đăng nhập thành công! Đang tải danh sách thiết bị từ máy chủ \(selectedServer.rawValue)…"

                let devices = try await fetchDevices(creds: creds, server: selectedServer)
                self.fetchedDevices = devices
                self.isWaitingScan = false

                if devices.isEmpty {
                    self.statusText = "Không thấy củ sạc CUKTECH trên máy chủ \(selectedServer.rawValue). Hãy thử đổi vùng máy chủ (thường là cn)."
                } else {
                    self.statusText = "Tìm thấy \(devices.count) thiết bị! Đã tự động điền BLE Token."
                }
                onSuccess(devices)
            } catch is CancellationError {
                self.isLoadingQR = false
                self.isWaitingScan = false
            } catch {
                self.isLoadingQR = false
                self.isWaitingScan = false
                self.errorMessage = error.localizedDescription
                self.statusText = "Lỗi: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Step 1: Request QR Session

    private func requestQRSession() async throws -> XiaomiQRSession {
        var comps = URLComponents(string: "https://account.xiaomi.com/longPolling/loginUrl")!
        let dc = String(Int(Date().timeIntervalSince1970 * 1000))
        comps.queryItems = [
            URLQueryItem(name: "_qrsize", value: "240"),
            URLQueryItem(name: "qs", value: "%3Fsid%3Dxiaomiio%26_json%3Dtrue"),
            URLQueryItem(name: "callback", value: "https://sts.api.io.mi.com/sts"),
            URLQueryItem(name: "_hasLogo", value: "false"),
            URLQueryItem(name: "sid", value: "xiaomiio"),
            URLQueryItem(name: "serviceParam", value: ""),
            URLQueryItem(name: "_locale", value: "zh_CN"),
            URLQueryItem(name: "_dc", value: dc)
        ]

        var req = URLRequest(url: comps.url!)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, _) = try await session.data(for: req)
        let json = try parseXiaomiJSON(data)

        guard (json["code"] as? Int) == 0,
              let loginURL = json["loginUrl"] as? String,
              let lpURL = json["lp"] as? String else {
            throw NSError(domain: "XiaomiQR", code: 1, userInfo: [NSLocalizedDescriptionKey: "Không tạo được QR đăng nhập Xiaomi."])
        }

        let image = Self.generateQRImage(from: loginURL)
        return XiaomiQRSession(loginURL: loginURL, lpURL: lpURL, qrImage: image)
    }

    // MARK: - Step 2: Long-poll until phone confirms QR scan

    private struct XiaomiCreds {
        let userId: String
        let ssecurity: String
        let serviceToken: String
    }

    private func waitForQRConfirmation(lpURL: String) async throws -> XiaomiCreds {
        guard let url = URL(string: lpURL) else {
            throw NSError(domain: "XiaomiQR", code: 2, userInfo: [NSLocalizedDescriptionKey: "URL long-polling không hợp lệ."])
        }

        let deadline = Date().addingTimeInterval(180)
        while Date() < deadline {
            try Task.checkCancellation()
            var req = URLRequest(url: url)
            req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            req.timeoutInterval = 30

            do {
                let (data, resp) = try await session.data(for: req)
                guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else { continue }
                let json = try parseXiaomiJSON(data)
                if (json["code"] as? Int) == 0, let location = json["location"] as? String {
                    let userId: String
                    if let uidInt = json["userId"] as? Int {
                        userId = String(uidInt)
                    } else if let uidStr = json["userId"] as? String {
                        userId = uidStr
                    } else {
                        userId = ""
                    }
                    let ssecurity = (json["ssecurity"] as? String) ?? ""

                    guard let locURL = URL(string: location) else {
                        throw NSError(domain: "XiaomiQR", code: 3, userInfo: [NSLocalizedDescriptionKey: "URL chuyển hướng không hợp lệ."])
                    }
                    var locReq = URLRequest(url: locURL)
                    locReq.setValue(userAgent, forHTTPHeaderField: "User-Agent")
                    let (_, locResp) = try await session.data(for: locReq)

                    // Extract serviceToken cookie from URLSession cookie storage or response headers
                    var serviceToken: String? = nil
                    if let cookies = session.configuration.httpCookieStorage?.cookies {
                        serviceToken = cookies.first(where: { $0.name == "serviceToken" })?.value
                    }
                    if serviceToken == nil, let httpLoc = locResp as? HTTPURLResponse, let locFinalURL = httpLoc.url {
                        let headerFields = httpLoc.allHeaderFields as? [String: String] ?? [:]
                        let parsed = HTTPCookie.cookies(withResponseHeaderFields: headerFields, for: locFinalURL)
                        serviceToken = parsed.first(where: { $0.name == "serviceToken" })?.value
                    }
                    guard let token = serviceToken, !token.isEmpty else {
                        throw NSError(domain: "XiaomiQR", code: 4, userInfo: [NSLocalizedDescriptionKey: "Đăng nhập xong nhưng thiếu cookie serviceToken."])
                    }
                    return XiaomiCreds(userId: userId, ssecurity: ssecurity, serviceToken: token)
                }
            } catch let urlErr as URLError where urlErr.code == .timedOut {
                continue
            }
        }
        throw NSError(domain: "XiaomiQR", code: 5, userInfo: [NSLocalizedDescriptionKey: "Hết thời gian chờ quét mã QR (180 giây)."])
    }

    // MARK: - Step 3: RC4-encrypted MIoT Cloud API (/home/device_list + beaconkey)

    private func fetchDevices(creds: XiaomiCreds, server: XiaomiServer) async throws -> [CloudDeviceInfo] {
        let res = try await miotPost(
            path: "/home/device_list",
            payload: ["getVirtualModel": false, "getHuamiDevices": 0],
            creds: creds,
            server: server
        )

        guard let result = res["result"] as? [String: Any],
              let list = result["list"] as? [[String: Any]] else {
            return []
        }

        var cuktechDevices: [CloudDeviceInfo] = []
        var allBLEDevices: [CloudDeviceInfo] = []

        for item in list {
            let model = (item["model"] as? String) ?? ""
            let did = (item["did"] as? String) ?? ""
            let name = (item["name"] as? String) ?? model
            let mac = ((item["mac"] as? String) ?? "").uppercased()
            let token = (item["token"] as? String) ?? ""

            let isCuktech = model.lowercased().contains("njcuk")
                || model.lowercased().contains("ad1204")
                || name.lowercased().contains("cuktech")

            var beaconkey = ""
            if isCuktech {
                if let bkRes = try? await miotPost(
                    path: "/v2/device/blt_get_beaconkey",
                    payload: ["did": did, "pdid": 1],
                    creds: creds,
                    server: server
                ),
                   let bkResult = bkRes["result"] as? [String: Any],
                   let bk = bkResult["beaconkey"] as? String {
                    beaconkey = bk
                }
            }

            let info = CloudDeviceInfo(id: did, name: name, model: model, mac: mac, token: token, beaconkey: beaconkey)
            if isCuktech {
                cuktechDevices.append(info)
            } else if !token.isEmpty {
                allBLEDevices.append(info)
            }
        }

        return !cuktechDevices.isEmpty ? cuktechDevices : allBLEDevices
    }

    private func miotPost(
        path: String,
        payload: [String: Any],
        creds: XiaomiCreds,
        server: XiaomiServer
    ) async throws -> [String: Any] {
        let urlStr = "\(server.baseURL)\(path)"
        guard let url = URL(string: urlStr) else { throw URLError(.badURL) }

        let nonce = Self.generateNonce()
        let snonce = Self.signedNonce(ssecurity: creds.ssecurity, nonce: nonce)
        let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [])
        let jsonStr = String(decoding: jsonData, as: UTF8.self)

        let encParams = Self.generateEncParams(
            uri: urlStr,
            method: "POST",
            signedNonce: snonce,
            nonce: nonce,
            params: ["data": jsonStr]
        )

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("PROTOCAL-HTTP2", forHTTPHeaderField: "x-xiaomi-protocal-flag-cli")
        req.setValue("ENCRYPT-RC4", forHTTPHeaderField: "MIOT-ENCRYPT-ALGORITHM")
        req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        req.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")

        let cookieHeader = [
            "userId=\(creds.userId)",
            "yetAnotherServiceToken=\(creds.serviceToken)",
            "serviceToken=\(creds.serviceToken)",
            "locale=zh_CN",
            "timezone=GMT+08:00",
            "is_daylight=0",
            "dst_offset=0",
            "channel=MI_APP_STORE"
        ].joined(separator: "; ")
        req.setValue(cookieHeader, forHTTPHeaderField: "Cookie")

        let formBody = encParams
            .map { key, val in "\(Self.formEncode(key))=\(Self.formEncode(val))" }
            .joined(separator: "&")
        req.httpBody = Data(formBody.utf8)

        let (respData, _) = try await session.data(for: req)
        let respText = String(decoding: respData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let encBytes = Data(base64Encoded: respText),
              let keyBytes = Data(base64Encoded: snonce) else {
            throw NSError(domain: "XiaomiQR", code: 6, userInfo: [NSLocalizedDescriptionKey: "Phản hồi mã hóa từ Xiaomi Cloud không hợp lệ."])
        }
        let plain = Self.rc4Crypt(key: keyBytes, data: encBytes)
        guard let obj = try JSONSerialization.jsonObject(with: plain) as? [String: Any] else {
            throw NSError(domain: "XiaomiQR", code: 7, userInfo: [NSLocalizedDescriptionKey: "Không giải mã được JSON thiết bị Xiaomi."])
        }
        return obj
    }

    // MARK: - Crypto & QR Helpers

    private func parseXiaomiJSON(_ data: Data) throws -> [String: Any] {
        var str = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if str.hasPrefix("&&&START&&&") {
            str = String(str.dropFirst("&&&START&&&".count))
        }
        guard let jsonData = str.data(using: .utf8),
              let dict = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw NSError(domain: "XiaomiQR", code: 8, userInfo: [NSLocalizedDescriptionKey: "Dữ liệu JSON Xiaomi không hợp lệ."])
        }
        return dict
    }

    private static func generateNonce() -> String {
        var randBytes = [UInt8](repeating: 0, count: 8)
        _ = SecRandomCopyBytes(kSecRandomDefault, 8, &randBytes)
        let mins = UInt32(UInt64(Date().timeIntervalSince1970 * 1000) / 60000)
        var beMins = mins.bigEndian
        var raw = Data(randBytes)
        withUnsafeBytes(of: &beMins) { raw.append(contentsOf: $0) }
        return raw.base64EncodedString()
    }

    private static func signedNonce(ssecurity: String, nonce: String) -> String {
        var hasher = SHA256()
        if let s = Data(base64Encoded: ssecurity) { hasher.update(data: s) }
        if let n = Data(base64Encoded: nonce) { hasher.update(data: n) }
        return Data(hasher.finalize()).base64EncodedString()
    }

    private static func rc4Crypt(key: Data, data: Data) -> Data {
        let keyBytes = [UInt8](key)
        guard !keyBytes.isEmpty else { return data }
        var s = [UInt8](0...255)
        var j = 0
        for i in 0..<256 {
            j = (j + Int(s[i]) + Int(keyBytes[i % keyBytes.count])) & 0xFF
            s.swapAt(i, j)
        }
        var i = 0
        j = 0
        // Drop first 1024 keystream bytes (MiOT RC4 variant)
        for _ in 0..<1024 {
            i = (i + 1) & 0xFF
            j = (j + Int(s[i])) & 0xFF
            s.swapAt(i, j)
        }
        var out = [UInt8](repeating: 0, count: data.count)
        let inBytes = [UInt8](data)
        for k in 0..<inBytes.count {
            i = (i + 1) & 0xFF
            j = (j + Int(s[i])) & 0xFF
            s.swapAt(i, j)
            let idx = (Int(s[i]) + Int(s[j])) & 0xFF
            out[k] = inBytes[k] ^ s[idx]
        }
        return Data(out)
    }

    private static func generateEncSignature(
        uri: String,
        method: String,
        signedNonce: String,
        params: [String: String]
    ) -> String {
        let uriPath = uri.components(separatedBy: "/app").last ?? uri
        var parts = [method.uppercased(), uriPath]
        for k in params.keys.sorted() {
            parts.append("\(k)=\(params[k] ?? "")")
        }
        parts.append(signedNonce)
        let joined = parts.joined(separator: "&")
        let digest = Insecure.SHA1.hash(data: Data(joined.utf8))
        return Data(digest).base64EncodedString()
    }

    private static func generateEncParams(
        uri: String,
        method: String,
        signedNonce: String,
        nonce: String,
        params: [String: String]
    ) -> [String: String] {
        let key = Data(base64Encoded: signedNonce) ?? Data()
        var p = params
        p["rc4_hash__"] = generateEncSignature(uri: uri, method: method, signedNonce: signedNonce, params: p)
        var enc: [String: String] = [:]
        for (k, v) in p {
            enc[k] = rc4Crypt(key: key, data: Data(v.utf8)).base64EncodedString()
        }
        enc["signature"] = generateEncSignature(uri: uri, method: method, signedNonce: signedNonce, params: enc)
        enc["ssecurity"] = ""
        enc["_nonce"] = nonce
        return enc
    }

    private static func formEncode(_ str: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return str.addingPercentEncoding(withAllowedCharacters: allowed) ?? str
    }

    static func generateQRImage(from string: String) -> NSImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(string.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let rep = NSCIImageRep(ciImage: scaled)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
    }
}
