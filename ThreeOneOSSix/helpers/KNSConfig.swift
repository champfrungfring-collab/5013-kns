import Foundation

/// KNS license + online patch payloads (same backend as 3105).
enum KNSConfig {
    static let knsSourceBaseURL = "https://knstest.knsx.xyz"
    static let clientAppQuery = "5013"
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
}