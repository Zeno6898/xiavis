import SwiftUI

/// Apple signing stays with the external installer for private builds.
struct AccountPage: View {
    var body: some View {
        Section {
            Text("xiavis 由 Windows 上的签名工具安装和续签。Apple 账号由签名工具管理。")
        }
    }
}

/// Why Poki needs the Apple Account again, in the owner's language.
struct SessionExpiredLabel: View {
    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text("Apple Sign-In Expired").font(Prominent.font(.headline, .semibold))
                Text("Poki signs itself with your Apple Account to renew and update without a Mac. Sign in again to keep that working.")
                    .font(.allo(.subheadline)).foregroundStyle(Color(.secondaryLabel))
            }
        } icon: {
            Image(systemName: "person.crop.circle.badge.exclamationmark").foregroundStyle(.orange)
        }
    }
}

/// The Apple Account as a page of its own under Signing & Updates.
struct AppleAccountPage: View {
    var body: some View {
        Form { AccountPage() }
            .navigationTitle(AppLocalization.text("Apple Account"))
            .navigationBarTitleDisplayMode(.inline)
            .settingsPage()
    }
}

/// What the signer is doing, or why it stopped.
struct SignerActivityRows: View {
    let signer: SelfSigner
    /// Off where the sign-in form is already on screen, or would be a step away from a sheet.
    var offersSignIn = true
    var body: some View {
        if let working = signer.working {
            Section {
                if let f = signer.fraction { ProgressView(value: f) { Text(verbatim: local(working)) } } else { LabeledContent { ProgressView() } label: { Text(verbatim: local(working)) } }
            }
        }
        // Apple's sign-in ran out: say so plainly, with the way back right under it. Where the sign-in
        // form is already on screen, the page says this above the form instead.
        if signer.sessionExpired, offersSignIn {
            Section {
                SessionExpiredLabel()
                NavigationLink { AppleAccountPage() } label: {
                    SettingsLabel("Sign In Again", systemImage: "person.crop.circle.badge.checkmark")
                }
                .disabled(signer.working != nil)
            }
        }
        // Every failure but Apple's expired sentence itself, which the row above or the form says.
        if let error = signer.shownError {
            // The signer's words are English; those the strings table knows are shown in the owner's language.
            Section { problem(Text(verbatim: local(error))) }
        }
        // The core's own sentences name its servers. They are in the log; the page says what to do.
        if signer.updateCheckError != nil {
            Section { problem(Text("Poki couldn’t check for updates. Check your internet connection and try again.")) }
        } else if signer.latest?.source_notice != nil {
            Section {
                Label { Text("The primary download server is unavailable. Poki is using a backup server for this update.") } icon: { Image(systemName: "info.circle") }
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(Color(.secondaryLabel))
            }
        }
    }

    /// The signer's words are English; those the strings table knows are shown in Poki's language.
    private func local(_ text: String) -> String { SelfSigner.localizedErrorText(text) }

    private func problem(_ text: Text) -> some View {
        Label { text } icon: { Image(systemName: "exclamationmark.triangle") }
            .labelStyle(.titleAndIcon)
            .foregroundStyle(Tint.red)
    }
}

struct SigningUpdatesPage: View {
    var body: some View {
        List { SigningSection() }
            .navigationTitle(AppLocalization.text("Signing & Updates"))
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// The Apple Account's row: the account's address under its name, whole until it is too long for the line and
/// then cut in the middle. (As a value beside the name, a long address left the name a strip one letter wide.)
struct AppleAccountRow: View {
    var appleID: String?
    var signedIn: Bool

    var body: some View {
        if let appleID {
            SettingsRow(title: "Apple Account", dataCaption: appleID, symbol: "person")
        } else {
            SettingsRow(title: "Apple Account", symbol: "person",
                        value: signedIn ? nil : AppLocalization.text(LocalizedStringResource("Not Signed In")))
        }
    }
}

/// The build and its local provisioning expiry are available without Apple Account access.
struct SigningSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let signer = model.signer
        Section {
            SettingsRow(title: "Version", symbol: "info", value: "\(signer.installedVersion) (\(signer.installedBuild))")
            if let expiry = signer.expiry {
                SignedUntilRow(expiry: expiry, countdownColor: signer.daysLeft.map { $0 <= 1 } == true ? Tint.red : Color(.secondaryLabel))
            }
        } footer: {
            Text("用 Windows 上原来的签名身份覆盖安装来更新或续签。")
                .settingsFooter()
        }
    }
}

/// When the installed Poki stops opening: the date under the row's name and the time left where the
/// other rows have their value (under the date at the accessibility sizes, as in `SettingsRow`).
private struct SignedUntilRow: View {
    var expiry: Date?
    var countdownColor: Color
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var iconSpacing = SettingsRowMetrics.iconSpacing

    var body: some View {
        HStack(spacing: min(18, iconSpacing)) {
            SettingsIcon(symbol: "signature")
                .padding(.vertical, SettingsRowMetrics.iconLineInset)
            VStack(alignment: .leading, spacing: 2) {
                Text("Signed Until").font(.allo(.body)).foregroundStyle(Color(.label))
                if let expiry {
                    Text(expiry, format: .dateTime.month(.abbreviated).day().year())
                        .font(.allo(.footnote)).foregroundStyle(Color(.secondaryLabel))
                }
                if typeSize.isAccessibilitySize { left }
            }
            Spacer(minLength: 8)
            if !typeSize.isAccessibilitySize { left.lineLimit(1).layoutPriority(1) }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var left: some View {
        if let expiry {
            Text(expiry, style: .relative).font(.allo(.subheadline)).monospacedDigit().foregroundStyle(countdownColor)
        } else {
            Text("Unknown").font(.allo(.subheadline)).foregroundStyle(Color(.secondaryLabel))
        }
    }
}

/// What the Signing & Updates page offers when there is a newer Poki.
enum UpdateStep: Equatable {
    /// One tap downloads it, signs it and installs it.
    case download
    /// A signed copy of it is ready.
    case install
    /// No Apple Account: sign in here, or install it with Poki Setup on a Mac.
    case signIn

    init?(updateAvailable: Bool, copyReady: Bool, signedIn: Bool) {
        guard updateAvailable else { return nil }
        self = copyReady ? .install : signedIn ? .download : .signIn
    }
}

/// One signer action row, disabled while the signer works.
struct SignerAction: View {
    let signer: SelfSigner
    let title: LocalizedStringKey
    let systemImage: String
    let work: () async -> Void

    var body: some View {
        Button { Task { await work() } } label: { SettingsLabel(title, systemImage: systemImage) }
            .disabled(signer.working != nil)
    }
}

/// Home's warning that the installed Poki stops opening soon (ESP-222). Renewing happens on the Mac:
/// it installs a build with a new profile, so a renewed Poki has a later expiry and no warning.
struct ExpiryWarning {
    let expiry: Date

    init?(expiry: Date?, now: Date = .now) {
        guard let expiry, expiry.timeIntervalSince(now) <= SelfSigner.warnWithDaysLeft * 86_400 else { return nil }
        self.expiry = expiry
    }

    var message: String {
        let when = expiry.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(AppLocalization.locale))
        return AppLocalization.text(LocalizedStringResource("Poki stops opening after \(when). Connect this iPhone to your Mac and ask your agent to renew it."))
    }
}

/// Signing & Updates › Advanced: the release channel Poki follows, and the server that helps Poki
/// sign in to the Apple Account (the core's anisette server). Poki's own server is used until the
/// person names another.
struct SigningOptionsPage: View {
    @Environment(AppModel.self) private var model
    @State private var address = ""
    /// Custom was tapped, so the address field shows before the signer has an address to keep.
    @State private var entering = false
    /// The address last handed to the signer, so leaving the page does not hand it over twice.
    @State private var sent: String?
    @FocusState private var typing: Bool
    private var signer: SelfSigner { model.signer }
    private var saved: String? { signer.customSignInServer }

    var body: some View {
        List {
            if let status = signer.status, !status.channels.isEmpty {
                Section {
                    ForEach(status.channels) { channel in
                        ChoiceRow(title: Text(verbatim: channel.title), selected: channel.id == status.channel) {
                            if channel.id != status.channel { Task { await signer.setChannel(channel.id) } }
                        }
                    }
                } header: {
                    Group {
                        SettingsHeader("Release Channel")
                    }
                    .settingsHeader()
                } footer: {
                    Group {
                        Text("Poki receives updates from the selected release channel.")
                    }
                    .settingsFooter()
                }
            }
            Section {
                ChoiceRow(title: Text("Default"), selected: saved == nil) {
                    entering = false
                    address = ""
                    sent = nil
                    typing = false
                    if saved != nil { Task { await signer.setAnisette("") } }
                }
                // The tick moves to Custom once the signer has taken the address.
                ChoiceRow(title: Text("Custom"), selected: saved != nil) {
                    entering = true
                    typing = true
                }
                if entering || saved != nil {
                    TextField("Server Address", text: $address)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .focused($typing)
                        .onSubmit { save() }
                }
            } header: {
                Group {
                    SettingsHeader("Sign-In Server")
                }
                .settingsHeader()
            } footer: {
                Group {
                    Text("Signing in to your Apple Account in Poki requires a sign-in server to verify this iPhone. The server never sees your Apple Account or password. Change this only if signing in continues to fail.")
                }
                .settingsFooter()
            }
            SignerActivityRows(signer: signer)
        }
        .navigationTitle(AppLocalization.text("Advanced"))
        .navigationBarTitleDisplayMode(.inline)
        .settingsPage()
        // The signer's answer can come after the page opens, and it is what the field shows.
        .onChange(of: saved, initial: true) { _, saved in
            if let saved { address = saved }
        }
        // An address typed and left with Back is kept like one sent with Done.
        .onDisappear { save() }
    }

    private func save() {
        let url = address.trimmingCharacters(in: .whitespaces)
        guard !url.isEmpty, url != saved, url != sent else { return }
        sent = url
        Task { await signer.setAnisette(url) }
    }
}

/// One choice of a few, ticked when it is the one in use (the rows of Settings › Language).
private struct ChoiceRow: View {
    let title: Text
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack {
                title.foregroundStyle(Color(.label))
                Spacer()
                if selected {
                    Image(systemName: "checkmark").font(.allo(.body, .semibold)).foregroundStyle(Tint.blueText)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension EnvironmentValues {
    @Entry var pokiDetailsOpen = false
}

/// Six-digit 2FA verification sheet shown when renewing a saved-password Apple session requires a code.
struct VerificationCodeSheet: View {
    @Environment(AppModel.self) private var model
    @State private var code = ""

    private var signer: SelfSigner { model.signer }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("6-Digit Code", text: $code)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .onChange(of: code) { _, new in
                            let digits = String(new.filter(\.isNumber).prefix(6))
                            if digits != new { code = digits }
                            if digits.count == 6, signer.working == nil {
                                submit()
                            }
                        }
                } header: {
                    Group {
                        Text("Two-Factor Authentication")
                    }
                    .settingsHeader()
                } footer: {
                    Group {
                        Text("Enter the 6-digit verification code sent to your trusted devices or phone number.")
                    }
                    .settingsFooter()
                }
                VerificationCodeRecoverySection(signer: signer, clearCode: { code = "" })
                SignerActivityRows(signer: signer, offersSignIn: false)
            }
            .navigationTitle(AppLocalization.text("Verification Code"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { signer.dismissCodeSheet() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Verify") { submit() }
                        .disabled(code.count != 6 || signer.working != nil)
                }
            }
        }
    }

    private func submit() {
        let entered = code
        code = ""
        Task { await signer.finishSignIn(code: entered) }
    }
}

struct VerificationCodeRecoverySection: View {
    let signer: SelfSigner
    let clearCode: () -> Void

    var body: some View {
        Section {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Button {
                    Task { await signer.resendCode(now: context.date) }
                } label: {
                    Text(signer.resendButtonTitle(at: context.date))
                }
                .disabled(!signer.canResendCode(at: context.date))
            }
            Button("Cancel Sign-In", role: .destructive) {
                clearCode()
                Task { await signer.cancelSignIn() }
            }
            .disabled(signer.working != nil)
        }
    }
}
