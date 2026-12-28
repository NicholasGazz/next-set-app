// Stand-ins for the parts of SwiftUI, Swift Charts and UIKit that Next Set uses, so the app's types can
// be checked on Linux. Nothing here draws anything. If a new Apple API is used, add its signature here
// exactly as Apple documents it.
import Foundation
import Observation

typealias CGColorStandIn = Int

// MARK: Views

@MainActor @preconcurrency protocol View { associatedtype Body: View; @ViewBuilder @MainActor @preconcurrency var body: Body { get } }
extension Never: View { typealias Body = Never; var body: Never { fatalError() } }
protocol Leaf: View where Body == Never {}
extension Leaf { var body: Never { fatalError() } }
struct EmptyView: Leaf { nonisolated init() {} }
struct Mod: Leaf { nonisolated init() {} }
struct AnyView: Leaf { init<V: View>(_ v: V) {} }
extension Optional: View where Wrapped: View { typealias Body = Never; var body: Never { fatalError() } }
struct TupleView<T>: Leaf {}
struct EitherView<A, B>: Leaf {}

@resultBuilder enum ViewBuilder {
    static func buildBlock() -> EmptyView { EmptyView() }
    static func buildBlock<C: View>(_ c: C) -> C { c }
    static func buildBlock<each C: View>(_ c: repeat each C) -> TupleView<(repeat each C)> { TupleView() }
    static func buildExpression<C: View>(_ c: C) -> C { c }
    static func buildIf<C: View>(_ c: C?) -> C? { c }
    static func buildEither<A: View, B: View>(first: A) -> EitherView<A, B> { EitherView() }
    static func buildEither<A: View, B: View>(second: B) -> EitherView<A, B> { EitherView() }
    static func buildLimitedAvailability<C: View>(_ c: C) -> AnyView { AnyView(c) }
}

protocol ViewModifier { associatedtype Body: View; typealias Content = Mod; @ViewBuilder @MainActor @preconcurrency func body(content: Content) -> Body }

@MainActor protocol Scene {}
@MainActor protocol App { associatedtype B: Scene; init(); @SceneBuilder var body: B { get } }
extension App { static func main() {} }
@resultBuilder enum SceneBuilder { static func buildBlock<S: Scene>(_ s: S) -> S { s } }
struct WindowGroup<C: View>: Scene { init(@ViewBuilder content: () -> C) {} }

// MARK: Property wrappers

protocol DynamicProperty {}
@propertyWrapper struct State<V>: DynamicProperty {
    init(wrappedValue: V) { fatalError() }
    init(initialValue: V) { fatalError() }
    var wrappedValue: V { get { fatalError() } nonmutating set {} }
    var projectedValue: Binding<V> { fatalError() }
}
@propertyWrapper @dynamicMemberLookup struct Binding<V> {
    init(get: @escaping () -> V, set: @escaping (V) -> Void) {}
    init(projectedValue: Binding<V>) {}
    func animation(_ a: Animation? = .default) -> Binding<V> { self }
    static func constant(_ v: V) -> Binding<V> { fatalError() }
    var wrappedValue: V { get { fatalError() } nonmutating set {} }
    var projectedValue: Binding<V> { self }
    subscript<S>(dynamicMember k: WritableKeyPath<V, S>) -> Binding<S> { fatalError() }
}
extension State where V: ExpressibleByNilLiteral { init() { fatalError() } }
extension Binding: Identifiable where V: Identifiable { var id: V.ID { fatalError() } }
extension Binding: Sequence where V: MutableCollection { typealias Element = Binding<V.Element>; typealias Iterator = IndexingIterator<Binding<V>> }
extension Binding: Collection where V: MutableCollection {
    typealias Index = V.Index
    var startIndex: Index { fatalError() }
    var endIndex: Index { fatalError() }
    func index(after i: Index) -> Index { fatalError() }
    subscript(i: Index) -> Binding<V.Element> { fatalError() }
}
@propertyWrapper @dynamicMemberLookup struct Bindable<V: AnyObject> {
    init(wrappedValue: V) { self.wrappedValue = wrappedValue }
    var wrappedValue: V
    var projectedValue: Bindable<V> { self }
    subscript<S>(dynamicMember k: ReferenceWritableKeyPath<V, S>) -> Binding<S> { fatalError() }
}
@propertyWrapper struct Environment<V>: DynamicProperty { init(_ k: KeyPath<EnvironmentValues, V>) {}; var wrappedValue: V { fatalError() } }
@propertyWrapper struct GestureState<V>: DynamicProperty {
    init(wrappedValue: V) {}
    var wrappedValue: V { fatalError() }
    var projectedValue: GestureState<V> { self }
}
@propertyWrapper struct ScaledMetric<V>: DynamicProperty { init(wrappedValue: V, relativeTo: Font.TextStyle = .body) {}; var wrappedValue: V { fatalError() } }
@propertyWrapper struct Namespace: DynamicProperty { struct ID: Hashable {}; init() {}; var wrappedValue: ID { ID() } }
@propertyWrapper struct FocusState<V: Hashable>: DynamicProperty {
    @propertyWrapper struct Binding { var wrappedValue: V { get { fatalError() } nonmutating set {} }; var projectedValue: Binding { self } }
    init() where V == Bool {}
    init<T>() where V == T?, T: Hashable {}
    var wrappedValue: V { get { fatalError() } nonmutating set {} }
    var projectedValue: Binding { fatalError() }
}
@propertyWrapper struct AppStorage<V>: DynamicProperty {
    var wrappedValue: V { get { fatalError() } nonmutating set {} }
    var projectedValue: Binding<V> { fatalError() }
}
extension AppStorage {
    init(wrappedValue: V, _ k: String, store: UserDefaults? = nil) where V == Bool {}
    init(wrappedValue: V, _ k: String, store: UserDefaults? = nil) where V == Int {}
    init(wrappedValue: V, _ k: String, store: UserDefaults? = nil) where V == Double {}
    init(wrappedValue: V, _ k: String, store: UserDefaults? = nil) where V == String {}
    init(wrappedValue: V, _ k: String, store: UserDefaults? = nil) where V == Data {}
    init(wrappedValue: V, _ k: String, store: UserDefaults? = nil) where V: RawRepresentable, V.RawValue == String {}
    init(wrappedValue: V, _ k: String, store: UserDefaults? = nil) where V: RawRepresentable, V.RawValue == Int {}
}

protocol EnvironmentKey { associatedtype Value; static var defaultValue: Value { get } }
struct EnvironmentValues {
    subscript<K: EnvironmentKey>(k: K.Type) -> K.Value { get { K.defaultValue } set {} }
    var dismiss: DismissAction { DismissAction() }
    var openURL: OpenURLAction { OpenURLAction() }
    var isEnabled = true, accessibilityReduceMotion = false, accessibilityReduceTransparency = false
    var accessibilityDifferentiateWithoutColor = false
    var scenePhase = ScenePhase.active, colorScheme = ColorScheme.light, dynamicTypeSize = DynamicTypeSize.large
    var locale = Locale.current, editMode: Binding<EditMode>? = nil
    var modelContext: ModelContext { fatalError() }
}
@MainActor struct DismissAction { nonisolated init() {}; func callAsFunction() {} }
@MainActor struct OpenURLAction { nonisolated init() {}; func callAsFunction(_ u: URL) {} }
enum ScenePhase: Comparable { case background, inactive, active }
enum ColorScheme { case light, dark }
enum EditMode { case active, inactive, transient; var isEditing: Bool { false } }
enum DynamicTypeSize: Int, Comparable, CaseIterable {
    case xSmall, small, medium, large, xLarge, xxLarge, xxxLarge, accessibility1, accessibility2, accessibility3, accessibility4, accessibility5
    var isAccessibilitySize: Bool { false }
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

// MARK: Styles

protocol ShapeStyle {}
struct Color: ShapeStyle, View, Leaf, Hashable {
    init(red: Double, green: Double, blue: Double, opacity: Double = 1) {}
    init(uiColor: UIColor) {}
    private init() {}
    static let primary = Color(), secondary = Color(), clear = Color(), black = Color(), white = Color()
    func opacity(_ o: Double) -> Color { self }
}
struct HierarchicalShapeStyle: ShapeStyle { static let primary = Self(), secondary = Self(), tertiary = Self() }
struct TintShapeStyle: ShapeStyle {}
enum AccessibilityAdjustmentDirection { case increment, decrement }
struct AngularGradient: ShapeStyle, View, Leaf { init(colors: [Color], center: UnitPoint) {} }
extension Color { static let red = Color(rgb: 0xFF0000), yellow = Color(rgb: 0xFFFF00), green = Color(rgb: 0x00FF00), cyan = Color(rgb: 0x00FFFF), blue = Color(rgb: 0x0000FF), purple = Color(rgb: 0xFF00FF) }
struct LinearGradient: ShapeStyle, View, Leaf { init(colors: [Color], startPoint: UnitPoint, endPoint: UnitPoint) {} }
struct Material: ShapeStyle { static let regularMaterial = Self(), thinMaterial = Self(), bar = Self() }
struct AnyShapeStyle: ShapeStyle { init<S: ShapeStyle>(_ s: S) {} }
extension ShapeStyle where Self == Color { static var white: Color { .init(red: 1, green: 1, blue: 1) }; static var black: Color { .init(red: 0, green: 0, blue: 0) }; static var clear: Color { .init(red: 0, green: 0, blue: 0) } }
extension ShapeStyle where Self == HierarchicalShapeStyle { static var primary: Self { .init() }; static var secondary: Self { .init() }; static var tertiary: Self { .init() } }
extension ShapeStyle where Self == TintShapeStyle { static var tint: Self { .init() } }
extension ShapeStyle where Self == Material { static var regularMaterial: Self { .init() }; static var bar: Self { .init() }; static var thinMaterial: Self { .init() } }
struct UnitPoint { init(x: CGFloat, y: CGFloat) {}; init() {}; static let top = Self(), bottom = Self(), leading = Self(), trailing = Self(), center = Self() }
struct StrokeStyle { init(lineWidth: CGFloat = 1, lineCap: CGLineCap = .butt, lineJoin: CGLineJoin = .miter, miterLimit: CGFloat = 10, dash: [CGFloat] = [], dashPhase: CGFloat = 0) {} }
enum CGLineCap { case butt, round, square }
enum CGLineJoin { case miter, round, bevel }

protocol Shape: View {}
struct ShapeBody: Leaf {}
extension Shape { var body: ShapeBody { ShapeBody() } }
protocol InsettableShape: Shape {}
extension Shape {
    func fill<S: ShapeStyle>(_ s: S) -> Mod { Mod() }
    func fill<S: ShapeStyle>(_ s: S, style: FillStyle) -> Mod { Mod() }
    func stroke<S: ShapeStyle>(_ s: S, lineWidth: CGFloat = 1) -> Mod { Mod() }
    func stroke<S: ShapeStyle>(_ s: S, style: StrokeStyle) -> Mod { Mod() }
    func trim(from: CGFloat = 0, to: CGFloat = 1) -> AnyShape { AnyShape() }
}
extension InsettableShape {
    func strokeBorder<S: ShapeStyle>(_ s: S, lineWidth: CGFloat = 1) -> Mod { Mod() }
    func strokeBorder<S: ShapeStyle>(_ s: S, style: StrokeStyle) -> Mod { Mod() }
}
struct AnyShape: Shape {}
struct Rectangle: InsettableShape {}
struct Circle: InsettableShape {}
struct Capsule: InsettableShape {}
struct RoundedRectangle: InsettableShape { init(cornerRadius: CGFloat) {} }
struct UnevenRoundedRectangle: InsettableShape { init(topLeadingRadius: CGFloat = 0, bottomLeadingRadius: CGFloat = 0, bottomTrailingRadius: CGFloat = 0, topTrailingRadius: CGFloat = 0) {} }
struct Path: Shape { init(_ b: (inout Path) -> Void) {}; init(ellipseIn: CGRect) {}; init(roundedRect: CGRect, cornerRadius: CGFloat) {}; mutating func addLines(_ p: [CGPoint]) {}; mutating func closeSubpath() {}; mutating func move(to: CGPoint) {}; mutating func addLine(to: CGPoint) {}; mutating func addRect(_ r: CGRect) {}; mutating func addEllipse(in r: CGRect) {} }
struct FillStyle { init(eoFill: Bool = false, antialiased: Bool = true) {} }
protocol Animatable { associatedtype AnimatableData; var animatableData: AnimatableData { get set } }
extension Shape where Self == Capsule { static var capsule: Capsule { Capsule() } }
extension Shape where Self == Circle { static var circle: Circle { Circle() } }
extension Shape where Self == RoundedRectangle { static func rect(cornerRadius: CGFloat) -> RoundedRectangle { .init(cornerRadius: cornerRadius) } }

struct Font: Hashable {
    enum TextStyle { case largeTitle, title, title2, title3, headline, subheadline, body, callout, footnote, caption, caption2 }
    enum Weight { case light, regular, medium, semibold, bold }
    enum Design { case `default`, rounded, monospaced, serif }
    static let largeTitle = Font(), title = Font(), title2 = Font(), title3 = Font(), headline = Font(), subheadline = Font(), body = Font(), callout = Font(), footnote = Font(), caption = Font(), caption2 = Font()
    static func system(size: CGFloat, weight: Weight? = nil, design: Design? = nil) -> Font { Font() }
    static func system(_ s: TextStyle, design: Design? = nil, weight: Weight? = nil) -> Font { Font() }
    func weight(_ w: Weight) -> Font { self }
    func bold() -> Font { self }
    func monospacedDigit() -> Font { self }
}
struct Animation: Equatable {
    static func spring(response: Double = 0.5, dampingFraction: Double = 0.8, blendDuration: Double = 0) -> Animation { Animation() }
    static func easeOut(duration: Double) -> Animation { Animation() }
    static func linear(duration: Double) -> Animation { Animation() }
    static func timingCurve(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, duration: Double = 0.35) -> Animation { Animation() }
    func delay(_ d: Double) -> Animation { self }
    static let `default` = Animation()
}
@discardableResult func withAnimation<R>(_ a: Animation? = .default, _ b: () throws -> R) rethrows -> R { try b() }
struct Transaction { var animation: Animation?; var disablesAnimations = false; init() {} }
func withTransaction<R>(_ t: Transaction, _ b: () throws -> R) rethrows -> R { try b() }
struct AnyTransition { static func modifier<E: ViewModifier>(active: E, identity: E) -> AnyTransition { .init() }; static let opacity = AnyTransition(); static func move(edge: Edge) -> AnyTransition { .init() }; static func offset(x: CGFloat = 0, y: CGFloat = 0) -> AnyTransition { .init() }; static func scale(scale: CGFloat, anchor: UnitPoint = .center) -> AnyTransition { .init() }; static func asymmetric(insertion: AnyTransition, removal: AnyTransition) -> AnyTransition { .init() }; func combined(with o: AnyTransition) -> AnyTransition { self } }
struct ContentTransition { static let opacity = Self(), interpolate = Self(); static func numericText(value: Double) -> Self { .init() } }
enum Edge { case top, bottom, leading, trailing; struct Set: OptionSet { let rawValue: Int; static let top = Set(rawValue: 1), bottom = Set(rawValue: 2), leading = Set(rawValue: 4), trailing = Set(rawValue: 8), horizontal = Set(rawValue: 12), vertical = Set(rawValue: 3), all = Set(rawValue: 15) } }
struct EdgeInsets { var top: CGFloat { 0 }; init(top: CGFloat = 0, leading: CGFloat = 0, bottom: CGFloat = 0, trailing: CGFloat = 0) {} }
enum HorizontalAlignment { case leading, center, trailing }
enum VerticalAlignment { case top, center, bottom, firstTextBaseline, lastTextBaseline }
struct Alignment { static let leading = Self(), center = Self(), trailing = Self(), top = Self(), bottom = Self(), topLeading = Self(), topTrailing = Self(), bottomLeading = Self(), bottomTrailing = Self() }
enum TextAlignment { case leading, center, trailing }
enum Axis { case horizontal, vertical; struct Set: OptionSet { let rawValue: Int; static let horizontal = Set(rawValue: 1), vertical = Set(rawValue: 2) } }
enum ContentMode { case fit, fill }
struct Angle { static func degrees(_ d: Double) -> Angle { Angle() } }

// MARK: Layout and controls

struct VStack<C: View>: Leaf { init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> C) {} }
struct LazyVStack<C: View>: Leaf { init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> C) {} }
struct HStack<C: View>: Leaf { init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> C) {} }
struct ZStack<C: View>: Leaf { init(alignment: Alignment = .center, @ViewBuilder content: () -> C) {} }
struct Group<C: View>: Leaf { init(@ViewBuilder content: () -> C) {} }
struct ViewThatFits<C: View>: Leaf { init(in: Axis.Set = [.horizontal, .vertical], @ViewBuilder content: () -> C) {} }
struct GeometryProxy { var size: CGSize { .zero }; var safeAreaInsets: EdgeInsets { EdgeInsets() }; subscript(a: Anchor<CGRect>) -> CGRect { .zero }; func frame(in: GlobalSpaceStandIn) -> CGRect { .zero } }
enum GlobalSpaceStandIn { case global }
struct Anchor<T> {}
struct GeometryReader<C: View>: Leaf { init(@ViewBuilder content: @escaping (GeometryProxy) -> C) {} }
struct GridItem { enum Size { case flexible(minimum: CGFloat = 10, maximum: CGFloat = .infinity), fixed(CGFloat), adaptive(minimum: CGFloat, maximum: CGFloat = .infinity) }; init(_ s: Size = .flexible(), spacing: CGFloat? = nil, alignment: Alignment? = nil) {} }
struct LazyVGrid<C: View>: Leaf { init(columns: [GridItem], alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> C) {} }
protocol Layout {}
struct VStackLayout: Layout { init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil) {} }
struct HStackLayout: Layout { init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil) {} }
struct AnyLayout: Layout { init<L: Layout>(_ l: L) {}; @MainActor func callAsFunction<C: View>(@ViewBuilder _ c: () -> C) -> Mod { Mod() } }
struct ScrollView<C: View>: Leaf { init(_ a: Axis.Set = .vertical, showsIndicators: Bool = true, @ViewBuilder content: () -> C) {} }
struct ScrollViewProxy { func scrollTo<I: Hashable>(_ id: I, anchor: UnitPoint? = nil) {} }
struct ScrollViewReader<C: View>: Leaf { init(@ViewBuilder content: @escaping (ScrollViewProxy) -> C) {} }
struct Spacer: Leaf { init(minLength: CGFloat? = nil) {} }
struct Divider: Leaf { init() {} }
struct ProgressView<C: View>: Leaf {
    init() where C == EmptyView {}
    init(_ t: String) where C == Text {}
    init<V: BinaryFloatingPoint>(value: V?, total: V = 1) where C == EmptyView {}
    init<V: BinaryFloatingPoint>(value: V?, total: V = 1, @ViewBuilder label: () -> C) {}
}
struct Text: Leaf, Equatable {
    init(_ s: String) {}
    init(_ s: LocalizedStandIn) {}
    init(verbatim: String) {}
    init<F: FormatStyle>(_ v: F.FormatInput, format: F) where F.FormatOutput == String, F.FormatInput: Equatable {}
    func font(_ f: Font?) -> Text { self }
    func fontWeight(_ w: Font.Weight?) -> Text { self }
    func foregroundStyle<S: ShapeStyle>(_ s: S) -> Text { self }
    func monospacedDigit() -> Text { self }
    func bold() -> Text { self }
}
/// Lets one Text sit inside another's string, as LocalizedStringKey does.
struct LocalizedStandIn: ExpressibleByStringInterpolation {
    init(stringLiteral: String) {}
    init(stringInterpolation: Interpolation) {}
    struct Interpolation: StringInterpolationProtocol {
        init(literalCapacity: Int, interpolationCount: Int) {}
        mutating func appendLiteral(_ s: String) {}
        mutating func appendInterpolation(_ t: Text) {}
        mutating func appendInterpolation(_ t: String) {}
    }
}
struct Image: Leaf {
    enum Scale { case small, medium, large }
    init(systemName: String) {}
    init(uiImage: UIImage) {}
    init(_ n: String) {}
    func resizable() -> Image { self }
}
struct Label<T: View, I: View>: Leaf {
    init(@ViewBuilder title: () -> T, @ViewBuilder icon: () -> I) {}
    init(_ t: String, systemImage: String) where T == Text, I == Image {}
}
extension Label where I == Image, T == Text { init(@ViewBuilder _ title: () -> T, icon: () -> I) {} }
struct ButtonRole { static let destructive = Self(), cancel = Self() }
struct Button<L: View>: Leaf {
    init(action: @escaping @MainActor () -> Void, @ViewBuilder label: () -> L) {}
    init(role: ButtonRole?, action: @escaping @MainActor () -> Void, @ViewBuilder label: () -> L) {}
    init(_ t: String, role: ButtonRole? = nil, action: @escaping @MainActor () -> Void) where L == Text {}
    init(_ t: String, systemImage: String, role: ButtonRole? = nil, action: @escaping @MainActor () -> Void) where L == Label<Text, Image> {}
}
struct ButtonStyleConfiguration { let label = Mod(); let isPressed = false }
@MainActor protocol ButtonStyle { associatedtype Body: View; typealias Configuration = ButtonStyleConfiguration; @ViewBuilder func makeBody(configuration: Configuration) -> Body }
protocol PrimitiveButtonStyle {}
struct PlainButtonStyle: PrimitiveButtonStyle {}
struct BorderlessButtonStyle: PrimitiveButtonStyle {}
struct DefaultButtonStyle: PrimitiveButtonStyle {}
extension PrimitiveButtonStyle where Self == PlainButtonStyle { static var plain: Self { .init() } }
extension PrimitiveButtonStyle where Self == BorderlessButtonStyle { static var borderless: Self { .init() } }
struct Menu<L: View, C: View>: Leaf {
    init(@ViewBuilder content: () -> C, @ViewBuilder label: () -> L) {}
    init(_ t: String, systemImage: String, @ViewBuilder content: () -> C) where L == Label<Text, Image> {}
    init(_ t: String, @ViewBuilder content: () -> C) where L == Text {}
}
struct Picker<S: Hashable, C: View, L: View>: Leaf {
    init(_ t: String, selection: Binding<S>, @ViewBuilder content: () -> C) where L == Text {}
    init(selection: Binding<S>, @ViewBuilder content: () -> C, @ViewBuilder label: () -> L) {}
}
struct PickerStyleKind { static let segmented = Self(), menu = Self(), inline = Self(), navigationLink = Self() }
struct Toggle<L: View>: Leaf {
    init(isOn: Binding<Bool>, @ViewBuilder label: () -> L) {}
    init(_ t: String, isOn: Binding<Bool>) where L == Text {}
    init(_ t: String, systemImage: String, isOn: Binding<Bool>) where L == Label<Text, Image> {}
}
struct Stepper<L: View>: Leaf {
    init<V: Strideable>(_ t: String, value: Binding<V>, in: ClosedRange<V>, step: V.Stride = 1) where L == Text {}
    init<V: Strideable>(value: Binding<V>, in: ClosedRange<V>, step: V.Stride = 1, @ViewBuilder label: () -> L) {}
}
struct Slider: Leaf { init(value: Binding<Double>, in: ClosedRange<Double> = 0...1) {} }
struct ColorPicker: Leaf { init(_ t: String, selection: Binding<Color>, supportsOpacity: Bool = true) {} }
struct DatePickerComponents: OptionSet { let rawValue: Int; static let date = Self(rawValue: 1), hourAndMinute = Self(rawValue: 2) }
struct DatePicker<L: View>: Leaf {
    typealias Components = DatePickerComponents
    init(_ t: String, selection: Binding<Date>, displayedComponents: Components = [.date, .hourAndMinute]) where L == Text {}
    init(_ t: String, selection: Binding<Date>, in: PartialRangeThrough<Date>, displayedComponents: Components = [.date, .hourAndMinute]) where L == Text {}
}
struct TextField<L: View>: Leaf {
    init(_ t: String, text: Binding<String>) where L == Text {}
    init(_ t: String, text: Binding<String>, axis: Axis) where L == Text {}
    init<F: ParseableFormatStyle>(_ t: String, value: Binding<F.FormatInput>, format: F) where F.FormatOutput == String, L == Text {}
    init<F: ParseableFormatStyle>(_ t: String, value: Binding<F.FormatInput?>, format: F) where F.FormatOutput == String, L == Text {}
}
struct SecureField: Leaf { init(_ t: String, text: Binding<String>) {} }
struct Link<L: View>: Leaf { init(destination: URL, @ViewBuilder label: () -> L) {}; init(_ t: String, destination: URL) where L == Text {} }
struct LabeledContent<L: View, C: View>: Leaf {
    init(_ t: String, value: String) where L == Text, C == Text {}
    init(_ t: String, @ViewBuilder content: () -> C) where L == Text {}
    init(@ViewBuilder content: () -> C, @ViewBuilder label: () -> L) {}
}
struct ContentUnavailableView<L: View, D: View, A: View>: Leaf {
    init(@ViewBuilder label: () -> L, @ViewBuilder description: () -> D = { EmptyView() }, @ViewBuilder actions: () -> A = { EmptyView() }) {}
    init(_ t: String, systemImage: String, description: Text? = nil) where L == Label<Text, Image>, D == Text?, A == EmptyView {}
}
protocol DynamicViewContent: View {}
struct ForEach<D: RandomAccessCollection, ID: Hashable, C: View>: DynamicViewContent, Leaf {}
extension ForEach {
    init(_ d: D, id: KeyPath<D.Element, ID>, @ViewBuilder content: @escaping (D.Element) -> C) {}
    init(_ d: D, @ViewBuilder content: @escaping (D.Element) -> C) where D.Element: Identifiable, ID == D.Element.ID {}
    init(_ d: Range<Int>, @ViewBuilder content: @escaping (Int) -> C) where D == Range<Int>, ID == Int {}
    init<E: MutableCollection & RandomAccessCollection>(_ d: Binding<E>, @ViewBuilder content: @escaping (Binding<E.Element>) -> C) where E.Element: Identifiable, D == [Int], ID == E.Element.ID {}
}
extension DynamicViewContent {
    func onDelete(perform: ((IndexSet) -> Void)?) -> some DynamicViewContent { ForEach<[Int], Int, Mod>() }
    func onMove(perform: ((IndexSet, Int) -> Void)?) -> some DynamicViewContent { ForEach<[Int], Int, Mod>() }
}
extension Array { mutating func move(fromOffsets: IndexSet, toOffset: Int) {}; mutating func remove(atOffsets: IndexSet) {} }
struct List<S, C: View>: Leaf {
    init(@ViewBuilder content: () -> C) where S == Never {}
    init<D: RandomAccessCollection, R: View>(_ d: D, @ViewBuilder rowContent: @escaping (D.Element) -> R) where D.Element: Identifiable, S == Never, C == R {}
    init<D: RandomAccessCollection, I: Hashable, R: View>(_ d: D, id: KeyPath<D.Element, I>, @ViewBuilder rowContent: @escaping (D.Element) -> R) where S == Never, C == R {}
}
struct Form<C: View>: Leaf { init(@ViewBuilder content: () -> C) {} }
struct Section<Parent: View, Content: View, Footer: View>: Leaf {
    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Parent, @ViewBuilder footer: () -> Footer) {}
    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Parent) where Footer == EmptyView {}
    init(@ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) where Parent == EmptyView {}
    init(@ViewBuilder content: () -> Content) where Parent == EmptyView, Footer == EmptyView {}
    init(_ t: String, @ViewBuilder content: () -> Content) where Parent == Text, Footer == EmptyView {}
}
struct EditButton: Leaf { init() {} }
struct NavigationStack<C: View>: Leaf { init(@ViewBuilder root: () -> C) {} }
struct NavigationLink<L: View, D: View>: Leaf {
    init(@ViewBuilder destination: () -> D, @ViewBuilder label: () -> L) {}
    init(_ t: String, @ViewBuilder destination: () -> D) where L == Text {}
}
struct TabView<S: Hashable, C: View>: Leaf { init(selection: Binding<S>, @ViewBuilder content: () -> C) {} }

// MARK: Toolbar

protocol ToolbarContent {}
struct ToolbarItemPlacement { static let topBarTrailing = Self(), topBarLeading = Self(), principal = Self(), cancellationAction = Self(), confirmationAction = Self(), keyboard = Self(), bottomBar = Self() }
struct ToolbarItem<C: View>: ToolbarContent { init(placement: ToolbarItemPlacement, @ViewBuilder content: () -> C) {} }
struct ToolbarItemGroup<C: View>: ToolbarContent { init(placement: ToolbarItemPlacement, @ViewBuilder content: () -> C) {} }
struct ToolbarMix: ToolbarContent {}
@resultBuilder enum ToolbarContentBuilder {
    static func buildBlock<each T: ToolbarContent>(_ t: repeat each T) -> ToolbarMix { ToolbarMix() }
    static func buildIf(_ t: ToolbarMix?) -> ToolbarMix { ToolbarMix() }
    static func buildEither<T: ToolbarContent>(first: T) -> ToolbarMix { ToolbarMix() }
    static func buildEither<T: ToolbarContent>(second: T) -> ToolbarMix { ToolbarMix() }
    static func buildExpression<T: ToolbarContent>(_ t: T) -> T { t }
}

// MARK: Gestures

@MainActor protocol Gesture<Value> { associatedtype Value }
extension Gesture {
    func onChanged(_ f: @escaping (Value) -> Void) -> Self { self }
    func onEnded(_ f: @escaping (Value) -> Void) -> Self { self }
    func updating<S>(_ s: GestureState<S>, body: @escaping (Value, inout S, inout Transaction) -> Void) -> Self { self }
}
struct DragGesture: Gesture { struct Value: Equatable { var translation = CGSize.zero, predictedEndTranslation = CGSize.zero, location = CGPoint.zero, velocity = CGSize.zero }; nonisolated init(minimumDistance: CGFloat = 10) {} }
struct SpatialTapGesture: Gesture { struct Value: Equatable { var location = CGPoint.zero }; nonisolated init() {} }
struct CoordinateSpaceConverter { var localLocation: CGPoint { .zero } }
struct RepresentableContext<C> { var coordinator: C; var converter: CoordinateSpaceConverter }
@MainActor protocol UIGestureRecognizerRepresentable: Gesture {
    associatedtype R: UIGestureRecognizer; associatedtype Coordinator
    typealias Context = RepresentableContext<Coordinator>
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator
    func makeUIGestureRecognizer(context: Context) -> R
    func handleUIGestureRecognizerAction(_ r: R, context: Context)
}
extension UIGestureRecognizerRepresentable { typealias Value = Void }

// MARK: Feedback

struct SensoryFeedback: Equatable {
    enum Weight { case light, medium, heavy }
    static let success = Self(), selection = Self(), warning = Self(), error = Self()
    static func impact(weight: Weight = .medium, intensity: Double = 1) -> Self { .init() }
}

// MARK: Modifiers

struct AccessibilityTraits: OptionSet { let rawValue: Int; static let isHeader = Self(rawValue: 1), isSelected = Self(rawValue: 2), isButton = Self(rawValue: 4) }
struct AccessibilityChildBehavior { static let ignore = Self(), combine = Self(), contain = Self() }
struct PresentationDetent: Hashable { static let medium = Self(), large = Self(); static func height(_ h: CGFloat) -> Self { .init() }; static func fraction(_ h: CGFloat) -> Self { .init() } }
enum Visibility { case automatic, visible, hidden }
enum TitleDisplayMode { case automatic, inline, large }
struct SearchFieldPlacement { enum Mode { case automatic, always }; static func navigationBarDrawer(displayMode: Mode) -> Self { .init() }; static let automatic = Self() }
struct SubmitLabel { static let done = Self() }
struct TextInputAutocapitalization { static let never = Self(), words = Self() }
struct ScrollIndicatorVisibility { static let hidden = Self(), automatic = Self() }
struct ScrollDismissesKeyboardMode { static let interactively = Self() }
struct LabelStyleKind { static let titleOnly = Self(), iconOnly = Self(), titleAndIcon = Self() }
struct NavigationTransitionKind { static func zoom<I: Hashable>(sourceID: I, in n: Namespace.ID) -> Self { .init() }; static let automatic = Self() }
struct HorizontalEdge { static let leading = Self(), trailing = Self() }
struct Glass { static let regular = Glass(); func interactive(_ b: Bool = true) -> Glass { self } }
struct ToolbarPlacement { static let navigationBar = Self(), tabBar = Self() }

extension View {
    func modifier<M: ViewModifier>(_ m: M) -> some View { Mod() }
    func font(_ f: Font?) -> some View { Mod() }
    func fontWeight(_ w: Font.Weight?) -> some View { Mod() }
    func fontDesign(_ d: Font.Design?) -> some View { Mod() }
    func monospacedDigit() -> some View { Mod() }
    func foregroundStyle<S: ShapeStyle>(_ s: S) -> some View { Mod() }
    func foregroundStyle<A: ShapeStyle, B: ShapeStyle>(_ a: A, _ b: B) -> some View { Mod() }
    func tint(_ c: Color?) -> some View { Mod() }
    func frame(width: CGFloat? = nil, height: CGFloat? = nil, alignment: Alignment = .center) -> some View { Mod() }
    func frame(minWidth: CGFloat? = nil, idealWidth: CGFloat? = nil, maxWidth: CGFloat? = nil, minHeight: CGFloat? = nil, idealHeight: CGFloat? = nil, maxHeight: CGFloat? = nil, alignment: Alignment = .center) -> some View { Mod() }
    func padding(_ l: CGFloat) -> some View { Mod() }
    func padding(_ e: Edge.Set = .all, _ l: CGFloat? = nil) -> some View { Mod() }
    func padding(_ e: EdgeInsets) -> some View { Mod() }
    func background<S: ShapeStyle>(_ s: S) -> some View { Mod() }
    func background<S: ShapeStyle, T: Shape>(_ s: S, in: T) -> some View { Mod() }
    func background<V: View>(alignment: Alignment = .center, @ViewBuilder content: () -> V) -> some View { Mod() }
    func overlay<V: View>(alignment: Alignment = .center, @ViewBuilder content: () -> V) -> some View { Mod() }
    func clipShape<S: Shape>(_ s: S) -> some View { Mod() }
    func contentShape<S: Shape>(_ s: S) -> some View { Mod() }
    func opacity(_ o: Double) -> some View { Mod() }
    func offset(x: CGFloat = 0, y: CGFloat = 0) -> some View { Mod() }
    func hidden() -> some View { Mod() }
    func position(x: CGFloat = 0, y: CGFloat = 0) -> some View { Mod() }
    func scaleEffect(_ s: CGFloat, anchor: UnitPoint = .center) -> some View { Mod() }
    func rotationEffect(_ a: Angle) -> some View { Mod() }
    func shadow(color: Color = .black, radius: CGFloat, x: CGFloat = 0, y: CGFloat = 0) -> some View { Mod() }
    func aspectRatio(_ r: CGFloat? = nil, contentMode: ContentMode) -> some View { Mod() }
    func scaledToFit() -> some View { Mod() }
    func scaledToFill() -> some View { Mod() }
    func fixedSize() -> some View { Mod() }
    func fixedSize(horizontal: Bool, vertical: Bool) -> some View { Mod() }
    func layoutPriority(_ v: Double) -> some View { Mod() }
    func ignoresSafeArea() -> some View { Mod() }
    func lineLimit(_ n: Int?) -> some View { Mod() }
    func minimumScaleFactor(_ n: CGFloat) -> some View { Mod() }
    func multilineTextAlignment(_ a: TextAlignment) -> some View { Mod() }
    func listRowSeparatorTint(_ c: Color?) -> some View { Mod() }
    func accessibilityAction(_ k: AccessibilityActionKind, _ h: @escaping () -> Void) -> some View { Mod() }
    func textCase(_ c: Text.Case?) -> some View { Mod() }
    func dynamicTypeSize(_ r: PartialRangeThrough<DynamicTypeSize>) -> some View { Mod() }
    func animation<V: Equatable>(_ a: Animation?, value: V) -> some View { Mod() }
    func transition(_ t: AnyTransition) -> some View { Mod() }
    func contentTransition(_ t: ContentTransition) -> some View { Mod() }
    func id<I: Hashable>(_ i: I) -> some View { Mod() }
    func tag<T: Hashable>(_ t: T) -> some View { Mod() }
    func disabled(_ b: Bool) -> some View { Mod() }
    func zIndex(_ value: Double) -> some View { self }
    func allowsHitTesting(_ b: Bool) -> some View { Mod() }
    func buttonStyle<S: ButtonStyle>(_ s: S) -> some View { Mod() }
    func buttonStyle<S: PrimitiveButtonStyle>(_ s: S) -> some View { Mod() }
    func pickerStyle(_ s: PickerStyleKind) -> some View { Mod() }
    func labelStyle(_ s: LabelStyleKind) -> some View { Mod() }
    func labelsHidden() -> some View { Mod() }
    func keyboardType(_ k: UIKeyboardType) -> some View { Mod() }
    func textInputAutocapitalization(_ k: TextInputAutocapitalization?) -> some View { Mod() }
    func autocorrectionDisabled(_ b: Bool = true) -> some View { Mod() }
    func focused(_ b: FocusState<Bool>.Binding) -> some View { Mod() }
    func focused<V: Hashable>(_ b: FocusState<V>.Binding, equals: V) -> some View { Mod() }
    func onTapGesture(perform: @escaping () -> Void) -> some View { Mod() }
    func gesture<G: Gesture>(_ g: G) -> some View { Mod() }
    func simultaneousGesture<G: Gesture>(_ g: G) -> some View { Mod() }
    func onAppear(perform: (() -> Void)? = nil) -> some View { Mod() }
    func onDisappear(perform: (() -> Void)? = nil) -> some View { Mod() }
    func onChange<V: Equatable>(of: V, initial: Bool = false, _ f: @escaping (V, V) -> Void) -> some View { Mod() }
    func onGeometryChange<T: Equatable & Sendable>(for: T.Type, of: @escaping @Sendable (GeometryProxy) -> T, action: @escaping (T) -> Void) -> some View { Mod() }
    func onChange<V: Equatable>(of: V, initial: Bool = false, _ f: @escaping () -> Void) -> some View { Mod() }
    func onReceive(_ p: NotificationStandIn, perform: @escaping (Notification) -> Void) -> some View { Mod() }
    func task(priority: TaskPriority = .userInitiated, @_inheritActorContext _ f: @escaping @Sendable () async -> Void) -> some View { Mod() }
    func task<I: Equatable>(id: I, priority: TaskPriority = .userInitiated, @_inheritActorContext _ f: @escaping @Sendable () async -> Void) -> some View { Mod() }
    func sensoryFeedback<T: Equatable>(_ f: SensoryFeedback, trigger: T) -> some View { Mod() }
    func sensoryFeedback<T: Equatable>(_ f: SensoryFeedback, trigger: T, condition: @escaping (T, T) -> Bool) -> some View { Mod() }
    func sensoryFeedback<T: Equatable>(trigger: T, _ f: @escaping (T, T) -> SensoryFeedback?) -> some View { Mod() }
    func sheet<C: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> C) -> some View { Mod() }
    func sheet<I: Identifiable, C: View>(item: Binding<I?>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping (I) -> C) -> some View { Mod() }
    func fullScreenCover<C: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> C) -> some View { Mod() }
    func alert<A: View>(_ t: String, isPresented: Binding<Bool>, @ViewBuilder actions: () -> A) -> some View { Mod() }
    func alert<A: View, M: View>(_ t: String, isPresented: Binding<Bool>, @ViewBuilder actions: () -> A, @ViewBuilder message: () -> M) -> some View { Mod() }
    func alert<A: View, M: View, T>(_ t: String, isPresented: Binding<Bool>, presenting: T?, @ViewBuilder actions: (T) -> A, @ViewBuilder message: (T) -> M) -> some View { Mod() }
    func confirmationDialog<A: View>(_ t: String, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, @ViewBuilder actions: () -> A) -> some View { Mod() }
    func confirmationDialog<A: View, M: View>(_ t: String, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, @ViewBuilder actions: () -> A, @ViewBuilder message: () -> M) -> some View { Mod() }
    func confirmationDialog<A: View, T>(_ t: String, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, presenting: T?, @ViewBuilder actions: (T) -> A) -> some View { Mod() }
    func confirmationDialog<A: View, M: View, T>(_ t: String, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, presenting: T?, @ViewBuilder actions: (T) -> A, @ViewBuilder message: (T) -> M) -> some View { Mod() }
    func fileExporter<D: FileDocument>(isPresented: Binding<Bool>, document: D?, contentType: UTType, defaultFilename: String? = nil, onCompletion: @escaping (Result<URL, Error>) -> Void) -> some View { Mod() }
    func photosPicker(isPresented: Binding<Bool>, selection: Binding<PhotosPickerItem?>, matching: PHPickerFilter? = nil) -> some View { Mod() }
    func presentationDetents(_ d: Set<PresentationDetent>) -> some View { Mod() }
    func presentationDragIndicator(_ v: Visibility) -> some View { Mod() }
    func presentationBackground<S: ShapeStyle>(_ s: S) -> some View { Mod() }
    func navigationTitle(_ t: String) -> some View { Mod() }
    func navigationBarTitleDisplayMode(_ m: TitleDisplayMode) -> some View { Mod() }
    func navigationDestination<V: View>(isPresented: Binding<Bool>, @ViewBuilder destination: () -> V) -> some View { Mod() }
    func navigationDestination<I: Hashable, V: View>(item: Binding<I?>, @ViewBuilder destination: @escaping (I) -> V) -> some View { Mod() }
    func navigationTransition(_ t: NavigationTransitionKind) -> some View { Mod() }
    func matchedTransitionSource<I: Hashable>(id: I, in: Namespace.ID) -> some View { Mod() }
    func matchedGeometryEffect<I: Hashable>(id: I, in: Namespace.ID, isSource: Bool = true) -> some View { Mod() }
    func toolbar<T: ToolbarContent>(@ToolbarContentBuilder content: () -> T) -> some View { Mod() }
    @_disfavoredOverload func toolbar<V: View>(@ViewBuilder content: () -> V) -> some View { Mod() }
    func toolbarBackground<S: ShapeStyle>(_ s: S, for: ToolbarPlacement...) -> some View { Mod() }
    func toolbar(_ v: Visibility, for: ToolbarPlacement...) -> some View { Mod() }
    func tabItem<V: View>(@ViewBuilder _ l: () -> V) -> some View { Mod() }
    func searchable(text: Binding<String>, placement: SearchFieldPlacement = .automatic, prompt: String = "") -> some View { Mod() }
    func swipeActions<V: View>(edge: HorizontalEdge = .trailing, allowsFullSwipe: Bool = true, @ViewBuilder content: () -> V) -> some View { Mod() }
    func contextMenu<V: View>(@ViewBuilder menuItems: () -> V) -> some View { Mod() }
    func safeAreaInset<V: View>(edge: Edge, alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> V) -> some View { Mod() }
    func scrollIndicators(_ v: ScrollIndicatorVisibility) -> some View { Mod() }
    func scrollDismissesKeyboard(_ m: ScrollDismissesKeyboardMode) -> some View { Mod() }
    func scrollContentBackground(_ v: Visibility) -> some View { Mod() }
    func listRowInsets(_ e: EdgeInsets?) -> some View { Mod() }
    func listRowBackground<V: View>(_ v: V?) -> some View { Mod() }
    func listRowSeparator(_ v: Visibility) -> some View { Mod() }
    func listSectionSpacing(_ s: CGFloat) -> some View { Mod() }
    func headerProminence(_ p: Prominence) -> some View { Mod() }
    func preferredColorScheme(_ c: ColorScheme?) -> some View { Mod() }
    func environment<V>(_ k: WritableKeyPath<EnvironmentValues, V>, _ v: V) -> some View { Mod() }
    func modelContainer(_ c: ModelContainer) -> some View { Mod() }
    func accessibilityLabel(_ s: String) -> some View { Mod() }
    func accessibilityLabel(_ s: Text) -> some View { Mod() }
    func accessibilityHint(_ s: String) -> some View { Mod() }
    func accessibilityValue(_ s: String) -> some View { Mod() }
    func accessibilityIdentifier(_ s: String) -> some View { Mod() }
    func accessibilityHidden(_ b: Bool) -> some View { Mod() }
    func accessibilityAddTraits(_ t: AccessibilityTraits) -> some View { Mod() }
    func accessibilityElement(children: AccessibilityChildBehavior = .ignore) -> some View { Mod() }
    func accessibilityAdjustableAction(_ f: @escaping (AccessibilityAdjustmentDirection) -> Void) -> some View { Mod() }
    func accessibilityAction(named: String, _ f: @escaping () -> Void) -> some View { Mod() }
    func accessibilityShowsLargeContentViewer() -> some View { Mod() }
}
extension Text { enum Case { case uppercase, lowercase } }
enum Prominence { case standard, increased }
struct NotificationStandIn {}
extension NotificationCenter { func publisher(for: Notification.Name) -> NotificationStandIn { .init() } }

// MARK: Charts

protocol ChartContent {}
struct AnyMark: ChartContent {}
extension Optional: ChartContent where Wrapped: ChartContent {}
@resultBuilder enum ChartContentBuilder {
    static func buildBlock<each T: ChartContent>(_ t: repeat each T) -> AnyMark { AnyMark() }
    static func buildIf(_ t: AnyMark?) -> AnyMark { AnyMark() }
    static func buildEither<T: ChartContent>(first: T) -> AnyMark { AnyMark() }
    static func buildEither<T: ChartContent>(second: T) -> AnyMark { AnyMark() }
    static func buildExpression<T: ChartContent>(_ t: T) -> T { t }
}
extension ForEach: ChartContent where C: ChartContent {}
struct Plottable<V> { static func value(_ l: String, _ v: V) -> Self { .init() } }
extension Plottable where V == Date { static func value(_ l: String, _ v: Date, unit: Calendar.Component) -> Self { .init() } }
struct LineMark: ChartContent { init<X, Y>(x: Plottable<X>, y: Plottable<Y>) {}; init<X, Y, S>(x: Plottable<X>, y: Plottable<Y>, series: Plottable<S>) {} }
struct PointMark: ChartContent { init<X, Y>(x: Plottable<X>, y: Plottable<Y>) {} }
struct AreaMark: ChartContent { init<X, Y>(x: Plottable<X>, yStart: Plottable<Y>, yEnd: Plottable<Y>) {}; init<X, Y, S>(x: Plottable<X>, yStart: Plottable<Y>, yEnd: Plottable<Y>, series: Plottable<S>) {} }
struct BarMark: ChartContent { init<X, Y>(x: Plottable<X>, y: Plottable<Y>) {}; init<X, Y>(x: Plottable<X>, yStart: Plottable<Y>, yEnd: Plottable<Y>) {} }
struct RuleMark: ChartContent { init<X>(x: Plottable<X>) {}; init<Y>(y: Plottable<Y>) {} }
struct RectangleMark: ChartContent { init<X, Y>(xStart: Plottable<X>, xEnd: Plottable<X>, yStart: Plottable<Y>, yEnd: Plottable<Y>) {} }
enum InterpolationMethod { case monotone, linear }
enum AnnotationPosition { case top, bottom, leading, trailing, automatic, overlay }
enum ChartSymbol { case circle, square, triangle, diamond }
protocol ChartSymbolShape: Shape { var perceptualUnitRect: CGRect { get } }
extension Shape { func path(in rect: CGRect) -> Path { Path { _ in } } }
struct BasicChartSymbolShape: ChartSymbolShape { var perceptualUnitRect: CGRect { .zero }; static let circle = Self(), square = Self(), triangle = Self(), diamond = Self(), pentagon = Self(), cross = Self(), plus = Self(), asterisk = Self() }
extension ChartSymbolShape where Self == BasicChartSymbolShape { static var circle: Self { .init() }; static var square: Self { .init() } }
extension ChartContent {
    func foregroundStyle<S: ShapeStyle>(_ s: S) -> some ChartContent { AnyMark() }
    func foregroundStyle<V>(by: Plottable<V>) -> some ChartContent { AnyMark() }
    func symbol<V>(by: Plottable<V>) -> some ChartContent { AnyMark() }
    func symbol<S: ChartSymbolShape>(_ s: S) -> some ChartContent { AnyMark() }
    func symbol<V: View>(@ViewBuilder symbol: () -> V) -> some ChartContent { AnyMark() }
    func symbolSize(_ s: CGFloat) -> some ChartContent { AnyMark() }
    func lineStyle(_ s: StrokeStyle) -> some ChartContent { AnyMark() }
    func interpolationMethod(_ m: InterpolationMethod) -> some ChartContent { AnyMark() }
    func cornerRadius(_ r: CGFloat) -> some ChartContent { AnyMark() }
    func opacity(_ o: Double) -> some ChartContent { AnyMark() }
    func accessibilityLabel(_ s: String) -> some ChartContent { AnyMark() }
    func accessibilityValue(_ s: String) -> some ChartContent { AnyMark() }
    func accessibilityHidden(_ b: Bool) -> some ChartContent { AnyMark() }
    func annotation<V: View>(position: AnnotationPosition = .automatic, alignment: Alignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> V) -> some ChartContent { AnyMark() }
}
struct Chart<C: ChartContent>: Leaf {
    init(@ChartContentBuilder content: () -> C) {}
    init<D: RandomAccessCollection>(_ d: D, @ChartContentBuilder content: @escaping (D.Element) -> C) where D.Element: Identifiable {}
    init<D: RandomAccessCollection, I: Hashable>(_ d: D, id: KeyPath<D.Element, I>, @ChartContentBuilder content: @escaping (D.Element) -> C) {}
}
extension ForEach where C: ChartContent {
    init(_ d: D, id: KeyPath<D.Element, ID>, @ChartContentBuilder content: @escaping (D.Element) -> C) {}
    init(_ d: D, @ChartContentBuilder content: @escaping (D.Element) -> C) where D.Element: Identifiable, ID == D.Element.ID {}
}
extension AnyMark: View, Leaf {}
struct ChartProxy { var plotFrame: Anchor<CGRect>? { nil }; func value<T>(atX: CGFloat, as: T.Type = T.self) -> T? { nil }; func value<T>(atY: CGFloat, as: T.Type = T.self) -> T? { nil }; func position<T>(forX: T) -> CGFloat? { nil }; func position<T>(forY: T) -> CGFloat? { nil } }
protocol AxisContent {}
protocol AxisMark {}
struct AxisMix: AxisContent, AxisMark {}
struct AxisValue { func `as`<T>(_ t: T.Type) -> T? { nil }; let index = 0 }
@resultBuilder enum AxisMarkBuilder {
    static func buildBlock<each T: AxisMark>(_ t: repeat each T) -> AxisMix { AxisMix() }
    static func buildIf(_ t: AxisMix?) -> AxisMix { AxisMix() }
    static func buildExpression<T: AxisMark>(_ t: T) -> T { t }
}
@resultBuilder enum AxisContentBuilder {
    static func buildBlock<T: AxisContent>(_ t: T) -> T { t }
    static func buildEither<T: AxisContent>(first: T) -> AxisMix { AxisMix() }
    static func buildEither<T: AxisContent>(second: T) -> AxisMix { AxisMix() }
}
struct AxisMarkValues { static func automatic(desiredCount: Int? = nil) -> Self { .init() } }
struct AxisMarkPosition { static let leading = Self(), automatic = Self(), bottom = Self() }
struct AxisMarks: AxisContent {
    init(position: AxisMarkPosition = .automatic, values: AxisMarkValues) {}
    init<M: AxisMark>(position: AxisMarkPosition = .automatic, values: AxisMarkValues, @AxisMarkBuilder content: @escaping (AxisValue) -> M) {}
    init<M: AxisMark>(position: AxisMarkPosition = .automatic, values: AxisMarkValues, @AxisMarkBuilder content: @escaping () -> M) {}
    init<V, M: AxisMark>(position: AxisMarkPosition = .automatic, values: [V], @AxisMarkBuilder content: @escaping (AxisValue) -> M) {}
}
struct AxisGridLine: AxisMark { init(stroke: StrokeStyle? = nil) {}; func foregroundStyle<S: ShapeStyle>(_ s: S) -> some AxisMark { AxisMix() } }
struct AxisValueLabel: AxisMark { init() {}; init<V: View>(anchor: UnitPoint? = nil, @ViewBuilder content: () -> V) {}; func foregroundStyle<S: ShapeStyle>(_ s: S) -> some AxisMark { AxisMix() } }
extension UnitPoint { static let topTrailing = Self(), topLeading = Self() }
extension View {
    func chartXAxis<C: AxisContent>(@AxisContentBuilder content: () -> C) -> some View { Mod() }
    func chartYAxis<C: AxisContent>(@AxisContentBuilder content: () -> C) -> some View { Mod() }
    func chartXAxis(_ v: Visibility) -> some View { Mod() }
    func chartYAxis(_ v: Visibility) -> some View { Mod() }
    func chartLegend(_ v: Visibility) -> some View { Mod() }
    func chartXScale<T: Comparable>(domain: ClosedRange<T>) -> some View { Mod() }
    func chartYScale<T: Comparable>(domain: ClosedRange<T>) -> some View { Mod() }
    func chartYScale(domain: AutomaticDomain) -> some View { Mod() }
    func chartForegroundStyleScale(_ m: KeyValuePairs<String, Color>) -> some View { Mod() }
    func chartForegroundStyleScale(domain: [String], range: [Color]) -> some View { Mod() }
    func chartSymbolScale<S: ChartSymbolShape>(domain: [String], range: [S]) -> some View { Mod() }
    func chartOverlay<V: View>(@ViewBuilder content: @escaping (ChartProxy) -> V) -> some View { Mod() }
}
struct AutomaticDomain { static func automatic(includesZero: Bool) -> Self { .init() } }

// MARK: UIKit and friends

class UIColor: NSObject {
    struct Traits { var userInterfaceStyle: Style; enum Style { case light, dark } }
    init(_ f: @escaping (Traits) -> UIColor) {}
    init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {}
    init(_ c: Color) {}
    func getRed(_ r: UnsafeMutablePointer<CGFloat>?, green: UnsafeMutablePointer<CGFloat>?, blue: UnsafeMutablePointer<CGFloat>?, alpha: UnsafeMutablePointer<CGFloat>?) -> Bool { true }
}
class UIImage: NSObject, @unchecked Sendable { var size: CGSize { .zero } }
enum UIKeyboardType { case decimalPad, numberPad }
@MainActor class UIApplication {
    static let shared = UIApplication()
    nonisolated static let openSettingsURLString = ""
    nonisolated static let significantTimeChangeNotification = Notification.Name("x")
    var alternateIconName: String?, supportsAlternateIcons = true, connectedScenes: Set<UIScene> = []
    func setAlternateIconName(_ s: String?) async throws {}
    func beginBackgroundTask(expirationHandler: (() -> Void)?) -> UIBackgroundTaskIdentifier { .invalid }
    func endBackgroundTask(_ i: UIBackgroundTaskIdentifier) {}
}
struct UIBackgroundTaskIdentifier: Equatable, Sendable { static let invalid = Self() }
class UIView: NSObject { var safeAreaInsets: UIEdgeInsets { UIEdgeInsets() } }
struct UIEdgeInsets { var top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0 }
class UIWindow: UIView {}
class UIScene: NSObject {}
class UIWindowScene: UIScene { var keyWindow: UIWindow? { nil } }
@MainActor class UIGestureRecognizer: NSObject { var view: UIView?; enum State { case began, changed, ended, cancelled, possible }; var state = State.possible; weak var delegate: UIGestureRecognizerDelegate? }
@MainActor class UIPanGestureRecognizer: UIGestureRecognizer { var maximumNumberOfTouches = 1; func velocity(in: UIView?) -> CGPoint { .zero } }
@MainActor protocol UIGestureRecognizerDelegate: AnyObject {}
struct UTType: Equatable, Sendable { static let json = Self(), commaSeparatedText = Self(), data = Self(), folder = Self() }
protocol FileDocument { static var readableContentTypes: [UTType] { get } }
struct ReadConfigurationStandIn { var file: FileWrapper }
struct WriteConfigurationStandIn {}
extension FileDocument { typealias ReadConfiguration = ReadConfigurationStandIn; typealias WriteConfiguration = WriteConfigurationStandIn }
final class FileWrapper { init(regularFileWithContents: Data) {}; var regularFileContents: Data? { nil } }
struct PhotosPickerItem: Hashable { func loadTransferable<T>(type: T.Type) async throws -> T? { nil } }
struct PHPickerFilter { static let images = Self() }
class LAContext { enum P { case deviceOwnerAuthentication }; func canEvaluatePolicy(_ p: P, error: UnsafeMutablePointer<NSError?>?) -> Bool { true }; func evaluatePolicy(_ p: P, localizedReason: String) async throws -> Bool { true } }
enum AVMediaType { case video }
enum AVCaptureDevice { static func requestAccess(for: AVMediaType) async -> Bool { true } }
enum UIImagePickerController { enum S { case camera }; static func isSourceTypeAvailable(_ kind: S) -> Bool { true } }
struct CryptoKitError: Error {}
func CGImageSourceCreateWithData(_ d: Data, _ o: Int?) -> Int? { 1 }
func CGImageSourceCopyPropertiesAtIndex(_ s: Int, _ i: Int, _ o: Int?) -> [String: Any]? { ["w": 1, "h": 1] }
typealias CFString = String
typealias CFData = Data
let kCGImagePropertyPixelWidth = "w", kCGImagePropertyPixelHeight = "h"
class UNMutableNotificationContent: UNNotificationContent, @unchecked Sendable { var title = "", body = "", sound: UNNotificationSound? }
class UNNotificationContent: @unchecked Sendable {}
struct UNNotificationSound { static let `default` = Self() }
class UNNotificationTrigger: @unchecked Sendable {}
class UNCalendarNotificationTrigger: UNNotificationTrigger, @unchecked Sendable { init(dateMatching: DateComponents, repeats: Bool) {} }
class UNNotificationRequest: @unchecked Sendable { let identifier: String, content: UNNotificationContent, trigger: UNNotificationTrigger?; init(identifier: String, content: UNNotificationContent, trigger: UNNotificationTrigger?) { self.identifier = identifier; self.content = content; self.trigger = trigger } }
class UNUserNotificationCenter: @unchecked Sendable {
    struct Options: OptionSet, Sendable { let rawValue: Int; static let alert = Self(rawValue: 1), sound = Self(rawValue: 2) }
    static func current() -> UNUserNotificationCenter { .init() }
    func requestAuthorization(options: Options) async throws -> Bool { true }
    func add(_ r: UNNotificationRequest) async throws {}
    func removePendingNotificationRequests(withIdentifiers: [String]) {}
    func pendingNotificationRequests() async -> [UNNotificationRequest] { [] }
}

enum AccessibilityNotification { struct Announcement { init(_ t: String) {}; func post() {} } }
@MainActor final class UISelectionFeedbackGenerator { init() {}; func selectionChanged() {} }
@MainActor final class UINotificationFeedbackGenerator { enum FeedbackType { case success, warning, error }; init() {}; func notificationOccurred(_ t: FeedbackType) {} }
@MainActor final class UIImpactFeedbackGenerator { enum FeedbackStyle { case light, medium, heavy }; init(style: FeedbackStyle) {}; func impactOccurred() {} }
struct AccessibilityActionKind { static let `default` = Self(), escape = Self(), magicTap = Self() }
struct Grid<C: View>: Leaf { init(alignment: Alignment = .center, horizontalSpacing: CGFloat? = nil, verticalSpacing: CGFloat? = nil, @ViewBuilder content: () -> C) {} }
struct GridRow<C: View>: Leaf { init(alignment: VerticalAlignment? = nil, @ViewBuilder content: () -> C) {} }
struct ViewDimensions {}
extension HorizontalAlignment { static var listRowSeparatorLeading: Self { .leading } }
extension View { func alignmentGuide(_ g: HorizontalAlignment, computeValue: @escaping (ViewDimensions) -> CGFloat) -> some View { Mod() } }
extension View { func gridColumnAlignment(_ a: HorizontalAlignment) -> some View { Mod() } }

class UITextPosition {}
class UITextRange {}
@MainActor class UITextField {
    nonisolated static let textDidBeginEditingNotification = Notification.Name("began")
    var keyboardType = UIKeyboardType.numberPad
    var isFirstResponder = false
    var selectedTextRange: UITextRange?
    var endOfDocument: UITextPosition { .init() }
    func textRange(from: UITextPosition, to: UITextPosition) -> UITextRange? { nil }
}
