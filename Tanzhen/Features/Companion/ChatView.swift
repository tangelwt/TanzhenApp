import PhotosUI
import SwiftUI
import UIKit

/// 同频后的慢信。
/// 不显示在线、已读、未读数或回复倒计时：对话可以停在这里，等想好再回。
///
/// 呈现形态（2026-12-17 探哥定）：先用邮件式慢信——信件列表式信纸卡 +
/// 写信页，摒弃 WhatsApp 气泡聊天窗口。旧气泡呈现代码完整保留在本文件
/// （messageRow / messageContent / bubbleShape / composer），只是暂时停用、
/// 不作为入口；以后想启用时把 presentation 改回 .bubble 即可，不要删。
struct ChatView: View {
    enum Presentation {
        case letter
        case bubble
    }

    let profile: PublicProfile
    var focusComposerOnAppear = false
    /// 当前入口只用邮件式；.bubble 为保留的旧形态，暂不显示。
    private let presentation: Presentation = .letter

    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var vm: ChatVM
    @StateObject private var voicePlayer = ChatVoicePlayer()
    @State private var draft = ""
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var pendingImages: [PendingChatImage] = []
    @State private var imageDraftIdentity = MediaDraftIdentity()
    @State private var pendingVoice: PendingVoiceMessage?
    @State private var preparingImages = false
    @State private var showPhotoLibrary = false
    @State private var showCamera = false
    @State private var showVoiceRecorder = false
    @State private var showEndConfirm = false
    @State private var showBlockConfirm = false
    @State private var showAssistant = false
    @State private var showLetterComposer = false
    @State private var letterBlocks: [LetterDraftBlock] = [LetterDraftBlock(text: "")]
    @State private var focusedLetterBlockID: UUID?
    @State private var showConnectionGuide = false
    @State private var showBoundaryMessagePicker = false
    @State private var showBoundaryMessageComposer = false
    @State private var hasPositionedInitialMessage = false
    @State private var forwardingMessage: ChatMessage?
    @State private var messagePendingDeletion: ChatMessage?
    @State private var messagePendingReport: ChatMessage?
    @State private var fullScreenImage: ChatFullScreenImage?
    @State private var actionError: String?
    @FocusState private var composerFocused: Bool
    @FocusState private var letterBlockFocused: UUID?

    init(profile: PublicProfile, focusComposerOnAppear: Bool = false) {
        self.profile = profile
        self.focusComposerOnAppear = focusComposerOnAppear
        _vm = StateObject(wrappedValue: ChatVM(profile: profile))
    }

    var body: some View {
        ZStack {
            Theme.C.bg.ignoresSafeArea()

            if vm.isLoading && vm.messages.isEmpty && !vm.hasLoadedLocal {
                ProgressView()
            } else if vm.messages.isEmpty, let error = vm.error, !vm.hasLoadedLocal {
                failedState(error)
            } else {
                messages
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Button {
                    showBoundaryMessagePicker = true
                } label: {
                    VStack(alignment: .center, spacing: 1) {
                        HStack(alignment: .center, spacing: Theme.S.sm) {
                            ProfileAvatar(userID: profile.id, avatarID: profile.avatarId, size: 30)
                            Text(profile.displayName)
                                .font(Theme.F.name)
                                .foregroundStyle(Theme.C.text)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.C.textMuted)
                        }
                        if let visibleGentleStatus {
                            Text(visibleGentleStatus)
                                .font(Theme.F.tiny)
                                .foregroundStyle(Theme.C.textMuted)
                                .lineLimit(1)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("选择轻轻说明")
                .popover(
                    isPresented: $showBoundaryMessagePicker,
                    attachmentAnchor: .rect(.bounds),
                    arrowEdge: .top
                ) {
                    GentleStatusMenuPopover(
                        selected: session.me?.gentleStatus,
                        onSelect: selectGentleStatus,
                        onClear: clearGentleStatus,
                        onCustom: { showBoundaryMessageComposer = true }
                    )
                    .presentationCompactAdaptation(.popover)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("相处提示", systemImage: "heart.text.square") {
                        showConnectionGuide = true
                    }
                    Divider()
                    Button("不再同频", role: .destructive) {
                        showEndConfirm = true
                    }
                    Button("拉黑这个人", systemImage: "hand.raised", role: .destructive) {
                        showBlockConfirm = true
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .orangeToolbarButton(circle: true)
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if presentation == .letter {
                letterWriteBar
            } else {
                composer
            }
        }
        .navigationDestination(isPresented: $showLetterComposer) {
            letterComposerSheet
        }
        .fullScreenCover(isPresented: Binding(
            get: { showCamera && !showLetterComposer },
            set: { showCamera = $0 }
        )) {
            ChatCameraPicker { image in
                showCamera = false
                Task { await appendCameraImage(image) }
            } onCancel: {
                showCamera = false
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: Binding(
            get: { showVoiceRecorder && !showLetterComposer },
            set: { showVoiceRecorder = $0 }
        )) {
            VoiceRecorderSheet { data, durationMs in
                let voice = PendingVoiceMessage(data: data, durationMs: durationMs)
                if presentation == .letter {
                    insertLetterBlock(LetterDraftBlock(voice: voice))
                } else {
                    pendingVoice = voice
                    Task { if await vm.sendVoice(voice) { pendingVoice = nil } }
                }
            }
        }
        .sheet(isPresented: $showConnectionGuide) {
            ChatConnectionGuideSheet(me: session.me, peer: profile)
        }
        .sheet(isPresented: Binding(
            get: { showAssistant && !showLetterComposer },
            set: { showAssistant = $0 }
        )) {
            // AI 建议只填入输入框，绝不自动发送；发不发由用户决定。
            AssistantPolishSheet(initialDraft: presentation == .letter ? letterDraftText : draft) { suggestion in
                if presentation == .letter {
                    applyAssistantSuggestion(suggestion)
                } else {
                    draft = suggestion
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(350))
                        composerFocused = true
                    }
                }
            }
        }
        .sheet(isPresented: $showBoundaryMessageComposer) {
            ChatBoundaryMessageSheet(onSend: selectGentleStatus)
        }
        .sheet(item: $forwardingMessage) { message in
            ForwardMessageSheet(sourceUserID: profile.id, message: message)
        }
        .fullScreenCover(item: $fullScreenImage) { item in
            FullScreenChatImageView(image: item.image)
        }
        .confirmationDialog("不再同频？", isPresented: $showEndConfirm, titleVisibility: .visible) {
            Button("不再同频", role: .destructive) { Task { await endCompanion() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("你们的慢信会一并清除。")
        }
        .confirmationDialog("拉黑这个人？", isPresented: $showBlockConfirm, titleVisibility: .visible) {
            Button("拉黑", role: .destructive) { Task { await block() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("拉黑后，你们看不到彼此的公开片刻、不能继续发送消息，已有慢信也会被清除。")
        }
        .confirmationDialog(
            "删除这条消息？",
            isPresented: Binding(
                get: { messagePendingDeletion != nil },
                set: { if !$0 { messagePendingDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                guard let message = messagePendingDeletion else { return }
                messagePendingDeletion = nil
                Task { await delete(message) }
            }
            Button("取消", role: .cancel) { messagePendingDeletion = nil }
        } message: {
            Text("只会从你的聊天记录中删除，对方仍然可以看到。")
        }
        .confirmationDialog(
            "举报这条消息？",
            isPresented: Binding(
                get: { messagePendingReport != nil },
                set: { if !$0 { messagePendingReport = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("确定举报", role: .destructive) {
                guard let message = messagePendingReport else { return }
                messagePendingReport = nil
                Task { await report(message) }
            }
            Button("取消", role: .cancel) { messagePendingReport = nil }
        } message: {
            Text("只有你主动举报时，这条消息才会作为证据发送给我们；对方不会知道是谁举报的。")
        }
        .alert(actionError == L10n.string("举报已收到，我们会人工查看。") ? L10n.string("已举报") : L10n.string("操作未完成"), isPresented: Binding(
            get: { actionError != nil },
            set: { if !$0 { actionError = nil } }
        )) {
            Button("好", role: .cancel) { actionError = nil }
        } message: {
            Text(L10n.string(actionError ?? ""))
        }
        .onChange(of: selectedPhotoItems) { _, items in
            guard !items.isEmpty else { return }
            Task { await appendPhotoItems(items) }
        }
        .task {
            guard let ownerID = session.me?.id else { return }
            await vm.load(ownerID: ownerID)
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            if let ownerID = session.me?.id {
                await vm.refresh(ownerID: ownerID)
            }
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(5))
                } catch {
                    return
                }
                guard let ownerID = session.me?.id else { continue }
                await vm.refresh(ownerID: ownerID)
            }
        }
        .onDisappear { voicePlayer.stop() }
        .task {
            guard focusComposerOnAppear else { return }
            try? await Task.sleep(for: .milliseconds(450))
            if presentation == .letter {
                showLetterComposer = true
            } else {
                composerFocused = true
            }
        }
    }

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 17) {
                    Text("慢一点也没关系。这里没有已读、在线或回复倒计时。")
                        .font(Theme.F.tiny)
                        .foregroundStyle(Theme.C.textMuted)
                        .multilineTextAlignment(.center)
                        .padding(.vertical, Theme.S.sm)
                        .frame(maxWidth: .infinity)

                    if let error = vm.error {
                        HStack(spacing: Theme.S.sm) {
                            Text(L10n.string(error))
                                .font(Theme.F.tiny)
                                .foregroundStyle(Theme.C.danger)
                            Button("重试") {
                                Task {
                                    guard let ownerID = session.me?.id else { return }
                                    await vm.load(ownerID: ownerID)
                                }
                            }
                                .font(Theme.F.tiny)
                                .foregroundStyle(Theme.C.accent)
                        }
                        .padding(.bottom, Theme.S.sm)
                    }

                    if vm.messages.isEmpty {
                        emptyState
                    } else {
                        ForEach(vm.messages) { message in
                            Group {
                                if presentation == .letter {
                                    letterRow(message)
                                } else {
                                    messageRow(message)
                                }
                            }
                            .id(message.id)
                        }
                    }
                }
                .padding(.horizontal, Theme.S.screenH)
                .padding(.top, Theme.S.lg)
                .padding(.bottom, Theme.S.lg)
            }
            .refreshable {
                guard let ownerID = session.me?.id else { return }
                await vm.load(ownerID: ownerID)
            }
            .onAppear {
                let latestID = GentleStatusMessage.latestVisibleMessageID(in: vm.messages)
                guard let id = ChatInitialScroll.target(
                    hasPositioned: hasPositionedInitialMessage,
                    latestVisibleMessageID: latestID
                ) else { return }
                hasPositionedInitialMessage = true
                Task { @MainActor in
                    await Task.yield()
                    proxy.scrollTo(id, anchor: .bottom)
                }
            }
            .onChange(of: GentleStatusMessage.latestVisibleMessageID(in: vm.messages)) { _, id in
                guard let id else { return }
                if !hasPositionedInitialMessage {
                    hasPositionedInitialMessage = true
                    proxy.scrollTo(id, anchor: .bottom)
                    return
                }
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(id, anchor: .bottom)
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: Theme.S.sm) {
            Text("还没有慢信")
                .font(Theme.F.body)
                .foregroundStyle(Theme.C.text)
            Text("不需要立刻说什么。准备好时，留下一句话就好。")
                .font(Theme.F.caption)
                .foregroundStyle(Theme.C.textMuted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.S.xxl)
    }

    private func failedState(_ error: String) -> some View {
        VStack(spacing: Theme.S.md) {
            Text(L10n.string(error))
                .font(Theme.F.body)
                .foregroundStyle(Theme.C.textMuted)
                .multilineTextAlignment(.center)
            Button("再试一次") {
                Task {
                    guard let ownerID = session.me?.id else { return }
                    await vm.load(ownerID: ownerID)
                }
            }
                .buttonStyle(OutlineButtonStyle())
        }
        .padding(Theme.S.xxl)
    }

    // MARK: - 邮件式慢信呈现（设计稿 .stationery / Letters）

    /// 一封信一张信纸：称呼、正文、落款。自己寄出的和收到的都整幅排，
    /// 不靠左右气泡区分，靠信头写清「寄给谁 / 谁寄来」。
    @ViewBuilder
    private func letterRow(_ message: ChatMessage) -> some View {
        let isMine = message.senderId == session.me?.id
        if GentleStatusMessage.isStatusMessage(message.content) {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: Theme.S.md) {
                HStack(spacing: 13) {
                    ProfileAvatar(
                        userID: isMine ? (session.me?.id ?? 0) : profile.id,
                        avatarID: isMine ? session.me?.avatarId : profile.avatarId,
                        size: 44
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(isMine
                             ? L10n.format("寄给 %@", profile.displayName)
                             : L10n.format("来自 %@", profile.displayName))
                            .font(Theme.F.name)
                            .foregroundStyle(Theme.C.text)
                        Text(RelativeTime.of(message.date))
                            .font(Theme.F.tiny)
                            .foregroundStyle(Theme.C.textMuted)
                    }
                    Spacer(minLength: Theme.S.sm)
                    if isMine {
                        deliveryControl(for: message)
                    }
                }

                Text(isMine
                     ? L10n.format("亲爱的 %@：", profile.displayName)
                     : L10n.format("亲爱的 %@：", session.me?.displayName ?? L10n.string("我")))
                    .font(.system(.body, design: .serif))
                    .foregroundStyle(Color(hex: 0x453B32))

                letterContent(message, isMine: isMine)

                Text(isMine ? (session.me?.displayName ?? L10n.string("我")) : profile.displayName)
                    .font(.system(.body, design: .serif))
                    .foregroundStyle(Color(hex: 0x453B32))
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isMine ? Color(hex: 0xF9F3E8) : Theme.C.surface)
            .clipShape(RoundedRectangle(cornerRadius: Theme.R.stationery, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.R.stationery, style: .continuous)
                    .stroke(Theme.C.borderSoft, lineWidth: 1)
            )
            .contextMenu {
                if message.kind == .text || message.kind == .letter {
                    Button("复制", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = message.kind == .letter ? message.letterText : message.content
                    }
                }
                Button("转发", systemImage: "arrowshape.turn.up.right") {
                    forwardingMessage = message
                }
                if !isMine {
                    Button("举报这条消息", systemImage: "flag", role: .destructive) {
                        messagePendingReport = message
                    }
                }
                Button("删除", systemImage: "trash", role: .destructive) {
                    messagePendingDeletion = message
                }
            }
        }
    }

    @ViewBuilder
    private func letterContent(_ message: ChatMessage, isMine: Bool) -> some View {
        switch message.kind {
        case .text:
            Text(message.content)
                .font(.system(size: 16.5, design: .serif))
                .foregroundStyle(Color(hex: 0x453B32))
                .lineSpacing(10)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(L10n.format("%@：%@", isMine ? L10n.string("我") : profile.displayName, message.content))
        case .image:
            if message.chatImages.isEmpty {
                Text("图片暂时不可用")
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.textMuted)
            } else {
                ChatImagesBubble(
                    ownerID: session.me?.id ?? 0,
                    peerID: profile.id,
                    images: message.chatImages,
                    width: 260,
                    onImageTap: { image in
                        fullScreenImage = ChatFullScreenImage(image: image)
                    }
                )
                .id("letter-images-\(message.id)")
                .clipShape(RoundedRectangle(cornerRadius: Theme.R.button, style: .continuous))
                .accessibilityLabel(
                    L10n.format(
                        isMine ? "我发送的图片，共 %lld 张" : "收到的图片，共 %lld 张",
                        Int64(message.chatImages.count)
                    )
                )
            }
        case .voice:
            if let voice = message.voice {
                voiceBubble(voice, isMine: false)
            } else {
                Text("语音暂时不可用")
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.textMuted)
            }
        case .letter:
            letterSegmentsContent(message, isMine: isMine)
        }
    }

    /// 信纸内按段落顺序呈现：文字、整幅图片、长方形语音框交错。
    @ViewBuilder
    private func letterSegmentsContent(_ message: ChatMessage, isMine: Bool) -> some View {
        VStack(alignment: .leading, spacing: Theme.S.md) {
            ForEach(Array(message.letterSegments.enumerated()), id: \.offset) { _, segment in
                if segment.isText, let text = segment.text, !text.isEmpty {
                    Text(text)
                        .font(.system(size: 16.5, design: .serif))
                        .foregroundStyle(Color(hex: 0x453B32))
                        .lineSpacing(10)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if segment.isImage, let imageID = segment.id {
                    ChatImagesBubble(
                        ownerID: session.me?.id ?? 0,
                        peerID: profile.id,
                        images: [ChatImageAttachment(id: imageID)],
                        width: 300,
                        onImageTap: { image in
                            fullScreenImage = ChatFullScreenImage(image: image)
                        }
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.R.button, style: .continuous))
                    .accessibilityLabel("信中的图片，轻点全屏查看")
                } else if segment.isVoice, let voiceID = segment.id {
                    letterVoiceBar(
                        ChatVoiceAttachment(id: voiceID, durationMs: segment.durationMs ?? 0),
                        isMine: isMine
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 长方形语音框：波纹 + 时长，点击播放/暂停。
    private func letterVoiceBar(_ voice: ChatVoiceAttachment, isMine: Bool) -> some View {
        Button {
            Task {
                guard let ownerID = session.me?.id else { return }
                await voicePlayer.toggle(ownerID: ownerID, peerID: profile.id, voice: voice)
            }
        } label: {
            HStack(spacing: Theme.S.md) {
                if voicePlayer.downloadingID == voice.id {
                    ProgressView().tint(Theme.C.accent)
                } else {
                    Image(systemName: voiceIcon(for: voice))
                        .font(.system(size: 15, weight: .semibold))
                }
                Image(systemName: "waveform")
                    .font(.system(size: 20, weight: .medium))
                if voicePlayer.playingID == voice.id {
                    ProgressView(value: voicePlayer.progress)
                        .tint(Theme.C.accent)
                } else {
                    Spacer(minLength: 0)
                }
                Text(voice.durationText)
                    .font(Theme.F.caption)
                    .monospacedDigit()
            }
            .foregroundStyle(Theme.C.text)
            .padding(.vertical, 12)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.C.accentSoft)
            .clipShape(RoundedRectangle(cornerRadius: Theme.R.button, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.R.button, style: .continuous)
                    .stroke(Theme.C.borderSoft, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .disabled(voicePlayer.downloadingID != nil)
        .accessibilityLabel(L10n.format(isMine ? "我发送的语音，时长 %@" : "收到的语音，时长 %@", voice.durationText))
        .accessibilityHint(L10n.string(voicePlayer.playingID == voice.id ? "轻点停止播放" : "轻点播放"))
    }

    /// 历史页底部只留写信入口，不遮挡往来信件；点钢笔才打开写信页。
    private var letterWriteBar: some View {
        VStack(spacing: 0) {
            PostRule()
            Button {
                showLetterComposer = true
            } label: {
                HStack(spacing: Theme.S.md) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.C.accent)
                    Text(L10n.format("给 %@ 写一封信", profile.displayName))
                        .font(Theme.F.body)
                        .foregroundStyle(Theme.C.textMuted)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 18)
                .frame(minHeight: 52)
                .background(Theme.C.surface)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Theme.C.borderSoft, lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, Theme.S.screenH)
            .padding(.vertical, 10)
            .accessibilityLabel(L10n.format("给 %@ 写一封信", profile.displayName))
        }
        .background(Theme.C.bg)
    }

    /// 写信页：一张信纸，段落间可插入图片/语音，像邮箱一样自由排版。
    private var letterComposerSheet: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.S.md) {
                    HStack(spacing: 13) {
                        ProfileAvatar(userID: profile.id, avatarID: profile.avatarId, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.format("寄给 %@", profile.displayName))
                                .font(Theme.F.name)
                                .foregroundStyle(Theme.C.text)
                            Text("图片和语音可以插在段落中间")
                                .font(Theme.F.tiny)
                                .foregroundStyle(Theme.C.textMuted)
                        }
                        Spacer(minLength: 0)
                    }

                    Text(L10n.format("亲爱的 %@：", profile.displayName))
                        .font(.system(.body, design: .serif))
                        .foregroundStyle(Color(hex: 0x453B32))

                    ForEach($letterBlocks) { $block in
                        letterBlockEditor($block)
                    }

                    Text(session.me?.displayName ?? "")
                        .font(.system(.body, design: .serif))
                        .foregroundStyle(Color(hex: 0x453B32))
                        .frame(maxWidth: .infinity, alignment: .trailing)

                    if let error = vm.sendError {
                        Text(L10n.string(error))
                            .font(Theme.F.tiny)
                            .foregroundStyle(Theme.C.danger)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 20)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(hex: 0xF9F3E8))
                .clipShape(RoundedRectangle(cornerRadius: Theme.R.stationery, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.R.stationery, style: .continuous)
                        .stroke(Theme.C.borderSoft, lineWidth: 1)
                )
                .padding(.horizontal, Theme.S.screenH)
                .padding(.vertical, Theme.S.md)
            }
            .background(Theme.C.bg.ignoresSafeArea())
            .navigationTitle("写一封信")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack(spacing: Theme.S.sm) {
                    mediaMenu

                    Button {
                        letterBlockFocused = nil
                        showAssistant = true
                    } label: {
                        composerIcon("sparkles")
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isSending)
                    .accessibilityLabel("帮我想想（AI 助手）")

                    Button {
                        voicePlayer.stop()
                        letterBlockFocused = nil
                        showVoiceRecorder = true
                    } label: {
                        composerIcon("mic")
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isSending || letterVoiceCount >= 4)
                    .accessibilityLabel("插入语音")

                    Spacer(minLength: 0)

                    Button {
                        Task { await sendComposerContent() }
                    } label: {
                        if vm.isSending {
                            ProgressView()
                                .tint(.white)
                                .frame(minWidth: 104, minHeight: 44)
                        } else {
                            Label("寄出这封信", systemImage: "envelope")
                                .font(Theme.F.caption.weight(.semibold))
                                .frame(minHeight: 44)
                                .padding(.horizontal, Theme.S.md)
                        }
                    }
                    .foregroundStyle(.white)
                    .background(canSendLetter ? Theme.C.accentBtn : Color(hex: 0xD58A68), in: Capsule())
                    .buttonStyle(.plain)
                    .disabled(!canSendLetter || vm.isSending)
                    .accessibilityLabel("寄出这封信")
                }
                .padding(.horizontal, Theme.S.screenH)
                .padding(.vertical, 10)
                .background(Theme.C.bg)
                .overlay(alignment: .top) { PostRule() }
            }
            .sheet(isPresented: $showAssistant) {
                AssistantPolishSheet(initialDraft: letterDraftText) { suggestion in
                    applyAssistantSuggestion(suggestion)
                }
            }
            .sheet(isPresented: $showVoiceRecorder) {
                VoiceRecorderSheet { data, durationMs in
                    insertLetterBlock(LetterDraftBlock(
                        voice: PendingVoiceMessage(data: data, durationMs: durationMs)
                    ))
                }
            }
            .fullScreenCover(isPresented: $showCamera) {
                ChatCameraPicker { image in
                    showCamera = false
                    Task { await appendCameraImage(image) }
                } onCancel: {
                    showCamera = false
                }
                .ignoresSafeArea()
            }
    }

    @ViewBuilder
    private func letterBlockEditor(_ block: Binding<LetterDraftBlock>) -> some View {
        if block.wrappedValue.text != nil {
            TextField(
                "慢慢写，不用急着说完…",
                text: Binding(
                    get: { block.wrappedValue.text ?? "" },
                    set: { block.wrappedValue.text = $0 }
                ),
                axis: .vertical
            )
            .font(.system(size: 16.5, design: .serif))
            .foregroundStyle(Color(hex: 0x453B32))
            .lineLimit(1...12)
            .focused($letterBlockFocused, equals: block.wrappedValue.id)
            .onChange(of: letterBlockFocused) { _, focused in
                if focused == block.wrappedValue.id { focusedLetterBlockID = focused }
            }
        } else if let image = block.wrappedValue.image {
            ZStack(alignment: .topTrailing) {
                Image(uiImage: image.image)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity)
                    .frame(height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.R.button, style: .continuous))
                Button {
                    removeLetterBlock(block.wrappedValue.id)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(.white, Theme.C.textMuted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("移除这张图片")
            }
        } else if let voice = block.wrappedValue.voice {
            HStack(spacing: Theme.S.md) {
                Image(systemName: "waveform")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Theme.C.accent)
                Text("语音 \(ChatMessage.durationText(milliseconds: voice.durationMs))")
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.text)
                Spacer(minLength: 0)
                Button {
                    removeLetterBlock(block.wrappedValue.id)
                } label: {
                    Image(systemName: "xmark")
                        .foregroundStyle(Theme.C.textMuted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("移除这段语音")
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 16)
            .background(Theme.C.accentSoft)
            .clipShape(RoundedRectangle(cornerRadius: Theme.R.button, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.R.button, style: .continuous)
                    .stroke(Theme.C.borderSoft, lineWidth: 1)
            )
        }
    }

    private var letterDraftText: String {
        letterBlocks.compactMap(\.text).joined(separator: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var letterImageCount: Int { letterBlocks.filter { $0.image != nil }.count }
    private var letterVoiceCount: Int { letterBlocks.filter { $0.voice != nil }.count }

    private var canSendLetter: Bool {
        let hasContent = letterBlocks.contains {
            $0.image != nil || $0.voice != nil
                || !($0.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return hasContent
            && !preparingImages
            && letterDraftText.count <= ChatVM.maximumLength
            && letterImageCount <= ChatImagePreparer.maximumCount
            && letterVoiceCount <= 4
    }

    /// 在当前段落之后插入媒体，并补一个空文字段继续写。
    private func insertLetterBlock(_ block: LetterDraftBlock) {
        if let focusedLetterBlockID,
           let index = letterBlocks.firstIndex(where: { $0.id == focusedLetterBlockID }) {
            letterBlocks.insert(block, at: index + 1)
            letterBlocks.insert(LetterDraftBlock(text: ""), at: index + 2)
        } else {
            letterBlocks.append(block)
            letterBlocks.append(LetterDraftBlock(text: ""))
        }
    }

    private func removeLetterBlock(_ id: UUID) {
        letterBlocks.removeAll { $0.id == id }
        if letterBlocks.isEmpty { letterBlocks = [LetterDraftBlock(text: "")] }
    }

    private func applyAssistantSuggestion(_ suggestion: String) {
        // AI 只润色文字段，不动图片/语音的位置。
        if let focusedLetterBlockID,
           let index = letterBlocks.firstIndex(where: { $0.id == focusedLetterBlockID && $0.text != nil }) {
            letterBlocks[index].text = suggestion
        } else if let index = letterBlocks.firstIndex(where: { $0.text != nil }) {
            letterBlocks[index].text = suggestion
        } else {
            letterBlocks.insert(LetterDraftBlock(text: suggestion), at: 0)
        }
    }


        // MARK: - 旧气泡呈现（保留停用，勿删；presentation 改回 .bubble 即启用）

    @ViewBuilder
    private func messageRow(_ message: ChatMessage) -> some View {
        let isMine = message.senderId == session.me?.id
        if GentleStatusMessage.isStatusMessage(message.content) {
            EmptyView()
        } else {
            HStack(alignment: .bottom, spacing: Theme.S.sm) {
            if isMine {
                Spacer(minLength: Theme.S.xxl)
            } else {
                ProfileAvatar(userID: profile.id, avatarID: profile.avatarId, size: 28)
                    .padding(.bottom, 18)
            }

            VStack(alignment: isMine ? .trailing : .leading, spacing: Theme.S.xs) {
                if !isMine {
                    Text(profile.displayName)
                        .font(Theme.F.tiny)
                        .foregroundStyle(Theme.C.textMuted)
                }

                HStack(alignment: .center, spacing: Theme.S.xs) {
                    if isMine {
                        deliveryControl(for: message)
                    }

                    messageContent(message, isMine: isMine)
                        .contextMenu {
                            if message.kind == .text || message.kind == .letter {
                                Button("复制", systemImage: "doc.on.doc") {
                                    UIPasteboard.general.string = message.kind == .letter ? message.letterText : message.content
                                }
                            }
                            Button("转发", systemImage: "arrowshape.turn.up.right") {
                                forwardingMessage = message
                            }
                            if !isMine {
                                Button("举报这条消息", systemImage: "flag", role: .destructive) {
                                    messagePendingReport = message
                                }
                            }
                            Button("删除", systemImage: "trash", role: .destructive) {
                                messagePendingDeletion = message
                            }
                        }
                }

                Text(RelativeTime.of(message.date))
                    .font(Theme.F.tiny)
                    .foregroundStyle(Theme.C.textMuted)
            }

            if !isMine {
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: isMine ? .trailing : .leading)
        }
    }

    @ViewBuilder
    private func deliveryControl(for message: ChatMessage) -> some View {
        switch message.deliveryState {
        case .sending:
            ProgressView()
                .controlSize(.small)
                .frame(width: 24, height: 24)
                .accessibilityLabel("正在发送")
        case .failed:
            Button {
                Task { await vm.retry(message) }
            } label: {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.C.danger)
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("消息未发送，轻点重试")
        case nil:
            EmptyView()
        }
    }

    @ViewBuilder
    private func messageContent(_ message: ChatMessage, isMine: Bool) -> some View {
        switch message.kind {
        case .text:
            Text(message.content)
                .font(Theme.F.body)
                .foregroundStyle(isMine ? Theme.C.onAccent : Theme.C.text)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 11)
                .padding(.horizontal, 16)
                .background(isMine ? Theme.C.chatOutgoing : Theme.C.chatIncoming)
                .clipShape(bubbleShape(isMine: isMine))
                .overlay {
                    if !isMine {
                        bubbleShape(isMine: false)
                            .stroke(Theme.C.borderSoft, lineWidth: 1)
                    }
                }
                .shadow(color: isMine ? .clear : Theme.C.shadow, radius: 4, y: 1)
                .accessibilityLabel(L10n.format("%@：%@", isMine ? L10n.string("我") : profile.displayName, message.content))
        case .image:
            if message.chatImages.isEmpty {
                unavailableMediaBubble("图片暂时不可用", isMine: isMine)
            } else {
                ChatImagesBubble(
                    ownerID: session.me?.id ?? 0,
                    peerID: profile.id,
                    images: message.chatImages,
                    width: 220,
                    onImageTap: { image in
                        fullScreenImage = ChatFullScreenImage(image: image)
                    }
                )
                    .id("chat-images-\(message.id)")
                    .overlay {
                        RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous)
                            .stroke(isMine ? Theme.C.accentMuted : Theme.C.borderSoft, lineWidth: 1)
                    }
                    .shadow(color: Theme.C.shadow, radius: 4, y: 1)
                    .accessibilityLabel(
                        L10n.format(
                            isMine ? "我发送的图片，共 %lld 张" : "收到的图片，共 %lld 张",
                            Int64(message.chatImages.count)
                        )
                    )
            }
        case .voice:
            if let voice = message.voice {
                voiceBubble(voice, isMine: isMine)
            } else {
                unavailableMediaBubble("语音暂时不可用", isMine: isMine)
            }
        case .letter:
            // 气泡形态保留停用；慢信在气泡里只显示文字预览。
            Text(message.previewText)
                .font(Theme.F.body)
                .foregroundStyle(isMine ? Theme.C.onAccent : Theme.C.text)
                .padding(.vertical, 11)
                .padding(.horizontal, 16)
                .background(isMine ? Theme.C.chatOutgoing : Theme.C.chatIncoming)
                .clipShape(bubbleShape(isMine: isMine))
        }
    }

    private func unavailableMediaBubble(_ text: String, isMine: Bool) -> some View {
        Text(L10n.string(text))
            .font(Theme.F.caption)
            .foregroundStyle(isMine ? Theme.C.onAccent : Theme.C.textMuted)
            .padding(.vertical, 11)
            .padding(.horizontal, 16)
            .background(isMine ? Theme.C.chatOutgoing : Theme.C.chatIncoming)
            .clipShape(bubbleShape(isMine: isMine))
    }

    private func voiceBubble(_ voice: ChatVoiceAttachment, isMine: Bool) -> some View {
        Button {
            Task {
                guard let ownerID = session.me?.id else { return }
                await voicePlayer.toggle(ownerID: ownerID, peerID: profile.id, voice: voice)
            }
        } label: {
            VStack(spacing: Theme.S.xs) {
                HStack(spacing: Theme.S.md) {
                    if voicePlayer.downloadingID == voice.id {
                        ProgressView()
                            .tint(isMine ? .white : Theme.C.accent)
                    } else {
                        Image(systemName: voiceIcon(for: voice))
                            .font(.system(size: 16, weight: .semibold))
                    }
                    Image(systemName: "waveform")
                        .font(.system(size: 18, weight: .medium))
                    Text(voice.durationText)
                        .font(Theme.F.caption)
                        .monospacedDigit()
                }
                .frame(minWidth: 132, alignment: .leading)

                if voicePlayer.playingID == voice.id {
                    ProgressView(value: voicePlayer.progress)
                        .tint(isMine ? .white : Theme.C.accent)
                }
            }
            .foregroundStyle(isMine ? Theme.C.onAccent : Theme.C.text)
            .padding(.vertical, 11)
            .padding(.horizontal, 16)
            .background(isMine ? Theme.C.chatOutgoing : Theme.C.chatIncoming)
            .clipShape(bubbleShape(isMine: isMine))
            .overlay {
                if !isMine {
                    bubbleShape(isMine: false)
                        .stroke(Theme.C.borderSoft, lineWidth: 1)
                }
            }
        }
        .buttonStyle(.plain)
        // 语音气泡必须独占自己的整块触摸区域，不能让相邻图片预览接到轻点事件。
        .contentShape(bubbleShape(isMine: isMine))
        .zIndex(1)
        .disabled(voicePlayer.downloadingID != nil)
        .accessibilityIdentifier("chat-voice-\(voice.id)")
        .accessibilityLabel(
            L10n.format(isMine ? "我发送的语音，时长 %@" : "收到的语音，时长 %@", voice.durationText)
        )
        .accessibilityHint(L10n.string(voicePlayer.playingID == voice.id ? "轻点停止播放" : "轻点播放"))
    }

    private func voiceIcon(for voice: ChatVoiceAttachment) -> String {
        if voicePlayer.failedID == voice.id { return "arrow.clockwise" }
        return voicePlayer.playingID == voice.id ? "stop.fill" : "play.fill"
    }

    private var composer: some View {
        VStack(spacing: Theme.S.sm) {
            if !pendingImages.isEmpty {
                pendingImagesTray
            }

            if let pendingVoice {
                pendingVoiceRow(pendingVoice)
            }

            if let error = vm.sendError {
                HStack(spacing: Theme.S.sm) {
                    Text(L10n.string(error))
                        .font(Theme.F.tiny)
                        .foregroundStyle(Theme.C.danger)
                    Spacer()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(alignment: .bottom, spacing: Theme.S.sm) {
                mediaMenu

                TextField(L10n.string(pendingImages.isEmpty ? "留一句话…" : "先发送图片…"), text: $draft, axis: .vertical)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.C.text)
                    .lineLimit(1...5)
                    .focused($composerFocused)
                    .padding(.vertical, 11)
                    .padding(.horizontal, 16)
                    .background(Theme.C.fieldSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .stroke(Theme.C.border, lineWidth: 1)
                    )
                    .disabled(!pendingImages.isEmpty || pendingVoice != nil)

                Button {
                    composerFocused = false
                    showAssistant = true
                } label: {
                    composerIcon("sparkles")
                }
                .buttonStyle(.plain)
                .disabled(vm.isSending || !pendingImages.isEmpty || pendingVoice != nil)
                .accessibilityLabel("帮我想想（AI 助手）")

                Button {
                    voicePlayer.stop()
                    composerFocused = false
                    showVoiceRecorder = true
                } label: {
                    composerIcon("mic")
                }
                .buttonStyle(.plain)
                .disabled(vm.isSending || !pendingImages.isEmpty || pendingVoice != nil)
                .accessibilityLabel("录制语音消息")

                Button {
                    Task { await sendComposerContent() }
                } label: {
                    if vm.isSending {
                        ProgressView()
                            .tint(.white)
                            .frame(width: 44, height: 44)
                    } else {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: 44, height: 44)
                    }
                }
                .foregroundStyle(.white)
                .background(canSend ? Theme.C.accentBtn : Color(hex: 0xD58A68))
                .clipShape(Circle())
                .disabled(!canSend || vm.isSending)
                .accessibilityLabel(L10n.string(pendingImages.isEmpty ? "发送慢信" : "发送图片"))
            }
        }
        .padding(.horizontal, Theme.S.screenH)
        .padding(.top, 13)
        .padding(.bottom, Theme.S.sm)
        .background(Theme.C.bg)
        .overlay(alignment: .top) { Divider().overlay(Theme.C.border) }
    }

    private var mediaMenu: some View {
        Menu {
            Button {
                composerFocused = false
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(150))
                    showPhotoLibrary = true
                }
            } label: {
                Label("从相册选择", systemImage: "photo.on.rectangle")
            }
            Button {
                Task { await openCamera() }
            } label: {
                Label("拍照", systemImage: "camera")
            }
            .disabled(!ChatCameraAccess.isAvailable)
        } label: {
            if preparingImages {
                ProgressView()
                    .frame(width: 44, height: 44)
            } else {
                composerIcon("plus")
            }
        }
        .photosPicker(
            isPresented: $showPhotoLibrary,
            selection: $selectedPhotoItems,
            maxSelectionCount: max(1, remainingImageSlots),
            matching: .images
        )
        .disabled(vm.isSending || preparingImages || remainingImageSlots == 0
            || (presentation == .bubble && pendingVoice != nil))
        .accessibilityLabel(presentation == .letter ? "插入图片" : "添加图片")
    }

    private func composerIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(Theme.C.accent)
            .frame(width: 44, height: 44)
            .background(Theme.C.surfaceMuted)
            .clipShape(Circle())
    }

    private var pendingImagesTray: some View {
        VStack(alignment: .leading, spacing: Theme.S.xs) {
            HStack {
                Text("待发送图片 \(pendingImages.count)/\(ChatImagePreparer.maximumCount)")
                    .font(Theme.F.tiny)
                    .foregroundStyle(Theme.C.textMuted)
                Spacer()
                if !vm.isSending {
                    Button("清除") {
                        clearPendingImages()
                    }
                    .font(Theme.F.tiny)
                    .foregroundStyle(Theme.C.textMuted)
                    .frame(minHeight: 44)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.S.sm) {
                    ForEach(pendingImages) { image in
                        ZStack(alignment: .topTrailing) {
                            Image(uiImage: image.image)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 64, height: 64)
                                .clipShape(RoundedRectangle(cornerRadius: Theme.R.button))

                            if !vm.isSending {
                                Button { removePendingImage(image.id) } label: {
                                    Color.clear
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                        .overlay(alignment: .topTrailing) {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.system(size: 18))
                                                .foregroundStyle(.white, Theme.C.textMuted)
                                        }
                                }
                                .accessibilityLabel("移除图片")
                            }
                        }
                        .padding(.top, 4)
                    }
                }
                .padding(.horizontal, 3)
            }
        }
    }

    private func pendingVoiceRow(_ voice: PendingVoiceMessage) -> some View {
        HStack(spacing: Theme.S.sm) {
            Image(systemName: "waveform")
                .foregroundStyle(Theme.C.accent)
            Text("语音 \(ChatMessage.durationText(milliseconds: voice.durationMs))")
                .font(Theme.F.caption)
                .foregroundStyle(Theme.C.text)
            Spacer()
            if !vm.isSending {
                Button {
                    pendingVoice = nil
                } label: {
                    Image(systemName: "xmark")
                        .foregroundStyle(Theme.C.textMuted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("取消语音发送")
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, Theme.S.md)
        .background(Theme.C.accentSoft)
        .clipShape(RoundedRectangle(cornerRadius: Theme.R.button, style: .continuous))
    }

    private func bubbleShape(isMine: Bool) -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: 18,
            bottomLeadingRadius: isMine ? 18 : 4,
            bottomTrailingRadius: isMine ? 4 : 18,
            topTrailingRadius: 18,
            style: .continuous
        )
    }

    private var canSend: Bool {
        let content = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return !preparingImages
            && pendingVoice == nil
            && ((!pendingImages.isEmpty) || (!content.isEmpty && content.count <= ChatVM.maximumLength))
    }

    private var remainingImageSlots: Int {
        let used = presentation == .letter ? letterImageCount : pendingImages.count
        return max(0, ChatImagePreparer.maximumCount - used)
    }

    private func appendPhotoItems(_ items: [PhotosPickerItem]) async {
        let capacity = remainingImageSlots
        guard capacity > 0 else {
            selectedPhotoItems = []
            return
        }

        preparingImages = true
        composerFocused = false
        var prepared: [PendingChatImage] = []
        for item in items.prefix(capacity) {
            if let image = await ChatImagePreparer.prepare(item) { prepared.append(image) }
        }
        if presentation == .letter {
            for image in prepared { insertLetterBlock(LetterDraftBlock(image: image)) }
        } else {
            pendingImages.append(contentsOf: prepared)
        }
        selectedPhotoItems = []
        preparingImages = false

        if prepared.count != min(items.count, capacity) {
            actionError = L10n.string("有图片没能读取，请重新选择")
        }
    }

    private func appendCameraImage(_ image: UIImage) async {
        guard remainingImageSlots > 0 else { return }
        composerFocused = false
        preparingImages = true
        defer { preparingImages = false }
        guard let prepared = await ChatImagePreparer.prepare(image) else {
            actionError = L10n.string("这张照片没能准备好，请重新拍摄")
            return
        }
        if presentation == .letter {
            insertLetterBlock(LetterDraftBlock(image: prepared))
        } else {
            pendingImages.append(prepared)
        }
    }

    private func openCamera() async {
        composerFocused = false
        guard ChatCameraAccess.isAvailable else {
            actionError = L10n.string("这台设备没有可用的相机")
            return
        }
        guard await ChatCameraAccess.request() else {
            actionError = L10n.string("没有相机权限。请到系统设置中允许探真使用相机。")
            return
        }
        showCamera = true
    }

    private func removePendingImage(_ id: UUID) {
        pendingImages.removeAll { $0.id == id }
        if pendingImages.isEmpty { imageDraftIdentity.reset() }
    }

    private func clearPendingImages() {
        pendingImages = []
        selectedPhotoItems = []
        imageDraftIdentity.reset()
    }

    private func sendComposerContent() async {
        if presentation == .letter {
            if await vm.sendLetter(letterBlocks) {
                letterBlocks = [LetterDraftBlock(text: "")]
                focusedLetterBlockID = nil
                letterBlockFocused = nil
                showLetterComposer = false
            }
            return
        }
        if !pendingImages.isEmpty {
            await sendPendingImages()
            return
        }
        if await vm.send(draft) {
            draft = ""
            composerFocused = false
        }
    }

    private var visibleGentleStatus: String? {
        vm.peerGentleStatus.map(GentleStatusMessage.displayText)
    }

    private func selectGentleStatus(_ message: String) {
        Task { await updateGentleStatus(message) }
    }

    private func clearGentleStatus() {
        Task { await updateGentleStatus(nil) }
    }

    private func updateGentleStatus(_ message: String?) async {
        do {
            session.me = try await API.shared.updateGentleStatus(message)
            composerFocused = false
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func sendPendingImages() async {
        guard !pendingImages.isEmpty else { return }
        if await vm.sendImages(pendingImages, clientID: imageDraftIdentity.string) {
            pendingImages = []
            selectedPhotoItems = []
            imageDraftIdentity.reset()
            composerFocused = false
        }
    }

    private func delete(_ message: ChatMessage) async {
        do {
            try await vm.delete(message)
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func report(_ message: ChatMessage) async {
        do {
            try await API.shared.report(message: message, from: profile.id, reason: "用户举报")
            actionError = L10n.string("举报已收到，我们会人工查看。")
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func endCompanion() async {
        do {
            try await API.shared.removeCompanion(userId: profile.id)
            if let ownerID = session.me?.id {
                await ChatLocalStore.shared.removeConversation(ownerID: ownerID, peerID: profile.id)
                await ContentSnapshotStore.shared.removeUser(
                    ownerID: ownerID,
                    userID: profile.id,
                    publicID: profile.publicId
                )
            }
            session.markUserBlocked(profile.id)
            dismiss()
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func block() async {
        do {
            try await API.shared.block(userId: profile.id)
            if let ownerID = session.me?.id {
                await ChatLocalStore.shared.removeConversation(ownerID: ownerID, peerID: profile.id)
            }
            dismiss()
        } catch {
            actionError = error.localizedDescription
        }
    }
}

enum GentleStatusMessage {
    static let marker = "【轻轻说明】"
    static let templates = [
        "我回消息比较慢，不代表不想聊",
        "我更喜欢文字沟通",
        "我难过时，希望先被倾听，不急着得到建议",
        "今天社交能量偏低，可能明天再回",
    ]

    static func isStatusMessage(_ content: String) -> Bool {
        content.hasPrefix(marker)
            || templates.contains(content.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func displayText(_ content: String) -> String {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        return templates.contains(trimmed) ? L10n.string(trimmed) : content
    }

    static func storageText(_ content: String) -> String {
        templates.first(where: { L10n.string($0) == content }) ?? content
    }

    static func latestVisibleMessageID(in messages: [ChatMessage]) -> String? {
        messages.last(where: { !isStatusMessage($0.content) })?.id
    }
}

enum ChatInitialScroll {
    static func target(hasPositioned: Bool, latestVisibleMessageID: String?) -> String? {
        hasPositioned ? nil : latestVisibleMessageID
    }
}

private struct GentleStatusMenuPopover: View {
    let selected: String?
    let onSelect: (String) -> Void
    let onClear: () -> Void
    let onCustom: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Text("我的轻轻说明")
                .font(Theme.F.tiny)
                .foregroundStyle(Theme.C.textMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.S.md)
                .padding(.top, Theme.S.md)

            Text("设置后，所有已同频的人都会看到同一句")
                .font(Theme.F.tiny)
                .foregroundStyle(Theme.C.textMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.S.md)
                .padding(.top, 2)
                .padding(.bottom, Theme.S.sm)

            Button {
                onClear()
                dismiss()
            } label: {
                statusOption("无", isSelected: selected == nil)
            }
            .buttonStyle(.plain)

            ForEach(GentleStatusMessage.templates, id: \.self) { template in
                Button {
                    onSelect(template)
                    dismiss()
                } label: {
                    statusOption(template, isSelected: selected == template)
                }
                .buttonStyle(.plain)
            }

            Divider()

            Button("自定义…", systemImage: "square.and.pencil") {
                onCustom()
                dismiss()
            }
            .buttonStyle(.plain)
            .font(Theme.F.body)
            .foregroundStyle(Theme.C.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.S.md)
            .padding(.vertical, Theme.S.md)
        }
        .frame(width: 320)
    }

    private func statusOption(_ text: String, isSelected: Bool) -> some View {
        HStack(alignment: .top, spacing: Theme.S.sm) {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isSelected ? Theme.C.accent : Theme.C.textMuted)
            Text(L10n.string(text))
                .font(Theme.F.body)
                .foregroundStyle(Theme.C.text)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.S.md)
        .padding(.vertical, Theme.S.md)
    }
}

private struct ChatConnectionGuideSheet: View {
    let me: Me?
    let peer: PublicProfile

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.C.bg.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.S.lg) {
                        Text("这是彼此主动填写的相处偏好，不是规则，也不要求立刻做到。想慢一点、想被怎样回应，都可以先说清楚。")
                            .font(Theme.F.caption)
                            .foregroundStyle(Theme.C.textMuted)
                            .lineSpacing(4)

                        guideCard(
                            title: "我的相处提示",
                            pace: me?.pace,
                            responseStyle: me?.responseStyle,
                            boundaryNote: me?.boundaryNote
                        )

                        guideCard(
                            title: L10n.format("%@ 的相处提示", peer.displayName),
                            pace: peer.pace,
                            responseStyle: peer.responseStyle,
                            boundaryNote: peer.boundaryNote
                        )
                    }
                    .padding(Theme.S.xl)
                }
            }
            .navigationTitle("相处提示")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("知道了") { dismiss() }
                        .orangeToolbarButton()
                }
            }
        }
    }

    private func guideCard(
        title: String,
        pace: String?,
        responseStyle: String?,
        boundaryNote: String?
    ) -> some View {
        VStack(alignment: .leading, spacing: Theme.S.md) {
            Text(L10n.string(title))
                .font(Theme.F.name)
                .foregroundStyle(Theme.C.text)

            if let pace, !pace.isEmpty {
                guideLine("聊天节奏", pace)
            }
            if let responseStyle, !responseStyle.isEmpty {
                guideLine("希望回应", responseStyle)
            }
            if let boundaryNote, !boundaryNote.isEmpty {
                VStack(alignment: .leading, spacing: Theme.S.xs) {
                    Text("边界或提醒")
                        .font(Theme.F.tiny)
                        .foregroundStyle(Theme.C.textMuted)
                    Text(boundaryNote)
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.textSoft)
                        .lineSpacing(4)
                }
            }
            if (pace?.isEmpty ?? true) && (responseStyle?.isEmpty ?? true) && (boundaryNote?.isEmpty ?? true) {
                Text("还没有填写相处提示。")
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.textMuted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func guideLine(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(L10n.string(title))
                .font(Theme.F.tiny)
                .foregroundStyle(Theme.C.textMuted)
            Text(L10n.string(value))
                .font(Theme.F.caption)
                .foregroundStyle(Theme.C.textSoft)
        }
    }
}

private struct ChatBoundaryMessageSheet: View {
    let onSend: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var message = L10n.string("我回消息比较慢，不代表不想聊")

    private var trimmedMessage: String {
        message.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.C.bg.ignoresSafeArea()

                VStack(alignment: .leading, spacing: Theme.S.lg) {
                    Text("把现在的状态轻轻说出来。所有已同频的人都会看到同一句，它不会作为消息发送。")
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.textMuted)
                        .lineSpacing(4)

                    VStack(alignment: .leading, spacing: Theme.S.sm) {
                        Text("选择一句，或改成自己的话")
                            .font(Theme.F.name)
                            .foregroundStyle(Theme.C.text)
                        ForEach(GentleStatusMessage.templates, id: \.self) { template in
                            Button {
                                message = GentleStatusMessage.displayText(template)
                            } label: {
                                HStack(alignment: .top, spacing: Theme.S.sm) {
                                    Image(systemName: message == GentleStatusMessage.displayText(template) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(message == GentleStatusMessage.displayText(template) ? Theme.C.accent : Theme.C.textMuted)
                                    Text(GentleStatusMessage.displayText(template))
                                        .font(Theme.F.caption)
                                        .foregroundStyle(Theme.C.textSoft)
                                        .multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                }
                                .padding(Theme.S.md)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(message == GentleStatusMessage.displayText(template) ? Theme.C.accentSoft : Theme.C.surface)
                                .clipShape(RoundedRectangle(cornerRadius: Theme.R.button, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    TextEditor(text: $message)
                        .font(Theme.F.body)
                        .foregroundStyle(Theme.C.text)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 110)
                        .padding(Theme.S.sm)
                        .background(Theme.C.surface)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.R.button, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: Theme.R.button, style: .continuous)
                                .stroke(Theme.C.border, lineWidth: 1)
                        }
                        .onChange(of: message) { _, value in
                            if value.count > 120 { message = String(value.prefix(120)) }
                        }

                    Spacer()
                }
                .padding(Theme.S.xl)
            }
            .navigationTitle("轻轻说明")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(Theme.C.textMuted)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        onSend(GentleStatusMessage.storageText(trimmedMessage))
                        dismiss()
                    }
                    .orangeToolbarButton()
                    .disabled(trimmedMessage.isEmpty)
                }
            }
        }
    }
}

private struct ForwardMessageSheet: View {
    let sourceUserID: Int
    let message: ChatMessage

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var session: Session
    @State private var companions: [PublicProfile] = []
    @State private var loading = true
    @State private var forwardingToID: Int?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView()
                } else if companions.isEmpty {
                    Text("还没有可以转发的同频联系人")
                        .font(Theme.F.body)
                        .foregroundStyle(Theme.C.textMuted)
                        .padding(Theme.S.xxl)
                } else {
                    List(companions) { profile in
                        Button {
                            Task { await forward(to: profile) }
                        } label: {
                            HStack(spacing: Theme.S.md) {
                                ProfileAvatar(userID: profile.id, avatarID: profile.avatarId, size: 42)
                                Text(profile.displayName)
                                    .font(Theme.F.body)
                                    .foregroundStyle(Theme.C.text)
                                Spacer()
                                if forwardingToID == profile.id {
                                    ProgressView()
                                }
                            }
                            .padding(.vertical, Theme.S.xs)
                        }
                        .buttonStyle(.plain)
                        .disabled(forwardingToID != nil)
                        .listRowBackground(Theme.C.surface)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.C.bg)
            .navigationTitle("转发给")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(forwardingToID != nil)
                }
            }
        }
        .task { await loadCompanions() }
        .alert("转发未完成", isPresented: Binding(
            get: { error != nil },
            set: { if !$0 { error = nil } }
        )) {
            Button("好", role: .cancel) { error = nil }
        } message: {
            Text(L10n.string(error ?? ""))
        }
    }

    private func loadCompanions() async {
        defer { loading = false }
        do {
            companions = try await API.shared.companions().companions
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func forward(to profile: PublicProfile) async {
        guard let ownerID = session.me?.id else { return }
        forwardingToID = profile.id
        defer { forwardingToID = nil }
        do {
            let sent: ChatMessage
            var localMedia: [String: Data] = [:]
            switch message.kind {
            case .text:
                sent = try await API.shared.sendMessage(
                    to: profile.id,
                    content: message.content,
                    clientID: UUID().uuidString
                )
            case .image:
                let sourceData = try await message.chatImages.asyncMap { image in
                    try await ChatLocalStore.shared.mediaData(
                        ownerID: ownerID,
                        peerID: sourceUserID,
                        attachmentID: image.id
                    )
                }
                var uploadIDs: [String] = []
                for data in sourceData {
                    uploadIDs.append(try await API.shared.uploadMessageMedia(
                        to: profile.id,
                        kind: .image,
                        data: data,
                        onProgress: { _ in }
                    ))
                }
                sent = try await API.shared.sendImageMessage(
                    to: profile.id,
                    imageIDs: uploadIDs,
                    clientID: UUID().uuidString
                )
                guard sent.chatImages.count == sourceData.count else { throw APIError.decoding }
                localMedia = Dictionary(uniqueKeysWithValues: zip(sent.chatImages, sourceData).map {
                    ($0.0.id, $0.1)
                })
            case .voice:
                guard let sourceVoice = message.voice else { throw APIError.decoding }
                let data = try await ChatLocalStore.shared.mediaData(
                    ownerID: ownerID,
                    peerID: sourceUserID,
                    attachmentID: sourceVoice.id
                )
                let uploadID = try await API.shared.uploadMessageMedia(
                    to: profile.id,
                    kind: .voice,
                    data: data,
                    durationMs: sourceVoice.durationMs,
                    onProgress: { _ in }
                )
                sent = try await API.shared.sendVoiceMessage(
                    to: profile.id,
                    voiceID: uploadID,
                    clientID: UUID().uuidString
                )
                guard let sentVoice = sent.voice else { throw APIError.decoding }
                localMedia[sentVoice.id] = data
            case .letter:
                var uploadSegments: [ChatLetterSegment] = []
                var sourceMedia: [Data] = []
                for segment in message.letterSegments {
                    if segment.isText, let text = segment.text {
                        uploadSegments.append(ChatLetterSegment(type: "text", text: text))
                    } else if segment.isImage, let imageID = segment.id {
                        let data = try await ChatLocalStore.shared.mediaData(
                            ownerID: ownerID, peerID: sourceUserID, attachmentID: imageID
                        )
                        let uploadID = try await API.shared.uploadMessageMedia(
                            to: profile.id, kind: .image, data: data, onProgress: { _ in }
                        )
                        uploadSegments.append(ChatLetterSegment(type: "image", id: uploadID))
                        sourceMedia.append(data)
                    } else if segment.isVoice, let voiceID = segment.id {
                        let data = try await ChatLocalStore.shared.mediaData(
                            ownerID: ownerID, peerID: sourceUserID, attachmentID: voiceID
                        )
                        let uploadID = try await API.shared.uploadMessageMedia(
                            to: profile.id, kind: .voice, data: data,
                            durationMs: segment.durationMs, onProgress: { _ in }
                        )
                        uploadSegments.append(ChatLetterSegment(
                            type: "voice", id: uploadID, durationMs: segment.durationMs
                        ))
                        sourceMedia.append(data)
                    }
                }
                sent = try await API.shared.sendLetterMessage(
                    to: profile.id, segments: uploadSegments, clientID: UUID().uuidString
                )
                let sentMediaIDs = sent.letterSegments.compactMap { segment -> String? in
                    (segment.isImage || segment.isVoice) ? segment.id : nil
                }
                guard sentMediaIDs.count == sourceMedia.count else { throw APIError.decoding }
                localMedia = Dictionary(uniqueKeysWithValues: zip(sentMediaIDs, sourceMedia).map {
                    ($0.0, $0.1)
                })
            }
            try await ChatLocalStore.shared.save(
                sent,
                ownerID: ownerID,
                peerID: profile.id,
                media: localMedia
            )
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private extension Array {
    func asyncMap<T>(_ transform: (Element) async throws -> T) async rethrows -> [T] {
        var result: [T] = []
        result.reserveCapacity(count)
        for element in self {
            result.append(try await transform(element))
        }
        return result
    }
}

/// 写信草稿的一段：文字 / 图片 / 语音三选一，数组顺序即信中顺序。
struct LetterDraftBlock: Identifiable {
    let id = UUID()
    var text: String?
    var image: PendingChatImage?
    var voice: PendingVoiceMessage?

    init(text: String) { self.text = text }
    init(image: PendingChatImage) { self.image = image }
    init(voice: PendingVoiceMessage) { self.voice = voice }
}

struct PendingVoiceMessage: Identifiable {
    let id = UUID()
    let data: Data
    let durationMs: Int
}

private struct ChatFullScreenImage: Identifiable {
    let id = UUID()
    let image: UIImage
}

struct MediaDraftIdentity: Equatable {
    private(set) var value: UUID

    init(value: UUID = UUID()) {
        self.value = value
    }

    var string: String { value.uuidString }

    mutating func reset() {
        value = UUID()
    }
}

@MainActor
final class ChatVM: ObservableObject {
    static let maximumLength = 500

    let profile: PublicProfile
    @Published private(set) var messages: [ChatMessage] = []
    @Published private(set) var peerGentleStatus: String?
    @Published private(set) var isLoading = false
    @Published private(set) var isSending = false
    @Published private(set) var error: String?
    @Published private(set) var sendError: String?
    @Published private(set) var hasLoadedLocal = false
    private var deliveringMessageIDs: Set<String> = []
    private var isRefreshing = false
    private var loadGeneration = 0
    private var ownerID: Int?

    init(profile: PublicProfile) {
        self.profile = profile
    }

    func load(ownerID: Int) async {
        guard ownerID > 0, let expectedToken = TokenStore.token else { return }
        loadGeneration += 1
        let generation = loadGeneration
        defer {
            if generation == loadGeneration, self.ownerID == ownerID {
                isLoading = false
            }
        }

        if self.ownerID != ownerID {
            messages = []
            hasLoadedLocal = false
        }
        self.ownerID = ownerID
        isLoading = true
        try? await ChatLocalStore.shared.saveProfile(profile, ownerID: ownerID)
        error = nil

        var localError: String?
        do {
            messages = try await ChatLocalStore.shared.markInterruptedMessagesFailed(
                ownerID: ownerID,
                peerID: profile.id
            )
            hasLoadedLocal = true
        } catch {
            localError = error.localizedDescription
        }
        guard isCurrentLoad(generation, ownerID: ownerID, expectedToken: expectedToken) else { return }

        if let state = try? await API.shared.gentleStatus(for: profile.id),
           isCurrentLoad(generation, ownerID: ownerID, expectedToken: expectedToken) {
            peerGentleStatus = state.gentleStatus
        }

        do {
            try await ChatInbox.shared.sync(
                ownerID: ownerID,
                peerID: profile.id,
                expectedToken: expectedToken
            )
        } catch is CancellationError {
            return
        } catch {
            // 本地会话已经可用；后台同步失败保持当前内容，稍后轻量刷新会重试。
        }
        do {
            let refreshed = try await ChatLocalStore.shared.messages(ownerID: ownerID, peerID: profile.id)
            guard isCurrentLoad(generation, ownerID: ownerID, expectedToken: expectedToken) else { return }
            messages = refreshed
            hasLoadedLocal = true
            // 本机确实没有历史消息时直接展示空会话；网络刷新失败不覆盖本地状态。
            self.error = localError
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func isCurrentLoad(_ generation: Int, ownerID: Int, expectedToken: String) -> Bool {
        generation == loadGeneration
            && self.ownerID == ownerID
            && TokenStore.token == expectedToken
            && !Task.isCancelled
    }

    /// 只在聊天页位于前台时调用；网络波动时保持现有对话，不显示催促式错误。
    func refresh(ownerID: Int) async {
        guard let expectedToken = TokenStore.token else { return }
        self.ownerID = ownerID
        guard !isLoading, !isSending, !isRefreshing else { return }
        let generation = loadGeneration
        isRefreshing = true
        defer { isRefreshing = false }

        if let state = try? await API.shared.gentleStatus(for: profile.id),
           isCurrentLoad(generation, ownerID: ownerID, expectedToken: expectedToken) {
            peerGentleStatus = state.gentleStatus
        }

        try? await ChatInbox.shared.sync(
            ownerID: ownerID,
            peerID: profile.id,
            expectedToken: expectedToken
        )
        guard isCurrentLoad(generation, ownerID: ownerID, expectedToken: expectedToken), !isSending,
              let refreshed = try? await ChatLocalStore.shared.messages(
                ownerID: ownerID,
                peerID: profile.id
              )
        else { return }
        messages = refreshed
    }

    func send(_ raw: String) async -> Bool {
        guard let ownerID else { return false }
        let content = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else {
            sendError = L10n.string("写点什么再发送吧")
            return false
        }
        guard content.count <= Self.maximumLength else {
            sendError = L10n.format("一封慢信最多 %lld 字", Int64(Self.maximumLength))
            return false
        }

        let queued = ChatMessage(
            id: UUID().uuidString.lowercased(),
            senderId: ownerID,
            recipientId: profile.id,
            content: content,
            createdAt: Date().timeIntervalSince1970 * 1_000,
            kindRaw: ChatMessageKind.text.rawValue,
            images: [],
            voice: nil,
            deliveryStateRaw: ChatDeliveryState.sending.rawValue
        )
        return await queue(queued)
    }

    func sendImages(_ images: [PendingChatImage], clientID: String) async -> Bool {
        guard let ownerID,
              (1...ChatImagePreparer.maximumCount).contains(images.count)
        else { return false }
        let attachments = images.map { ChatImageAttachment(id: $0.id.uuidString.lowercased()) }
        let queued = ChatMessage(
            id: clientID.lowercased(),
            senderId: ownerID,
            recipientId: profile.id,
            content: "[图片]",
            createdAt: Date().timeIntervalSince1970 * 1_000,
            kindRaw: ChatMessageKind.image.rawValue,
            images: attachments,
            voice: nil,
            deliveryStateRaw: ChatDeliveryState.sending.rawValue
        )
        return await queue(
            queued,
            media: Dictionary(uniqueKeysWithValues: zip(attachments, images).map { ($0.0.id, $0.1.data) })
        )
    }

    func sendVoice(_ voice: PendingVoiceMessage) async -> Bool {
        guard let ownerID else { return false }
        let attachment = ChatVoiceAttachment(id: voice.id.uuidString.lowercased(), durationMs: voice.durationMs)
        let queued = ChatMessage(
            id: voice.id.uuidString.lowercased(),
            senderId: ownerID,
            recipientId: profile.id,
            content: "[语音]",
            createdAt: Date().timeIntervalSince1970 * 1_000,
            kindRaw: ChatMessageKind.voice.rawValue,
            images: [],
            voice: attachment,
            deliveryStateRaw: ChatDeliveryState.sending.rawValue
        )
        return await queue(queued, media: [attachment.id: voice.data])
    }

    /// 邮件式慢信：段落顺序保留，媒体以本地 id 占位，投递时换成 upload id。
    func sendLetter(_ blocks: [LetterDraftBlock]) async -> Bool {
        guard let ownerID else { return false }
        var segments: [ChatLetterSegment] = []
        var media: [String: Data] = [:]
        var images: [ChatImageAttachment] = []
        var firstVoice: ChatVoiceAttachment?
        var textCount = 0
        for block in blocks {
            if let raw = block.text {
                let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                textCount += text.count
                segments.append(ChatLetterSegment(type: "text", text: text))
            } else if let image = block.image {
                let localID = image.id.uuidString.lowercased()
                segments.append(ChatLetterSegment(type: "image", id: localID))
                images.append(ChatImageAttachment(id: localID))
                media[localID] = image.data
            } else if let voice = block.voice {
                let localID = voice.id.uuidString.lowercased()
                segments.append(ChatLetterSegment(
                    type: "voice", id: localID, durationMs: voice.durationMs
                ))
                if firstVoice == nil {
                    firstVoice = ChatVoiceAttachment(id: localID, durationMs: voice.durationMs)
                }
                media[localID] = voice.data
            }
        }
        guard !segments.isEmpty else {
            sendError = L10n.string("写点什么再寄出吧")
            return false
        }
        guard textCount <= Self.maximumLength else {
            sendError = L10n.format("一封慢信最多 %lld 字", Int64(Self.maximumLength))
            return false
        }
        let preview = segments.first(where: \.isText)?.text ?? L10n.string("[慢信]")
        let queued = ChatMessage(
            id: UUID().uuidString.lowercased(),
            senderId: ownerID,
            recipientId: profile.id,
            content: preview,
            createdAt: Date().timeIntervalSince1970 * 1_000,
            kindRaw: ChatMessageKind.letter.rawValue,
            images: images,
            voice: firstVoice,
            deliveryStateRaw: ChatDeliveryState.sending.rawValue,
            segments: segments
        )
        return await queue(queued, media: media)
    }

    func retry(_ message: ChatMessage) async {
        await deliver(message.id)
    }

    func delete(_ message: ChatMessage) async throws {
        guard let ownerID else { return }
        try await ChatLocalStore.shared.delete(message, ownerID: ownerID, peerID: profile.id)
        messages.removeAll { $0.id == message.id }
    }

    private func append(_ message: ChatMessage) {
        if let index = messages.firstIndex(where: { $0.id == message.id }) {
            messages[index] = message
        } else {
            messages.append(message)
        }
        messages.sort { $0.createdAt < $1.createdAt }
    }

    private func queue(_ message: ChatMessage, media: [String: Data] = [:]) async -> Bool {
        guard let ownerID else { return false }
        do {
            try await ChatLocalStore.shared.save(
                message,
                ownerID: ownerID,
                peerID: profile.id,
                media: media
            )
            append(message)
            sendError = nil
            Task { [weak self] in await self?.deliver(message.id) }
            return true
        } catch {
            sendError = error.localizedDescription
            return false
        }
    }

    private func deliver(_ messageID: String) async {
        guard let ownerID,
              !deliveringMessageIDs.contains(messageID),
              let original = messages.first(where: { $0.id == messageID }),
              original.isPendingDelivery
        else { return }

        deliveringMessageIDs.insert(messageID)
        defer { deliveringMessageIDs.remove(messageID) }

        var message = original.updatingDelivery(.sending, uploadIDs: original.uploadIDs)
        do {
            try await ChatLocalStore.shared.save(message, ownerID: ownerID, peerID: profile.id)
            append(message)

            let sent: ChatMessage
            var localMedia: [String: Data] = [:]
            switch message.kind {
            case .text:
                sent = try await API.shared.sendMessage(
                    to: profile.id,
                    content: message.content,
                    clientID: message.id
                )
            case .image:
                var sourceData: [Data] = []
                for image in message.chatImages {
                    sourceData.append(try await ChatLocalStore.shared.mediaData(
                        ownerID: ownerID,
                        peerID: profile.id,
                        attachmentID: image.id
                    ))
                }
                var uploadIDs = message.uploadIDs ?? []
                if uploadIDs.count != sourceData.count {
                    uploadIDs = []
                    for data in sourceData {
                        uploadIDs.append(try await API.shared.uploadMessageMedia(
                            to: profile.id,
                            kind: .image,
                            data: data,
                            onProgress: { _ in }
                        ))
                    }
                    message = message.updatingDelivery(.sending, uploadIDs: uploadIDs)
                    try await ChatLocalStore.shared.save(message, ownerID: ownerID, peerID: profile.id)
                    append(message)
                }
                sent = try await API.shared.sendImageMessage(
                    to: profile.id,
                    imageIDs: uploadIDs,
                    clientID: message.id
                )
                guard sent.chatImages.count == sourceData.count else { throw APIError.decoding }
                localMedia = Dictionary(uniqueKeysWithValues: zip(sent.chatImages, sourceData).map { ($0.0.id, $0.1) })
            case .voice:
                guard let voice = message.voice else { throw APIError.decoding }
                let data = try await ChatLocalStore.shared.mediaData(
                    ownerID: ownerID,
                    peerID: profile.id,
                    attachmentID: voice.id
                )
                var uploadIDs = message.uploadIDs ?? []
                if uploadIDs.count != 1 {
                    uploadIDs = [try await API.shared.uploadMessageMedia(
                        to: profile.id,
                        kind: .voice,
                        data: data,
                        durationMs: voice.durationMs,
                        onProgress: { _ in }
                    )]
                    message = message.updatingDelivery(.sending, uploadIDs: uploadIDs)
                    try await ChatLocalStore.shared.save(message, ownerID: ownerID, peerID: profile.id)
                    append(message)
                }
                sent = try await API.shared.sendVoiceMessage(
                    to: profile.id,
                    voiceID: uploadIDs[0],
                    clientID: message.id
                )
                guard let sentVoice = sent.voice else { throw APIError.decoding }
                localMedia = [sentVoice.id: data]
            case .letter:
                let mediaSegments = message.letterSegments.filter { $0.isImage || $0.isVoice }
                var sourceData: [Data] = []
                for segment in mediaSegments {
                    guard let localID = segment.id else { throw APIError.decoding }
                    sourceData.append(try await ChatLocalStore.shared.mediaData(
                        ownerID: ownerID, peerID: profile.id, attachmentID: localID
                    ))
                }
                var uploadIDs = message.uploadIDs ?? []
                if uploadIDs.count != mediaSegments.count {
                    uploadIDs = []
                    for (segment, data) in zip(mediaSegments, sourceData) {
                        uploadIDs.append(try await API.shared.uploadMessageMedia(
                            to: profile.id,
                            kind: segment.isVoice ? .voice : .image,
                            data: data,
                            durationMs: segment.isVoice ? segment.durationMs : nil,
                            onProgress: { _ in }
                        ))
                    }
                    message = message.updatingDelivery(.sending, uploadIDs: uploadIDs)
                    try await ChatLocalStore.shared.save(message, ownerID: ownerID, peerID: profile.id)
                    append(message)
                }
                var uploadIndex = 0
                let uploadSegments = message.letterSegments.map { segment -> ChatLetterSegment in
                    guard segment.isImage || segment.isVoice else { return segment }
                    defer { uploadIndex += 1 }
                    return ChatLetterSegment(
                        type: segment.type,
                        id: uploadIDs[uploadIndex],
                        durationMs: segment.durationMs
                    )
                }
                sent = try await API.shared.sendLetterMessage(
                    to: profile.id, segments: uploadSegments, clientID: message.id
                )
                let sentMediaIDs = sent.letterSegments.compactMap { segment -> String? in
                    (segment.isImage || segment.isVoice) ? segment.id : nil
                }
                guard sentMediaIDs.count == sourceData.count else { throw APIError.decoding }
                localMedia = Dictionary(uniqueKeysWithValues: zip(sentMediaIDs, sourceData).map {
                    ($0.0, $0.1)
                })
            }

            try await ChatLocalStore.shared.save(
                sent,
                ownerID: ownerID,
                peerID: profile.id,
                media: localMedia
            )
            append(sent)
        } catch {
            let failed = message.updatingDelivery(
                .failed,
                uploadIDs: (error as? APIError)?.invalidatesMessageMediaDraft == true ? nil : message.uploadIDs
            )
            try? await ChatLocalStore.shared.save(failed, ownerID: ownerID, peerID: profile.id)
            append(failed)
        }
    }
}
