import SwiftUI
import UIKit

/// Opens the iPhone's colour picker directly with UIKit. SwiftUI's `ColorPicker` sometimes ignored a tap
/// on its button in the interface tests, on iOS 18 and iOS 26.
@MainActor final class ColourPicker: NSObject, UIColorPickerViewControllerDelegate {
    /// Kept while the picker is open, as the picker doesn't keep its delegate.
    private static var current: ColourPicker?
    private let pick: (Color) -> Void

    private init(pick: @escaping (Color) -> Void) { self.pick = pick }

    /// `pick` gets every colour that is tapped or dragged over, until the picker is closed.
    static func show(title: String, start: Color, pick: @escaping (Color) -> Void) {
        note("asked for")
        guard let presenter = FilePicker.topController(), !(presenter is UIColorPickerViewController) else { return }
        let owner = ColourPicker(pick: pick)
        let picker = UIColorPickerViewController()
        picker.title = title
        picker.supportsAlpha = false
        picker.selectedColor = UIColor(start).resolvedColor(with: presenter.traitCollection)
        picker.delegate = owner
        picker.overrideUserInterfaceStyle = presenter.traitCollection.userInterfaceStyle
        // As tall as its colour grid, which has 12 columns and 10 rows, and what is above and below it.
        let grid = (min(presenter.view.bounds.width, 500) - 32) * 10 / 12
        picker.sheetPresentationController?.detents = [
            .custom { min($0.maximumDetentValue, grid + 215) }, .large()
        ]
        current = owner
        presenter.present(picker, animated: true) { note("on the screen") }
        note("presenting over \(type(of: presenter)), taken: \(presenter.presentedViewController === picker)")
    }

    /// For the interface tests' log, which `[log]` in a commit message keeps.
    private static func note(_ text: String) {
        #if DEBUG
        NSLog("ColourPicker: %@", text)
        #endif
    }

    func colorPickerViewController(_ controller: UIColorPickerViewController, didSelect color: UIColor, continuously: Bool) {
        pick(Color(uiColor: color))
    }

    func colorPickerViewControllerDidFinish(_ controller: UIColorPickerViewController) { Self.current = nil }
}
