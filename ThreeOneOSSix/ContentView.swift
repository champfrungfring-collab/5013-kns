import SwiftUI
import UIKit

private enum UtilitySheet: String, Identifiable {
    case files, hub, settings, logs
    var id: String { rawValue }
}

struct ContentView: View {
    @Environment(\.appLanguage) private var language
    @EnvironmentObject private var patchDraftCoordinator: PatchDraftCoordinator
    @EnvironmentObject private var patchStore: PatchProjectStore
    @EnvironmentObject private var repositoryStore: PackageRepositoryStore
    @StateObject private var scanCoordinator = ScanCoordinator()
    @State private var activeUtility: UtilitySheet?
    @State private var tabNavigation = AppTabNavigationState()
    @State private var showAppGroupAlert = false
    @EnvironmentObject private var appState: AppState

    var body: some View {
        KNSPatchHackView(
            onOpenFiles: { activeUtility = .files },
            onOpenHub: { activeUtility = .hub },
            onOpenSettings: { activeUtility = .settings },
            onOpenLogs: { activeUtility = .logs }
        )
        .onAppear {
            KNSOnlineSourceService.warmBundledMetadataIfNeeded()
#if !targetEnvironment(simulator)
            if SandboxAccess.needsWorseQuery, SandboxAccess.appGroup == nil {
                showAppGroupAlert = true
            }
#endif
        }
        .alert(language.text("appgroup.title"), isPresented: $showAppGroupAlert) {
            Button(language.text("common.ok")) {}
        } message: {
            Text(language.text("appgroup.message"))
        }
        .sheet(item: $activeUtility) { sheet in
            switch sheet {
            case .files:
                AppDataBrowserView(
                    tabSession: .constant(FilesTabSession()),
                    onOpenSettings: { activeUtility = .settings },
                    onOpenLogs: { activeUtility = .logs }
                )
            case .hub:
                ThreeOneOSSixHubView(tabNavigation: $tabNavigation)
            case .settings:
                NavigationStack { SettingsView() }
            case .logs:
                LogView()
            }
        }
        .environmentObject(scanCoordinator)
        .overlay(alignment: .bottom) {
            if scanCoordinator.isRunning {
                ScanRunningBanner()
                    .environmentObject(scanCoordinator)
                    .environment(\.appLanguage, language)
            }
        }
        .patchStorePresentation(patchStore)
        .repositoryStorePresentation(repositoryStore, patchStore: patchStore)
        .onChange(of: patchDraftCoordinator.request?.id) { id in
            if id != nil { activeUtility = .hub }
        }
    }
}

/// Full 5013 tools (เดิมอยู่ในแท็บ) — เปิดจากเมนูบนหน้า RoV.
struct ThreeOneOSSixHubView: View {
    @Environment(\.appLanguage) private var language
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Binding var tabNavigation: AppTabNavigationState
    @Environment(\.dismiss) private var dismiss

    private var featureVisibility: FeatureVisibility {
        FeatureVisibility(
            selectedSections: [.home, .files, .search, .cleaner, .wallpapers],
            wallpapersSupported: WallpaperFeatureSupportPolicy.isSupported(major: AppInfo.versionTuple.major),
            developerModeEnabled: true
        )
    }

    var body: some View {
        NavigationStack {
            TabView(selection: Binding(
                get: { tabNavigation.selectedTab },
                set: { tabNavigation.select($0) }
            )) {
                FeatureHubView(
                    onOpenSettings: { },
                    onOpenLogs: { }
                )
                .tabItem { Label(language.text(AppSection.home.titleKey), systemImage: AppSection.home.systemImage) }
                .tag(AppSection.home.rawValue)

                AppDataBrowserView(tabSession: .constant(FilesTabSession()))
                .tabItem { Label(language.text(AppSection.files.titleKey), systemImage: AppSection.files.systemImage) }
                .tag(AppSection.files.rawValue)

                RepositorySearchView(onOpenSettings: { }, onOpenLogs: { })
                .tabItem { Label(language.text(AppSection.search.titleKey), systemImage: AppSection.search.systemImage) }
                .tag(AppSection.search.rawValue)

                CleanerView(onOpenSettings: { })
                .tabItem { Label(language.text(AppSection.cleaner.titleKey), systemImage: AppSection.cleaner.systemImage) }
                .tag(AppSection.cleaner.rawValue)

                BackupTabView()
                .tabItem { Label(language.text(AppSection.backup.titleKey), systemImage: AppSection.backup.systemImage) }
                .tag(AppSection.backup.rawValue)
            }
            .navigationTitle("5013")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("common.done")) { dismiss() }
                }
            }
        }
    }
}