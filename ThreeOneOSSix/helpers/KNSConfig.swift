import Foundation

/// KNS license + online patch payloads (same backend as 3105).
enum KNSConfig {
    static let knsSourceBaseURL = "https://knstest.knsx.xyz"
    static let clientAppQuery = "5013"
    static let returnURLScheme = "threeoneossix"
    static let onlineLatestPath = "/api/source/latest"
    static let onlineUpdateEnabledKey = "kns.5013.online_update_enabled.v1"
}