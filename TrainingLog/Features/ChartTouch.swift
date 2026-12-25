import SwiftUI
import UIKit

extension View {
    /// Calls `select` with the touched place, in this view's own coordinates, for a tap or a
    /// sideways slide. An up or down swipe is left alone, so it scrolls the page.
    func chartTouch(_ select: @escaping (CGPoint) -> Void) -> some View {
        gesture(SidewaysSlide(moved: select))
            .simultaneousGesture(SpatialTapGesture().onEnded { select($0.location) })
    }
}

/// A SwiftUI drag that starts at once takes every touch, so a swipe that began on a chart couldn't
/// scroll. This one only starts if the finger is moving sideways.
private struct SidewaysSlide: UIGestureRecognizerRepresentable {
    let moved: (CGPoint) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let speed = pan.velocity(in: pan.view)
            return abs(speed.x) > abs(speed.y)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed, .ended: moved(context.converter.localLocation)
        default: break
        }
    }
}
