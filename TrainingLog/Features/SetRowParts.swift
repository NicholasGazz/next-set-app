import SwiftUI

/// A place to type a weight or reps. The set trackers and the workout editor all use it, so a set looks the
/// same everywhere. It keeps its identity when `lit` changes, so the keyboard stays up as the light moves on.
struct SetField<ID: Hashable, Trailing: View>: View {
    enum Look {
        /// The set to do now: a boxed field with a large number.
        case lit
        /// A later set: plain text until it's touched.
        case quiet
        /// Boxed, for a screen where every set is being edited.
        case boxed
    }

    @Binding var text: String
    let unit: String
    let label: String
    /// For the interface tests. On the field itself, as one on a container covers everything inside it.
    let identifier: String
    var placeholder = "–"
    let keyboard: UIKeyboardType
    let id: ID
    let focus: FocusState<ID?>.Binding
    let look: Look
    /// On its own line, with the unit at the far end.
    let stacked: Bool
    /// No wider than what's in it.
    var hugs = false
    @ViewBuilder var trailing: Trailing
    @Environment(\.appAccent) private var accent

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DashboardStyle.radius(11))
        let active = focus.wrappedValue == id
        let boxed = look != .quiet
        HStack(spacing: 4) {
            TextField(placeholder, text: $text)
                .keyboardType(keyboard)
                .focused(focus, equals: id)
                .font(look == .lit ? .title3.weight(.semibold) : look == .boxed ? .body.weight(.semibold) : .body)
                .numeric()
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 18, alignment: .leading)
                .accessibilityLabel(label)
                .accessibilityIdentifier(identifier)
            if stacked || look == .boxed { Spacer(minLength: 0) }
            if !unit.isEmpty {
                Text(unit).font(stacked ? .body : .footnote).foregroundStyle(DashboardStyle.secondary).fixedSize()
                    .accessibilityHidden(true)
            }
            if !stacked && look != .boxed { Spacer(minLength: 0) }
            trailing
        }
        .padding(.horizontal, boxed ? 10 : 2)
        .frame(minWidth: 44, maxWidth: .infinity, minHeight: look == .lit ? 48 : 44)
        .fixedSize(horizontal: hugs, vertical: false)
        .background(look == .lit ? DashboardStyle.surface : look == .boxed ? DashboardStyle.field : Color.clear, in: shape)
        .overlay {
            shape.strokeBorder(active ? accent.accent : look == .lit ? DashboardStyle.border : Color.clear, lineWidth: active ? 2 : 1)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .onTapGesture { focus.wrappedValue = id }
    }
}

extension View {
    /// Puts the cursor after the last digit when a number field opens. A tap on a single digit can land in
    /// front of it, where delete does nothing and the next key makes 89 out of 9. Later taps move it as usual.
    func numbersEditFromTheEnd() -> some View {
        onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
            guard let field = note.object as? UITextField,
                  field.keyboardType == .numberPad || field.keyboardType == .decimalPad else { return }
            // The tap that opened the field places the cursor after this notice.
            DispatchQueue.main.async {
                guard field.isFirstResponder else { return }
                field.selectedTextRange = field.textRange(from: field.endOfDocument, to: field.endOfDocument)
            }
        }
    }
}

/// "Target 8" at the end of the reps. The word goes before the number is ever squeezed.
struct TargetLabel: View {
    let label: String
    let value: String
    let lit: Bool
    @AppStorage(TargetTextColour.preference) private var colour: TargetTextColour = .green

    var body: some View {
        let number = Text(value).font(lit ? .headline : .footnote.weight(.semibold)).foregroundStyle(Appearance.shared.custom.pickedTarget?.shown ?? colour.colour)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                Text(label).foregroundStyle(DashboardStyle.secondary)
                number
            }
            .fixedSize()
            number.fixedSize()
        }
        .font(.footnote).numeric()
        .layoutPriority(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(value)")
    }
}

/// A set's number, small to look at and 44 points to touch.
struct SetNumber: View {
    let text: String
    let lit: Bool
    var plain = false
    @Environment(\.appAccent) private var accent

    var body: some View {
        Text(text)
            .font(.footnote.weight(.semibold)).numeric()
            .foregroundStyle(lit ? accent.accent : DashboardStyle.secondary)
            .frame(minWidth: 28, minHeight: 28)
            .background(lit ? DashboardStyle.surface : plain ? Color.clear : DashboardStyle.field,
                        in: RoundedRectangle(cornerRadius: DashboardStyle.radius(9)))
            .frame(minWidth: 44, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
    }
}

/// A tick as one line, so it can draw itself.
struct TickShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.addLines([(0, 0.55), (0.36, 0.9), (1, 0.1)].map { point in
                CGPoint(x: rect.minX + point.0 * rect.width, y: rect.minY + point.1 * rect.height)
            })
        }
    }
}

/// The circle beside a set: empty, ready to save, or saved. Saving fills it and draws the tick.
struct SetTick: View {
    let saved: Bool
    let ready: Bool
    let lit: Bool
    @Environment(\.appAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let line = StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round)
        ZStack {
            Circle().fill(ready && !saved ? accent.accent.opacity(0.16) : Color.clear)
            Circle().strokeBorder(ready || lit ? accent.accent : DashboardStyle.secondary.opacity(0.7), lineWidth: 2)
                .opacity(saved ? 0 : 1)
            TickShape().stroke(accent.accent, style: line).frame(width: 13, height: 10)
                .opacity(ready && !saved ? 1 : 0)
            if saved {
                Circle().fill(DashboardStyle.highlightColour)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.7).combined(with: .opacity))
            }
            TickShape().trim(from: 0, to: saved ? 1 : 0).stroke(DashboardStyle.highlightInk, style: line)
                .frame(width: 13, height: 10)
                .animation(Motion.tick(reduceMotion), value: saved)
        }
        .frame(width: 32, height: 32)
    }
}

/// The filled circle beside a saved set.
struct SavedTick: View {
    var body: some View {
        Image(systemName: "checkmark").font(.system(size: 15, weight: .bold))
            .frame(width: 32, height: 32)
            .foregroundStyle(DashboardStyle.highlightInk)
            .background(DashboardStyle.highlightColour, in: Circle())
    }
}

/// "All 3 sets saved", under an exercise or a day once nothing is left to do.
struct AllSaved: View {
    let count: Int

    static func text(_ count: Int) -> String { count == 1 ? "Set saved" : "All \(count) sets saved" }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "checkmark").fontWeight(.bold).accessibilityHidden(true)
            Text(Self.text(count)).fontWeight(.semibold).numeric()
        }
        .foregroundStyle(DashboardStyle.highlightColour)
    }
}

extension WorkoutExercise {
    /// "3 sets, 6–10 reps, assistance in kg", under the exercise's name.
    func prescription(sets count: Int) -> String {
        var parts = ["\(count) \(count == 1 ? "set" : "sets")"]
        if let low = lowerReps, let high = upperReps {
            parts.append((low == high ? "\(low)" : "\(low)–\(high)") + (mode == .timed ? " seconds" : " reps"))
        }
        if isDeload == true { parts.append("deload") }
        switch mode {
        case .assisted: parts.append("assistance in kg")
        case .added: parts.append("added weight in kg")
        default: break
        }
        return parts.joined(separator: ", ")
    }
}
