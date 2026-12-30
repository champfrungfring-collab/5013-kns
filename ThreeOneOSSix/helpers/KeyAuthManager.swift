import Foundation
import Security
import SwiftUI
import UIKit

@MainActor
final class KeyAuthManager: ObservableObject {
    static let apiBase = KNSConfig.knsSourceBaseURL
    private static let savedKeyName = "kns.license.key.v1"
    private static let savedDeviceName = "kns.license.device.v1"
    private static let savedRealUDIDName = "kns.license.realudid.v1"
    private static let savedUDIDSessionName = "kns.license.udid.sid.v1"
    private static let savedTokenName = "kns.license.token.v1"
    private static let savedExpireName = "kns.license.expire.v1"
    private static let keychainService = "kns.license"

    nonisolated static func boundUDID() -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: savedRealUDIDName,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return "" }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    nonisolated static func licenseToken() -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: savedTokenName,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    @Published var isAuthorized = false
    @Published var isLoading = false
    @Published var hasRealUDID = false
    @Published var needsProfileInstall = false
    @Published var statusText = "เปิดลิงก์รับ UDID ก่อนใส่คีย์"
    @Published var deviceUDID = ""
    @Published var deviceKey = ""
    @Published var keyExpire = ""
    @Published var keyAmount = ""
    @Published var keyInput = ""

    private var hasStarted = false
    private var udidPollTask: Task<Void, Never>?
    private var markerPollTask: Task<Void, Never>?
    private var freshUDIDThisLaunch = false

    func restoreSessionFromKeychainIfNeeded() {
        guard !isAuthorized else { return }
        let token = Self.licenseToken()
        let savedKey = loadSavedKey()
        guard !token.isEmpty, !savedKey.isEmpty else { return }
        deviceKey = savedKey
        keyInput = savedKey
        keyExpire = readKeychain(Self.savedExpireName) ?? ""
        refreshDeviceID()
        isAuthorized = true
        hasStarted = true
        statusText = "เปิดใช้คีย์จากเครื่องแล้ว"
        revalidateLicense()
    }

    func startVerificationIfNeeded() {
        restoreSessionFromKeychainIfNeeded()
        guard !hasStarted, !isAuthorized else { return }
        hasStarted = true
        refreshDeviceID()
        guard !deviceUDID.isEmpty else {
            statusText = "กดลิงก์รับ UDID แล้วกดอนุญาต จากนั้นเปิด การตั้งค่า > ทั่วไป > การจัดการ VPN และอุปกรณ์ แล้วกดติดตั้งโปรไฟล์เอง"
            return
        }
        continueAfterUDID()
    }

    func retryVerification() {
        guard !isAuthorized else { return }
        guard hasRealUDID else {
            statusText = needsProfileInstall
                ? "ติดตั้งโปรไฟล์ KOENIGSEGG-KNS UDID ก่อนใส่คีย์"
                : "ต้องรับ UDID จากลิงก์ก่อนใส่คีย์"
            return
        }
        let key = keyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            statusText = "กรุณาใส่คีย์"
            return
        }
        activate(key)
    }

    func openUDIDLink() {
        guard !isAuthorized else { return }
        let sid = currentUDIDSession()
        guard let url = URL(string: Self.apiBase + "/getudid.php?sid=" + sid + "&app=" + KNSConfig.clientAppQuery) else {
            statusText = "ที่อยู่ลิงก์รับ UDID ไม่ถูกต้อง"
            return
        }
        statusText = "กดอนุญาต แล้วเปิด การตั้งค่า > ทั่วไป > การจัดการ VPN และอุปกรณ์ แตะโปรไฟล์แล้วกดติดตั้งเอง"
        UIApplication.shared.open(url)
        startUDIDPolling()
    }

    func openProfileLink() {
        guard !isAuthorized else { return }
        let sid = currentUDIDSession()
        guard let url = URL(string: Self.apiBase + "/getudid.php?sid=" + sid + "&profile=1&app=" + KNSConfig.clientAppQuery) else {
            statusText = "ที่อยู่ลิงก์โปรไฟล์ UDID ไม่ถูกต้อง"
            return
        }
        statusText = "ดาวน์โหลดโปรไฟล์จากหน้าเว็บ แล้วติดตั้งเองใน การตั้งค่า > ทั่วไป > การจัดการ VPN และอุปกรณ์ (ไม่กดติดตั้งจากหน้าป๊อปอัป)"
        UIApplication.shared.open(url)
        startMarkerPolling()
    }

    func openVPNDeviceManagement() {
        if let url = URL(string: "App-Prefs:root=General&path=ManagedConfigurationList") {
            UIApplication.shared.open(url)
        }
    }

    func refreshUDIDIfNeeded() {
        guard !isAuthorized else { return }
        refreshDeviceID()
        if hasRealUDID {
            if loadSavedKey().isEmpty {
                if keyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    statusText = "ใส่คีย์ที่ได้รับจากร้านเพื่อเปิดใช้งาน"
                }
                return
            }
            continueAfterUDID()
            return
        }
        if !deviceUDID.isEmpty {
            continueAfterUDID()
            return
        }
        checkUDIDSession()
        startUDIDPolling()
    }

    func revalidateLicense() {
        guard isAuthorized else { return }
        refreshDeviceID()
        let saved = loadSavedKey()
        if deviceUDID.isEmpty || saved.isEmpty {
            // หลังเปิดคีย์สำเร็จ อย่าตัด session ทันทีถ้าอ่าน keychain ชั่วคราวไม่ได้
            if !Self.licenseToken().isEmpty { return }
            requireUDIDAgain()
            return
        }
        verifyBoundDevice(savedKey: saved, allowFreshRebind: false)
    }

    func activate(_ rawKey: String) {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        refreshDeviceID()
        guard !key.isEmpty else {
            statusText = "กรุณาใส่คีย์"
            return
        }
        guard hasRealUDID, !deviceUDID.isEmpty else {
            statusText = needsProfileInstall
                ? "ติดตั้งโปรไฟล์ KOENIGSEGG-KNS UDID ก่อนใส่คีย์"
                : "ต้องรับ UDID จากลิงก์ก่อนใส่คีย์"
            return
        }
        isLoading = true
        statusText = "กำลังตรวจคีย์..."
        var parts = URLComponents(string: Self.apiBase + "/api/activate")
        parts?.queryItems = [
            URLQueryItem(name: "key", value: key),
            URLQueryItem(name: "udid", value: deviceUDID),
            URLQueryItem(name: "model", value: UIDevice.current.model),
        ]
        guard let url = parts?.url else {
            isLoading = false
            statusText = "ที่อยู่เซิร์ฟเวอร์ไม่ถูกต้อง"
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isLoading = false
                if let error {
                    self.statusText = "เชื่อมเซิร์ฟเวอร์ไม่ได้: \(error.localizedDescription)"
                    return
                }
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                if code == 429 || code >= 500 {
                    if !self.isAuthorized {
                        self.statusText = "เซิร์ฟเวอร์ยังไม่พร้อม ลองอีกครั้ง"
                    }
                    return
                }
                guard let data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    self.statusText = "เซิร์ฟเวอร์ตอบกลับไม่ถูกต้อง"
                    return
                }
                let valid = (json["valid"] as? Bool) ?? false
                let message = (json["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !valid {
                    if self.isAuthorized && !Self.licenseToken().isEmpty {
                        return
                    }
                    self.isAuthorized = false
                    self.statusText = message.isEmpty ? "คีย์ใช้ไม่ได้" : message
                    return
                }
                self.remember(key: key, expireAt: (json["expire_at"] as? String) ?? "", token: (json["token"] as? String) ?? "")
                self.statusText = "เปิดใช้คีย์สำเร็จ"
            }
        }.resume()
    }

    func copyKey() {
        let key = deviceKey.isEmpty ? keyInput : deviceKey
        if !key.isEmpty {
            UIPasteboard.general.string = key
        }
    }

    func copyUDID() {
        refreshDeviceID()
        if !deviceUDID.isEmpty {
            UIPasteboard.general.string = deviceUDID
        }
    }

    func logoutKey() {
        clearSavedKey()
        deviceKey = ""
        keyExpire = ""
        keyInput = ""
        isAuthorized = false
        hasStarted = true
        if hasRealUDID {
            statusText = "ใส่คีย์ที่ได้รับจากร้านเพื่อเปิดใช้งาน"
        } else if needsProfileInstall {
            statusText = "ติดตั้งโปรไฟล์ KOENIGSEGG-KNS UDID อีกครั้ง คีย์ที่บันทึกไว้ยังอยู่"
        } else {
            statusText = "เปิดลิงก์รับ UDID ก่อนใส่คีย์"
        }
    }

    private func continueAfterUDID() {
        refreshDeviceID()
        guard hasRealUDID, !deviceUDID.isEmpty else {
            if deviceUDID.isEmpty {
                statusText = "กดลิงก์รับ UDID แล้วติดตั้งโปรไฟล์ใน การตั้งค่า > ทั่วไป > การจัดการ VPN และอุปกรณ์"
            }
            return
        }
        let saved = loadSavedKey()
        keyInput = saved
        verifyBoundDevice(savedKey: saved, allowFreshRebind: freshUDIDThisLaunch)
    }

    private func verifyBoundDevice(savedKey: String, allowFreshRebind: Bool) {
        guard hasRealUDID, !deviceUDID.isEmpty else {
            requireUDIDAgain()
            return
        }
        isLoading = true
        statusText = "กำลังตรวจ UDID ของเครื่อง..."
        var parts = URLComponents(string: Self.apiBase + "/api/status")
        parts?.queryItems = [URLQueryItem(name: "udid", value: deviceUDID)]
        guard let url = parts?.url else {
            isLoading = false
            statusText = "ที่อยู่เซิร์ฟเวอร์ไม่ถูกต้อง"
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isLoading = false
                guard error == nil,
                      let data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    if self.isAuthorized {
                        return
                    }
                    self.statusText = "เชื่อมเซิร์ฟเวอร์ไม่ได้ ลองอีกครั้ง"
                    return
                }
                let status = (json["udid_status"] as? String) ?? "none"
                if status == "none" {
                    if savedKey.isEmpty || allowFreshRebind {
                        if self.isAuthorized && !Self.licenseToken().isEmpty {
                            return
                        }
                        self.isAuthorized = false
                        self.statusText = "ใส่คีย์ที่ได้รับจากร้านเพื่อเปิดใช้งาน"
                        if allowFreshRebind && !savedKey.isEmpty {
                            self.activate(savedKey)
                        }
                        return
                    }
                    if self.isAuthorized && !Self.licenseToken().isEmpty {
                        return
                    }
                    self.requireUDIDAgain()
                    return
                }
                if status == "rejected" {
                    self.isAuthorized = false
                    let reason = (json["reason"] as? String) ?? ""
                    self.statusText = reason == "locked" ? "คีย์ถูกล็อก" : "คีย์หมดอายุ"
                    return
                }
                if status == "approved", !savedKey.isEmpty {
                    self.activate(savedKey)
                    return
                }
                self.isAuthorized = false
                self.statusText = "ใส่คีย์ที่ได้รับจากร้านเพื่อเปิดใช้งาน"
            }
        }.resume()
    }

    private func requireUDIDAgain() {
        deleteKeychain(Self.savedRealUDIDName)
        deleteKeychain(Self.savedDeviceName)
        deleteKeychain(Self.savedUDIDSessionName)
        deleteKeychain(Self.savedTokenName)
        deviceUDID = ""
        hasRealUDID = false
        freshUDIDThisLaunch = false
        isAuthorized = false
        isLoading = false
        needsProfileInstall = false
        statusText = "UDID ถูกลบแล้ว รับ UDID อีกครั้งก่อนใส่คีย์"
    }

    private func requireProfileAgain() {
        deleteKeychain(Self.savedTokenName)
        isAuthorized = false
        isLoading = false
        hasStarted = true
        refreshDeviceID()
        askForProfileInstall(removed: true)
    }

    private func askForProfileInstall(removed: Bool) {
        needsProfileInstall = true
        hasRealUDID = false
        statusText = removed
            ? "ไม่พบโปรไฟล์ KOENIGSEGG-KNS UDID ติดตั้งอีกครั้ง คีย์ที่บันทึกไว้ยังอยู่"
            : "รับ UDID แล้ว ติดตั้งโปรไฟล์ KOENIGSEGG-KNS UDID แล้วกลับมาที่แอป"
        startMarkerPolling()
    }

    private func remember(key: String, expireAt: String, token: String) {
        saveKey(key)
        if !token.isEmpty {
            writeKeychain(Self.savedTokenName, token)
        }
        deviceKey = key
        keyInput = key
        keyExpire = expireAt
        if !expireAt.isEmpty {
            writeKeychain(Self.savedExpireName, expireAt)
        }
        isAuthorized = !token.isEmpty
        if token.isEmpty {
            statusText = "เซิร์ฟเวอร์ไม่ได้ออกสิทธิ์ให้เครื่องนี้"
        }
    }

    private func refreshDeviceID() {
        if let saved = readKeychain(Self.savedRealUDIDName), !saved.isEmpty {
            deviceUDID = saved
            needsProfileInstall = false
            hasRealUDID = true
            return
        }
        hasRealUDID = false
        needsProfileInstall = false
        deviceUDID = ""
    }

    private func rememberRealUDID(_ udid: String) {
        let clean = udid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        writeKeychain(Self.savedRealUDIDName, clean)
        writeKeychain(Self.savedDeviceName, clean)
        deviceUDID = clean
        freshUDIDThisLaunch = true
        udidPollTask?.cancel()
        udidPollTask = nil
        refreshDeviceID()
    }

    nonisolated static func profileMarkerInstalled() -> Bool {
        guard let url = Bundle.main.url(forResource: "kns_udid_leaf", withExtension: "cer"),
              let data = try? Data(contentsOf: url),
              let leaf = SecCertificateCreateWithData(nil, data as CFData) else {
            return false
        }
        let policy = SecPolicyCreateBasicX509()
        var trustRef: SecTrust?
        guard SecTrustCreateWithCertificates(leaf, policy, &trustRef) == errSecSuccess,
              let trust = trustRef else {
            return false
        }
        var error: CFError?
        // Installing the profile in VPN & Device Management adds the CA to the
        // chain. Full trust is a separate switch, and this check only needs the
        // profile to still be installed.
        _ = SecTrustEvaluateWithError(trust, &error)
        guard SecTrustGetCertificateCount(trust) >= 2,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              chain.count >= 2 else {
            return false
        }
        let issuer = (SecCertificateCopySubjectSummary(chain[1]) as String?) ?? ""
        return issuer.contains("KOENIGSEGG-KNS UDID CA")
    }

    private func currentUDIDSession() -> String {
        if let saved = readKeychain(Self.savedUDIDSessionName), !saved.isEmpty {
            return saved
        }
        let sid = UUID().uuidString.lowercased()
        writeKeychain(Self.savedUDIDSessionName, sid)
        return sid
    }

    private func startUDIDPolling() {
        udidPollTask?.cancel()
        udidPollTask = Task { [weak self] in
            for _ in 0..<120 {
                if Task.isCancelled { return }
                await self?.checkUDIDSession()
                if self?.deviceUDID.isEmpty == false { return }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
    }

    private func startMarkerPolling() {
        markerPollTask?.cancel()
        markerPollTask = Task { [weak self] in
            for _ in 0..<80 {
                if Task.isCancelled { return }
                await MainActor.run {
                    guard let self, !self.isAuthorized else { return }
                    self.refreshDeviceID()
                    if self.hasRealUDID {
                        self.continueAfterUDID()
                    }
                }
                if self?.hasRealUDID == true { return }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
    }

    private func checkUDIDSession() {
        guard deviceUDID.isEmpty else { return }
        let sid = readKeychain(Self.savedUDIDSessionName) ?? ""
        guard !sid.isEmpty else { return }
        var parts = URLComponents(string: Self.apiBase + "/api/udid/find")
        parts?.queryItems = [URLQueryItem(name: "sid", value: sid)]
        guard let url = parts?.url else { return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            DispatchQueue.main.async {
                guard let self, self.deviceUDID.isEmpty else { return }
                guard let data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      (json["ready"] as? Bool) == true,
                      let udid = (json["udid"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !udid.isEmpty else {
                    return
                }
                self.rememberRealUDID(udid)
                self.continueAfterUDID()
            }
        }.resume()
    }

    private func loadSavedKey() -> String {
        if let saved = readKeychain(Self.savedKeyName), !saved.isEmpty {
            return saved
        }
        let legacy = UserDefaults.standard.string(forKey: Self.savedKeyName) ?? ""
        if !legacy.isEmpty {
            saveKey(legacy)
        }
        return legacy
    }

    private func saveKey(_ key: String) {
        writeKeychain(Self.savedKeyName, key)
        UserDefaults.standard.set(key, forKey: Self.savedKeyName)
    }

    private func clearSavedKey() {
        deleteKeychain(Self.savedKeyName)
        deleteKeychain(Self.savedTokenName)
        deleteKeychain(Self.savedExpireName)
        UserDefaults.standard.removeObject(forKey: Self.savedKeyName)
    }

    private func readKeychain(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func writeKeychain(_ account: String, _ value: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: account,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updated = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updated == errSecSuccess { return }
        var item = query
        attributes.forEach { item[$0.key] = $0.value }
        SecItemAdd(item as CFDictionary, nil)
    }

    private func deleteKeychain(_ account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
