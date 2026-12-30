import Foundation

/// KNS license + online patch payloads (client 5013 — not shared with 3105 blobs).
enum KNSConfig {
    static let knsSourceBaseURL = "https://knstest.knsx.xyz"
    static let clientAppQuery = "5013"
    /// AES-GCM AAD for CoreAssets in this IPA (pack via AOV_IFix_ESP_Tool pack_5013.py).
    static let coreAssetsAAD = "5013.CoreAssets.v1"
    static let returnURLScheme = "threeoneossix"
    static let onlineLatestPath = "/api/source/latest"
    static let onlinePasswordCheckPath = "/api/check-online-pw"
    static let onlineUpdateEnabledKey = "kns.5013.online_update_enabled.v1"

    /// RoV Thailand only (same target as 3105 `AOVPatchTarget.aovVN`).
    static let rovBundleID = "com.garena.game.kgth"
    static let rovPayloadFilenames = [
        "HeroSkin_1.bytes",
        "HeroSkin_2.bytes",
        "HeroSkin_3.bytes",
        "HeroSkin_4.bytes",
    ]

    /// Same layout as 3105 AOV / iFix (RoV TH).
    static let rovPayloadIFixDirectory = "Documents/Resources/IFix"

    static func rovInstallRelativePath(for filename: String) -> String {
        "\(rovPayloadIFixDirectory)/\(filename)"
    }
}