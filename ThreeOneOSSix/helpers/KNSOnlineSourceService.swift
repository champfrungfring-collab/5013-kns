import CryptoKit
import Foundation

enum KNSOnlineSyncResult: Equatable {
    case updated(KNSPayloadStatus)
    case upToDate(KNSPayloadStatus)
    case disabled(KNSPayloadStatus)
    case failed(String, fallback: KNSPayloadStatus)
}

enum KNSOnlinePasswordCheckResult: Equatable {
    case valid
    case invalid(String)
    case networkError(String)
}

struct KNSPayloadStatus: Equatable {
    enum Source: String { case bundled, cachedOnline, none }
    let source: Source
    let versionLabel: String
    let updatedAt: String?
}

/// Downloads KNS CoreAssets (5013 AAD); exports plain RoV bytes to Documents/KNS-Patch.
enum KNSOnlineSourceService {
    private static let cachedBundleKey = "kns.5013.online.bundle_version.v1"
    private static let lastCheckedKey = "kns.5013.online.last_checked.v1"
    private static let bundledPlainSHAKey = "kns.5013.online.bundled_sha256.v1"
    private static let exportPlainSHAKey = "kns.5013.export_plain_sha8.v1"
    private static let bundledResourceTokenKey = "kns.5013.bundled_resource_token.v1"

    private static let bundledSHALock = NSLock()
    private static var memoizedBundledPlainSHA: String?
    private static var warmMetadataTask: Task<Void, Never>?

    /// Fast label for Settings (no CoreAssets decrypt). Refreshed after sync / `currentStatus()`.
    static func lightweightPatchVersionLabel() -> String {
        let defaults = UserDefaults.standard
        if isOnlineUpdateEnabled,
           let version = defaults.string(forKey: cachedBundleKey),
           !version.isEmpty,
           version != "bundled" {
            return version
        }
        if let export = defaults.string(forKey: exportPlainSHAKey), !export.isEmpty {
            return export
        }
        if let sha = defaults.string(forKey: bundledPlainSHAKey), !sha.isEmpty {
            return String(sha.prefix(8))
        }
        return "—"
    }

    /// Decrypt/hash bundled CoreAssets off the main thread (Settings gear, first RoV open).
    static func warmBundledMetadataIfNeeded() {
        bundledSHALock.lock()
        if warmMetadataTask != nil {
            bundledSHALock.unlock()
            return
        }
        warmMetadataTask = Task.detached(priority: .utility) {
            warmBundledMetadataWork()
        }
        bundledSHALock.unlock()
    }

    private static let slots: [(resource: String, filename: String)] = [
        ("CoreAssets", KNSConfig.rovPayloadFilenames[0]),
        ("CoreAssets2", KNSConfig.rovPayloadFilenames[1]),
        ("CoreAssets3", KNSConfig.rovPayloadFilenames[2]),
        ("CoreAssets4", KNSConfig.rovPayloadFilenames[3]),
    ]

    static var isOnlineUpdateEnabled: Bool {
        UserDefaults.standard.bool(forKey: KNSConfig.onlineUpdateEnabledKey)
    }

    static func setOnlineUpdateEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: KNSConfig.onlineUpdateEnabledKey)
    }

    static func verifyOnlineUpdatePassword(
        _ password: String,
        timeout: TimeInterval = 8.0
    ) async -> KNSOnlinePasswordCheckResult {
        let trimmed = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .invalid("กรุณากรอกรหัสผ่านอัปเดตออนไลน์")
        }
        let urlString = KNSConfig.knsSourceBaseURL + KNSConfig.onlinePasswordCheckPath
        guard let url = URL(string: urlString) else {
            return .networkError("ลิงก์ตรวจสอบรหัสผ่านไม่ถูกต้อง")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["pw": trimmed])

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<500).contains(http.statusCode) else {
                return .networkError("เชื่อมต่อเซิร์ฟเวอร์ตรวจสอบรหัสผ่านไม่ได้")
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return .networkError("เซิร์ฟเวอร์ตอบกลับไม่ถูกต้อง")
            }
            let valid = (json["valid"] as? Bool) ?? false
            let msg = (json["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if valid {
                return .valid
            }
            return .invalid(msg.isEmpty ? "รหัสผ่านไม่ถูกต้อง" : msg)
        } catch {
            return .networkError("เชื่อมต่อเซิร์ฟเวอร์ไม่สำเร็จ: \(error.localizedDescription)")
        }
    }

    static func currentStatus() -> KNSPayloadStatus {
        reconcileBundledCacheIfNeeded()
        let exported = exportDirectory()
        let hasAny = slots.contains {
            FileManager.default.fileExists(atPath: exported.appendingPathComponent($0.filename).path)
        }
        let lastChecked = UserDefaults.standard.string(forKey: lastCheckedKey)

        if isOnlineUpdateEnabled,
           hasAny,
           let version = UserDefaults.standard.string(forKey: cachedBundleKey),
           !version.isEmpty,
           version != "bundled" {
            return KNSPayloadStatus(source: .cachedOnline, versionLabel: version, updatedAt: lastChecked)
        }

        if hasAny {
            let bundledLabel = lightweightPatchVersionLabel()
            return KNSPayloadStatus(
                source: .bundled,
                versionLabel: bundledLabel == "—" ? "local" : bundledLabel,
                updatedAt: lastChecked
            )
        }

        return KNSPayloadStatus(source: .none, versionLabel: "—", updatedAt: lastChecked)
    }

    static func exportDirectory() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("KNS-Patch", isDirectory: true)
    }

    /// Ensures KNS-Patch has at least slot-1 bytes (bundled IPA fallback when online is off or failed).
    static func ensureExportPayloadsAvailable() throws {
        try materializeBundledExportsIfMissing()
        let primary = exportDirectory().appendingPathComponent(slots[0].filename)
        guard FileManager.default.fileExists(atPath: primary.path) else {
            throw NSError(
                domain: "KNSOnlineSource",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "ไม่พบไฟล์แพตช์ — เปิดอัปเดตออนไลน์หรือติดตั้ง IPA ที่มี CoreAssets"]
            )
        }
    }

    static func sync(force: Bool, timeout: TimeInterval = 12) async -> KNSOnlineSyncResult {
        await syncOnlinePayload(force: force, timeout: timeout)
    }

    static func syncOnlinePayload(force: Bool, timeout: TimeInterval = 12) async -> KNSOnlineSyncResult {
        await KNSOnlineSyncCoordinator.shared.run(force: force, timeout: timeout)
    }

    fileprivate static func performOnlineSync(force: Bool, timeout: TimeInterval) async -> KNSOnlineSyncResult {
        reconcileBundledCacheIfNeeded()
        let current = currentStatus()
        guard isOnlineUpdateEnabled || force else { return .disabled(current) }

        let license = KeyAuthManager.licenseToken()
        guard !license.isEmpty else {
            return .failed("ยังไม่เปิดคีย์ — ใส่คีย์ก่อนอัปเดตไฟล์", fallback: current)
        }

        guard let metaURL = URL(string: KNSConfig.knsSourceBaseURL + KNSConfig.onlineLatestPath) else {
            return .failed("ที่อยู่เซิร์ฟเวอร์ไม่ถูกต้อง", fallback: current)
        }

        var metaReq = URLRequest(url: metaURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: min(timeout, 8))
        metaReq.setValue("5013-KNS", forHTTPHeaderField: "User-Agent")
        metaReq.setValue(license, forHTTPHeaderField: "X-KNS-License")

        struct Latest: Decodable {
            let ok: Bool?
            let version: String?
            let bundle_version: String?
            let url: String?
            let files: [FileEntry]?
        }
        struct FileEntry: Decodable {
            let slot: Int?
            let url: String?
            let sha256: String?
        }

        let latest: Latest
        do {
            let (data, resp) = try await URLSession.shared.data(for: metaReq)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let decoded = try? JSONDecoder().decode(Latest.self, from: data),
                  decoded.ok == true else {
                return .failed("เซิร์ฟเวอร์ปฏิเสธหรือคีย์ไม่ตรงแพ็กเกจ", fallback: current)
            }
            latest = decoded
        } catch {
            return failedWithBundledRecovery(
                detail: describeSyncError(error),
                prefix: "เชื่อมต่อเซิร์ฟเวอร์ไม่สำเร็จ",
                fallback: current
            )
        }

        let bundleVersion = latest.bundle_version ?? latest.version ?? "?"
        if !force, let recorded = UserDefaults.standard.string(forKey: cachedBundleKey), recorded == bundleVersion {
            UserDefaults.standard.set(ISO8601DateFormatter().string(from: Date()), forKey: lastCheckedKey)
            return .upToDate(currentStatus())
        }

        do {
            try FileManager.default.createDirectory(at: exportDirectory(), withIntermediateDirectories: true)
            if let files = latest.files, !files.isEmpty {
                for entry in files {
                    guard let urlString = entry.url, let url = URL(string: urlString) else { continue }
                    let slotIndex = max(1, min(entry.slot ?? 1, slots.count)) - 1
                    let filename = slots[slotIndex].filename
                    try await downloadDecryptExport(url: url, filename: filename, timeout: timeout, license: license)
                }
            } else if let urlString = latest.url, let url = URL(string: urlString) {
                try await downloadDecryptExport(url: url, filename: slots[0].filename, timeout: timeout, license: license)
            } else {
                return .failed("ไม่มีลิงก์ไฟล์จากเซิร์ฟเวอร์", fallback: current)
            }
        } catch {
            return failedWithBundledRecovery(
                detail: describeSyncError(error),
                prefix: "ดาวน์โหลดหรือถอดรหัสไฟล์จากเซิร์ฟเวอร์ไม่สำเร็จ",
                fallback: current
            )
        }

        UserDefaults.standard.set(bundleVersion, forKey: cachedBundleKey)
        UserDefaults.standard.set(ISO8601DateFormatter().string(from: Date()), forKey: lastCheckedKey)
        log("kns: exported patch files to \(exportDirectory().path)")
        return .updated(currentStatus())
    }

    private static func downloadDecryptExport(url: URL, filename: String, timeout: TimeInterval, license: String) async throws {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: max(timeout, 15))
        req.setValue("5013-KNS", forHTTPHeaderField: "User-Agent")
        req.setValue(license, forHTTPHeaderField: "X-KNS-License")
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        let plain = try decryptCoreAssets(data)
        let out = exportDirectory().appendingPathComponent(filename)
        try plain.write(to: out, options: .atomic)
        if filename == slots[0].filename {
            rememberExportPlainLabel(plain)
        }
    }

    private static func materializeBundledExportsIfMissing() throws {
        try FileManager.default.createDirectory(at: exportDirectory(), withIntermediateDirectories: true)
        for slot in slots {
            let out = exportDirectory().appendingPathComponent(slot.filename)
            if FileManager.default.fileExists(atPath: out.path) { continue }
            guard let bundled = Bundle.main.url(forResource: slot.resource, withExtension: "dat") else {
                continue
            }
            let encrypted = try Data(contentsOf: bundled, options: [.mappedIfSafe])
            let plain = try decryptCoreAssets(encrypted)
            try plain.write(to: out, options: .atomic)
            if slot.filename == slots[0].filename {
                rememberExportPlainLabel(plain)
            }
            log("kns: materialized bundled \(slot.filename) -> KNS-Patch")
        }
    }

    private static func reconcileBundledCacheIfNeeded() {
        guard let token = bundledResourceFingerprint() else { return }
        let defaults = UserDefaults.standard
        let recordedToken = defaults.string(forKey: bundledResourceTokenKey)
        guard recordedToken != token else { return }
        defaults.set(token, forKey: bundledResourceTokenKey)
        if recordedToken != nil {
            defaults.removeObject(forKey: cachedBundleKey)
            log("kns: bundled IPA payload changed — cleared online version marker")
        }
        defaults.removeObject(forKey: bundledPlainSHAKey)
        bundledSHALock.lock()
        memoizedBundledPlainSHA = nil
        bundledSHALock.unlock()
        warmBundledMetadataIfNeeded()
    }

    private static func bundledPlainSHA256Cached() -> String? {
        bundledSHALock.lock()
        defer { bundledSHALock.unlock() }
        if let memoizedBundledPlainSHA { return memoizedBundledPlainSHA }
        if let stored = UserDefaults.standard.string(forKey: bundledPlainSHAKey), !stored.isEmpty {
            memoizedBundledPlainSHA = stored
            return stored
        }
        return nil
    }

    private static func warmBundledMetadataWork() {
        defer {
            bundledSHALock.lock()
            warmMetadataTask = nil
            bundledSHALock.unlock()
        }
        guard let computed = try? bundledPlainSHA256() else { return }
        bundledSHALock.lock()
        memoizedBundledPlainSHA = computed
        bundledSHALock.unlock()
        UserDefaults.standard.set(computed, forKey: bundledPlainSHAKey)
    }

    private static func bundledResourceFingerprint() -> String? {
        guard let url = Bundle.main.url(forResource: slots[0].resource, withExtension: "dat") else {
            return nil
        }
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            return nil
        }
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        return "\(build):\(size)"
    }

    private static func rememberExportPlainLabel(_ plain: Data) {
        let label = String(sha256Hex(plain).prefix(8))
        UserDefaults.standard.set(label, forKey: exportPlainSHAKey)
    }

    private static func bundledPlainSHA256() throws -> String {
        guard let url = Bundle.main.url(forResource: slots[0].resource, withExtension: "dat") else {
            throw URLError(.fileDoesNotExist)
        }
        let enc = try Data(contentsOf: url, options: [.mappedIfSafe])
        let plain = try decryptCoreAssets(enc)
        return sha256Hex(plain)
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func describeSyncError(_ error: Error) -> String {
        if let urlError = error as? URLError {
            return urlError.localizedDescription
        }
        if let ck = error as? CryptoKitError, ck == .authenticationFailure {
            return "ไฟล์ CoreAssets ไม่ตรงรุ่น (AAD 5013) — มักเป็น CoreAssets ของ 3105 บนแพ็กเกจ 5013 หรือ IPA เก่าก่อนแยก client"
        }
        let text = error.localizedDescription
        if text.contains("authentication") || text.contains("CryptoKitError error 3") {
            return "ไฟล์ CoreAssets ไม่ตรงรุ่น (AAD 5013) — ให้แอดมิน sync CoreAssets client 5013 ขึ้น knstest หรือติดตั้ง IPA 5013 ล่าสุด"
        }
        return text
    }

    private static func failedWithBundledRecovery(
        detail: String,
        prefix: String,
        fallback: KNSPayloadStatus
    ) -> KNSOnlineSyncResult {
        if let recovered = try? materializeBundledExportsIfMissing() {
            _ = recovered
            let status = currentStatus()
            if status.source != .none {
                let message = "\(prefix): \(detail)\nใช้ไฟล์แพตช์จาก IPA แทน — แก้ไฟล์บนเซิร์ฟเวอร์แล้วกด Check อีกครั้ง"
                return .failed(message, fallback: status)
            }
        }
        return .failed("\(prefix): \(detail)", fallback: fallback)
    }

    private static func decryptCoreAssets(_ encryptedData: Data) throws -> Data {
        let mask: [UInt8] = [
            0xB0, 0x38, 0x3E, 0x9D, 0xE8, 0xD7, 0xA9, 0xD3,
            0x80, 0x8C, 0x93, 0xF5, 0x48, 0x5D, 0x5F, 0x57,
            0x42, 0x4A, 0xD7, 0x68, 0x4C, 0xCF, 0xF8, 0x58,
            0x3D, 0x52, 0xCC, 0x64, 0x12, 0x83, 0xF3, 0x78
        ]
        let part: [UInt8] = [
            0xCD, 0x76, 0x5E, 0x64, 0xCA, 0x21, 0x91, 0x59,
            0x4F, 0x85, 0x9F, 0x12, 0xA2, 0xAA, 0xCF, 0x3D,
            0x3A, 0x99, 0x91, 0xBC, 0xD6, 0xDD, 0x96, 0x8C,
            0x18, 0x2A, 0x8A, 0x8E, 0x08, 0x8F, 0x82, 0xBD
        ]
        let key = SymmetricKey(data: Data(zip(mask, part).map(^)))
        let box = try AES.GCM.SealedBox(combined: encryptedData)
        return try AES.GCM.open(box, using: key, authenticating: Data(KNSConfig.coreAssetsAAD.utf8))
    }
}

private actor KNSOnlineSyncCoordinator {
    static let shared = KNSOnlineSyncCoordinator()
    private var inFlightTask: Task<KNSOnlineSyncResult, Never>?

    func run(force: Bool, timeout: TimeInterval) async -> KNSOnlineSyncResult {
        if let existing = inFlightTask {
            return await existing.value
        }
        let task = Task {
            await KNSOnlineSourceService.performOnlineSync(force: force, timeout: timeout)
        }
        inFlightTask = task
        let result = await task.value
        inFlightTask = nil
        return result
    }
}