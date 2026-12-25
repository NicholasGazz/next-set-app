import SwiftUI

struct BackupPassphrasePrompt: View {
    let creating: Bool
    var action = "Restore"
    let submit: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var passphrase = ""
    @State private var confirmation = ""

    private var valid: Bool {
        creating ? passphrase.count >= 12 && passphrase == confirmation : !passphrase.isEmpty
    }

    var body: some View {
        NavigationStack {
            ThemedForm {
                Section {
                    SecureField("Passphrase", text: $passphrase)
                    if creating { SecureField("Confirm passphrase", text: $confirmation) }
                } footer: {
                    if creating {
                        Note("Use at least 12 characters. Keep it somewhere safe. Next Set can’t recover it, and the backup can’t be opened without it.")
                    }
                }
            }
            .navigationTitle(creating ? "Protect backup" : "Unlock backup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(creating ? "Export" : action) {
                        submit(passphrase)
                        dismiss()
                    }.disabled(!valid)
                }
            }
        }
    }
}
