import SwiftUI
import UIKit

/// Temporary. Several ways to keep the small title readable over photos on iOS 26, to compare in the simulator.
enum TitleTrial {
    static let way = ProcessInfo.processInfo.environment["TRAINING_LOG_TITLE_TRIAL"]
    @MainActor static var statusBar: CGFloat {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.safeAreaInsets.top ?? -1
    }
}

struct TitleTrialPage: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let gone: Bool

    func body(content: Content) -> some View {
        switch TitleTrial.way {
        case "scheme": content.toolbarColorScheme(scheme, for: .navigationBar)
        case "style": content.background { TitleTrialBar(dark: scheme == .dark, words: false) }
        case "words": content.background { TitleTrialBar(dark: scheme == .dark, words: true) }
        case "own":
            content.navigationBarTitleDisplayMode(.inline).toolbar {
                ToolbarItem(placement: .principal) {
                    Text("Physique").font(.headline).foregroundStyle(scheme == .dark ? Color.white : Color.black).opacity(gone ? 1 : 0)
                }
            }
        default: content
        }
    }
}

/// Reaches the bar itself, to fix its appearance or only its title's colour.
struct TitleTrialBar: UIViewControllerRepresentable {
    let dark: Bool
    let words: Bool

    func makeUIViewController(context: Context) -> Finder { Finder(dark: dark, words: words) }
    func updateUIViewController(_ finder: Finder, context: Context) { finder.apply() }

    final class Finder: UIViewController {
        let dark: Bool, words: Bool
        init(dark: Bool, words: Bool) {
            self.dark = dark
            self.words = words
            super.init(nibName: nil, bundle: nil)
        }
        required init?(coder: NSCoder) { fatalError("Not used") }
        override func viewDidLoad() {
            super.viewDidLoad()
            view.isUserInteractionEnabled = false
        }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            apply()
        }
        func apply() {
            guard let bar = navigationController?.navigationBar else { return }
            if words {
                let look = bar.standardAppearance.copy()
                look.titleTextAttributes[.foregroundColor] = dark ? UIColor.white : UIColor.black
                bar.standardAppearance = look
            } else {
                bar.overrideUserInterfaceStyle = dark ? .dark : .light
            }
        }
    }
}

/// What the page measures, written on it so that the picture holds it.
struct TitleTrialNumbers: ViewModifier {
    @State private var top: CGFloat = -999
    @State private var changes: [String] = []

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY.rounded() } action: {
                top = $0
                changes = Array((changes + ["\(Int($0))"]).suffix(60))
            }
            .overlay(alignment: .top) {
                Text("\(TitleTrial.way ?? "") top \(Int(top)) status \(Int(TitleTrial.statusBar)) first \(changes.prefix(6).joined(separator: " "))")
                    .font(.system(size: 10)).foregroundStyle(.red).background(Color.white)
                    .offset(y: max(0, 330 - top))
            }
    }
}
