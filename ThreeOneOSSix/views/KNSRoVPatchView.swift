import SwiftUI

/// KNS RoV TH — only `com.garena.game.kgth`: online update + path scan + patch (3105 Patch Hack parity).
struct KNSRoVPatchView: View {
    @Environment(\.appLanguage) private var language
    @Environment(\.appTheme) private var theme

    @AppStorage(KNSConfig.onlineUpdateEnabledKey) private var onlineUpdateEnabled = false

    @State private var inspection = KNSTRoVPatchService.inspect()
    @State private var containerPath: String?
    @State private var isScanning = false
    @State private var isWorking = false
    @State private var statusNote: String?

    @State private var onlineStatus = KNSRoVPatchView.initialOnlineStatus()
    @State private var onlineNote: String?
    @State private var isCheckingOnline = false
    @State private var didInitialOnlineCheck = false

    @State private var showOnlinePasswordModal = false
    @State private var onlinePasswordInput = ""
    @State private var onlinePasswordError: String?
    @State private var isVerifyingOnlinePassword = false

    var body: some View {
        List {
            onlineUpdateSection
            gameStatusSection
            pathsSection
            patchSection
        }
        .navigationTitle("KNS · RoV")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            KNSOnlineSourceService.warmBundledMetadataIfNeeded()
            rescan()
            onlineStatus = KNSOnlineSourceService.currentStatus()
            if onlineUpdateEnabled, !didInitialOnlineCheck {
                didInitialOnlineCheck = true
                Task { await checkOnlineUpdate(force: false, silent: true) }
            }
        }
        .onChange(of: onlineUpdateEnabled) { _ in
            onlineStatus = KNSOnlineSourceService.currentStatus()
            onlineNote = nil
        }
        .sheet(isPresented: $showOnlinePasswordModal) {
            onlinePasswordSheet
        }
    }

    // MARK: - Online (3105-style)

    private var onlineUpdateSection: some View {
        Section {
            Toggle(isOn: onlineToggleBinding) {
                VStack(alignment: .leading, spacing: 4) {
                    Label(language.text("patch_hack.online_title"), systemImage: "icloud.and.arrow.down.fill")
                    Text(onlineSourceLabel)
                        .font(.caption.monospaced())
                        .foregroundStyle(theme.accent)
                }
            }

            Text(onlineNote ?? language.text(onlineUpdateEnabled ? "patch_hack.online_auto_desc" : "patch_hack.online_off_desc"))
                .font(.caption)
                .foregroundStyle(.secondary)

            Button {
                if !onlineUpdateEnabled {
                    openOnlinePasswordPrompt()
                    return
                }
                Task { await checkOnlineUpdate(force: true, silent: false) }
            } label: {
                HStack {
                    Label(
                        language.text(isCheckingOnline ? "patch_hack.online_checking" : "patch_hack.online_check_btn"),
                        systemImage: "arrow.triangle.2.circlepath"
                    )
                    Spacer()
                    if isCheckingOnline { ProgressView().controlSize(.small) }
                }
            }
            .disabled(isCheckingOnline || isWorking)
        } header: {
            Text("อัปเดตออนไลน์")
        }
    }

    private var onlineSourceLabel: String {
        if !onlineUpdateEnabled {
            return language.text("patch_hack.online_source_bundled", onlineStatus.versionLabel)
        }
        switch onlineStatus.source {
        case .cachedOnline:
            return language.text("patch_hack.online_source_remote", onlineStatus.versionLabel)
        case .bundled:
            return language.text("patch_hack.online_source_bundled", onlineStatus.versionLabel)
        case .none:
            return language.text("patch_hack.online_source_bundled", "—")
        }
    }

    private var onlineToggleBinding: Binding<Bool> {
        Binding(
            get: { onlineUpdateEnabled },
            set: { newValue in
                if newValue {
                    openOnlinePasswordPrompt()
                } else {
                    onlineUpdateEnabled = false
                    KNSOnlineSourceService.setOnlineUpdateEnabled(false)
                    onlineNote = nil
                }
            }
        )
    }

    private func openOnlinePasswordPrompt() {
        onlinePasswordInput = ""
        onlinePasswordError = nil
        isVerifyingOnlinePassword = false
        showOnlinePasswordModal = true
    }

    private var onlinePasswordSheet: some View {
        NavigationStack {
            Form {
                Section {
                    Text("เปิดอัปเดตออนไลน์ต้องใส่รหัสผ่านอัปเดต (เหมือน 3105)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    SecureField("รหัสผ่านอัปเดตออนไลน์…", text: $onlinePasswordInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { verifyAndEnableOnlineUpdate() }
                    if let onlinePasswordError, !onlinePasswordError.isEmpty {
                        Text(onlinePasswordError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(language.text("patch_hack.online_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("common.cancel")) {
                        showOnlinePasswordModal = false
                    }
                    .disabled(isVerifyingOnlinePassword)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isVerifyingOnlinePassword ? "…" : language.text("common.confirm")) {
                        verifyAndEnableOnlineUpdate()
                    }
                    .disabled(isVerifyingOnlinePassword || onlinePasswordInput.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func verifyAndEnableOnlineUpdate() {
        guard !isVerifyingOnlinePassword else { return }
        let entered = onlinePasswordInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !entered.isEmpty else {
            onlinePasswordError = "กรุณากรอกรหัสผ่านอัปเดตออนไลน์"
            return
        }
        isVerifyingOnlinePassword = true
        onlinePasswordError = nil
        Task {
            let result = await KNSOnlineSourceService.verifyOnlineUpdatePassword(entered)
            await MainActor.run {
                isVerifyingOnlinePassword = false
                switch result {
                case .valid:
                    onlineUpdateEnabled = true
                    KNSOnlineSourceService.setOnlineUpdateEnabled(true)
                    showOnlinePasswordModal = false
                    onlinePasswordInput = ""
                    onlinePasswordError = nil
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
        if !silent {
            onlineNote = language.text("patch_hack.online_checking")
        }
        let result = await KNSOnlineSourceService.syncOnlinePayload(force: force, timeout: 8.0)
        isCheckingOnline = false
        switch result {
        case .updated(let status):
            onlineStatus = status
            onlineNote = language.text("patch_hack.online_updated_msg", status.versionLabel)
        case .upToDate(let status):
            onlineStatus = status
            if !silent {
                onlineNote = language.text("patch_hack.online_uptodate_msg")
            }
        case .disabled(let status):
            onlineStatus = status
        case .failed(let message, let fallback):
            onlineStatus = fallback
            if !silent {
                let detail = message.trimmingCharacters(in: .whitespacesAndNewlines)
                onlineNote = detail.isEmpty ? language.text("patch_hack.online_failed_msg") : detail
            }
        }
    }

    // MARK: - Game / paths / patch

    private var gameStatusSection: some View {
        Section {
            LabeledContent("แพ็กเกจเกม") {
                Text(KNSConfig.rovBundleID)
                    .font(.caption.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            LabeledContent("ติดตั้ง") {
                Text(inspection.isInstalled ? "พบในเครื่อง" : "ไม่พบ")
                    .foregroundStyle(inspection.isInstalled ? Color.green : Color.orange)
            }
            LabeledContent("แพตช์ KNS") {
                Text(inspection.isApplied ? "ใส่แล้ว" : "ยังไม่ใส่")
                    .foregroundStyle(inspection.isApplied ? theme.accent : .secondary)
            }
        } header: {
            Text("RoV ประเทศไทย (KNS)")
        } footer: {
            Text("ใช้เฉพาะ \(KNSConfig.rovBundleID) เหมือน 3105")
        }
    }

    private var pathsSection: some View {
        Section {
            Button {
                rescan()
            } label: {
                HStack {
                    Label("ดึง path ในเกม", systemImage: "arrow.clockwise")
                    Spacer()
                    if isScanning { ProgressView().controlSize(.small) }
                }
            }
            .disabled(isScanning || isWorking)

            if inspection.hits.isEmpty, inspection.isInstalled, !isScanning {
                Text("ไม่พบ HeroSkin_*.bytes — บน iOS 26+ ต้องได้ sandbox grant แล้วสแกนใหม่ หรือเปิด RoV ให้มีโฟลเดอร์ Documents แล้วจะใช้ path IFix อัตโนมัติ")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let containerPath {
                ForEach(inspection.hits) { hit in
                    NavigationLink {
                        FileReplaceDirectoryBrowser(
                            containerPath: containerPath,
                            rootTitle: "RoV TH",
                            initialFocusAbsolutePath: KNSTRoVPatchService.absolutePath(
                                containerPath: containerPath,
                                relativePath: hit.relativePath
                            ),
                            onPick: { _ in }
                        )
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(hit.filename)
                                .font(.subheadline.weight(.semibold))
                            Text(hit.relativePath)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                }
            }
        } header: {
            Text("Path ในเกม")
        }
    }

    private var patchSection: some View {
        Section {
            Button {
                performApply()
            } label: {
                HStack {
                    Label("ใส่แพตช์", systemImage: "bolt.shield.fill")
                    Spacer()
                    if isWorking { ProgressView().controlSize(.small) }
                }
            }
            .disabled(!inspection.isInstalled || isWorking || isScanning)

            Button(role: .destructive) {
                performRestore()
            } label: {
                Label("คืนค่าไฟล์เกม", systemImage: "arrow.uturn.backward")
            }
            .disabled(!inspection.isApplied || isWorking)

            NavigationLink {
                FileReplaceView(onlyBundleID: KNSConfig.rovBundleID)
            } label: {
                Label("แทนที่ไฟล์ด้วยมือ", systemImage: "doc.on.doc")
            }

            if let statusNote {
                Text(statusNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("แพตช์")
        } footer: {
            Text("เปิดออนไลน์แล้วกดแพตช์จะดึงล่าสุดก่อนใส่ · ปิดออนไลน์ใช้ CoreAssets ใน IPA → KNS-Patch")
        }
    }

    private func rescan() {
        isScanning = true
        DispatchQueue.global(qos: .userInitiated).async {
            let path = ContainerStore.resolveAppContainerPath(bundleID: KNSConfig.rovBundleID)
            let next = KNSTRoVPatchService.inspect()
            DispatchQueue.main.async {
                containerPath = path
                inspection = next
                isScanning = false
            }
        }
    }

    private func performApply() {
        isWorking = true
        statusNote = nil
        Task {
            if onlineUpdateEnabled {
                await checkOnlineUpdate(force: false, silent: true)
            }
            let result: Result<[String], Error> = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let inner = Result { try KNSTRoVPatchService.apply() }
                    continuation.resume(returning: inner)
                }
            }
            await MainActor.run {
                isWorking = false
                switch result {
                case .success(let paths):
                    statusNote = "ใส่แพตช์แล้ว · \(paths.count) path"
                    inspection = KNSTRoVPatchService.inspect()
                    containerPath = ContainerStore.resolveAppContainerPath(bundleID: KNSConfig.rovBundleID)
                    onlineStatus = KNSOnlineSourceService.currentStatus()
                case .failure(let error):
                    statusNote = error.localizedDescription
                }
            }
        }
    }

    private func performRestore() {
        isWorking = true
        statusNote = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let result: Result<Void, Error> = Result {
                try KNSTRoVPatchService.restore()
            }
            DispatchQueue.main.async {
                isWorking = false
                switch result {
                case .success:
                    statusNote = "คืนค่าแล้ว"
                    inspection = KNSTRoVPatchService.inspect()
                case .failure(let error):
                    statusNote = error.localizedDescription
                }
            }
        }
    }

    private static func initialOnlineStatus() -> KNSPayloadStatus {
        KNSPayloadStatus(
            source: .none,
            versionLabel: KNSOnlineSourceService.lightweightPatchVersionLabel(),
            updatedAt: nil
        )
    }
}