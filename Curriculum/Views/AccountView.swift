import SwiftUI

/// The SDIT Card: the learner's name, what they have done, the address their
/// progress is shown at, and the way out.
struct AccountView: View {
    @EnvironmentObject private var model: AppModel
    @State private var confirmSignOut = false
    @State private var editing = false
    @State private var reminderOn = Reminders.isOn
    @State private var reminderTime = AccountView.date(Reminders.time)
    @State private var reminderDenied = false

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if let profile = model.profile, model.isSignedIn {
                    card(profile)
                    dailyQuestion
                    account(profile)
                    WalletCardSection()
                } else {
                    signedOut
                }
                Text("Curriculum \(version)")
                    .font(.mono(11))
                    .foregroundStyle(Brand.muted)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 24)
        }
        .background(Brand.paper)
        .navigationTitle("Your Card")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if model.isSignedIn {
                ToolbarItem(placement: .primaryAction) {
                    Button("Edit") { editing = true }
                }
            }
        }
        .refreshable { await model.refreshAccount() }
        .sheet(isPresented: $editing) { EditCardView() }
        .confirmationDialog("Sign out of this device?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { Task { await model.signOut() } }
        } message: {
            Text("Your answers stay in your account.")
        }
    }

    // ── The Card ─────────────────────────────────────────────────────────────

    private func card(_ profile: Profile) -> some View {
        let days = model.progress.totalDays
        let level = model.level
        // On the gold of the finished degree, gold labels would vanish.
        let accent = level.isComplete ? Color.white : Brand.goldOnInk
        return InkBand(colors: [Color(hex: level.dark), Color(hex: level.light)]) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 10) {
                    Eyebrow(text: "Level \(level.number) · \(level.name)", color: accent)
                    if let name = profile.displayName {
                        Text(name)
                            .font(.display(34, relativeTo: .largeTitle))
                            .foregroundStyle(.white)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Button { editing = true } label: {
                            Text("Add your name")
                                .font(.display(34, relativeTo: .largeTitle))
                                .foregroundStyle(.white)
                                .underline()
                        }
                    }
                    pageLink(profile)
                    if let since = profile.sinceLabel {
                        Text("Learning since \(since)")
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.75))
                    }
                }
                Spacer()
                Image("Shield")
                    .renderingMode(level.isComplete ? .template : .original)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.white)
                    .frame(height: 44)
                    .accessibilityHidden(true)
            }
            HStack(spacing: 0) {
                stat(days, days == 1 ? "day done" : "days done", accent)
                stat(model.myCourses.count, model.myCourses.count == 1 ? "course" : "courses", accent)
                stat(model.progress.finished(in: model.catalog), "finished", accent)
            }
            .padding(.top, 8)
            VStack(alignment: .leading, spacing: 8) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(.white.opacity(0.25))
                        Rectangle().fill(accent)
                            .frame(width: geo.size.width * level.fraction(days: days))
                    }
                }
                .frame(height: 3)
                .accessibilityHidden(true)
                Text(levelLine(level, days: days))
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 6)
        }
    }

    private func levelLine(_ level: Level, days: Int) -> String {
        guard let next = level.next else {
            return "The degree, complete: all \(Level.degreeDays) days."
        }
        let left = next.from - days
        return "\(left) more \(left == 1 ? "day" : "days") to \(next.name) · \(days) of \(Level.degreeDays) in the degree"
    }

    // ── The daily question ───────────────────────────────────────────────────

    private var dailyQuestion: some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow(text: "The daily question")
            Toggle(isOn: $reminderOn) {
                Text("Send me the day’s question")
                    .foregroundStyle(Brand.ink)
            }
            .tint(Brand.marine)
            if reminderOn {
                DatePicker("At", selection: $reminderTime, displayedComponents: .hourAndMinute)
                    .foregroundStyle(Brand.ink)
            }
            Text(reminderDenied
                 ? "Notifications are off for Curriculum. Turn them on in Settings, then try again."
                 : "One notification a day: the question your next lesson ends on. Nothing on a day you have already worked, and nothing when you are up to date.")
                .font(.footnote)
                .foregroundStyle(reminderDenied ? Color(hex: 0x9E2B25) : Brand.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: reminderOn) { _, on in
            Task {
                if on, !(await Reminders.requestPermission()) {
                    reminderDenied = true
                    reminderOn = false
                    return
                }
                reminderDenied = false
                Reminders.isOn = on
                model.syncReminder()
            }
        }
        .onChange(of: reminderTime) { _, time in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
            Reminders.time = (parts.hour ?? 8, parts.minute ?? 0)
            model.syncReminder()
        }
    }

    private static func date(_ time: (hour: Int, minute: Int)) -> Date {
        Calendar.current.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: Date()) ?? Date()
    }

    private func stat(_ value: Int, _ label: String, _ accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(value)")
                .font(.display(30, relativeTo: .title))
                .foregroundStyle(.white)
            Text(label.uppercased())
                .font(.mono(10))
                .tracking(1.4)
                .foregroundStyle(accent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// The learner's page, as a link on the Card itself.
    @ViewBuilder
    private func pageLink(_ profile: Profile) -> some View {
        if let address = profile.address, let url = profile.addressURL, profile.isPublic == true {
            Link(destination: url) {
                Text(address)
                    .font(.mono(13, relativeTo: .footnote))
                    .underline()
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.leading)
            }
        } else {
            Button { editing = true } label: {
                Text(profile.address.map { $0 + " · private" } ?? "Choose your address")
                    .font(.mono(13, relativeTo: .footnote))
                    .underline()
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.leading)
            }
        }
    }

    // ── The account ──────────────────────────────────────────────────────────

    private func account(_ profile: Profile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow(text: "Signed in as")
            Text(profile.email)
                .font(.body)
                .foregroundStyle(Brand.ink)
                .textSelection(.enabled)
            Text("Your answers and your Portfolio are kept in this account, and follow you to \(Site.host) on any device.")
                .font(.subheadline)
                .foregroundStyle(Brand.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            Button("Sign out") { confirmSignOut = true }
                .buttonStyle(SecondaryButtonStyle())
        }
    }

    private var signedOut: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Make this Card yours.")
                .font(.display(30, relativeTo: .title))
                .foregroundStyle(Brand.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text("An account is free and has no password: we email you a six-digit code. It keeps your answers, your place in each course, and your Portfolio on every device. Every lesson stays open without one.")
                .font(.subheadline)
                .foregroundStyle(Brand.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            Button("Create a free account") { model.beginSignIn(signUp: true) }
                .buttonStyle(PrimaryButtonStyle())
            Button("Sign in") { model.beginSignIn() }
                .buttonStyle(SecondaryButtonStyle())
        }
    }
}

/// Name, address, and whether the address is public.
struct EditCardView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var handle = ""
    @State private var isPublic = true
    @State private var handleTouched = false
    @State private var message = ""
    @State private var working = false

    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var cleanHandle: String { handle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    private var handleOK: Bool { cleanHandle.isEmpty || Profile.isValidHandle(cleanHandle) }
    private var canSave: Bool { !working && cleanName.count <= 60 && handleOK }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    field("Your name") {
                        TextField("First and last", text: $name)
                            .textContentType(.name)
                            .textInputAutocapitalization(.words)
                            .onChange(of: name) { _, new in
                                // Until the learner types an address, follow the name.
                                if !handleTouched, model.profile?.handle == nil {
                                    handle = Profile.suggestedHandle(from: new)
                                }
                            }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        field("Your address") {
                            HStack(spacing: 0) {
                                Text(Site.host + "/")
                                    .font(.mono(13, relativeTo: .body))
                                    .foregroundStyle(Brand.muted)
                                    .lineLimit(1)
                                    .layoutPriority(1)
                                TextField("your-name", text: $handle)
                                    .font(.mono(13, relativeTo: .body))
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .keyboardType(.asciiCapable)
                                    .onChange(of: handle) { old, new in
                                        if new != Profile.suggestedHandle(from: name) { handleTouched = true }
                                    }
                            }
                        }
                        Text(handleOK
                             ? "3 to 30 lowercase letters, digits, or single dashes. You can change it later; the old address then stops working."
                             : "Use 3 to 30 lowercase letters, digits, or single dashes.")
                            .font(.footnote)
                            .foregroundStyle(handleOK ? Brand.muted : Color(hex: 0x9E2B25))
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Toggle(isOn: $isPublic) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Show my progress at this address")
                                .foregroundStyle(Brand.ink)
                            Text("Your name, your courses, and which days you have finished. Never your answers or your email.")
                                .font(.footnote)
                                .foregroundStyle(Brand.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .tint(Brand.marine)
                    .disabled(cleanHandle.isEmpty)

                    if !message.isEmpty {
                        Text(message)
                            .font(.subheadline)
                            .foregroundStyle(Color(hex: 0x9E2B25))
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Button(action: save) {
                        HStack(spacing: 10) {
                            if working { ProgressView().tint(.white) }
                            Text("Save")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!canSave)
                    .opacity(canSave ? 1 : 0.5)
                }
                .padding(22)
            }
            .background(Brand.paper)
            .navigationTitle("Your Card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .onAppear {
                let profile = model.profile
                name = profile?.name ?? ""
                handle = profile?.handle ?? Profile.suggestedHandle(from: name)
                handleTouched = profile?.handle != nil
                isPublic = profile?.handle == nil ? true : (profile?.isPublic ?? false)
            }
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

    private func save() {
        guard canSave else { return }
        working = true
        message = ""
        let current = model.profile
        // Send only what changed; an untouched address is never re-claimed.
        let newName = cleanName == (current?.name ?? "") ? nil : cleanName
        let newHandle = cleanHandle.isEmpty || cleanHandle == current?.handle ? nil : cleanHandle
        let wantsPublic = isPublic && !cleanHandle.isEmpty
        let newPublic = wantsPublic == (current?.isPublic ?? false) ? nil : wantsPublic
        Task {
            defer { working = false }
            do {
                if newName != nil || newHandle != nil || newPublic != nil {
                    try await model.updateProfile(name: newName, handle: newHandle, isPublic: newPublic)
                }
                dismiss()
            } catch let error as APIError {
                message = error.status == 404
                    ? "This is not switched on yet. Try again in a little while."
                    : error.message
            } catch {
                message = "That did not go through. Check your connection and try again."
            }
        }
    }
}
