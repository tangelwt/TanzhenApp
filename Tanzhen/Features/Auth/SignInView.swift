import SwiftUI

struct SignInView: View {
    let onClose: () -> Void

    private enum Mode: Hashable { case choice, login, register }
    @State private var mode: Mode = .choice
    @State private var showingAssessment = false
    @State private var authBusy = false

    var body: some View {
        NavigationStack {
            Group {
                switch mode {
                case .choice:
                    welcome
                case .login:
                    EmailAccessForm(registering: false, onSwitchMode: { mode = .register }, busy: $authBusy)
                        .id(mode)
                case .register:
                    EmailAccessForm(registering: true, onSwitchMode: { mode = .login }, busy: $authBusy)
                        .id(mode)
                }
            }
            .background(Theme.C.bg.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if mode == .choice {
                        Button("继续浏览", action: onClose)
                    } else {
                        Button("返回") { mode = .choice }
                            .disabled(authBusy)
                    }
                }
            }
        }
        .interactiveDismissDisabled(authBusy)
        .sheet(isPresented: $showingAssessment) { CommunityFitAssessmentView() }
    }

    private var welcome: some View {
        ScrollView {
            VStack(spacing: Theme.S.lg) {
                Image(systemName: "leaf")
                    .font(.system(size: 32))
                    .foregroundStyle(Theme.C.accent)
                    .accessibilityHidden(true)
                Text("探真").font(Theme.F.brand)
                Text("从一条片刻开始，慢慢认识一个人。")
                    .font(Theme.F.body)
                    .foregroundStyle(Theme.C.textSoft)
                    .multilineTextAlignment(.center)
                Button("邮箱注册") { mode = .register }
                    .buttonStyle(PrimaryButtonStyle(fullWidth: true))
                Button("已有账号登录") { mode = .login }
                    .buttonStyle(OutlineButtonStyle())
                Button("社区契合自测") { showingAssessment = true }
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.accent)
            }
            .padding(Theme.S.xl)
            .frame(maxWidth: 440)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct EmailAccessForm: View {
    @EnvironmentObject private var session: Session
    let registering: Bool
    let onSwitchMode: () -> Void
    @Binding var busy: Bool

    @State private var email = ""
    @State private var code = ""
    @State private var waitingForCode = false
    @State private var adultConfirmed = false
    @State private var error: String?
    @State private var resendAt = Date.distantPast
    @FocusState private var focus: Field?

    private enum Field { case email, code }

    init(registering: Bool, onSwitchMode: @escaping () -> Void, busy: Binding<Bool>) {
        self.registering = registering
        self.onSwitchMode = onSwitchMode
        _busy = busy
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.S.lg) {
                Text(L10n.string(registering ? "邮箱注册" : "欢迎回来"))
                    .font(Theme.F.heading)

                if waitingForCode {
                    Text(L10n.format("请输入发到 %@ 的验证码。", cleanEmail))
                        .font(Theme.F.caption)
                    TextField("6 位数字", text: $code)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .focused($focus, equals: .code)
                        .modifier(EmailFieldStyle())
                        .disabled(busy)
                        .onChange(of: code) { _, entered in
                            code = String(entered.filter(\.isNumber).prefix(6))
                        }
                    Button("进入探真") { Task { await verify() } }
                        .buttonStyle(PrimaryButtonStyle(fullWidth: true))
                        .disabled(busy || code.count != 6)
                    HStack {
                        Button("换个邮箱") {
                            waitingForCode = false
                            code = ""
                            error = nil
                            focus = .email
                        }
                        .disabled(busy)
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            let seconds = max(0, Int(ceil(resendAt.timeIntervalSince(context.date))))
                            Button(seconds == 0 ? L10n.string("重新发送") : L10n.format("%lld 秒后可重发", Int64(seconds))) {
                                Task { await sendCode() }
                            }
                            .disabled(seconds > 0 || busy)
                        }
                    }
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.accent)
                } else {
                    TextField("注册邮箱", text: $email)
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .email)
                        .modifier(EmailFieldStyle())
                        .disabled(busy)
                    if registering {
                        Toggle("我已年满 18 岁", isOn: $adultConfirmed)
                            .font(Theme.F.caption)
                            .tint(Theme.C.accent)
                            .disabled(busy)
                    }
                    Button(L10n.string(registering ? "发送注册验证码" : "发送登录验证码")) {
                        Task { await sendCode() }
                    }
                    .buttonStyle(PrimaryButtonStyle(fullWidth: true))
                    .disabled(!canRequest)
                    Button(L10n.string(registering ? "已有账号登录" : "还没有账号？邮箱注册"), action: onSwitchMode)
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.accent)
                        .disabled(busy)
                    Text("邮箱只用于登录，不会向其他人展示。")
                        .font(Theme.F.tiny)
                        .foregroundStyle(Theme.C.textMuted)
                }

                if busy { ProgressView() }
                if let error {
                    Text(L10n.string(error))
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.danger)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(Theme.S.xl)
            .frame(maxWidth: 440)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var cleanEmail: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var canRequest: Bool {
        !busy && !cleanEmail.isEmpty && (!registering || adultConfirmed)
    }

    private func sendCode() async {
        guard canRequest, !waitingForCode || resendAt <= Date() else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            if registering {
                _ = try await API.shared.requestCommunityRegistrationCode(email: cleanEmail, adultConfirmed: adultConfirmed)
            } else {
                _ = try await API.shared.requestCode(email: cleanEmail)
            }
            waitingForCode = true
            resendAt = Date().addingTimeInterval(60)
            focus = .code
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func verify() async {
        guard !busy, waitingForCode, code.count == 6 else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            if registering {
                try await API.shared.verifyCommunityRegistrationCode(email: cleanEmail, code: code, adultConfirmed: adultConfirmed)
            } else {
                try await API.shared.verifyCode(email: cleanEmail, code: code)
            }
            session.isSignedIn = true
            await session.refresh()
            if registering {
                // 注册完成：先说明推送用途再申请，拒绝不再追问。
                PushManager.shared.explainAfterRegistration()
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct EmailFieldStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(Theme.S.md)
            .background(Theme.C.surface)
            .clipShape(RoundedRectangle(cornerRadius: Theme.R.button))
    }
}

struct CommunityFitAssessmentView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var session: Session
    @State private var answers = CommunityFitAnswers()
    @State private var index = 0
    @State private var showsResult = false
    @State private var showingCardEditor = false
    @State private var cardSaveError: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.S.xl) {
                    if showsResult, let count = answers.matchedCount {
                        Text(L10n.format("符合 %lld 条，共 %lld 条", Int64(count), Int64(CommunityFitAnswers.questions.count)))
                            .font(Theme.F.title)
                        Text("你可以在认识卡里自行选择相处节奏和喜欢的回应方式。")
                            .font(Theme.F.body)
                            .foregroundStyle(Theme.C.textSoft)
                        if session.me != nil {
                            Button("去认识卡选择相处偏好") { showingCardEditor = true }
                                .buttonStyle(OutlineButtonStyle(fullWidth: true))
                        }
                        if let cardSaveError {
                            Text(L10n.string(cardSaveError))
                                .font(Theme.F.caption)
                                .foregroundStyle(Theme.C.danger)
                        }
                        Button("完成") { dismiss() }
                            .buttonStyle(PrimaryButtonStyle(fullWidth: true))
                    } else {
                        Text("自愿填写。结果仅供个人参考，不影响注册。")
                            .font(Theme.F.caption)
                            .foregroundStyle(Theme.C.textMuted)
                        Text(L10n.format("第 %lld 题，共 %lld 题", Int64(index + 1), Int64(CommunityFitAnswers.questions.count)))
                            .font(Theme.F.caption)
                        Text(L10n.string(CommunityFitAnswers.questions[index]))
                            .font(Theme.F.heading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        answerButton("符合", value: true)
                        answerButton("不符合", value: false)
                        Button("上一题") { index -= 1 }
                            .disabled(index == 0)
                    }
                }
                .padding(Theme.S.xl)
            }
            .background(Theme.C.bg)
            .navigationTitle("社区契合自测")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .sheet(isPresented: $showingCardEditor) {
            if let me = session.me {
                RegistrationCardEditor(me: me) { profile in
                    Task {
                        do {
                            let updated = try await API.shared.updateRegistrationProfile(profile)
                            if session.me?.id == updated.id { session.me = updated }
                            cardSaveError = nil
                        } catch {
                            cardSaveError = error.localizedDescription
                        }
                    }
                }
            }
        }
    }

    private func answerButton(_ title: LocalizedStringKey, value: Bool) -> some View {
        Button(title) {
            answers.responses[index] = value
            if index < CommunityFitAnswers.questions.count - 1 {
                index += 1
            } else {
                showsResult = true
            }
        }
        .buttonStyle(OutlineButtonStyle())
        .accessibilityAddTraits(answers.responses[index] == value ? .isSelected : [])
    }
}
