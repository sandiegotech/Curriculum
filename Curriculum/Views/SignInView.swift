import SwiftUI

/// Passwordless sign-in and sign-up: an email, then the six-digit code sent to
/// it. The server makes the account the first time an address is verified, so
/// both are the same two steps; a new learner is then asked what to be called.
struct SignInView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    private enum Step { case email, code, name }
    private enum Field { case email, code, name }

    @State private var step = Step.email
    @State private var email = ""
    @State private var code = ""
    @State private var name = ""
    @State private var message = ""
    @State private var working = false
    @FocusState private var focus: Field?

    private var cleanEmail: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var cleanCode: String { code.filter(\.isNumber) }
    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var title: String {
        if step == .name { return "What should we call you?" }
        return model.signingUp ? "Create your SDIT Card" : "Sign in"
    }

    private var lead: String {
        switch step {
        case .name:
            return "Your name goes on your Card and on your Portfolio. You can change it any time."
        default:
            return model.signingUp
                ? "Free, and no password. Enter your email and we send a six-digit code. Your Card keeps your answers, your place in each course, and your Portfolio."
                : "No password. Enter your email and we send a six-digit code. New here? The same steps make your account."
        }
    }

    private var action: String {
        switch step {
        case .email: return "Email me a code"
        case .code: return model.signingUp ? "Create my Card" : "Sign in"
        case .name: return "Continue"
        }
    }

    private var canSubmit: Bool {
        if working { return false }
        switch step {
        case .email: return cleanEmail.contains("@") && cleanEmail.contains(".")
        case .code: return cleanCode.count == 6
        case .name: return !cleanName.isEmpty && cleanName.count <= 60
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(title)
                        .font(.display(34, relativeTo: .largeTitle))
                        .foregroundStyle(Brand.ink)
                    Text(lead)
                        .font(.body)
                        .foregroundStyle(Brand.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)

                    switch step {
                    case .email:
                        field("Email") {
                            TextField("you@example.com", text: $email)
                                .textContentType(.emailAddress)
                                .keyboardType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .submitLabel(.continue)
                                .focused($focus, equals: .email)
                                .onSubmit(submit)
                        }
                    case .code:
                        field("Enter the code we emailed to \(cleanEmail)") {
                            TextField("6-digit code", text: $code)
                                .textContentType(.oneTimeCode)
                                .keyboardType(.numberPad)
                                .font(.mono(22, relativeTo: .title3))
                                .focused($focus, equals: .code)
                                .onChange(of: code) { _, _ in
                                    if cleanCode.count == 6, !working { submit() }
                                }
                        }
                    case .name:
                        field("Your name") {
                            TextField("First and last", text: $name)
                                .textContentType(.name)
                                .textInputAutocapitalization(.words)
                                .submitLabel(.done)
                                .focused($focus, equals: .name)
                                .onSubmit(submit)
                        }
                    }

                    if !message.isEmpty {
                        Text(message)
                            .font(.subheadline)
                            .foregroundStyle(Color(hex: 0x9E2B25))
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Button(action: submit) {
                        HStack(spacing: 10) {
                            if working { ProgressView().tint(.white) }
                            Text(action)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!canSubmit)
                    .opacity(canSubmit ? 1 : 0.5)

                    if step == .code {
                        Button("Use a different email") {
                            step = .email
                            code = ""
                            message = ""
                            focus = .email
                        }
                        .font(.subheadline)
                        .foregroundStyle(Brand.marine)
                    }
                    if step == .name {
                        Button("Not now") { dismiss() }
                            .font(.subheadline)
                            .foregroundStyle(Brand.marine)
                    }
                    if step == .email {
                        Button(model.signingUp ? "Already have an account? Sign in" : "New here? Create an account") {
                            model.signingUp.toggle()
                        }
                        .font(.subheadline)
                        .foregroundStyle(Brand.marine)
                    }
                }
                .padding(22)
            }
            .background(Brand.paper)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .onAppear { focus = .email }
        }
        .tint(Brand.marine)
        .preferredColorScheme(.light)
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Brand.inkSoft)
            content()
                .padding(.horizontal, 14)
                .frame(minHeight: 50)
                .background(Brand.surface)
                .overlay(Rectangle().stroke(Brand.hairline, lineWidth: 1))
        }
    }

    private func submit() {
        guard canSubmit else { return }
        working = true
        message = ""
        Task {
            defer { working = false }
            do {
                switch step {
                case .email:
                    try await model.requestCode(email: cleanEmail)
                    step = .code
                    focus = .code
                case .code:
                    try await model.verify(email: cleanEmail, code: cleanCode)
                    // Someone new has no name yet: ask once, here.
                    if model.profile?.displayName == nil {
                        message = ""
                        step = .name
                        focus = .name
                    } else {
                        dismiss()
                    }
                case .name:
                    try await model.updateProfile(name: cleanName)
                    dismiss()
                }
            } catch let error as APIError {
                // The name can always be added on the Card instead.
                if step == .name, error.status == 404 { dismiss(); return }
                message = error.message
                if step == .code { code = "" }
            } catch {
                message = "That did not go through. Check your connection and try again."
            }
        }
    }
}
