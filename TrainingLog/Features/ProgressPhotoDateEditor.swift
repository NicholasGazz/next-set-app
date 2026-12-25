import SwiftUI

struct ProgressPhotoDateEditor: View {
    let title: String
    let save: (Date) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date
    @State private var failed = false

    init(date: Date, title: String, save: @escaping (Date) -> Bool) {
        _date = State(initialValue: min(date, .now))
        self.title = title
        self.save = save
    }

    var body: some View {
        NavigationStack {
            ThemedForm {
                DatePicker("Date taken", selection: $date, in: ...Date.now, displayedComponents: .date)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if save(date) { dismiss() }
                        else { failed = true }
                    }
                }
            }
            .alert("Couldn’t save photo", isPresented: $failed) {
                Button("OK", role: .cancel) {}
            }
        }
    }
}
