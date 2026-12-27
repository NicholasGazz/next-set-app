import SwiftUI

/// The app's springs. Each has no bounce unless something was moved by hand, and with Reduce Motion
/// on, a short fade takes its place.
enum Motion {
    static let press = Animation.spring(response: 0.25, dampingFraction: 1)

    /// A set saving and the next one lighting up.
    static func save(_ reduce: Bool) -> Animation { reduce ? fade : .spring(response: 0.3, dampingFraction: 1) }
    /// The Undo bar arriving and leaving.
    static func bar(_ reduce: Bool) -> Animation { reduce ? fade : .spring(response: 0.35, dampingFraction: 0.9) }
    /// A chart or review changing its period.
    static func period(_ reduce: Bool) -> Animation { reduce ? fade : .spring(response: 0.35, dampingFraction: 1) }
    /// The weekly goal ring filling.
    static func ring(_ reduce: Bool) -> Animation? { reduce ? nil : .spring(response: 0.6, dampingFraction: 1) }
    /// The tick on a saved set drawing itself.
    static func tick(_ reduce: Bool) -> Animation? { reduce ? nil : .easeOut(duration: 0.28) }
    /// A graph's marker following a finger from point to point. The number beside it changes at once.
    static func read(_ reduce: Bool) -> Animation? { reduce ? nil : .easeOut(duration: 0.14) }
    /// Something saved on a sheet reaching the page behind it. It waits for the sheet to get out of the way.
    static func landed(_ reduce: Bool) -> Animation { period(reduce).delay(0.3) }

    static let fade = Animation.easeOut(duration: 0.2)
}

extension AnyTransition {
    /// A plain fade, but what is leaving stops taking taps at once. Otherwise it lies over what replaces it
    /// until the animation has settled, and catches a quick tap meant for that.
    @MainActor static var fading: AnyTransition { .modifier(active: Fading(gone: true), identity: Fading(gone: false)) }

    /// New content comes in from the side it's towards, as the old fades where it is.
    @MainActor static func arriving(forward: Bool, reduce: Bool) -> AnyTransition {
        reduce ? .fading : .asymmetric(insertion: .offset(x: forward ? 46 : -46).combined(with: .opacity), removal: .fading)
    }
}

extension View {
    /// Digits roll when the number changes inside an animation. With Reduce Motion they fade.
    func rolls(_ value: Double) -> some View { modifier(Rolling(value: value)) }

    /// For a graph whose marks move to their new places when it changes. With Reduce Motion the old graph
    /// fades out as the new one fades in, so `key` has to name everything that changes its shape.
    func reshapes(_ key: String, reduce: Bool) -> some View { id(reduce ? key : "").transition(.fading) }
}

private struct Fading: ViewModifier {
    let gone: Bool

    func body(content: Content) -> some View {
        content.opacity(gone ? 0 : 1).allowsHitTesting(!gone)
    }
}

private struct Rolling: ViewModifier {
    let value: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.contentTransition(reduceMotion ? .opacity : .numericText(value: value))
    }
}

/// A short side-to-side shake each time `count` goes up by one inside an animation.
struct Nudge: ViewModifier, Animatable {
    var animatableData: Double

    init(count: Int) { animatableData = Double(count) }

    /// Nothing at a whole number, and smaller towards the end of each shake.
    static func offset(at count: Double) -> Double {
        let part = count - count.rounded(.down)
        return sin(part * 3 * 2 * .pi) * 6 * (1 - part)
    }

    func body(content: Content) -> some View {
        content.offset(x: CGFloat(Self.offset(at: animatableData)))
    }
}

/// A press on something that isn't button-shaped, such as a day tile.
struct PressStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

/// A message over the bottom of the screen with one thing to do about it. It stays until the next change,
/// or until it is flicked down.
struct ActionBar: View {
    let text: String
    let action: String
    var identifier = "undo"
    /// Takes the bar away without doing anything. Nil for a message that has to stay.
    var dismiss: (() -> Void)?
    let perform: () -> Void
    @Environment(\.appAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulled: CGFloat = 0

    var body: some View {
        HStack(spacing: 12) {
            Text(text).font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, alignment: .leading)
            Button {
                Haptic.undo()
                perform()
            } label: {
                Text(action).font(.subheadline.weight(.semibold)).foregroundStyle(accent.accent)
                    .frame(minWidth: 56, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityIdentifier(identifier)
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 4)
        .modifier(FloatingBar())
        .padding(.horizontal, 16).padding(.bottom, 8)
        .offset(y: pulled)
        .gesture(flick)
        .accessibilityAction(.escape) { dismiss?() }
        .onAppear { AccessibilityNotification.Announcement("\(text). \(action) is at the bottom of the screen.").post() }
        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
    }

    /// Follows the finger down. A flick or a long enough pull lets it go, and anything less springs back.
    private var flick: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                guard dismiss != nil else { return }
                pulled = value.translation.height > 0 ? value.translation.height : value.translation.height * 0.15
            }
            .onEnded { value in
                if let dismiss, value.predictedEndTranslation.height > 60 {
                    withAnimation(Motion.bar(reduceMotion)) { dismiss() }
                } else {
                    withAnimation(Motion.bar(reduceMotion)) { pulled = 0 }
                }
            }
    }
}

/// What the phone's taps mean. Each is played once, at the moment of the thing it's about, and all of them
/// follow Haptics in Settings. Graphs and periods that change by selection use the same light tick.
@MainActor enum Haptic {
    private static var on: Bool { Appearance.shared.custom.haptics }

    /// Something was chosen or moved a step: a weight step, Skip, a day or a month.
    static func tick() { if on { UISelectionFeedbackGenerator().selectionChanged() } }
    /// Something was saved, corrected or deleted.
    static func tap() { if on { UIImpactFeedbackGenerator(style: .medium).impactOccurred() } }
    /// Only for the day's last set, the weekly goal and a new best 1RM.
    static func finish() { if on { UINotificationFeedbackGenerator().notificationOccurred(.success) } }
    /// A set was ticked with something missing.
    static func warning() { if on { UINotificationFeedbackGenerator().notificationOccurred(.warning) } }
    static func undo() { if on { UIImpactFeedbackGenerator(style: .light).impactOccurred() } }
}

/// A bar that floats over what scrolls beneath it: glass from iOS 26, a blurred bar before that.
private struct FloatingBar: ViewModifier {
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *) {
            content.glassEffect(.regular.interactive(), in: .rect(cornerRadius: 26))
        } else {
            blurred(content)
        }
        #else
        blurred(content)
        #endif
    }

    private func blurred(_ content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: DashboardStyle.radius(16))
        return content
            .background(.regularMaterial, in: shape)
            .overlay { shape.strokeBorder(DashboardStyle.border).allowsHitTesting(false) }
            .shadow(color: .black.opacity(0.16), radius: 12, y: 5)
    }
}

/// A tab with nothing in it yet: what goes here, and the one way to start.
struct EmptyScreen<Actions: View>: View {
    let icon: String
    let title: String
    let detail: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 46, weight: .light)).foregroundStyle(DashboardStyle.secondary)
                .accessibilityHidden(true)
            Text(title).font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
            Text(detail).font(.subheadline).foregroundStyle(DashboardStyle.secondary)
            VStack(spacing: 8) { actions }.padding(.top, 8).frame(maxWidth: 300)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24).padding(.vertical, 56)
    }
}

/// A number over its name, for a row of two or three.
struct Figure: View {
    let label: String
    let value: String
    /// The number in `value`, so its digits can roll when it changes.
    var number = 0.0
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        Group {
            if textSize.isAccessibilitySize {
                // Stacked under each other, the names line up on one side and the numbers on the other.
                HStack(alignment: .firstTextBaseline) {
                    Text(label).foregroundStyle(DashboardStyle.secondary)
                    Spacer(minLength: 8)
                    Text(value).fontWeight(.bold).numeric().rolls(number)
                }
                .font(.body)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(value).font(.title3.weight(.bold)).numeric().rolls(number)
                    Text(label).font(.footnote).foregroundStyle(DashboardStyle.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Side by side, or stacked at the accessibility text sizes.
struct AdaptiveRow<Content: View>: View {
    var spacing: CGFloat = 12
    var alignment: VerticalAlignment = .top
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
                                                  : AnyLayout(HStackLayout(alignment: alignment, spacing: spacing))
        layout { content }
    }
}

/// A name and its value on one line, or stacked at the accessibility text sizes.
struct ValueRow: View {
    let title: String
    let value: String

    init(_ title: String, value: String) {
        self.title = title
        self.value = value
    }

    var body: some View {
        AdaptiveRow(spacing: 4, alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(Color.primary)
            FillingSpace()
            Text(value).foregroundStyle(DashboardStyle.secondary).numeric()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Pushes the two ends of an `AdaptiveRow` apart, and takes no room once the row is stacked.
struct FillingSpace: View {
    @Environment(\.dynamicTypeSize) private var textSize
    var body: some View { if !textSize.isAccessibilitySize { Spacer(minLength: 8) } }
}

/// Said when saved records can't be read, so it never looks as if there are none.
struct ReadFailure: View {
    /// What couldn't be read, such as "your workouts".
    let what: String
    let retry: () -> Void

    var body: some View {
        Panel {
            Label("Couldn’t read \(what)", systemImage: "exclamationmark.triangle.fill")
                .font(.headline).foregroundStyle(DashboardStyle.caution)
            Text("Nothing was deleted. Try again, or close Next Set and open it again.")
                .font(.subheadline).foregroundStyle(DashboardStyle.secondary)
            Button("Try again", action: retry).buttonStyle(DashboardAction(primary: false))
                .accessibilityIdentifier("read.retry")
        }
        .accessibilityElement(children: .contain)
    }
}

private struct ReadAgainKey: EnvironmentKey {
    static let defaultValue: @MainActor () -> Void = {}
}

extension EnvironmentValues {
    /// Reads the records on this screen from the database again.
    var readAgain: @MainActor () -> Void {
        get { self[ReadAgainKey.self] }
        set { self[ReadAgainKey.self] = newValue }
    }
}

/// Builds its screen afresh when asked to read again, which is the only way to repeat a failed `@Query`.
struct Rereadable<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var attempt = 0
    var body: some View { content.id(attempt).environment(\.readAgain, { attempt += 1 }) }
}

/// A list in the theme's own colours.
struct ThemedList<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        List { Group { content }.modifier(ThemedRows()) }.modifier(ThemedPage())
    }
}

/// A form in the theme's own colours.
struct ThemedForm<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        Form { Group { content }.modifier(ThemedRows()) }.modifier(ThemedPage())
    }
}

private struct ThemedRows: ViewModifier {
    func body(content: Content) -> some View {
        content.listRowBackground(DashboardStyle.surface).listRowSeparatorTint(DashboardStyle.border)
    }
}

private struct ThemedPage: ViewModifier {
    func body(content: Content) -> some View {
        content.scrollContentBackground(.hidden).background(DashboardStyle.canvas)
    }
}

/// Puts the page's own colour behind the title from iOS 26, where content otherwise scrolls through it. For a title
/// with two lines, and for pages with photos. The colour is drawn on the page, as a toolbar background turns dark
/// when something dark scrolls under it.
/// iOS also turns its own small title white over a dark photo, whatever is drawn between them, so a page with photos
/// gives its title here to have it in a fixed colour. The bar has to be the small one: iOS's large title scrolls with
/// the page, and this colour would cover it. `PageTitle` stands in for it. iOS 18 keeps its blurred bar and titles.
private struct SolidTitleArea: ViewModifier {
    let title: String?
    let showsTitle: Bool
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.overlay {
                GeometryReader { page in
                    DashboardStyle.canvas
                        .frame(height: page.safeAreaInsets.top)
                        .offset(y: -page.safeAreaInsets.top)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let title {
                    ToolbarItem(placement: .principal) {
                        Text(title).font(.headline).lineLimit(1)
                            .foregroundStyle(scheme == .dark ? Color.white : Color.black)
                            .opacity(showsTitle ? 1 : 0)
                            .animation(Motion.fade, value: showsTitle)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityHidden(!showsTitle)
                    }
                }
            }
        } else {
            content
        }
    }
}

extension View {
    func solidTitleArea(title: String? = nil, showsTitle: Bool = true) -> some View {
        modifier(SolidTitleArea(title: title, showsTitle: showsTitle))
    }
}

/// The large title of a page that has a solid title area, in the place iOS puts its own. It goes first in what
/// scrolls, and says when it has gone under the bar. Nothing on iOS 18, which shows its own.
struct PageTitle: View {
    let text: String
    @Binding var gone: Bool
    /// The first layout comes before the bar has its place, so the title counts as gone only once it has been seen.
    @State private var seen = false

    var body: some View {
        if #available(iOS 26, *) {
            Text(text).font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { bottom in
                    let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
                    // The bar ends about 54 points under the status bar.
                    let hidden = bottom < (window?.safeAreaInsets.top ?? 47) + 62
                    if !hidden { seen = true }
                    gone = hidden && seen
                }
                .padding(.top, 3.5).padding(.bottom, 2)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .topLeading)
                .padding(.horizontal, 16)
        }
    }
}

/// The name over a group of rows.
struct ListHeading: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary).textCase(nil)
    }
}

/// The small print under a group of rows.
struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.footnote).foregroundStyle(DashboardStyle.secondary) }
}

extension Section where Parent == ListHeading, Content: View, Footer == EmptyView {
    init(heading: String, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { ListHeading(heading) })
    }
}

/// A large number typed at the top of a sheet, in kilograms.
struct BigNumberField: View {
    @Binding var text: String
    let label: String
    var unit = "kg"
    var focus: FocusState<Bool>.Binding
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 56

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            TextField("0", text: $text)
                .keyboardType(.decimalPad)
                .focused(focus)
                .font(.system(size: min(size, 90), weight: .bold))
                .numeric()
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 60)
                .accessibilityLabel(label)
            Text(unit).font(.title2).foregroundStyle(DashboardStyle.secondary)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { focus.wrappedValue = true }
    }
}

extension String {
    /// A real minus, as wide as the plus. Number styles write a hyphen.
    var withMinusSigns: String { replacingOccurrences(of: "-", with: "−") }

    /// "3 months" stays, and "all time" becomes "All time".
    var capitalizedFirst: String { self.prefix(1).uppercased() + self.dropFirst() }
}

/// A half-height sheet for one number: the number first with the keypad ready, then the rest, then Save.
struct NumberSheet<Extra: View>: View {
    let title: String
    @Binding var text: String
    let label: String
    var unit = "kg"
    var note: String?
    let saveTitle: String
    let canSave: Bool
    let save: () -> Void
    @ViewBuilder var extra: Extra
    @Environment(\.dismiss) private var dismiss
    @FocusState private var typing: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    VStack(spacing: 4) {
                        BigNumberField(text: $text, label: label, unit: unit, focus: $typing)
                        if let note {
                            Text(note).font(.subheadline).foregroundStyle(DashboardStyle.secondary).multilineTextAlignment(.center).numeric()
                        }
                    }
                    if Extra.self != EmptyView.self { Panel(inset: 10) { extra.padding(.horizontal, 6) } }
                    Button(saveTitle, action: save)
                        .buttonStyle(DashboardAction())
                        .disabled(!canSave)
                        .accessibilityIdentifier("sheet.save")
                }
                .padding(16)
            }
            .background(DashboardStyle.canvas)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .onAppear { typing = true }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        // Otherwise iOS 26 shows its own colour below the page.
        .presentationBackground(DashboardStyle.canvas)
    }
}

/// A menu with its name beside it. Outside a form, iOS leaves a menu picker's own name out.
struct MenuRow<Value: Hashable, Options: View>: View {
    let title: String
    @Binding var selection: Value
    @ViewBuilder var options: Options

    var body: some View {
        AdaptiveRow(spacing: 0, alignment: .center) {
            Text(title).foregroundStyle(Color.primary).accessibilityHidden(true)
            FillingSpace()
            Picker(title, selection: $selection) { options }.labelsHidden().pickerStyle(.menu).layoutPriority(1)
        }
        .frame(minHeight: 44)
    }
}
