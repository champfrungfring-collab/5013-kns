import CryptoKit
import Foundation

enum KNSOnlineSyncResult: Equatable {
    case updated(KNSPayloadStatus)
    case upToDate(KNSPayloadStatus)
    case disabled(KNSPayloadStatus)
    case failed(String, fallback: KNSPayloadStatus)
}

struct KNSPayloadStatus: Equatable {
    enum Source: String { case bundled, cachedOnline, none }
    let source: Source
    let versionLabel: String
    let updatedAt: String?
}

/// Downloads KNS CoreAssets (3105-compatible encryption) after license; exports plain RoV patch bytes for 5013 import.
enum KNSOnlineSourceService {
    private static let cachedBundleKey = "kns.5013.online.bundle_version.v1"
    private static let lastCheckedKey = "kns.5013.online.last_checked.v1"

    private static let slots: [(resource: String, filename: String)] = [
        ("CoreAssets", "HeroSkin_1.bytes"),
        ("CoreAssets2", "HeroSkin_2.bytes"),
        ("CoreAssets3", "HeroSkin_3.bytes"),
        ("CoreAssets4", "HeroSkin_4.bytes"),
    ]

    static var isOnlineUpdateEnabled: Bool {
        UserDefaults.standard.bool(forKey: KNSConfig.onlineUpdateEnabledKey)
    }

    static func setOnlineUpdateEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: KNSConfig.onlineUpdateEnabledKey)
    }

    static func currentStatus() -> KNSPayloadStatus {
        let exported = exportDirectory()
        let hasAny = slots.contains {
            FileManager.default.fileExists(atPath: exported.appendingPathComponent($0.filename).path)
        }
        let version = UserDefaults.standard.string(forKey: cachedBundleKey) ?? "bundled"
        return KNSPayloadStatus(
            source: hasAny ? .cachedOnline : .none,
            versionLabel: version,
            updatedAt: UserDefaults.standard.string(forKey: lastCheckedKey)
        )
    }

    static func exportDirectory() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("KNS-Patch", isDirectory: true)
    }

    static func sync(force: Bool, timeout: TimeInterval = 12) async -> KNSOnlineSyncResult {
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
            return .failed(error.localizedDescription, fallback: current)
        }

        let bundleVersion = latest.bundle_version ?? latest.version ?? "?"
        if !force, let recorded = UserDefaults.standard.string(forKey: cachedBundleKey), recorded == bundleVersion {
            return .upToDate(current)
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
            return .failed(error.localizedDescription, fallback: current)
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
        return try AES.GCM.open(box, using: key, authenticating: Data("3105.CoreAssets.v1".utf8))
    }
}