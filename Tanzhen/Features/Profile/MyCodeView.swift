import SwiftUI
import CoreImage.CIFilterBuiltins

/// 分享探真共用入口：系统分享面板与「复制分享链接」用同一条下载链接。
/// 复制的是带一句文案的链接，粘到微信等地方对方能直接点开下载。
enum TanzhenShare {
    static let downloadURL = URL(string: "https://aipeini.cn/download")!

    static var copyText: String {
        L10n.string("探真 TalkZen，在这里，慢慢做真实的自己 https://aipeini.cn/download")
    }

    static func copyLink() {
        UIPasteboard.general.string = copyText
    }
}

/// 「复制分享链接」按钮：点击复制，标签短暂变成已复制状态，
/// 并通过 onCopied 让宿主页面弹出轻提示。我的 ID 页与设置页共用。
struct CopyShareLinkButton<LabelContent: View>: View {
    var onCopied: () -> Void = {}
    @ViewBuilder var label: (Bool) -> LabelContent

    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        Button {
            TanzhenShare.copyLink()
            withAnimation { copied = true }
            onCopied()
            resetTask?.cancel()
            resetTask = Task {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                withAnimation { copied = false }
            }
        } label: {
            label(copied)
        }
        .buttonStyle(.plain)
    }
}

extension View {
    /// 复制分享链接后的轻提示：底部小胶囊，宿主负责 2 秒后置回 false。
    func shareCopiedToast(isPresented: Bool) -> some View {
        overlay(alignment: .bottom) {
            if isPresented {
                Text("已复制分享链接")
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.toastForeground)
                    .padding(.vertical, 10)
                    .padding(.horizontal, 18)
                    .background(Theme.C.toastBackground, in: Capsule())
                    .padding(.bottom, Theme.S.huge)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
    }
}

/// 我的二维码。
/// 别人扫到之后看到的是认识卡，不会看到私密记录。
/// 扫到只是找到人；对方同意后才会成为同频。
struct MyCodeView: View {
    let me: Me
    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    @State private var editingPublicID = false
    @State private var showShareCopiedToast = false
    @State private var shareToastTask: Task<Void, Never>?

    private var publicID: String {
        session.me?.publicId ?? me.publicId
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.C.bg.ignoresSafeArea()

                VStack(spacing: Theme.S.xl) {
                    Spacer()

                    VStack(spacing: Theme.S.lg) {
                        ProfileAvatar(userID: me.id, avatarID: me.avatarId, size: 56)
                        Text(me.displayName)
                            .font(Theme.F.heading).foregroundStyle(Theme.C.text)

                        if let img = qrImage {
                            Image(uiImage: img)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 190, height: 190)
                                .padding(Theme.S.md)
                                .background(Color.white)
                                .clipShape(RoundedRectangle(cornerRadius: Theme.R.card))
                        }

                        Button {
                            UIPasteboard.general.string = publicID
                            withAnimation { copied = true }
                            Task {
                                try? await Task.sleep(for: .seconds(2))
                                withAnimation { copied = false }
                            }
                        } label: {
                            Text(copied ? L10n.string("已复制") : publicID)
                                .font(.system(size: 17, weight: .medium, design: .monospaced))
                                .foregroundStyle(copied ? Theme.C.accent : Theme.C.text)
                        }
                        .buttonStyle(.plain)

                        Text("别人扫码或输入这个 ID，只能看到你的认识卡，\n看不到你的私密记录。")
                            .font(Theme.F.tiny)
                            .foregroundStyle(Theme.C.textMuted)
                            .multilineTextAlignment(.center)
                            .lineSpacing(4)
                    }
                    .frame(maxWidth: .infinity)
                    .card(padding: Theme.S.xxl)

                    Button {
                        editingPublicID = true
                    } label: {
                        Label("自定义我的 ID", systemImage: "pencil")
                            .font(Theme.F.button)
                            .foregroundStyle(Theme.C.textSoft)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Theme.C.surface)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.R.button))
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.R.button)
                                    .stroke(Theme.C.border, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)

                    ShareLink(item: TanzhenShare.downloadURL) {
                        Label("邀请好友下载探真", systemImage: "square.and.arrow.up")
                            .font(Theme.F.button)
                            .foregroundStyle(Theme.C.textSoft)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Theme.C.surface)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.R.button))
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.R.button)
                                    .stroke(Theme.C.border, lineWidth: 1)
                            )
                    }
                    .accessibilityLabel("邀请好友下载探真")

                    CopyShareLinkButton(onCopied: flashShareCopiedToast) { copied in
                        Label(
                            L10n.string(copied ? "已复制分享链接" : "复制分享链接"),
                            systemImage: copied ? "checkmark" : "doc.on.doc"
                        )
                        .font(Theme.F.button)
                        .foregroundStyle(copied ? Theme.C.accent : Theme.C.textSoft)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Theme.C.surface)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.R.button))
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.R.button)
                                .stroke(Theme.C.border, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                    }

                    Spacer()
                    Spacer()
                }
                .padding(.horizontal, Theme.S.xxl)
            }
            .navigationTitle("我的 ID")
            .navigationBarTitleDisplayMode(.inline)
            .shareCopiedToast(isPresented: showShareCopiedToast)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.orangeToolbarButton()
                }
            }
        }
        .sheet(isPresented: $editingPublicID) {
            EditPublicIDView(currentID: publicID) { updated in
                session.me = updated
            }
        }
    }

    private func flashShareCopiedToast() {
        shareToastTask?.cancel()
        withAnimation { showShareCopiedToast = true }
        shareToastTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            withAnimation { showShareCopiedToast = false }
        }
    }

    private var qrImage: UIImage? {
        let ctx = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data("tanzhen://u/\(publicID)".utf8)
        filter.correctionLevel = "M"
        guard let out = filter.outputImage else { return nil }
        let scaled = out.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cg = ctx.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

private struct EditPublicIDView: View {
    let currentID: String
    let onUpdated: (Me) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft: String
    @State private var error: String?
    @State private var isSaving = false
    @State private var showChangeConfirm = false
    @FocusState private var focused: Bool

    init(currentID: String, onUpdated: @escaping (Me) -> Void) {
        self.currentID = currentID
        self.onUpdated = onUpdated
        _draft = State(initialValue: currentID)
    }

    private var normalizedDraft: String {
        TanzhenPublicID.normalized(draft)
    }

    private var validationMessage: String? {
        TanzhenPublicID.validationMessage(forCustomID: normalizedDraft)
    }

    private var canSave: Bool {
        validationMessage == nil && normalizedDraft != currentID
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.C.bg.ignoresSafeArea()

                VStack(alignment: .leading, spacing: Theme.S.lg) {
                    Text("设置一个方便分享、又不包含个人信息的 ID。")
                        .font(Theme.F.body)
                        .foregroundStyle(Theme.C.text)

                    TextField("例如 mori 或 A", text: $draft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(size: 20, weight: .medium, design: .monospaced))
                        .focused($focused)
                        .padding(.vertical, 14)
                        .padding(.horizontal, Theme.S.md)
                        .background(Theme.C.surface)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.R.button))
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.R.button)
                                .stroke(Theme.C.border, lineWidth: 1)
                        )
                        .onChange(of: draft) { _, _ in error = nil }

                    Text("1–16 位英文字母或数字；查找不区分大小写，展示保留你填写的样子。")
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.textMuted)
                        .lineSpacing(4)

                    if let validationMessage, !draft.isEmpty {
                        Text(L10n.string(validationMessage))
                            .font(Theme.F.caption)
                            .foregroundStyle(Theme.C.danger)
                    }

                    if let error {
                        Text(L10n.string(error))
                            .font(Theme.F.caption)
                            .foregroundStyle(Theme.C.danger)
                    }

                    VStack(alignment: .leading, spacing: Theme.S.xs) {
                        Text("更换前请留意")
                            .font(Theme.F.caption)
                            .foregroundStyle(Theme.C.text)
                        Text("原来的二维码、邀请链接和旧 ID 将不再找到你。请在更换后重新分享新的 ID 或二维码。")
                            .font(Theme.F.tiny)
                            .foregroundStyle(Theme.C.textMuted)
                            .lineSpacing(4)
                    }
                    .padding(Theme.S.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.C.accentSoft)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.R.button))

                    Spacer()
                }
                .padding(Theme.S.xxl)
            }
            .navigationTitle("自定义 ID")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(Theme.C.textMuted)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.string(isSaving ? "保存中…" : "保存")) {
                        guard validationMessage == nil else {
                            error = validationMessage
                            return
                        }
                        showChangeConfirm = true
                    }
                    .orangeToolbarButton()
                    .disabled(isSaving || !canSave)
                }
            }
        }
        .alert("更换探真 ID？", isPresented: $showChangeConfirm) {
            Button("取消", role: .cancel) {}
            Button("确认更换") { Task { await save() } }
        } message: {
            Text("旧的二维码、邀请链接和输入的旧 ID 将不再对应到你。")
        }
        .onAppear { focused = true }
    }

    private func save() async {
        isSaving = true
        error = nil
        defer { isSaving = false }
        do {
            let updated = try await API.shared.updatePublicID(normalizedDraft)
            onUpdated(updated)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
