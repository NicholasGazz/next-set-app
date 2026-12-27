import Foundation

/// Which of the two apps this is. This repository builds "Next Set 2" (the trial edition), which
/// installs beside Next Set and has its own database and settings. Next Set is a separate app.
///
/// project.yml writes the edition to Info.plist. The bundle ID can't be used, as signing replaces it.
enum AppEdition: String {
    case main, trial

    static let current = (Bundle.main.object(forInfoDictionaryKey: "NextSetEdition") as? String)
        .flatMap(AppEdition.init(rawValue:)) ?? .main

    static var isTrial: Bool { current == .trial }

    /// Whether Next Set can be installed beside this app. It can't once this one is signed with the app ID its
    /// certificate was made for: only one app can have that ID, and Next Set used it.
    static let isBesideNextSet = isBeside(trial: isTrial, signing: .current)

    static func isBeside(trial: Bool, signing: AppSigning) -> Bool { trial && signing != .matches }

    /// The name on the Home Screen, for directions to iPhone Settings and the Health app.
    static var name: String { isTrial ? "Next Set 2" : "Next Set" }
}
