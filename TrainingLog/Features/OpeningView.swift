import SwiftUI

/// The sums behind the opening. The app icon is drawn on a 1024 by 1024 canvas, and shown here at `size` points.
enum OpeningMotion {
    static let size = 132.0
    /// How long the icon takes to draw, and then to open.
    static let drawing = 0.44, opening = 0.36
    /// One step of the icon's canvas in points.
    static let unit = size / 1024
    /// The clear part inside the ring, before it widens.
    static let inside = 256 * unit

    /// Slow at both ends, from 0 to 1.
    static func eased(_ progress: Double) -> Double {
        let part = min(1, max(0, progress))
        return part * part * (3 - 2 * part)
    }

    /// How far the ring has widened. It ends just past the corners of the screen.
    static func radius(_ progress: Double, width: Double, height: Double) -> Double {
        let far = (width * width + height * height).squareRoot() / 2 + 20
        let share = eased(progress)
        return inside + (far - inside) * share * share
    }

    /// The canvas inside the ring clears early on, so the app shows through as it widens.
    static func veil(_ progress: Double) -> Double { max(0, 1 - 3.2 * progress) }

    /// The arrow has gone by the time the ring is halfway.
    static func arrow(_ progress: Double) -> Double { max(0, 1 - progress * opening / 0.17) }
}

/// The app icon over the app as it opens. It draws itself, then opens onto Home. It covers only the first opening
/// since the app was closed, never coming back to it, and it waits if the log needs longer.
struct OpeningView: View {
    /// The log is open.
    let ready: Bool
    let isFirstOpen: Bool
    /// Puts the app behind the icon. Not before the icon is drawn, as building Home would make the drawing stutter.
    let reveal: () -> Void
    let done: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingKey.appearance) private var appearance: AppAppearance = .system
    @State private var icon = AppIconChoice.current
    @State private var started = false
    @State private var drawn = false
    @State private var waiting = false
    @State private var leaving = false
    @State private var progress = 0.0

    /// Interface tests open the app many times, and look for Home straight away.
    static var isWanted: Bool {
        #if DEBUG && targetEnvironment(simulator)
        let environment = ProcessInfo.processInfo.environment
        return environment["TRAINING_LOG_UI_TEST_ID"] == nil || environment["TRAINING_LOG_UI_TEST_OPENING"] != nil
        #else
        return true
        #endif
    }

    var body: some View {
        ZStack {
            if icon == .ring && !reduceMotion {
                RingOpening(progress: progress, started: started)
            } else {
                PictureOpening(progress: progress, started: started || reduceMotion, icon: icon, grows: !reduceMotion)
            }
            if waiting && !leaving {
                OpeningMessage(isFirstOpen: isFirstOpen).offset(y: 150).transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { drawn = true }
        // Home takes taps as soon as it starts to show.
        .allowsHitTesting(!leaving)
        .accessibilityHidden(!waiting)
        .accessibilityIdentifier("opening")
        .preferredColorScheme(Appearance.shared.custom.theme.scheme ?? appearance.scheme)
        .task { await draw() }
        .task(id: ready && drawn) { await open() }
    }

    private func draw() async {
        started = true
        if !reduceMotion { try? await Task.sleep(for: .seconds(OpeningMotion.drawing)) }
        drawn = true
        try? await Task.sleep(for: .milliseconds(600))
        guard !leaving, !Task.isCancelled else { return }
        withAnimation(Motion.fade) { waiting = true }
    }

    private func open() async {
        guard ready, drawn, !leaving else { return }
        leaving = true
        reveal()
        // Lets Home be built first. This only carries on once that is done.
        try? await Task.sleep(for: .milliseconds(60))
        let time = reduceMotion ? 0.2 : OpeningMotion.opening
        withAnimation(.linear(duration: time)) { progress = 1 }
        try? await Task.sleep(for: .seconds(time + 0.03))
        done()
    }
}

/// What to say when the log takes a moment to open.
struct OpeningMessage: View {
    let isFirstOpen: Bool

    var body: some View {
        VStack(spacing: 12) {
            ProgressView("Opening your training log…")
            if isFirstOpen {
                Text("After an update, the first launch can take a minute while your history is prepared.")
                    .font(.footnote).foregroundStyle(DashboardStyle.secondary).multilineTextAlignment(.center)
            }
        }
        .padding()
    }
}

/// The Blue ring icon: the ring fills and the arrow moves forward, then the ring widens until the app is all there is.
private struct RingOpening: View, Animatable {
    var progress: Double
    let started: Bool

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let unit = OpeningMotion.unit
        GeometryReader { space in
            let radius = OpeningMotion.radius(progress, width: Double(space.size.width), height: Double(space.size.height))
            let grown = radius / OpeningMotion.inside
            let across = CGFloat(608 * unit * grown), thick = CGFloat(96 * unit * grown)
            let line = StrokeStyle(lineWidth: thick, lineCap: .round)
            let gone = 1 - OpeningMotion.arrow(progress)
            ZStack {
                Surround(radius: progress > 0 ? CGFloat(radius) : 0).fill(DashboardStyle.canvas, style: FillStyle(eoFill: true))
                if progress > 0 {
                    Circle().fill(DashboardStyle.canvas).frame(width: CGFloat(radius * 2) + 1, height: CGFloat(radius * 2) + 1)
                        .opacity(OpeningMotion.veil(progress))
                }
                Circle().stroke(DashboardStyle.adaptive(light: 0xD3DEF5, dark: 0x33363F), style: line)
                    .frame(width: across, height: across)
                Circle().trim(from: 0, to: started ? 0.75 : 0)
                    .stroke(DashboardStyle.adaptive(light: 0x1F5DE5, dark: 0x85B9FF), style: line)
                    .rotationEffect(.degrees(-90))
                    .frame(width: across, height: across)
                    .animation(.timingCurve(0.3, 0.1, 0.2, 1, duration: 0.4), value: started)
                Arrow().stroke(DashboardStyle.adaptive(light: 0x14213D, dark: 0xFFFFFF),
                               style: StrokeStyle(lineWidth: CGFloat(96 * unit), lineCap: .round, lineJoin: .round))
                    .frame(width: CGFloat(116 * unit), height: CGFloat(232 * unit))
                    .offset(x: CGFloat(16 * unit + 19 * gone))
                    .opacity(1 - gone)
                    .offset(x: started ? 0 : CGFloat(-190 * unit))
                    .opacity(started ? 1 : 0)
                    .animation(.spring(response: 0.3, dampingFraction: 1).delay(0.11), value: started)
            }
            .frame(width: space.size.width, height: space.size.height)
        }
    }

    /// The whole screen, with a hole in the middle.
    private struct Surround: Shape {
        let radius: CGFloat

        func path(in rect: CGRect) -> Path {
            Path { path in
                path.addRect(rect)
                path.addEllipse(in: CGRect(x: rect.midX - radius, y: rect.midY - radius, width: radius * 2, height: radius * 2))
            }
        }
    }

    private struct Arrow: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.addLines([CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.midY),
                               CGPoint(x: rect.minX, y: rect.maxY)])
            }
        }
    }
}

/// The other icons are single pictures, so they settle into place and then grow and clear.
private struct PictureOpening: View, Animatable {
    var progress: Double
    let started: Bool
    let icon: AppIconChoice
    let grows: Bool

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let size = CGFloat(OpeningMotion.size)
        let left = 1 - OpeningMotion.eased(progress)
        ZStack {
            DashboardStyle.canvas.opacity(left)
            Image(icon.picture).resizable().scaledToFit()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.225))
                .scaleEffect(started ? 1 : 0.8)
                .opacity(started ? 1 : 0)
                .animation(.spring(response: 0.34, dampingFraction: 1), value: started)
                .scaleEffect(grows ? CGFloat(1 + 1.1 * (1 - left)) : 1)
                .opacity(left)
        }
    }
}
