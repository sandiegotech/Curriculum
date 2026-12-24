import PassKit
import SwiftUI

/// "Add to Apple Wallet": asks the account service for the learner's Card as
/// a signed pass and hands it to Wallet. The pass is made and signed on the
/// server; nothing about it is built here.
struct WalletCardSection: View {
    @EnvironmentObject private var model: AppModel
    @State private var pass: IdentifiedPass?
    @State private var working = false
    @State private var message = ""

    var body: some View {
        if PKAddPassesViewController.canAddPasses() {
            VStack(alignment: .leading, spacing: 10) {
                AddPassButton(action: add)
                    .frame(width: 170, height: 40)
                    .opacity(working ? 0.5 : 1)
                    .disabled(working)
                    .accessibilityLabel("Add to Apple Wallet")
                if !message.isEmpty {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(Color(hex: 0x9E2B25))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .sheet(item: $pass) { item in
                AddPassSheet(pass: item.pass).ignoresSafeArea()
            }
        }
    }

    private func add() {
        guard !working else { return }
        working = true
        message = ""
        Task {
            defer { working = false }
            do {
                pass = IdentifiedPass(pass: try PKPass(data: try await model.walletPass()))
            } catch let error as APIError {
                message = error.status == 503 || error.status == 404
                    ? "The Wallet card is not ready yet. Try again in a little while."
                    : error.message
            } catch {
                message = "The Card could not be added. Check your connection and try again."
            }
        }
    }
}

private struct IdentifiedPass: Identifiable {
    let pass: PKPass
    var id: String { pass.serialNumber }
}

/// Apple's own button, as its guidelines require for adding a pass.
private struct AddPassButton: UIViewRepresentable {
    let action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    func makeUIView(context: Context) -> PKAddPassButton {
        let button = PKAddPassButton(addPassButtonStyle: .black)
        button.addTarget(context.coordinator, action: #selector(Coordinator.tapped), for: .touchUpInside)
        return button
    }

    func updateUIView(_ view: PKAddPassButton, context: Context) {
        context.coordinator.action = action
    }

    final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func tapped() { action() }
    }
}

private struct AddPassSheet: UIViewControllerRepresentable {
    let pass: PKPass

    func makeUIViewController(context: Context) -> UIViewController {
        PKAddPassesViewController(pass: pass) ?? UIViewController()
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}
