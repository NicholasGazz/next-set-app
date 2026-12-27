import SwiftUI
import SwiftData

struct WeighInEditor: View {
    var entry: WeighIn? = nil
    var onNewEntrySaved: () -> Void = {}
    var onSaved: () -> Void = {}
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var input = ""
    @State private var date = Date.now
    @State private var loaded = false
    @State private var failed = false
    @FocusState private var typing: Bool
    @Query(sort: \WeighIn.recordedAt, order: .reverse) private var earlier: [WeighIn]

    private var kilograms: Double? {
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = raw.components(separatedBy: locale.decimalSeparator ?? ".")
        guard parts.count <= 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
              let value = Double(parts.joined(separator: ".")), value.isFinite, value > 0 else { return nil }
        return value
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    VStack(spacing: 4) {
                        BigNumberField(text: $input, label: "Body weight in kilograms", focus: $typing)
                        if entry == nil, let last = earlier.first {
                            Text("Last time \(last.kilograms.formatted()) kg, \(last.recordedAt.formatted(.australian.day().month(.abbreviated)))")
                                .font(.subheadline).foregroundStyle(DashboardStyle.secondary).numeric()
                        }
                    }
                    Panel(inset: 10) {
                        DatePicker("Date", selection: $date, in: ...Date.now, displayedComponents: .date)
                    }
                    Button(entry == nil ? "Save weigh-in" : "Save changes") { save() }
                        .buttonStyle(DashboardAction())
                        .disabled(kilograms == nil)
                        .accessibilityIdentifier("weighIn.save")
                }
                .padding(16)
            }
            .background(DashboardStyle.canvas)
            .navigationTitle(entry == nil ? "Log weigh-in" : "Edit weigh-in")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                guard !loaded else { return }
                if let entry {
                    date = entry.recordedAt
                    input = String(entry.kilograms).replacingOccurrences(of: ".", with: locale.decimalSeparator ?? ".")
                }
                loaded = true
                typing = true
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .alert("Couldn’t save weigh-in", isPresented: $failed) {
                Button("OK", role: .cancel) {}
            } message: { Text("Your entry is still here. Try saving again.") }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        // Otherwise iOS 26 shows its own colour below the page.
        .presentationBackground(DashboardStyle.canvas)
    }

    private func save() {
        guard let kilograms else { return }
        do {
            let row = entry ?? WeighIn(kilograms: kilograms, recordedAt: date)
            if entry == nil { context.insert(row) }
            row.kilograms = kilograms
            row.recordedAt = date
            try HealthWeights.saved(row, isNew: entry == nil, in: context)
            try context.save()
            Haptic.tap()
            sendToHealth(context)
            if entry == nil { onNewEntrySaved() }
            onSaved()
            dismiss()
        } catch {
            context.rollback()
            failed = true
        }
    }
}

struct WeightHistoryView: View {
    var body: some View { Rereadable { WeightHistoryList() } }
}

private struct WeightHistoryList: View {
    /// A weigh-in that was just deleted, kept until its Undo bar goes.
    private struct Deleted: Equatable {
        let id: UUID
        let kilograms: Double
        let date: Date
        let managed: Bool
    }

    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.readAgain) private var readAgain
    @Query(sort: \WeighIn.recordedAt, order: .reverse) private var weights: [WeighIn]
    @State private var editing: WeighIn?
    @State private var deleted: Deleted?
    @State private var problem: String?

    var body: some View {
        ThemedList {
            ForEach(weights) { row in entry(row) }
        }
        .overlay {
            if _weights.fetchError != nil {
                ReadFailure(what: "your weigh-ins", retry: readAgain).padding(16)
            } else if weights.isEmpty {
                ContentUnavailableView("No weigh-ins", systemImage: "scalemass", description: Text("Log one on the Physique tab."))
            }
        }
        .navigationTitle("Weight history")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if let deleted {
                ActionBar(text: "Deleted \(deleted.kilograms.formatted()) kg", action: "Undo", identifier: "weight.undo",
                          dismiss: { forget() }) { restore(deleted) }
            }
        }
        .sheet(item: $editing) { row in
            WeighInEditor(entry: row, onSaved: { withAnimation(Motion.bar(reduceMotion)) { deleted = nil } })
        }
        // Health hears about a deletion once it can no longer be undone here.
        .onDisappear { if deleted != nil { forget() } }
        .alert(problem ?? "", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) { Button("OK") {} }
    }

    private func entry(_ row: WeighIn) -> some View {
        Button { editing = row } label: {
            HStack {
                Text(row.recordedAt.formatted(.australian.weekday(.abbreviated).day().month(.abbreviated).year()))
                Spacer(minLength: 8)
                Text("\(row.kilograms.formatted()) kg").fontWeight(.semibold).numeric()
            }
            .foregroundStyle(.primary)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressStyle())
        .accessibilityIdentifier("weight.history.entry")
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive) { remove(row) }
        }
    }

    private func remove(_ row: WeighIn) {
        let copy = Deleted(id: row.id, kilograms: row.kilograms, date: row.recordedAt, managed: HealthWeights.isManaged(row.id))
        do {
            try HealthWeights.deleted(row, in: context)
            context.delete(row)
            try context.save()
            withAnimation(Motion.bar(reduceMotion)) { deleted = copy }
        } catch {
            context.rollback()
            problem = "Couldn’t delete that weigh-in"
        }
    }

    /// The Undo bar has gone, so the deletion is final.
    private func forget() {
        deleted = nil
        sendToHealth(context)
    }

    private func restore(_ copy: Deleted) {
        do {
            let row = WeighIn(kilograms: copy.kilograms, recordedAt: copy.date)
            row.id = copy.id
            context.insert(row)
            // If Health was already told, it is added there again.
            if copy.managed { try HealthWeights.saved(row, isNew: !HealthWeights.isManaged(copy.id), in: context) }
            try context.save()
            withAnimation(Motion.bar(reduceMotion)) { deleted = nil }
            sendToHealth(context)
        } catch {
            context.rollback()
            problem = "Couldn’t undo that"
        }
    }
}

/// Sends what was just saved. The screen doesn't wait for Health.
@MainActor private func sendToHealth(_ context: ModelContext) {
    Task { await HealthLink.shared.sendWaiting(in: context) }
}
