import SwiftUI

/// "K7Q2XM4P" → "K7Q2-XM4P", easier to read and type.
func formatTransferCode(_ code: String) -> String {
    guard code.count > 4 else { return code }
    return "\(code.prefix(4))-\(code.dropFirst(4))"
}

/// Shows a code to enter on another device, to play there as the same guest.
struct TransferCodeSection: View {
    @State private var shown: TransferCodeResponse?
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        Section {
            TimelineView(.periodic(from: .now, by: 5)) { context in
                if let shown, context.date.timeIntervalSince1970 * 1000 < shown.expiresAt {
                    VStack(spacing: 6) {
                        Text(formatTransferCode(shown.code))
                            .font(.system(size: 34, weight: .bold, design: .monospaced))
                            .textSelection(.enabled)
                            .accessibilityLabel(Text("Transfer code \(shown.code.map(String.init).joined(separator: " "))"))
                        Text("Valid for 10 minutes, once.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    VStack(alignment: .leading) {
                        if shown != nil {
                            Text("The code has expired.").foregroundStyle(.secondary)
                        }
                        Button("Show transfer code") {
                            Task { await show() }
                        }
                        .disabled(isLoading)
                    }
                }
            }
            if let errorMessage {
                Text(errorMessage).font(.footnote).foregroundStyle(.red)
            }
        } header: {
            Text("Move to another device")
        } footer: {
            Text("Play on another phone or browser as the same guest, with your name and games. On the other device, choose “I already play on another device” and enter this code. Both devices stay signed in.")
        }
    }

    private func show() async {
        isLoading = true
        defer { isLoading = false }
        do {
            shown = try await API.createTransferCode()
            errorMessage = nil
        } catch {
            errorMessage = APIError.message(for: error)
        }
    }
}

/// Moves the guest from another device here: enter the code shown there.
struct MoveHereView: View {
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var isMoving = false
    @State private var isConfirming = false
    @State private var errorMessage: String?

    private var isFilled: Bool {
        code.filter { !$0.isWhitespace && $0 != "-" }.count >= 8
    }

    var body: some View {
        Form {
            Section {
                TextField(text: $code, prompt: Text(verbatim: "K7Q2-XM4P")) {
                    Text("Transfer code")
                }
                .font(.system(.title3, design: .monospaced))
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .textContentType(.oneTimeCode)
                .submitLabel(.go)
                .onSubmit { if isFilled { isConfirming = true } }
            } footer: {
                Text("On the device you play on now, open your profile, choose “Show transfer code” and enter the code here.")
            }
            Section {
                Button("Move here") {
                    isConfirming = true
                }
                .disabled(!isFilled || isMoving)
                if let errorMessage {
                    Text(errorMessage).font(.footnote).foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("Move to this device")
        .confirmationDialog("Move here?", isPresented: $isConfirming, titleVisibility: .visible) {
            Button("Move here") {
                Task { await moveHere() }
            }
        } message: {
            Text("The games you play on this device stay with the guest you are here now, and you can't get back to them.")
        }
    }

    private func moveHere() async {
        isMoving = true
        defer { isMoving = false }
        do {
            try await session.moveHere(code: code)
            errorMessage = nil
            dismiss()
        } catch {
            errorMessage = APIError.message(for: error)
        }
    }
}
