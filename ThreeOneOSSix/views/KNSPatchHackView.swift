import SwiftUI
import UIKit

private enum KNSPatchHackPalette {
    static let background = Color(red: 0.027, green: 0.043, blue: 0.035)
    static let card = Color(red: 0.055, green: 0.086, blue: 0.071)
    static let cardBorder = Color(red: 0.114, green: 0.176, blue: 0.145)
    static let chipBg = Color(red: 0.075, green: 0.114, blue: 0.094)
    static let chipBorder = Color(red: 0.145, green: 0.235, blue: 0.192)
    static let neon = Color(red: 0.067, green: 0.910, blue: 0.486)
    static let neonBright = Color(red: 0.118, green: 0.949, blue: 0.514)
    static let neonDim = Color(red: 0.063, green: 0.165, blue: 0.114)
    static let neonBorder = Color(red: 0.110, green: 0.341, blue: 0.227)
    static let restoreBg = Color(red: 0.149, green: 0.071, blue: 0.078)
    static let restoreText = Color(red: 0.973, green: 0.388, blue: 0.400)
    static let restoreBorder = Color(red: 0.451, green: 0.161, blue: 0.176)
    static let textPrimary = Color(red: 0.949, green: 0.969, blue: 0.957)
    static let textMuted = Color(red: 0.545, green: 0.635, blue: 0.588)
    static let warnAmber = Color(red: 0.984, green: 0.749, blue: 0.141)
}

/// RoV TH home — 3105 Patch Hack layout; logic from `KNSTRoVPatchService` / `KNSOnlineSourceService`.
struct KNSPatchHackView: View {
    @Environment(\.appLanguage) private var language
    @EnvironmentObject private var keyAuth: KeyAuthManager
    @EnvironmentObject private var appState: AppState
    @AppStorage(KNSConfig.onlineUpdateEnabledKey) private var onlineUpdateEnabled = false

    @State private var inspection = KNSTRoVInspection(isInstalled: false, isApplied: false, hits: [])
    @State private var isScanning = false
    @State private var isWorking = false
    @State private var isCheckingOnline = false
    @State private var statusNote: String?
    @State private var onlineStatus = KNSPayloadStatus(source: .none, versionLabel: "—", updatedAt: nil)
    @State private var onlineNote: String?
    @State private var didInitialOnlineCheck = false
    @State private var showOnlinePasswordModal = false
    @State private var onlinePasswordInput = ""
    @State private var onlinePasswordError: String?
    @State private var isVerifyingOnlinePassword = false
    @State private var toastMessage: String?

    let onOpenFiles: () -> Void
    let onOpenHub: () -> Void
    let onOpenSettings: () -> Void
    let onOpenLogs: () -> Void

    private var heroBrandImage: UIImage? {
        if let path = Bundle.main.path(forResource: "menu_icon", ofType: "jpg"),
           let image = UIImage(contentsOfFile: path) {
            return image
        }
        return UIImage(named: "menu_icon")
    }

    private var statusBadgeText: String {
        if isWorking { return "กำลังใส่แพตช์…" }
        if isScanning { return "กำลังสแกน…" }
        if !inspection.isInstalled { return "ยังไม่พบ RoV TH" }
        if inspection.isApplied { return "ใส่แพตช์แล้ว" }
        return "พร้อมใส่แพตช์"
    }

    private var statusBadgeColor: Color {
        if !inspection.isInstalled { return KNSPatchHackPalette.restoreText }
        if inspection.isApplied { return KNSPatchHackPalette.neon }
        return KNSPatchHackPalette.warnAmber
    }

    var body: some View {
        NavigationStack {
        ZStack {
            backdrop
            VStack(spacing: 0) {
                topBar
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 14) {
                        heroCard
                        keyLicenseCard
                        rovTargetCard
                        actionButtons
                        onlineUpdateCard
                        pathsShortcut
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 28)
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .overlay {
            if showOnlinePasswordModal { onlinePasswordModal }
        }
        .overlay(alignment: .top) {
            if let toastMessage {
                Text(toastMessage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(KNSPatchHackPalette.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(KNSPatchHackPalette.card, in: Capsule())
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .preferredColorScheme(.dark)
        .tint(KNSPatchHackPalette.neon)
        .task {
            await refreshInspectionAsync()
            onlineStatus = lightweightStatus()
            KNSOnlineSourceService.warmBundledMetadataIfNeeded()
            if onlineUpdateEnabled, !didInitialOnlineCheck {
                didInitialOnlineCheck = true
                try? await Task.sleep(nanoseconds: 400_000_000)
                await checkOnlineUpdate(force: false, silent: true)
            }
        }
        .onChange(of: onlineUpdateEnabled) { _ in
            onlineNote = nil
        }
        }
    }

    private var backdrop: some View {
        ZStack {
            KNSPatchHackPalette.background.ignoresSafeArea()
            RadialGradient(
                colors: [KNSPatchHackPalette.neon.opacity(0.16), Color.clear],
                center: UnitPoint(x: 0.25, y: 0.14),
                startRadius: 10,
                endRadius: 340
            )
            .ignoresSafeArea()
        }
    }

    private var topBar: some View {
        HStack {
            Menu {
                Button { Task { await refreshInspectionAsync() } } label: {
                    Label("สแกนใหม่", systemImage: "arrow.clockwise")
                }
                Divider()
                Button(action: onOpenFiles) { Label(language.text("tab.files"), systemImage: "folder.fill") }
                Button(action: onOpenHub) { Label("5013 เต็ม", systemImage: "square.grid.2x2.fill") }
                Divider()
                Button(action: onOpenLogs) { Label(language.text("logs.title"), systemImage: "apple.terminal") }
                Button(action: onOpenSettings) { Label(language.text("settings.title"), systemImage: "gearshape.fill") }
            } label: {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(KNSPatchHackPalette.neon)
                    .frame(width: 40, height: 40)
                    .background(KNSPatchHackPalette.neonDim, in: Circle())
                    .overlay(Circle().strokeBorder(KNSPatchHackPalette.neonBorder, lineWidth: 1))
            }
            Spacer()
            Text("KNS · RoV TH")
                .font(.headline.weight(.bold))
                .foregroundStyle(KNSPatchHackPalette.textPrimary)
            Spacer()
            Color.clear.frame(width: 40, height: 40)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var heroCard: some View {
        patchCard {
            HStack(spacing: 14) {
                Group {
                    if let heroBrandImage {
                        Image(uiImage: heroBrandImage).resizable().scaledToFill()
                    } else {
                        AppLogo(size: 50)
                    }
                }
                .frame(width: 58, height: 58)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(KNSPatchHackPalette.neonBorder, lineWidth: 1.2))

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("5013")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(KNSPatchHackPalette.textPrimary)
                        Spacer()
                        statusPill
                    }
                    Text(KNSConfig.rovBundleID)
                        .font(.caption2.monospaced())
                        .foregroundStyle(KNSPatchHackPalette.textMuted)
                        .lineLimit(1)
                }
            }
            if let statusNote, !statusNote.isEmpty {
                Text(statusNote)
                    .font(.caption)
                    .foregroundStyle(KNSPatchHackPalette.textMuted)
            }
        }
    }

    private var statusPill: some View {
        HStack(spacing: 6) {
            Circle().fill(statusBadgeColor).frame(width: 7, height: 7)
            Text(statusBadgeText).font(.caption2.weight(.semibold)).foregroundStyle(statusBadgeColor)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(statusBadgeColor.opacity(0.12), in: Capsule())
    }

    private var keyLicenseCard: some View {
        patchCard {
            Label("ลิขสิทธิ์คีย์", systemImage: "key.fill")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(KNSPatchHackPalette.textPrimary)
            HStack {
                Text(keyAuth.deviceKey.isEmpty ? "—" : keyAuth.deviceKey)
                    .font(.caption.monospaced())
                    .foregroundStyle(KNSPatchHackPalette.textMuted)
                    .lineLimit(1)
                Spacer()
                Button("คัดลอก") { keyAuth.copyKey(); flashToast("คัดลอกคีย์แล้ว") }
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(KNSPatchHackPalette.neon)
            }
            if !keyAuth.keyExpire.isEmpty {
                Text("หมดอายุ: \(keyAuth.keyExpire)")
                    .font(.caption2)
                    .foregroundStyle(KNSPatchHackPalette.neon)
            }
        }
    }

    private var rovTargetCard: some View {
        patchCard {
            Text("RoV ประเทศไทย")
                .font(.headline.weight(.bold))
                .foregroundStyle(KNSPatchHackPalette.textPrimary)
            LabeledContent("ติดตั้ง", value: inspection.isInstalled ? "พบในเครื่อง" : "ไม่พบ")
                .foregroundStyle(inspection.isInstalled ? KNSPatchHackPalette.neon : KNSPatchHackPalette.restoreText)
            LabeledContent("แพตช์ KNS", value: inspection.isApplied ? "ใส่แล้ว" : "ยังไม่ใส่")
            if !inspection.hits.isEmpty {
                Text("พบ path \(inspection.hits.count) ไฟล์")
                    .font(.caption2)
                    .foregroundStyle(KNSPatchHackPalette.textMuted)
            }
        }
    }

    private var actionButtons: some View {
        VStack(spacing: 12) {
            Button(action: applyPatch) {
                HStack {
                    if isWorking { ProgressView().tint(.black) }
                    else { Image(systemName: "bolt.shield.fill").font(.body.weight(.bold)) }
                    Text("ใส่แพตช์ RoV")
                        .font(.headline.weight(.bold))
                }
                .foregroundStyle(Color(red: 0.02, green: 0.08, blue: 0.04))
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .background(
                    LinearGradient(
                        colors: inspection.isInstalled && !isWorking
                            ? [KNSPatchHackPalette.neonBright, KNSPatchHackPalette.neon]
                            : [KNSPatchHackPalette.chipBg, KNSPatchHackPalette.chipBg],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .disabled(!inspection.isInstalled || isWorking)

            Button(action: restorePatch) {
                HStack {
                    Image(systemName: "arrow.uturn.backward.circle.fill")
                    Text("คืนค่าเดิม")
                        .font(.headline.weight(.bold))
                }
                .foregroundStyle(KNSPatchHackPalette.restoreText)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(KNSPatchHackPalette.restoreBg, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(KNSPatchHackPalette.restoreBorder))
            }
            .buttonStyle(.plain)
            .disabled(isWorking || !inspection.isApplied)
        }
    }

    private var onlineUpdateCard: some View {
        patchCard {
            HStack {
                Label(language.text("patch_hack.online_title"), systemImage: "icloud.and.arrow.down.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(KNSPatchHackPalette.textPrimary)
                Spacer()
                Toggle("", isOn: onlineToggleBinding).labelsHidden().tint(KNSPatchHackPalette.neon)
            }
            Text(onlineSourceLabel)
                .font(.caption.monospaced())
                .foregroundStyle(KNSPatchHackPalette.neon)
            Text(onlineNote ?? language.text(onlineUpdateEnabled ? "patch_hack.online_auto_desc" : "patch_hack.online_off_desc"))
                .font(.caption)
                .foregroundStyle(KNSPatchHackPalette.textMuted)
            Button {
                if !onlineUpdateEnabled { showOnlinePasswordModal = true; return }
                Task { await checkOnlineUpdate(force: true, silent: false) }
            } label: {
                Label(
                    language.text(isCheckingOnline ? "patch_hack.online_checking" : "patch_hack.online_check_btn"),
                    systemImage: "arrow.triangle.2.circlepath"
                )
                .font(.caption.weight(.semibold))
            }
            .disabled(isCheckingOnline || isWorking)
        }
    }

    private var pathsShortcut: some View {
        NavigationLink {
            KNSRoVPatchView()
        } label: {
            HStack {
                Label("ดึง path / ไฟล์ในเกม", systemImage: "scope")
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.bold))
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(KNSPatchHackPalette.neon)
            .padding(16)
            .background(KNSPatchHackPalette.card, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(KNSPatchHackPalette.cardBorder))
        }
        .buttonStyle(.plain)
    }

    private func patchCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(KNSPatchHackPalette.card, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(KNSPatchHackPalette.cardBorder))
    }

    private var onlineSourceLabel: String {
        switch onlineStatus.source {
        case .cachedOnline:
            return language.text("patch_hack.online_source_remote", onlineStatus.versionLabel)
        case .bundled:
            return language.text("patch_hack.online_source_bundled", onlineStatus.versionLabel)
        case .none:
            return language.text("patch_hack.online_source_bundled", onlineStatus.versionLabel)
        }
    }

    private var onlineToggleBinding: Binding<Bool> {
        Binding(
            get: { onlineUpdateEnabled },
            set: { newValue in
                if newValue { showOnlinePasswordModal = true }
                else {
                    onlineUpdateEnabled = false
                    KNSOnlineSourceService.setOnlineUpdateEnabled(false)
                    onlineNote = nil
                }
            }
        )
    }

    private var onlinePasswordModal: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 14) {
                Text(language.text("patch_hack.online_title")).font(.headline)
                SecureField("รหัสผ่านออนไลน์…", text: $onlinePasswordInput)
                    .textInputAutocapitalization(.never)
                if let onlinePasswordError { Text(onlinePasswordError).font(.caption).foregroundStyle(.red) }
                HStack {
                    Button("ยกเลิก") { showOnlinePasswordModal = false }
                    Spacer()
                    Button(isVerifyingOnlinePassword ? "…" : "เปิด") { verifyOnlinePassword() }
                        .disabled(isVerifyingOnlinePassword)
                }
            }
            .padding(20)
            .frame(maxWidth: 340)
            .background(KNSPatchHackPalette.card, in: RoundedRectangle(cornerRadius: 18))
            .padding(24)
        }
    }

    private func lightweightStatus() -> KNSPayloadStatus {
        let label = KNSOnlineSourceService.lightweightPatchVersionLabel()
        return KNSPayloadStatus(source: label == "—" ? .none : .bundled, versionLabel: label, updatedAt: nil)
    }

    @MainActor
    private func refreshInspectionAsync() async {
        guard !isScanning else { return }
        isScanning = true
        let result = await Task.detached(priority: .userInitiated) {
            KNSTRoVPatchService.inspect()
        }.value
        inspection = result
        isScanning = false
    }

    private func applyPatch() {
        guard !isWorking else { return }
        isWorking = true
        statusNote = nil
        Task {
            if onlineUpdateEnabled {
                let sync = await KNSOnlineSourceService.syncOnlinePayload(force: false, timeout: 10)
                if case .failed(let msg, _) = sync { statusNote = msg }
            }
            let outcome = await Task.detached(priority: .userInitiated) {
                Result { try KNSTRoVPatchService.apply() }
            }.value
            await MainActor.run {
                isWorking = false
                switch outcome {
                case .success:
                    statusNote = "ใส่แพตช์แล้ว"
                    flashToast("ใส่แพตช์สำเร็จ")
                case .failure(let error):
                    statusNote = error.localizedDescription
                }
                Task { await refreshInspectionAsync() }
            }
        }
    }

    private func restorePatch() {
        guard !isWorking else { return }
        isWorking = true
        Task.detached(priority: .userInitiated) {
            var note = "คืนค่าแล้ว"
            do {
                try KNSTRoVPatchService.restore()
            } catch {
                note = error.localizedDescription
            }
            await MainActor.run {
                isWorking = false
                statusNote = note
                Task { await refreshInspectionAsync() }
            }
        }
    }

    private func verifyOnlinePassword() {
        guard !isVerifyingOnlinePassword else { return }
        isVerifyingOnlinePassword = true
        onlinePasswordError = nil
        Task {
            let result = await KNSOnlineSourceService.verifyOnlineUpdatePassword(onlinePasswordInput)
            await MainActor.run {
                isVerifyingOnlinePassword = false
                switch result {
                case .valid:
                    onlineUpdateEnabled = true
                    KNSOnlineSourceService.setOnlineUpdateEnabled(true)
                    showOnlinePasswordModal = false
                    onlinePasswordInput = ""
                    Task { await checkOnlineUpdate(force: true, silent: false) }
                case .invalid(let msg), .networkError(let msg):
                    onlinePasswordError = msg
                }
            }
        }
    }

    @MainActor
    private func checkOnlineUpdate(force: Bool, silent: Bool) async {
        guard !isCheckingOnline else { return }
        isCheckingOnline = true
        let result = await KNSOnlineSourceService.syncOnlinePayload(force: force, timeout: 10)
        isCheckingOnline = false
        switch result {
        case .updated(let s), .upToDate(let s):
            onlineStatus = s
            if !silent { onlineNote = language.text("patch_hack.online_updated_msg", s.versionLabel) }
        case .disabled(let s):
            onlineStatus = s
        case .failed(let msg, let fallback):
            onlineStatus = fallback
            if !silent { onlineNote = msg }
        }
    }

    private func flashToast(_ text: String) {
        withAnimation { toastMessage = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            withAnimation { toastMessage = nil }
        }
    }
}