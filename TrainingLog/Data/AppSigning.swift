import Foundation

/// Compares the app's bundle ID with the one it was signed for. iOS can refuse to hand over files
/// and folders when a sideloaded app's two IDs differ, and nothing on screen says so.
enum AppSigning: String {
    case matches = "Matches", differs = "Doesn’t match", unknown = "Not found"

    static var current: AppSigning {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return .unknown }
        return check(profile: data, bundleID: Bundle.main.bundleIdentifier ?? "")
    }

    /// A provisioning profile is a property list inside a signed wrapper.
    static func check(profile: Data, bundleID: String) -> AppSigning {
        guard let start = profile.range(of: Data("<?xml".utf8)),
              let end = profile.range(of: Data("</plist>".utf8), in: start.lowerBound..<profile.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: Data(profile[start.lowerBound..<end.upperBound]),
                                                                      options: [], format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any],
              let full = entitlements["application-identifier"] as? String,
              let dot = full.firstIndex(of: ".") else { return .unknown }
        let signed = String(full[full.index(after: dot)...])
        if signed.hasSuffix("*") { return bundleID.hasPrefix(signed.dropLast()) ? .matches : .differs }
        return signed == bundleID ? .matches : .differs
    }
}
