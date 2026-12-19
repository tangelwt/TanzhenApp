import PhotosUI
import SwiftUI
import UIKit

/// 同频后的信息：微信/WhatsApp 式气泡聊天流，历史按时间往下、
/// 最新在最下面，底部常驻输入框，短句/图片/语音直接发。
/// 阅后即焚走信纸入口（输入框加号里），信纸 compose 的
/// 拼音落字、防连点、多图整批插入、点信纸才出工具栏等保护不变。
/// 旧的邮件式信件在聊天流里按内容段落呈现；阅后即焚仍是密封卡，
/// 点开焚毁、不可复制/转发/分享。
/// 不显示在线、已读回执或回复倒计时：对话可以停在这里，等想好再回。
/// 未读只记在本机（红点/角标），绝不向对方显示。
struct ChatView: View {
    let profile: PublicProfile
    /// true = 进来直达聊天输入框并聚焦（同频信封/选人/给探真提意见），
    /// false = 先看历史。焚毁信信纸只有一个 letterComposerSheet，
    /// 从输入框加号里打开，不存在第二套写信实现。
    var directComposer = false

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
    /// 语音入队进行中（含录完自动发的那一次）：发送位转圈看它，
    /// 入队失败后它落下、发送键变回可点的重试，不假转圈。
    @State private var isSendingPendingVoice = false
    @State private var preparingImages = false
    /// 选图/拍照那一刻定死的图片去向：处理完成时用户可能已退出信纸，
    /// 去向不许跟着当前界面变，焚毁信图片绝不串进普通输入框。
    @State private var capturedImageDestination: ImageInsertDestination?
    @State private var showPhotoLibrary = false
    @State private var showCamera = false
    @State private var showVoiceRecorder = false
    @State private var showEndConfirm = false
    @State private var showBlockConfirm = false
    @State private var showAssistant = false
    @State private var showLetterComposer = false
    /// 入场先安静展示整幅信纸、底部只有寄出；点信纸/文字段开始写
    /// 才出现加号/语音/火焰。由点击与编辑器 begin editing
    /// 直接置 true，不靠 onChange 间接触发（旧链路断过、工具栏消失）。
    @State private var letterToolbarRevealed = false
    @State private var letterBlocks: [LetterDraftBlock] = [LetterDraftBlock(text: "")]
    /// 自动草稿：恢复尝试完成前绝不保存，避免初始空信纸覆盖已存草稿。
    @State private var letterDraftRestored = false
    @State private var letterDraftSaveTask: Task<Void, Never>?
    /// 寄出/不再同频/拉黑后禁止再存，防止退出时的 flush 把已清草稿写回。
    @State private var letterDraftSuppressed = false
    /// 入口预填文案（如提意见引导语）；有已存草稿时以草稿为准。
    private let initialDraftText: String
    /// 信纸只写阅后即焚的信：火焰锁定亮着，不可关成普通长信。
    /// 已有普通长信草稿恢复时一并转焚毁，内容不丢、绝不误发普通信。
    @State private var letterBurnAfterRead = true
    /// 这封草稿是否已经过 AI 助手（旧普通草稿转焚毁时小字如实说明）。
    @State private var letterAssistantUsed = false
    /// 正在打开阅读的阅后即焚信；正文只存内存，合上即焚毁并清空，见 burnLetterReader。
    @State private var readingBurnMessage: ChatMessage?
    /// 阅读中焚毁信的段媒体（图片/语音数据），同样只存内存、不落盘。
    @State private var readingBurnMedia: [String: Data] = [:]
    @State private var openingBurnMessageID: String?
    @State private var readerFullScreenImage: ChatFullScreenImage?
    @State private var burnProgress: Double = 0
    @State private var isBurningLetter = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var focusedLetterBlockID: UUID?
    @State private var showConnectionGuide = false
    @State private var showPeerProfile = false
    @State private var showBoundaryMessagePicker = false
    @State private var showBoundaryMessageComposer = false
    /// 滚动到底令牌：发完、从信纸返回、键盘弹起时递增，
    /// 列表据此滚到最新消息。进来/新消息到由 onAppear 与
    /// 最新消息 id 变化驱动，四种情况都落在最下面。
    @State private var scrollToBottomToken = 0
    @State private var forwardingMessage: ChatMessage?
    @State private var messagePendingDeletion: ChatMessage?
    @State private var messagePendingReport: ChatMessage?
    @State private var fullScreenImage: ChatFullScreenImage?
    @State private var pendingImageForward: ChatMessage?
    @State private var savedPhotoRevision = 0
    @State private var actionError: String?
    @FocusState private var composerFocused: Bool
    /// 慢信焦点只走显式令牌请求，绝不让 SwiftUI 状态更新决定收键盘：
    /// 编辑器是 UIViewRepresentable，此前用 @FocusState、后用普通
    /// @State 布尔式 isFocused 在 updateUIView 里 resign，任何一次
    /// body 更新（拼音首字母、onAppear 重置、后台刷新）只要状态
    /// 对不上就把键盘收下去。现改为：requestLetterFocus /
    /// resignLetterKeyboard 递增令牌，编辑器只在令牌变化时
    /// become/resign；打字触发的普通更新一律不动 first responder。
    @State private var letterFocusTargetID: UUID?
    @State private var letterFocusToken = 0
    @State private var letterResignToken = 0
    /// 寄出前强制落字令牌：只发给正在组字的那一段编辑器，
    /// 它结束组字、同步最终文本后回调，寄出方才继续，不靠定时猜。
    @State private var letterCommitToken = 0
    /// 正在组字的段 id（只在开始/结束组字时变化，不随每个字母变）：
    /// 让寄出按钮不因未同步误判为空信禁用，也让落字请求只指向该段。
    @State private var letterComposingBlockID: UUID?
    /// 落字回调的等待者与其令牌：回调与超时兜底谁先到谁恢复，
    /// 迟到回调因令牌对不上被忽略，不会把已寄出文字写回新信纸。
    @State private var letterCommitWaiter: CheckedContinuation<Void, Never>?
    @State private var letterCommitWaiterToken: Int?
    /// 寄出全程（含落字等待）的防重入标志：连点只寄一份，
    /// 成功/失败后在 defer 中释放。按钮转圈与禁用都看它。
    @State private var isSendingComposer = false
    /// 聊天页是否真正出现在眼前（onAppear/onDisappear）。
    /// 切页签/被推入的页面盖住时为 false，后台同步不许标已读。
    @State private var chatAppeared = false
    /// 这个聊天页打开时绑定的账号：中途换账号直接退出本页，
    /// 旧账号的草稿/待发图片绝不以新账号身份发出。
    @State private var chatOwnerID: Int?
    /// 当前是否正在编辑（键盘弹起），由编辑器 begin/end editing 回报，
    /// 只用于删媒体后决定是否恢复焦点，不参与收键盘。
    @State private var isLetterEditing = false

    init(profile: PublicProfile, directComposer: Bool = false, initialDraft: String = "") {
        self.profile = profile
        self.directComposer = directComposer
        self.initialDraftText = initialDraft
        if !initialDraft.isEmpty {
            _draft = State(initialValue: initialDraft)
        }
        _vm = StateObject(wrappedValue: ChatVM(profile: profile))
    }

    /// 信纸只有一个、一种呈现方式：从聊天输入框加号里内嵌打开，
    /// 避免相册/相机等呈现逻辑因宿主不同而失效。
    private var composerVisible: Bool {
        showLetterComposer
    }

    /// 聊天流是否正被自己打开的信纸/sheet/全屏页/弹窗盖住。
    /// sheet 盖住时 SwiftUI 不发 onDisappear，必须逐项算；
    /// 切页签与导航推入则靠 chatAppeared。
    private var chatIsCovered: Bool {
        composerVisible
            || fullScreenImage != nil
            || readerFullScreenImage != nil
            || readingBurnMessage != nil
            || forwardingMessage != nil
            || showPhotoLibrary
            || showCamera
            || showVoiceRecorder
            || showAssistant
            || showConnectionGuide
            || showPeerProfile
            || showBoundaryMessagePicker
            || showBoundaryMessageComposer
            || showEndConfirm
            || showBlockConfirm
            || messagePendingDeletion != nil
            || messagePendingReport != nil
            || actionError != nil
    }

    /// 只有真正看得见聊天流时才标已读，见 ChatReadVisibility。
    private var chatIsVisible: Bool {
        ChatReadVisibility.shouldMarkRead(
            appeared: chatAppeared,
            sceneActive: scenePhase == .active,
            covered: chatIsCovered
        )
    }

    var body: some View {
        chatDialogs
        .onChange(of: selectedPhotoItems) { _, items in
            guard !items.isEmpty else { return }
            Task { await appendPhotoItems(items) }
        }
        // 自动草稿：内容一变就防抖存本地，无提示无入口；删光即清。
        .onChange(of: letterDraftSignature) { _, _ in
            scheduleLetterDraftSave()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { flushLetterDraftSave() }
        }
        .onChange(of: showLetterComposer) { _, visible in
            // 寄出后在同一页再写下一封：解除寄出时的保存抑制，
            // 并回到安静入场（只有寄出，点信纸才出工具栏）。
            if visible {
                letterDraftSuppressed = false
                letterToolbarRevealed = false
            } else {
                // 从信纸 compose 返回聊天流：必须落在最下面最新消息，
                // 不能回到列表上面还要往下滑找最新回复。
                scrollToBottomToken += 1
            }
        }
        .onChange(of: composerFocused) { _, focused in
            // 键盘弹起会压缩列表高度：等键盘动画后补滚到底，
            // 最新消息不被输入框/键盘挡住。
            guard focused else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                scrollToBottomToken += 1
            }
        }
        .onChange(of: vm.messages) { _, messages in
            if chatIsVisible {
                // 正在看这个会话：本机未读清零（只记本机，不回执对方）。
                AppBadgeCenter.shared.markRead(peerID: profile.id, messages: messages)
            } else {
                // 看不见时后台同步到的新消息保留未读：只重算红点，
                // 水位不动，回到可见才标已读。
                Task { await AppBadgeCenter.shared.refreshUnread() }
            }
        }
        .onChange(of: chatIsVisible) { _, visible in
            // 回到可见（切回页签/盖住的页面关闭/回到前台）才标已读。
            if visible {
                AppBadgeCenter.shared.markRead(peerID: profile.id, messages: vm.messages)
            }
        }
        .onAppear { chatAppeared = true }
        .onDisappear { chatAppeared = false }
        .onChange(of: session.me?.id) { _, ownerID in
            if let chatOwnerID, ownerID != chatOwnerID {
                // 换账号/退出：本页草稿与待发内容属于旧账号，直接退出，
                // 不让它在新账号下继续编辑或发出。已入队的投递由
                // ChatDeliveryBinding 取消并在原账号标记失败。
                dismiss()
                return
            }
            if chatOwnerID == nil { chatOwnerID = ownerID }
            // 账号信息晚到时补一次草稿恢复，恢复前不保存。
            if let ownerID { restoreLetterDraft(ownerID: ownerID) }
        }
        .task {
            guard let ownerID = session.me?.id else { return }
            if chatOwnerID == nil { chatOwnerID = ownerID }
            restoreLetterDraft(ownerID: ownerID)
            await vm.load(ownerID: ownerID)
        }
        .task(id: scenePhase) {
            await refreshWhileActive()
        }
        .onDisappear {
            voicePlayer.stop()
            flushLetterDraftSave()
        }
        .task {
            // 信封/选人/提意见入口：直达聊天输入框并聚焦。
            guard directComposer else { return }
            try? await Task.sleep(for: .milliseconds(350))
            composerFocused = true
        }
    }

    private var chatContent: some View {
        Group {
            if composerVisible {
                letterComposerSheet
            } else {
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
            }
        }
        .navigationTitle(composerVisible ? "阅后即焚的信" : "")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $showPeerProfile) {
            PublicProfileView(publicId: profile.publicId)
        }
        .toolbar {
          if !composerVisible {
            ToolbarItem(placement: .principal) {
                // 标题栏头像点进认识卡；名字/箭头仍是轻轻说明入口，
                // 两个点击区域互不重叠。
                VStack(alignment: .center, spacing: 1) {
                    HStack(alignment: .center, spacing: Theme.S.sm) {
                        peerAvatarLink(size: 30)
                        Button {
                            showBoundaryMessagePicker = true
                        } label: {
                            HStack(alignment: .center, spacing: Theme.S.xs) {
                                Text(profile.displayName)
                                    .font(Theme.F.name)
                                    .foregroundStyle(Theme.C.text)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Theme.C.textMuted)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("选择轻轻说明")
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
        }
        .toolbar(.hidden, for: .tabBar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if composerVisible {
                EmptyView()
            } else {
                composer
            }
        }
    }

    private var chatPresentations: some View {
        chatContent
        .photosPicker(
            isPresented: $showPhotoLibrary,
            selection: $selectedPhotoItems,
            maxSelectionCount: max(1, remainingImageSlots),
            matching: .images
        )
        .fullScreenCover(isPresented: $showCamera) {
            ChatCameraPicker { image in
                showCamera = false
                Task { await appendCameraImage(image) }
            } onCancel: {
                showCamera = false
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showVoiceRecorder) {
            VoiceRecorderSheet(confirmTitle: composerVisible ? "插入这段语音" : "发送这段语音") { data, durationMs in
                let voice = PendingVoiceMessage(data: data, durationMs: durationMs)
                if composerVisible {
                    insertLetterBlock(LetterDraftBlock(voice: voice))
                } else {
                    pendingVoice = voice
                    // 与 pendingVoice 同步置位：入队 Task 还没跑起来时
                    // 发送位也已是转圈，不给误点重试留空窗。
                    isSendingPendingVoice = true
                    Task { await performPendingVoiceSend(voice) }
                }
            }
        }
        .sheet(isPresented: $showConnectionGuide) {
            ChatConnectionGuideSheet(me: session.me, peer: profile)
        }
        .sheet(isPresented: $showAssistant) {
            // AI 建议只填入输入框，绝不自动发送；发不发由用户决定。
            // AI 助手只润色聊天输入框；阅后即焚信纸禁用，正文不经过第三方 AI。
            AssistantPolishSheet(initialDraft: draft) { suggestion in
                draft = suggestion
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(350))
                    composerFocused = true
                }
            }
        }
        .sheet(isPresented: $showBoundaryMessageComposer) {
            ChatBoundaryMessageSheet(onSend: selectGentleStatus)
        }
        .sheet(item: $forwardingMessage) { message in
            ForwardMessageSheet(sourceUserID: profile.id, message: message)
        }
        .fullScreenCover(item: $fullScreenImage, onDismiss: presentPendingImageForward) { item in
            chatImageViewer(item)
        }
        .fullScreenCover(item: $readingBurnMessage) { message in
            burnLetterReader(message)
        }
    }

    private var chatDialogs: some View {
        chatPresentations
        .confirmationDialog("不再同频？", isPresented: $showEndConfirm, titleVisibility: .visible) {
            Button("不再同频", role: .destructive) { Task { await endCompanion() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("你的聊天记录将被清除，对方手机上的记录保留。")
        }
        .confirmationDialog("拉黑这个人？", isPresented: $showBlockConfirm, titleVisibility: .visible) {
            Button("拉黑", role: .destructive) { Task { await block() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("拉黑后，你们看不到彼此的公开片刻、不能继续发送消息。你的聊天记录将被清除，对方手机上的记录保留。")
        }
        .confirmationDialog(
            "删除这条消息？",
            isPresented: Binding(
                get: { messagePendingDeletion != nil },
                set: { if !$0 { messagePendingDeletion = nil } }
            ),
            titleVisibility: .visible,
            presenting: messagePendingDeletion
        ) { message in
            Button("删除", role: .destructive) {
                messagePendingDeletion = nil
                Task { await delete(message) }
            }
            Button("取消", role: .cancel) { messagePendingDeletion = nil }
        } message: { message in
            if message.isBurnAfterRead, !message.isBurnPlaceholder,
               message.senderId != session.me?.id {
                Text("删除后，这封信会化作灰烬，不再保留。")
            } else {
                Text("只会从你的聊天记录中删除，对方仍然可以看到。")
            }
        }
        .confirmationDialog(
            "举报这条消息？",
            isPresented: Binding(
                get: { messagePendingReport != nil },
                set: { if !$0 { messagePendingReport = nil } }
            ),
            titleVisibility: .visible,
            presenting: messagePendingReport
        ) { message in
            Button("确定举报", role: .destructive) {
                messagePendingReport = nil
                Task { await report(message) }
            }
            Button("取消", role: .cancel) { messagePendingReport = nil }
        } message: { _ in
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
    }

    private func refreshWhileActive() async {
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

    private var messages: some View {
        ScrollViewReader { proxy in
            // 滚到底的唯一入口：进来（onAppear）、新消息到（最新 id 变化）、
            // 发完/信纸返回/键盘弹起（scrollToBottomToken）都走这里。
            // 先立即滚一次，图片等高度落定后再补滚一次，确保真落在最下面。
            let scrollToBottom: (Bool) -> Void = { animated in
                guard let id = GentleStatusMessage.latestVisibleMessageID(in: vm.messages)
                else { return }
                Task { @MainActor in
                    await Task.yield()
                    if animated {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(id, anchor: .bottom)
                        }
                    } else {
                        proxy.scrollTo(id, anchor: .bottom)
                    }
                    try? await Task.sleep(for: .milliseconds(350))
                    // 期间若有更新的消息，滚到更新的那条。
                    if let latest = GentleStatusMessage.latestVisibleMessageID(in: vm.messages) {
                        proxy.scrollTo(latest, anchor: .bottom)
                    }
                }
            }
            List {
                Text("慢一点也没关系。这里没有已读、在线或回复倒计时。")
                    .font(Theme.F.tiny)
                    .foregroundStyle(Theme.C.textMuted)
                    .multilineTextAlignment(.center)
                    .padding(.vertical, Theme.S.sm)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Theme.C.bg)
                    .listRowSeparator(.hidden)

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
                        .buttonStyle(.plain)
                        .font(Theme.F.tiny)
                        .foregroundStyle(Theme.C.accent)
                    }
                    .padding(.bottom, Theme.S.sm)
                    .listRowBackground(Theme.C.bg)
                    .listRowSeparator(.hidden)
                }

                let visibleMessages = vm.messages.filter { !GentleStatusMessage.isStatusMessage($0.content) }
                if visibleMessages.isEmpty {
                    emptyState
                        .listRowBackground(Theme.C.bg)
                        .listRowSeparator(.hidden)
                } else {
                    ForEach(visibleMessages) { message in
                        messageRow(message)
                            .padding(.vertical, Theme.S.sm)
                            .listRowInsets(EdgeInsets(
                                top: 0, leading: Theme.S.screenH,
                                bottom: 0, trailing: Theme.S.screenH
                            ))
                            .listRowBackground(Theme.C.bg)
                            .listRowSeparator(.hidden)
                            .id(message.id)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.C.bg)
            .scrollDismissesKeyboard(.interactively)
            // 点消息区空白收键盘（微信/WhatsApp 式）。用 simultaneous
            // 不抢子视图点击：气泡长按菜单、图片查看、点头像进认识卡、
            // 语音播放照常触发，只是顺带收键盘；拖动滚动由上面的
            // scrollDismissesKeyboard 交互式收键盘。收焦点时拼音组字
            // 由系统落字进 draft，草稿不丢。
            .simultaneousGesture(TapGesture().onEnded {
                if composerFocused { composerFocused = false }
            })
            .refreshable {
                guard let ownerID = session.me?.id else { return }
                await vm.load(ownerID: ownerID)
            }
            .onAppear {
                // 进来、以及从信纸 compose 返回（列表重新出现）都落到最下面。
                scrollToBottom(false)
                // 列表出现不等于用户看得见（可能正被盖住/不在前台）：
                // 标已读统一走可见门，回到可见时 onChange 会补标。
                if chatIsVisible {
                    AppBadgeCenter.shared.markRead(peerID: profile.id, messages: vm.messages)
                }
            }
            .onChange(of: GentleStatusMessage.latestVisibleMessageID(in: vm.messages)) { _, id in
                // 新消息到（含自己刚发的）：滚到底。
                guard id != nil else { return }
                scrollToBottom(true)
            }
            .onChange(of: scrollToBottomToken) { _, _ in
                scrollToBottom(true)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: Theme.S.sm) {
            Text("还没有信息")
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

    // MARK: - 阅后即焚密封卡 / 灰烬占位（聊天流内呈现）

    private func letterSender(isMine: Bool) -> String {
        isMine ? L10n.format("寄给 %@", profile.displayName) : L10n.format("来自 %@", profile.displayName)
    }

    private func letterAvatar(isMine: Bool, size: CGFloat) -> some View {
        ProfileAvatar(
            userID: isMine ? (session.me?.id ?? 0) : profile.id,
            avatarID: isMine ? session.me?.avatarId : profile.avatarId,
            size: size
        )
    }

    private func letterCompactLabel(_ message: ChatMessage, isMine: Bool) -> some View {
        let summary = message.previewText.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return HStack(alignment: .top, spacing: Theme.S.md) {
            letterAvatar(isMine: isMine, size: 34)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.S.sm) {
                    Text(letterSender(isMine: isMine))
                        .font(Theme.F.name)
                        .foregroundStyle(Theme.C.text)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(RelativeTime.of(message.date))
                        .font(Theme.F.tiny)
                        .foregroundStyle(Theme.C.textMuted)
                }
                Text(summary.isEmpty ? L10n.string("[信息]") : summary)
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.textMuted)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func copyableLetterText(_ message: ChatMessage) -> String? {
        guard !message.isBurnAfterRead else { return nil }
        let text: String
        switch message.kind {
        case .text:
            guard SharedMomentReference(messageText: message.content) == nil else { return nil }
            text = message.content
        case .letter:
            text = message.letterText
        case .image, .voice:
            return nil
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
    }

    /// 信纸右上角小邮票：第二版设计稿 meadow 原件 + 左侧邮戳波浪线。
    /// 规格对照 v2 Correspondence：内图 40×49、虚线边 #C8BFA8、整体旋转 6°。
    private var letterStamp: some View {
        Image("LetterStampMeadow")
            .resizable()
            .scaledToFill()
            .frame(width: 40, height: 49)
            .clipped()
            .padding(4)
            .background(Color(hex: 0xFDFBF6))
            .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .strokeBorder(
                        Color(hex: 0xC8BFA8),
                        style: StrokeStyle(lineWidth: 2, dash: [4, 3])
                    )
            )
            .overlay(alignment: .topLeading) {
                Path { path in
                    for y in [4.0, 10.0, 16.0] {
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addQuadCurve(
                            to: CGPoint(x: 20, y: y),
                            control: CGPoint(x: 10, y: y - 6)
                        )
                        path.addQuadCurve(
                            to: CGPoint(x: 40, y: y),
                            control: CGPoint(x: 30, y: y + 6)
                        )
                        path.addQuadCurve(
                            to: CGPoint(x: 60, y: y),
                            control: CGPoint(x: 50, y: y - 6)
                        )
                    }
                }
                .stroke(Color(hex: 0x948972), lineWidth: 1)
                .opacity(0.65)
                .frame(width: 60, height: 25, alignment: .topLeading)
                .offset(x: -40, y: 16)
            }
        .frame(width: 48, height: 57, alignment: .topTrailing)
        .rotationEffect(.degrees(6))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 小火焰 +「阅后即焚」，温柔标记，不吓人。
    private var burnBadge: some View {
        Label("阅后即焚", systemImage: "flame")
            .font(Theme.F.tiny)
            .foregroundStyle(Theme.C.accentDeep)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Theme.C.accentSoft, in: Capsule())
            .accessibilityLabel("阅后即焚")
    }

    /// 未打开的阅后即焚信：密封卡，只说清规则，不露正文。
    private func sealedBurnLetterCard(_ message: ChatMessage) -> some View {
        Button {
            Task { await openBurnLetter(message) }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                letterCompactLabel(message, isMine: false)
                Text("轻点打开。读完合上后，它会化作灰烬，不再保留。")
                    .font(Theme.F.tiny)
                    .foregroundStyle(Theme.C.textMuted)
                    .padding(.leading, 34 + Theme.S.md)
                    .lineLimit(2)
            }
            .overlay(alignment: .leading) {
                if openingBurnMessageID == message.id {
                    ProgressView()
                        .tint(Theme.C.accent)
                        .frame(width: 34, height: 34)
                        .background(Theme.C.bg, in: Circle())
                }
            }
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(openingBurnMessageID != nil)
        .accessibilityLabel(
            L10n.format("来自 %@ 的一封阅后即焚的信，轻点打开，读完合上后会化作灰烬", profile.displayName)
        )
        .contextMenu {
            // 阅后即焚信禁用举报：举报会把正文留作证据，与焚毁承诺冲突。
            // 不想打开也可以直接焚毁：同样只留灰烬占位，并通知服务端删副本。
            Button("不打开，直接焚毁", systemImage: "flame", role: .destructive) {
                Task { await burnWithoutReading(message) }
            }
        }
    }

    /// 打开密封的焚毁信：正文与段媒体从服务端拉到内存才呈现，绝不落盘。
    /// 拉不到（断网/已被焚毁）时信仍保持密封，不会误焚。
    private func openBurnLetter(_ message: ChatMessage) async {
        guard openingBurnMessageID == nil else { return }
        openingBurnMessageID = message.id
        defer { openingBurnMessageID = nil }
        do {
            let opened = try await vm.openBurnLetter(message)
            readingBurnMedia = opened.media
            burnProgress = 0
            isBurningLetter = false
            readingBurnMessage = opened.message
        } catch {
            actionError = error.localizedDescription
        }
    }

    /// 焚毁后历史里留的一行灰烬占位：只有这句话和日期，没有正文，
    /// 免得信凭空消失让人不安。发送方占位说明正文不在本机留存。
    private func burnPlaceholderRow(_ message: ChatMessage, isMine: Bool) -> some View {
        HStack(alignment: .top, spacing: Theme.S.sm) {
            if !isMine {
                peerAvatarLink(size: 36)
            }
            Image(systemName: "smoke")
                .font(.system(size: 14, weight: .light))
                .foregroundStyle(Theme.C.textDecorative)
            VStack(alignment: .leading, spacing: 1) {
                if !isMine {
                    Text(profile.displayName)
                        .font(Theme.F.tiny)
                        .foregroundStyle(Theme.C.textMuted)
                }
                Text(message.burnPlaceholder == .sent
                     ? L10n.format("一封阅后即焚的信已经寄给 %@", profile.displayName)
                     : "一封信已经化作灰烬")
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.textMuted)
                Text(message.burnPlaceholder == .sent
                     ? "正文不在这台手机上留存"
                     : "正文已经不在了")
                    .font(Theme.F.tiny)
                    .foregroundStyle(Theme.C.textDecorative)
            }
            Spacer(minLength: Theme.S.sm)
            Text(RelativeTime.of(message.burnPlaceholderDate))
                .font(Theme.F.tiny)
                .foregroundStyle(Theme.C.textMuted)
        }
        .padding(.horizontal, isMine ? Theme.S.md : 0)
        .padding(.vertical, Theme.S.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu {
            Button("删除这一行", systemImage: "trash", role: .destructive) {
                messagePendingDeletion = message
            }
        }
        // 不 combine：头像是独立认识卡入口，不能被合并吞掉。
        .accessibilityElement(children: .contain)
    }

    private func burnWithoutReading(_ message: ChatMessage) async {
        voicePlayer.stop()
        if !(await vm.burn(message)) {
            actionError = L10n.string("焚毁没有完成，这封信还密封着，稍后再试。")
        }
    }

    // MARK: - 阅后即焚阅读页

    /// 打开后的信件页：正文与段媒体只在内存（readingBurnMessage /
    /// readingBurnMedia），不落盘、不提供复制/转发/举报。
    /// 合上（右上角或「读完了」）即触发焚烧动画并焚毁：
    /// 本机密封存根变灰烬占位、内存正文清空、通知服务端删中继副本与段媒体。
    private func burnLetterReader(_ message: ChatMessage) -> some View {
        ZStack {
            Theme.C.bg.ignoresSafeArea()

            VStack(spacing: 0) {
                HStack(spacing: Theme.S.sm) {
                    burnBadge
                    Spacer(minLength: 0)
                    Button {
                        closeBurnLetterReader(message)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.C.textMuted)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isBurningLetter)
                    .accessibilityLabel("合上这封信并焚毁")
                }
                .padding(.horizontal, Theme.S.screenH)
                .padding(.top, Theme.S.sm)

                ScrollView {
                    burnLetterCard(message)
                        .padding(.horizontal, Theme.S.screenH)
                        .padding(.vertical, Theme.S.md)
                }

                VStack(spacing: Theme.S.sm) {
                    Text("合上后，这封信会化作灰烬，不再保留。")
                        .font(Theme.F.tiny)
                        .foregroundStyle(Theme.C.textMuted)
                    Button {
                        closeBurnLetterReader(message)
                    } label: {
                        Label("读完了", systemImage: "flame")
                            .font(Theme.F.caption.weight(.semibold))
                            .frame(minHeight: 44)
                            .padding(.horizontal, Theme.S.xl)
                    }
                    .foregroundStyle(.white)
                    .background(Theme.C.accentBtn, in: Capsule())
                    .buttonStyle(.plain)
                    .disabled(isBurningLetter)
                    .accessibilityLabel("读完了，合上并焚毁这封信")
                }
                .padding(.horizontal, Theme.S.screenH)
                .padding(.vertical, Theme.S.md)
            }
        }
        .fullScreenCover(item: $readerFullScreenImage) { item in
            FullScreenChatImageView(image: item.image)
        }
        .interactiveDismissDisabled(isBurningLetter)
    }

    private func burnLetterCard(_ message: ChatMessage) -> some View {
        let progress = burnProgress
        return VStack(alignment: .leading, spacing: Theme.S.md) {
            HStack(spacing: 13) {
                ProfileAvatar(userID: profile.id, avatarID: profile.avatarId, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.format("来自 %@", profile.displayName))
                        .font(Theme.F.name)
                        .foregroundStyle(Theme.C.text)
                    Text(RelativeTime.of(message.date))
                        .font(Theme.F.tiny)
                        .foregroundStyle(Theme.C.textMuted)
                }
                Spacer(minLength: Theme.S.sm)
                burnBadge
            }
            .padding(.trailing, 64)

            Text(L10n.format("亲爱的 %@：", session.me?.displayName ?? L10n.string("我")))
                .font(.system(.body, design: .serif))
                .foregroundStyle(Color(hex: 0x453B32))
                .padding(.trailing, 64)
                .frame(minHeight: 54, alignment: .topLeading)

            burnLetterContent(message)

            Text(profile.displayName)
                .font(.system(.body, design: .serif))
                .foregroundStyle(Color(hex: 0x453B32))
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.C.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.R.stationery, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.R.stationery, style: .continuous)
                .stroke(Theme.C.borderSoft, lineWidth: 1)
        )
        .overlay(alignment: .topTrailing) {
            letterStamp.padding(.top, 13).padding(.trailing, 17)
        }
        // 焚烧动画（约 1.8 秒）：信纸边缘先燃起暖光，底部火光上涌，
        // 正文渐渐模糊淡去，光点/灰烬飘散，最后只剩一句话。
        .overlay {
            RoundedRectangle(cornerRadius: Theme.R.stationery, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: [Color(hex: 0xE8A15C), Color(hex: 0xBF603D), Color(hex: 0xE8A15C)],
                        startPoint: .bottomLeading,
                        endPoint: .topTrailing
                    ),
                    lineWidth: 2 + 3 * progress
                )
                .blur(radius: 6 * progress)
                .opacity(progress)
        }
        .overlay(alignment: .bottom) {
            LinearGradient(
                colors: [Color(hex: 0xBF603D).opacity(0.45 * progress), .clear],
                startPoint: .bottom,
                endPoint: .top
            )
            .frame(height: 320)
            .clipShape(RoundedRectangle(cornerRadius: Theme.R.stationery, style: .continuous))
            .allowsHitTesting(false)
        }
        .overlay { burnParticles(progress: progress) }
        .opacity(1 - 0.25 * progress)
        .blur(radius: reduceMotion ? 0 : 5 * progress)
        .scaleEffect(1 - 0.03 * progress)
        // 结尾文案在信纸效果之外浮现，不被模糊/淡出带走。
        .overlay {
            VStack(spacing: Theme.S.sm) {
                Image(systemName: "smoke")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(Theme.C.textDecorative)
                Text("这封信已经化作灰烬")
                    .font(.system(.body, design: .serif))
                    .foregroundStyle(Theme.C.textMuted)
            }
            .opacity(min(1, max(0, (progress - 0.5) * 2)))
            .allowsHitTesting(false)
        }
        .allowsHitTesting(!isBurningLetter)
    }

    /// 灰烬/光点飘散：位置由序号确定性生成，避免每次重绘跳动。
    private func burnParticles(progress: Double) -> some View {
        GeometryReader { proxy in
            ZStack {
                ForEach(0..<26, id: \.self) { index in
                    let seed = Double(index + 1)
                    let xFraction = (sin(seed * 12.9898) * 43758.5453)
                        .truncatingRemainder(dividingBy: 1)
                    let rise = 140 + abs(sin(seed * 78.233)) * 300
                    let size = 3 + abs(sin(seed * 39.425)) * 4
                    Circle()
                        .fill(index % 3 == 0
                              ? Theme.C.textDecorative.opacity(0.7)
                              : Color(hex: 0xE8A15C).opacity(0.85))
                        .frame(width: size, height: size)
                        .position(
                            x: abs(xFraction) * proxy.size.width,
                            y: proxy.size.height - progress * rise
                        )
                        .opacity(progress <= 0 ? 0 : (1 - progress) * 0.9)
                }
            }
        }
        .allowsHitTesting(false)
    }

    /// 焚毁信正文只从内存渲染：段图片用内存数据成像，段语音用内存数据播放。
    @ViewBuilder
    private func burnLetterContent(_ message: ChatMessage) -> some View {
        if message.kind == .letter {
            VStack(alignment: .leading, spacing: Theme.S.md) {
                ForEach(Array(message.letterSegments.enumerated()), id: \.offset) { _, segment in
                    if segment.isText, let text = segment.text, !text.isEmpty {
                        Text(text)
                            .font(.system(size: 16.5, design: .serif))
                            .foregroundStyle(Color(hex: 0x453B32))
                            .lineSpacing(10)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else if segment.isImage, let imageID = segment.id,
                              let data = readingBurnMedia[imageID],
                              let image = UIImage(data: data) {
                        Button {
                            readerFullScreenImage = ChatFullScreenImage(image: image)
                        } label: {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                                .frame(maxWidth: .infinity)
                                .frame(height: 300 * 0.77)
                                .clipShape(RoundedRectangle(cornerRadius: Theme.R.button, style: .continuous))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("信中的图片，轻点全屏查看")
                    } else if segment.isVoice, let voiceID = segment.id,
                              let data = readingBurnMedia[voiceID] {
                        burnLetterVoiceBar(
                            ChatVoiceAttachment(id: voiceID, durationMs: segment.durationMs ?? 0),
                            data: data
                        )
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            // 服务端只允许 letter 带 burnAfterRead；其余形态兜底只显正文。
            Text(message.content)
                .font(.system(size: 16.5, design: .serif))
                .foregroundStyle(Color(hex: 0x453B32))
                .lineSpacing(10)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func burnLetterVoiceBar(_ voice: ChatVoiceAttachment, data: Data) -> some View {
        Button {
            voicePlayer.toggle(voice: voice, data: data)
        } label: {
            HStack(spacing: Theme.S.md) {
                Image(systemName: voiceIcon(for: voice))
                    .font(.system(size: 15, weight: .semibold))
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
        .accessibilityLabel(L10n.format("收到的语音，时长 %@", voice.durationText))
        .accessibilityHint(L10n.string(voicePlayer.playingID == voice.id && !voicePlayer.isPaused ? "轻点暂停播放" : "轻点播放"))
    }

    /// 合上即焚：先停语音、起动画，同时落盘占位并通知服务端；
    /// 动画结束关闭阅读页并清空内存正文与段媒体。
    private func closeBurnLetterReader(_ message: ChatMessage) {
        guard !isBurningLetter else { return }
        isBurningLetter = true
        voicePlayer.stop()
        readerFullScreenImage = nil
        let duration = reduceMotion ? 0.4 : 1.8
        withAnimation(.easeInOut(duration: duration)) {
            burnProgress = 1
        }
        Task {
            let burned = await vm.burn(message)
            try? await Task.sleep(for: .seconds(duration + 0.15))
            readingBurnMessage = nil
            readingBurnMedia = [:]
            burnProgress = 0
            isBurningLetter = false
            if !burned {
                actionError = L10n.string("焚毁没有完成，这封信还密封着，稍后再试。")
            }
        }
    }

    @ViewBuilder
    /// 写信页按设计稿：收信人一行在信纸外，整幅大信纸占满页面，
    /// 底部只有一个寄出按钮；点信纸开始写才弹键盘并出现按键选项。
    private var letterComposerSheet: some View {
        VStack(spacing: 0) {
            HStack(spacing: 13) {
                ProfileAvatar(userID: profile.id, avatarID: profile.avatarId, size: 36)
                Text(L10n.format("寄给 %@", profile.displayName))
                    .font(Theme.F.name)
                    .foregroundStyle(Theme.C.text)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.C.textMuted)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Theme.S.screenH)
            .padding(.vertical, Theme.S.md)
            .contentShape(Rectangle())
            // 点信纸外的收信人一行收键盘；点信纸空白仍是聚焦写字。
            .onTapGesture { resignLetterKeyboard() }

            PostRule().padding(.horizontal, Theme.S.screenH)

            ScrollView {
                VStack(alignment: .leading, spacing: Theme.S.md) {
                    Text(L10n.format("亲爱的 %@：", profile.displayName))
                        .font(.system(.body, design: .serif))
                        .foregroundStyle(Color(hex: 0x453B32))
                        .padding(.trailing, 64)
                        // 给右上邮票留足高度，正文从邮票下方开始，不被挡字。
                        .frame(minHeight: 54, alignment: .topLeading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture { focusLetterEditor() }

                    ForEach($letterBlocks) { $block in
                        letterBlockEditor($block)
                    }

                    Color.clear
                        .frame(minHeight: 220)
                        .contentShape(Rectangle())
                        .onTapGesture { focusLetterEditor() }

                    Text(session.me?.displayName ?? "")
                        .font(.system(.body, design: .serif))
                        .foregroundStyle(Color(hex: 0x453B32))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .contentShape(Rectangle())
                        .onTapGesture { focusLetterEditor() }

                    if let error = vm.sendError {
                        Text(L10n.string(error))
                            .font(Theme.F.tiny)
                            .foregroundStyle(Theme.C.danger)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 20)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, minHeight: 540, alignment: .topLeading)
                // 背景自身负责信纸空白区域；文字与媒体仍由各自的原生控件处理。
                .background {
                    Theme.C.chatIncoming
                        .contentShape(Rectangle())
                        .onTapGesture { focusLetterEditor() }
                }
                .clipShape(RoundedRectangle(cornerRadius: Theme.R.stationery, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.R.stationery, style: .continuous)
                        .stroke(Theme.C.borderSoft, lineWidth: 1)
                        .allowsHitTesting(false)
                )
                .overlay(alignment: .topTrailing) {
                    letterStamp.padding(.top, 13).padding(.trailing, 17)
                }
                .padding(.horizontal, Theme.S.screenH)
                .padding(.vertical, Theme.S.md)
            }
            // 下滑拖动信纸交互式收键盘；点信纸外空白（背景层，
            // 信纸自身点击优先聚焦）同样收键盘。
            .scrollDismissesKeyboard(.interactively)
            .background {
                Theme.C.bg
                    .contentShape(Rectangle())
                    .onTapGesture { resignLetterKeyboard() }
            }
        }
        .background(Theme.C.bg.ignoresSafeArea())
        .navigationTitle("阅后即焚的信")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    resignLetterKeyboard()
                    letterToolbarRevealed = false
                    showLetterComposer = false
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.C.accent)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回")
            }
        }
        // 无 onAppear 重置：工具栏只由点信纸/开始编辑揭示，焦点走
        // 令牌，模态返回/转场都不改写信状态。所有入口行为完全一致。
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: Theme.S.sm) {
                if letterToolbarRevealed {
                    // 三元式得到的是 String，Text(String) 不走本地化，
                    // 必须经 L10n.string，外语界面才不显示中文小字。
                    Text(L10n.string(letterAssistantUsed
                         ? "读完合上后化作灰烬，双方都不再保留正文；这封草稿已经过 AI 助手润色，改成阅后即焚寄出也撤不回那一步。截图和拍照也防不住。"
                         : "读完合上后化作灰烬，双方都不再保留正文，AI 助手不参与。截图和拍照防不住，它不是绝对保密。"))
                        .font(Theme.F.tiny)
                        .foregroundStyle(Theme.C.textMuted)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                // 超长只提示、不截断：寄出置灰的原因当场说清，
                // 用户删掉一些就能寄，写下的字一个不动。
                if letterDraftText.count > ChatVM.maximumLength {
                    Text(
                        L10n.format("一封信最多 %lld 字", Int64(ChatVM.maximumLength))
                            + "（\(letterDraftText.count)/\(ChatVM.maximumLength)）"
                    )
                    .font(Theme.F.tiny)
                    .foregroundStyle(Theme.C.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                // 加号、语音、火焰与寄出同一行，键盘上方只占一行。
                HStack(spacing: Theme.S.sm) {
                    if letterToolbarRevealed {
                        // 点信纸/文字段开始写才出现加号/语音/火焰；
                        // 入场只有寄出。显隐由点击与 begin editing 直接
                        // 驱动，不靠间接链路，直达/历史两入口一致。
                        mediaMenu

                        Button {
                            voicePlayer.stop()
                            resignLetterKeyboard()
                            showVoiceRecorder = true
                        } label: {
                            composerIcon("mic")
                        }
                        .buttonStyle(.plain)
                        .disabled(composerSending || letterVoiceCount >= 4)
                        .accessibilityLabel("插入语音")

                        // 信纸只写阅后即焚：不放 AI 助手入口（正文不经过
                        // 第三方 AI），火焰锁定亮着，不可关成普通长信。
                        Image(systemName: "flame.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(Theme.C.accentBtn)
                            .clipShape(Circle())
                            .accessibilityLabel("阅后即焚已打开")
                    }

                    Button {
                        Task { await sendComposerContent() }
                    } label: {
                        if composerSending {
                            ProgressView()
                                .tint(.white)
                                .frame(maxWidth: .infinity, minHeight: 52)
                        } else {
                            Label("寄出这封信", systemImage: "envelope")
                                .font(Theme.F.caption.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 52)
                        }
                    }
                    .foregroundStyle(.white)
                    .background(canSendLetter ? Theme.C.accentBtn : Color(hex: 0xD58A68), in: Capsule())
                    .buttonStyle(.plain)
                    .disabled(!canSendLetter || composerSending)
                    .accessibilityLabel("寄出这封信")
                }
            }
            .padding(.horizontal, Theme.S.screenH)
            .padding(.vertical, 10)
            .background(Theme.C.bg)
            .overlay(alignment: .top) { PostRule() }
        }
    }

    /// 显式请求聚焦某文字段：递增令牌，编辑器只认令牌变化。
    /// 重复点空白处也发新令牌，键盘收起后能重新弹起；
    /// 不再先失焦再聚焦（那一下 resign 会闪收键盘）。
    private func requestLetterFocus(_ id: UUID) {
        letterToolbarRevealed = true
        focusedLetterBlockID = id
        letterFocusTargetID = id
        letterFocusToken += 1
    }

    /// 显式收键盘（返回/润色/语音/寄出时），其余状态更新永不收。
    private func resignLetterKeyboard() {
        isLetterEditing = false
        // 作废尚未执行的异步聚焦：目标清掉后，排队中的聚焦核对
        // 不通过，键盘不会在收起后又被弹回。
        letterFocusTargetID = nil
        letterResignToken += 1
    }

    /// 点信纸空白处聚焦最后一个文字段；点文字本身由编辑器原生定位。
    private func focusLetterEditor() {
        guard let target = letterBlocks.last(where: { $0.text != nil })?.id else { return }
        requestLetterFocus(target)
    }

    @ViewBuilder
    private func letterBlockEditor(_ block: Binding<LetterDraftBlock>) -> some View {
        if block.wrappedValue.text != nil {
            LetterTextEditor(
                text: Binding(
                    get: { block.wrappedValue.text ?? "" },
                    set: { newValue in
                        // 按段 id 写回：寄出成功后旧编辑器迟到的同步
                        // 找不到原段就丢弃，不写进重置后的新信纸。
                        if let index = letterBlocks.firstIndex(
                            where: { $0.id == block.wrappedValue.id }
                        ) {
                            letterBlocks[index].text = newValue
                        }
                    }
                ),
                placeholder: L10n.string("慢慢写，不用急着说完…"),
                minimumHeight: letterBlocks.count == 1 ? 300 : 0,
                focusToken: letterFocusTargetID == block.wrappedValue.id ? letterFocusToken : nil,
                resignToken: letterResignToken,
                // 只在寄出方真正等待落字时才下发令牌：组字刚开始时
                // 若把当前令牌值传下去，编辑器会误判为落字请求而
                // unmarkText 打断组字。
                commitToken: letterCommitWaiterToken != nil
                    && letterComposingBlockID == block.wrappedValue.id
                    ? letterCommitToken : nil,
                onFocus: {
                    letterToolbarRevealed = true
                    focusedLetterBlockID = block.wrappedValue.id
                    isLetterEditing = true
                    // 聚焦请求是一次性的：达成后清目标，编辑器日后
                    // 重建不会拿旧令牌自动弹键盘；手动点别的段也
                    // 借此取消排队中指向旧段的聚焦。
                    if letterFocusTargetID == block.wrappedValue.id {
                        letterFocusTargetID = nil
                    }
                },
                onBlur: {
                    if focusedLetterBlockID == block.wrappedValue.id {
                        isLetterEditing = false
                    }
                },
                onComposingChange: { composing in
                    if composing {
                        if letterComposingBlockID != block.wrappedValue.id {
                            letterComposingBlockID = block.wrappedValue.id
                        }
                    } else if letterComposingBlockID == block.wrappedValue.id {
                        letterComposingBlockID = nil
                    }
                },
                onCommit: { token, finalText in
                    handleLetterCommit(
                        blockID: block.wrappedValue.id,
                        token: token,
                        finalText: finalText
                    )
                }
            )
            .frame(maxWidth: .infinity, alignment: .topLeading)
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
            let draftVoiceID = voice.id.uuidString
            let isPlayingDraft = voicePlayer.playingID == draftVoiceID && !voicePlayer.isPaused
            HStack(spacing: Theme.S.md) {
                Button {
                    voicePlayer.toggle(
                        voice: ChatVoiceAttachment(id: draftVoiceID, durationMs: voice.durationMs),
                        data: voice.data
                    )
                } label: {
                    Image(systemName: isPlayingDraft ? "pause.fill" : "play.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(Theme.C.accentBtn)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.string(isPlayingDraft ? "暂停这段语音" : "播放这段语音"))
                Image(systemName: "waveform")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Theme.C.accent)
                if isPlayingDraft {
                    ProgressView(value: voicePlayer.progress)
                        .tint(Theme.C.accent)
                }
                Text("语音 \(ChatMessage.durationText(milliseconds: voice.durationMs))")
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.text)
                Spacer(minLength: 0)
                Button {
                    if voicePlayer.playingID == draftVoiceID { voicePlayer.stop() }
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

    /// 寄出进行中（含落字等待与 vm 入队）：按钮转圈/禁用统一看它，
    /// 与真实寄出状态一致，不再只依赖 vm 侧标志。
    private var composerSending: Bool { isSendingComposer || vm.isSending }

    private var canSendLetter: Bool {
        let hasContent = letterBlocks.contains {
            $0.image != nil || $0.voice != nil
                || !($0.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return (hasContent || letterComposingBlockID != nil)
            && !preparingImages
            && letterDraftText.count <= ChatVM.maximumLength
            && letterImageCount <= ChatImagePreparer.maximumCount
            && letterVoiceCount <= 4
    }

    private func isEmptyTextBlock(_ block: LetterDraftBlock) -> Bool {
        guard let text = block.text else { return false }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 在当前段落处插入媒体，焦点落到媒体后的空文字段继续写。
    /// 空段一律复用、不新补：当前段是空的就把媒体插到它前面（空段顺延
    /// 为续写段）；下一段已是空文字段就直接用它。否则每次插入都新补
    /// 一个空段，删除媒体后空段不回收，「慢慢写…」占位会一段段往下叠，
    /// 录音也回不到删除留下的空白处。
    private func insertLetterBlock(_ block: LetterDraftBlock) {
        insertLetterBlocks([block])
    }

    /// 整批插入媒体（一次选多张图）：保持选择顺序，只留一个
    /// 续写空段。逐张调用单插时光标在非空文字段会每张插同一
    /// 锚点，导致倒序且图间塞空白段，所以多图必须走这里。
    private func insertLetterBlocks(_ blocks: [LetterDraftBlock]) {
        guard !blocks.isEmpty else { return }
        // 图片处理完成时用户可能已退出信纸：只落草稿，
        // 不亮工具栏、不抢焦点，免得在聊天流里误弹键盘。
        if composerVisible { letterToolbarRevealed = true }
        let continuation: LetterDraftBlock
        if let focusedLetterBlockID,
           let index = letterBlocks.firstIndex(where: { $0.id == focusedLetterBlockID }) {
            if isEmptyTextBlock(letterBlocks[index]) {
                letterBlocks.insert(contentsOf: blocks, at: index)
                continuation = letterBlocks[index + blocks.count]
            } else {
                letterBlocks.insert(contentsOf: blocks, at: index + 1)
                let after = index + 1 + blocks.count
                if after < letterBlocks.count, isEmptyTextBlock(letterBlocks[after]) {
                    continuation = letterBlocks[after]
                } else {
                    continuation = LetterDraftBlock(text: "")
                    letterBlocks.insert(continuation, at: after)
                }
            }
        } else if let last = letterBlocks.last, isEmptyTextBlock(last) {
            letterBlocks.insert(contentsOf: blocks, at: letterBlocks.count - 1)
            continuation = last
        } else {
            continuation = LetterDraftBlock(text: "")
            letterBlocks.append(contentsOf: blocks)
            letterBlocks.append(continuation)
        }
        if composerVisible {
            DispatchQueue.main.async { requestLetterFocus(continuation.id) }
        }
    }

    private func removeLetterBlock(_ id: UUID) {
        guard let index = letterBlocks.firstIndex(where: { $0.id == id }) else { return }
        let wasEditing = isLetterEditing
        letterBlocks.remove(at: index)
        // 合并相邻空文字段：插入媒体时补的续写空段在媒体删掉后会和
        // 前一段空文字相邻，不合并就会留下一排「慢慢写…」占位，
        // 且下一次插入落在更下面。合并后只留删除处一个空段，
        // 再次插入正好回到这片空白。被合并掉的段 id 映射到保留段，
        // 焦点引用不失效。
        var normalized: [LetterDraftBlock] = []
        var mergedInto: [UUID: UUID] = [:]
        for block in letterBlocks {
            if isEmptyTextBlock(block), let kept = normalized.last, isEmptyTextBlock(kept) {
                mergedInto[block.id] = kept.id
            } else {
                normalized.append(block)
            }
        }
        letterBlocks = normalized
        if letterBlocks.isEmpty { letterBlocks = [LetterDraftBlock(text: "")] }
        // 焦点恢复到删除位置相邻的文字段（优先前一段），并清理失效引用，
        // 保证删图后每一段文字都能正常点选编辑。
        let neighbor = letterBlocks[..<min(index, letterBlocks.count)].last(where: { $0.text != nil })
            ?? letterBlocks.first(where: { $0.text != nil })
        let neighborID = neighbor.map { mergedInto[$0.id] ?? $0.id }
        focusedLetterBlockID = neighborID
        if wasEditing, let neighborID {
            DispatchQueue.main.async { requestLetterFocus(neighborID) }
        }
    }

    // MARK: - 气泡聊天呈现（默认形态）

    /// 对方头像统一入口：点进认识卡。44×44 点击区，头像贴左上，
    /// 与消息行顶对齐时头像顶部和名字/气泡顶部齐平（微信式）。
    /// 独立 Button + navigationDestination（List 行里 NavigationLink
    /// 会带披露箭头），不触发气泡长按菜单，也不打开图片查看器。
    private func peerAvatarLink(size: CGFloat) -> some View {
        Button {
            showPeerProfile = true
        } label: {
            ProfileAvatar(userID: profile.id, avatarID: profile.avatarId, size: size)
                .frame(width: 44, height: 44, alignment: .topLeading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.format("查看 %@ 的认识卡", profile.displayName))
        .accessibilityHint(L10n.string("查看认识卡"))
    }

    @ViewBuilder
    private func messageRow(_ message: ChatMessage) -> some View {
        let isMine = message.senderId == session.me?.id
        if GentleStatusMessage.isStatusMessage(message.content) {
            EmptyView()
        } else if message.isBurnPlaceholder {
            burnPlaceholderRow(message, isMine: isMine)
        } else if message.isBurnAfterRead && !isMine {
            // 收到的阅后即焚信在聊天流里只露密封卡，正文不进列表；
            // 轻点打开阅读页，读完合上才焚毁。长按只有「不打开，
            // 直接焚毁」——不可复制/转发/分享/举报（见 sealedBurnLetterCard）。
            HStack(alignment: .top, spacing: Theme.S.sm) {
                peerAvatarLink(size: 36)
                VStack(alignment: .leading, spacing: Theme.S.xs) {
                    Text(profile.displayName)
                        .font(Theme.F.tiny)
                        .foregroundStyle(Theme.C.textMuted)
                    sealedBurnLetterCard(message)
                        .padding(.horizontal, Theme.S.md)
                        .background(Theme.C.chatIncoming)
                        .clipShape(bubbleShape(isMine: false))
                        .overlay {
                            bubbleShape(isMine: false)
                                .stroke(Theme.C.borderSoft, lineWidth: 1)
                        }
                }
                Spacer(minLength: Theme.S.xxl)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            // 顶对齐：头像顶部与名字/气泡顶部齐平，不随气泡高度沉底。
            HStack(alignment: .top, spacing: Theme.S.sm) {
            if isMine {
                Spacer(minLength: Theme.S.xxl)
            } else {
                peerAvatarLink(size: 36)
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
                            // 长按菜单承接旧左滑的复制/转发/删除与展开里的举报，
                            // 功能不丢。阅后即焚禁用复制/转发/举报；
                            // 投递中附件 id 可能变化，等投递结束才允许转发/删除。
                            if let text = copyableLetterText(message) {
                                Button("复制", systemImage: "doc.on.doc") {
                                    UIPasteboard.general.string = text
                                }
                            }
                            if message.canForward {
                                Button("转发", systemImage: "arrowshape.turn.up.right") {
                                    forwardingMessage = message
                                }
                            }
                            if !isMine && !message.isBurnAfterRead {
                                Button("举报这条消息", systemImage: "flag", role: .destructive) {
                                    messagePendingReport = message
                                }
                            }
                            if message.canDeleteLocally {
                                Button("删除", systemImage: "trash", role: .destructive) {
                                    messagePendingDeletion = message
                                }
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
            if !message.isBurnAfterRead,
               let reference = SharedMomentReference(messageText: message.content) {
                SharedMomentCard(reference: reference)
                    .frame(maxWidth: 260, alignment: .leading)
            } else {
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
            }
        case .image:
            if message.chatImages.isEmpty {
                unavailableMediaBubble("图片暂时不可用", isMine: isMine)
            } else {
                ChatImagesBubble(
                    ownerID: session.me?.id ?? 0,
                    peerID: profile.id,
                    images: message.chatImages,
                    width: 220,
                    onImageTap: { image, attachmentID in
                        fullScreenImage = ChatFullScreenImage(
                            image: image, message: message, attachmentID: attachmentID
                        )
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
            letterBubbleContent(message, isMine: isMine)
        }
    }

    /// 旧的长信（多段信件）在聊天流里按内容段落顺序呈现：
    /// 文字段、图片段、语音段交错，整封在一个气泡里；
    /// 点图片仍进全屏查看器（普通信可转发单图/收藏/删单图，
    /// 阅后即焚不走这里——收到的走密封卡，自己寄出的走灰烬占位）。
    @ViewBuilder
    private func letterBubbleContent(_ message: ChatMessage, isMine: Bool) -> some View {
        if message.letterSegments.isEmpty {
            Text(message.previewText)
                .font(Theme.F.body)
                .foregroundStyle(isMine ? Theme.C.onAccent : Theme.C.text)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 11)
                .padding(.horizontal, 16)
                .background(isMine ? Theme.C.chatOutgoing : Theme.C.chatIncoming)
                .clipShape(bubbleShape(isMine: isMine))
        } else {
            VStack(alignment: .leading, spacing: Theme.S.sm) {
                ForEach(Array(message.letterSegments.enumerated()), id: \.offset) { _, segment in
                    if segment.isText, let text = segment.text, !text.isEmpty {
                        Text(text)
                            .font(Theme.F.body)
                            .foregroundStyle(isMine ? Theme.C.onAccent : Theme.C.text)
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if segment.isImage, let imageID = segment.id {
                        ChatImagesBubble(
                            ownerID: session.me?.id ?? 0,
                            peerID: profile.id,
                            images: [ChatImageAttachment(id: imageID)],
                            width: 220,
                            onImageTap: { image, attachmentID in
                                fullScreenImage = ChatFullScreenImage(
                                    image: image, message: message, attachmentID: attachmentID
                                )
                            }
                        )
                        .clipShape(RoundedRectangle(cornerRadius: Theme.R.button, style: .continuous))
                        .accessibilityLabel("信中的图片，轻点全屏查看")
                    } else if segment.isVoice, let voiceID = segment.id {
                        voiceBubble(
                            ChatVoiceAttachment(id: voiceID, durationMs: segment.durationMs ?? 0),
                            isMine: isMine
                        )
                    }
                }
            }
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
        .accessibilityHint(L10n.string(voicePlayer.playingID == voice.id && !voicePlayer.isPaused ? "轻点暂停播放" : "轻点播放"))
    }

    private func voiceIcon(for voice: ChatVoiceAttachment) -> String {
        if voicePlayer.failedID == voice.id { return "arrow.clockwise" }
        return voicePlayer.playingID == voice.id && !voicePlayer.isPaused ? "pause.fill" : "play.fill"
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

            // 超长只提示、不截断：发送置灰的原因当场说清，
            // 输入框里的字原样保留，删掉一些就能发。
            if draftCharacterCount > ChatVM.maximumLength {
                HStack(spacing: Theme.S.sm) {
                    Text(
                        L10n.format("一条信息最多 %lld 字", Int64(ChatVM.maximumLength))
                            + "（\(draftCharacterCount)/\(ChatVM.maximumLength)）"
                    )
                    .font(Theme.F.tiny)
                    .foregroundStyle(Theme.C.danger)
                    Spacer()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(alignment: .bottom, spacing: Theme.S.sm) {
                mediaMenu

                TextField(L10n.string("留一句话…"), text: $draft, axis: .vertical)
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
                    .disabled(pendingVoice != nil)

                // WhatsApp 式：话筒与发送同位切换。无文字无待发图片显示
                // 话筒，有内容变发送；图片处理中/超长保持置灰发送，
                // 发送中保持发送位转圈，都不闪回话筒误触录音。
                // 两者同为 44 圆钮，切换不跳动。判定见
                // ChatComposerTrailingButton.resolve。
                if showSendButton {
                    Button {
                        Task { await sendComposerContent() }
                    } label: {
                        if trailingButton.showsSpinner {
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
                    .disabled(!canSend)
                    .accessibilityLabel(L10n.string(
                        pendingVoice != nil
                            ? "重新发送语音"
                            : (!pendingImages.isEmpty
                                && draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? "发送图片" : "发送信息")
                    ))
                    .transition(.scale.combined(with: .opacity))
                } else {
                    Button {
                        voicePlayer.stop()
                        composerFocused = false
                        showVoiceRecorder = true
                    } label: {
                        composerIcon("mic")
                    }
                    .buttonStyle(.plain)
                    .disabled(composerSending)
                    .accessibilityLabel("录制语音消息")
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.15), value: showSendButton)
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
                // 去向在点选图这一刻定死：在信纸里选的图只能进信纸，
                // 处理期间退出信纸也不许落进普通输入框。
                capturedImageDestination = composerVisible ? .letter : .chat
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(150))
                    showPhotoLibrary = true
                }
            } label: {
                Label("从相册选择", systemImage: "photo.on.rectangle")
            }
            .disabled(remainingImageSlots == 0)
            Button {
                capturedImageDestination = composerVisible ? .letter : .chat
                Task { await openCamera() }
            } label: {
                Label("拍照", systemImage: "camera")
            }
            .disabled(!ChatCameraAccess.isAvailable || remainingImageSlots == 0)
            if !composerVisible {
                // 信纸只保留阅后即焚入口：短句直接发，
                // 想焚毁的进信纸慢慢写。已有普通长信草稿打开时
                // 转焚毁（火焰锁定），内容不丢、不误发普通信。
                Divider()
                Button {
                    composerFocused = false
                    letterBurnAfterRead = true
                    letterToolbarRevealed = false
                    showLetterComposer = true
                } label: {
                    Label("阅后即焚的信", systemImage: "flame")
                }
                // 「帮我想想」收进加号菜单，输入栏只留加号/输入框/话筒或发送。
                // 只在聊天出现：阅后即焚信纸禁用 AI，正文不经过第三方。
                // 无文字走想开口、有草稿走润色，首次 DeepSeek 说明在助手页内。
                Button {
                    composerFocused = false
                    showAssistant = true
                } label: {
                    Label("帮我想想", systemImage: "sparkles")
                }
                .disabled(composerSending || pendingVoice != nil)
            }
        } label: {
            if preparingImages {
                ProgressView()
                    .frame(width: 44, height: 44)
            } else {
                composerIcon("plus")
            }
        }
        // 图片选满只禁用选图/拍照两项，不挡阅后即焚与帮我想想。
        .disabled(composerSending || preparingImages
            || (!composerVisible && pendingVoice != nil))
        .accessibilityLabel(composerVisible ? "插入图片" : "添加图片、阅后即焚或帮我想想")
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
                if !composerSending {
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

                            if !composerSending {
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
            if !composerSending && !isSendingPendingVoice {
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

    /// 话筒/发送切换的唯一判定（含图片处理中置灰发送、语音入队
    /// 失败后可重试不转圈），纯逻辑在 ChatComposerTrailingButton，
    /// 有单测覆盖各状态组合。
    private var trailingButton: ChatComposerTrailingButton {
        ChatComposerTrailingButton.resolve(
            draft: draft,
            hasPendingImages: !pendingImages.isEmpty,
            preparingImages: preparingImages,
            isSending: composerSending || isSendingPendingVoice,
            hasPendingVoice: pendingVoice != nil,
            maximumLength: ChatVM.maximumLength
        )
    }

    private var showSendButton: Bool {
        trailingButton != .microphone
    }

    private var canSend: Bool {
        trailingButton.isSendEnabled
    }

    /// 与发送上限同一口径的字数（去首尾空白后），超长提示用。
    private var draftCharacterCount: Int {
        draft.trimmingCharacters(in: .whitespacesAndNewlines).count
    }

    private var remainingImageSlots: Int {
        let used = composerVisible ? letterImageCount : pendingImages.count
        return max(0, ChatImagePreparer.maximumCount - used)
    }

    private func appendPhotoItems(_ items: [PhotosPickerItem]) async {
        // 去向与账号在处理开始时定死：处理期间退出信纸/切换账号，
        // 完成回调不许按新界面重新决定图片落点。
        let destination = ImageInsertDestination.resolve(
            captured: capturedImageDestination,
            composerVisibleNow: composerVisible
        )
        let ownerID = session.me?.id
        let capacity = remainingImageSlots
        guard capacity > 0 else {
            selectedPhotoItems = []
            capturedImageDestination = nil
            return
        }

        preparingImages = true
        composerFocused = false
        var prepared: [PendingChatImage] = []
        for item in items.prefix(capacity) {
            if let image = await ChatImagePreparer.prepare(item) { prepared.append(image) }
        }
        selectedPhotoItems = []
        preparingImages = false
        capturedImageDestination = nil
        // 账号已切换：过期回调直接丢弃，图片不进任何人的输入框/草稿。
        guard session.me?.id == ownerID else { return }
        switch destination {
        case .letter:
            insertLetterBlocks(prepared.map { LetterDraftBlock(image: $0) })
            // 已退出信纸时立即落草稿：图片只留焚毁信草稿，
            // 绝不出现在普通聊天输入框。
            if !composerVisible { flushLetterDraftSave() }
        case .chat:
            pendingImages.append(contentsOf: prepared)
        }

        if prepared.count != min(items.count, capacity) {
            actionError = L10n.string("有图片没能读取，请重新选择")
        }
    }

    private func appendCameraImage(_ image: UIImage) async {
        let destination = ImageInsertDestination.resolve(
            captured: capturedImageDestination,
            composerVisibleNow: composerVisible
        )
        let ownerID = session.me?.id
        guard remainingImageSlots > 0 else {
            capturedImageDestination = nil
            return
        }
        composerFocused = false
        preparingImages = true
        defer { preparingImages = false }
        guard let prepared = await ChatImagePreparer.prepare(image) else {
            capturedImageDestination = nil
            actionError = L10n.string("这张照片没能准备好，请重新拍摄")
            return
        }
        capturedImageDestination = nil
        guard session.me?.id == ownerID else { return }
        switch destination {
        case .letter:
            insertLetterBlock(LetterDraftBlock(image: prepared))
            if !composerVisible { flushLetterDraftSave() }
        case .chat:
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

    // MARK: - 慢信自动草稿（无感：无提示、无入口，只存本地）

    private var letterDraftSignature: String {
        var parts = letterBlocks.map { block -> String in
            if let text = block.text { return "t:\(block.id):\(text)" }
            if block.image != nil { return "i:\(block.id)" }
            if let voice = block.voice { return "v:\(block.id):\(voice.durationMs)" }
            return "e:\(block.id)"
        }
        parts.append("burn:\(letterBurnAfterRead)")
        parts.append("ai:\(letterAssistantUsed)")
        return parts.joined(separator: "|")
    }

    private func restoreLetterDraft(ownerID: Int) {
        guard !letterDraftRestored else { return }
        letterDraftRestored = true
        guard let draft = LetterDraftStore.load(ownerID: ownerID, peerID: profile.id)
        else { return }
        // 恢复只覆盖未动过的初始信纸（空或入口预填），不吞用户刚打的字。
        let untouched = letterBlocks.count == 1
            && letterBlocks.first?.image == nil && letterBlocks.first?.voice == nil
            && (letterBlocks.first?.text == "" || letterBlocks.first?.text == initialDraftText)
        guard untouched else { return }
        var blocks: [LetterDraftBlock] = []
        for segment in draft.segments {
            let blockID = UUID(uuidString: segment.blockID) ?? UUID()
            switch segment.kind {
            case .text:
                blocks.append(LetterDraftBlock(id: blockID, text: segment.text ?? ""))
            case .image:
                guard let file = segment.mediaFile,
                      let data = LetterDraftStore.mediaData(
                          fileName: file, ownerID: ownerID, peerID: profile.id
                      ),
                      let image = UIImage(data: data)
                else { continue }
                blocks.append(LetterDraftBlock(
                    id: blockID, image: PendingChatImage(data: data, image: image)
                ))
            case .voice:
                guard let file = segment.mediaFile,
                      let data = LetterDraftStore.mediaData(
                          fileName: file, ownerID: ownerID, peerID: profile.id
                      )
                else { continue }
                blocks.append(LetterDraftBlock(
                    id: blockID,
                    voice: PendingVoiceMessage(data: data, durationMs: segment.durationMs ?? 0)
                ))
            }
        }
        guard blocks.contains(where: { block in
            block.image != nil || block.voice != nil
                || !(block.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) else { return }
        if blocks.last?.text == nil { blocks.append(LetterDraftBlock(text: "")) }
        letterBlocks = blocks
        // 信纸只写阅后即焚：旧普通长信草稿恢复即转焚毁，
        // 内容原样保留，火焰锁定亮着，绝不误发普通信。
        letterBurnAfterRead = true
        letterAssistantUsed = draft.assistantUsed
    }

    private func scheduleLetterDraftSave() {
        guard letterDraftRestored, !letterDraftSuppressed else { return }
        letterDraftSaveTask?.cancel()
        letterDraftSaveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            saveLetterDraftNow()
        }
    }

    private func flushLetterDraftSave() {
        guard letterDraftRestored, !letterDraftSuppressed else { return }
        letterDraftSaveTask?.cancel()
        saveLetterDraftNow()
    }

    private func saveLetterDraftNow() {
        guard let ownerID = session.me?.id else { return }
        var segments: [LetterDraftSegment] = []
        var media: [String: Data] = [:]
        for block in letterBlocks {
            if let text = block.text {
                segments.append(LetterDraftSegment(
                    blockID: block.id.uuidString, kind: .text, text: text
                ))
            } else if let image = block.image {
                let file = "\(block.id.uuidString.lowercased()).jpg"
                media[file] = image.data
                segments.append(LetterDraftSegment(
                    blockID: block.id.uuidString, kind: .image, mediaFile: file
                ))
            } else if let voice = block.voice {
                let file = "\(block.id.uuidString.lowercased()).m4a"
                media[file] = voice.data
                segments.append(LetterDraftSegment(
                    blockID: block.id.uuidString, kind: .voice,
                    mediaFile: file, durationMs: voice.durationMs
                ))
            }
        }
        // 入口预填引导语未改动时不算草稿，避免每次进来都存一份假草稿；
        // 用户一旦编辑或加媒体，签名变化后正常保存。
        let untouchedPrefill = !initialDraftText.isEmpty
            && segments.count == 1
            && segments.first?.kind == .text
            && segments.first?.text == initialDraftText
            && !letterAssistantUsed
        if untouchedPrefill { return }
        // 信纸是空的（或只在气泡里打字）：清掉旧草稿，不存空信纸。
        let hasContent = segments.contains {
            $0.kind != .text
                || !($0.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        if !hasContent {
            if let ownerID = session.me?.id {
                LetterDraftStore.clear(ownerID: ownerID, peerID: profile.id)
            }
            return
        }
        LetterDraftStore.save(
            LetterDraft(
                segments: segments,
                burnAfterRead: true,
                assistantUsed: letterAssistantUsed,
                updatedAt: Date().timeIntervalSince1970
            ),
            media: media,
            ownerID: ownerID,
            peerID: profile.id
        )
    }

    /// 寄出前落字握手：发令牌给组字段，等它同步完回调再继续。
    /// 正常路径靠回调；1.5 秒超时兜底防回调丢失时永久卡住寄出，
    /// 超时后迟到的回调会被令牌核对忽略，不复活已寄出文字。
    private func commitComposingTextIfNeeded() async {
        guard letterComposingBlockID != nil else { return }
        letterCommitToken += 1
        let token = letterCommitToken
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            letterCommitWaiter = continuation
            letterCommitWaiterToken = token
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(1500))
                resumeLetterCommitWaiter(token: token)
            }
        }
    }

    /// 组字编辑器落字完成回调：核对令牌后按段 id 写回最终文本，
    /// 再恢复寄出。令牌对不上（超时已兜底/已寄出）直接忽略。
    private func handleLetterCommit(blockID: UUID, token: Int, finalText: String) {
        guard letterCommitWaiterToken == token else { return }
        if let index = letterBlocks.firstIndex(where: { $0.id == blockID }) {
            letterBlocks[index].text = finalText
        }
        if letterComposingBlockID == blockID {
            letterComposingBlockID = nil
        }
        resumeLetterCommitWaiter(token: token)
    }

    private func resumeLetterCommitWaiter(token: Int) {
        guard letterCommitWaiterToken == token, let waiter = letterCommitWaiter else { return }
        letterCommitWaiter = nil
        letterCommitWaiterToken = nil
        waiter.resume()
    }

    private func sendComposerContent() async {
        // 防重入：落字等待与寄出全程不可重入，连点只寄一份；
        // 成功/失败/空信返回都在 defer 释放，可继续写再寄。
        guard !isSendingComposer else { return }
        isSendingComposer = true
        defer { isSendingComposer = false }
        if composerVisible {
            // 拼音尚在组字时直接寄出：先让组字段落字并回调同步，
            // 回调到达才读草稿，不丢字；无组字时不等待直接寄。
            // 落字不收键盘，寄出失败用户可继续写；成功后走原有
            // resignLetterKeyboard，焦点令牌逻辑不变。
            await commitComposingTextIfNeeded()
            guard canSendLetter else { return }
            // 信纸只寄阅后即焚：寄出写死 burnAfterRead，不依赖状态。
            let sendingOwnerID = session.me?.id
            if await vm.sendLetter(letterBlocks, burnAfterRead: true) {
                // 寄出成功清草稿（含阅后即焚草稿的本地副本）；
                // 只清发送账号的草稿，期间换了账号不误清新账号的。
                letterDraftSuppressed = true
                letterDraftSaveTask?.cancel()
                if let sendingOwnerID {
                    LetterDraftStore.clear(ownerID: sendingOwnerID, peerID: profile.id)
                }
                guard session.me?.id == sendingOwnerID else { return }
                letterBlocks = [LetterDraftBlock(text: "")]
                letterBurnAfterRead = true
                letterAssistantUsed = false
                focusedLetterBlockID = nil
                resignLetterKeyboard()
                letterToolbarRevealed = false
                showLetterComposer = false
                scrollToBottomToken += 1
            }
            return
        }
        if let pendingVoice {
            // 语音入队失败后点发送键重试同一段录音（同一 id 入队，
            // 不重复成两条）；正在入队时按钮已禁用，这里再兜一层。
            guard !isSendingPendingVoice else { return }
            isSendingPendingVoice = true
            await performPendingVoiceSend(pendingVoice)
            return
        }
        if !pendingImages.isEmpty {
            await sendPendingImages()
            return
        }
        let sendingOwnerID = session.me?.id
        if await vm.send(draft), session.me?.id == sendingOwnerID {
            draft = ""
            // 直来直往聊天：发完保留键盘、滚到最下面最新消息。
            scrollToBottomToken += 1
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

    /// 语音入队（录完自动发与失败重试共用）：调用方先同步置
    /// isSendingPendingVoice，这里负责落下。入队成功才清待发语音；
    /// 失败保留录音与发送键重试入口，错误走 vm.sendError 显示。
    private func performPendingVoiceSend(_ voice: PendingVoiceMessage) async {
        defer { isSendingPendingVoice = false }
        if await vm.sendVoice(voice) {
            if pendingVoice?.id == voice.id {
                pendingVoice = nil
            }
            scrollToBottomToken += 1
        }
    }

    private func sendPendingImages() async {
        guard !pendingImages.isEmpty else { return }
        // 图文一次发出：发送开始时定格图片与文字，入队成功才清托盘；
        // 入队期间用户改了输入框，新文字保留不被误清。失败时图片与
        // 文字都留在输入区，可原样重试（同一 clientID 不重复入队）。
        let sendingImages = pendingImages
        let sendingDraft = draft
        let sendingOwnerID = session.me?.id
        if await vm.sendImages(
            sendingImages,
            caption: sendingDraft,
            clientID: imageDraftIdentity.string
        ), session.me?.id == sendingOwnerID {
            if pendingImages.map(\.id) == sendingImages.map(\.id) {
                pendingImages = []
                selectedPhotoItems = []
                imageDraftIdentity.reset()
            }
            if draft == sendingDraft {
                draft = ""
            }
            scrollToBottomToken += 1
        }
    }

    /// 普通慢信图片查看器：分享/收藏（存本地副本进收藏的片刻）/删单图；
    /// 阅后即焚不走这里（readerFullScreenImage 无动作）。
    /// 与长按菜单同一禁令：发送中不可转发/收藏/删除。判断看 vm 里的
    /// 当前消息而不是打开查看器时的快照——投递完成附件 id 已换、
    /// 或消息已被删时，旧查看器只看图、不给动作；点动作时再核对一次。
    @ViewBuilder
    private func chatImageViewer(_ item: ChatFullScreenImage) -> some View {
        if let snapshot = item.message, let attachmentID = item.attachmentID,
           let ownerID = session.me?.id,
           let current = vm.messages.first(where: { $0.id == snapshot.id }),
           current.imageViewerActionsAllowed(attachmentID: attachmentID) {
            let key = "chat-\(ownerID)-\(profile.id)-\(attachmentID)"
            FullScreenChatImageView(
                image: item.image,
                onShare: {
                    guard let latest = vm.messages.first(where: { $0.id == snapshot.id }),
                          latest.imageViewerActionsAllowed(attachmentID: attachmentID)
                    else { return }
                    pendingImageForward = ChatMessage(
                        id: UUID().uuidString,
                        senderId: latest.senderId,
                        recipientId: latest.recipientId,
                        content: "",
                        createdAt: latest.createdAt,
                        kindRaw: ChatMessageKind.image.rawValue,
                        images: [ChatImageAttachment(id: attachmentID)],
                        voice: nil
                    )
                    fullScreenImage = nil
                },
                isFavorite: {
                    _ = savedPhotoRevision
                    return SavedPhotosStore.isSaved(key: key, ownerID: ownerID)
                }(),
                onToggleFavorite: {
                    guard let latest = vm.messages.first(where: { $0.id == snapshot.id }),
                          latest.imageViewerActionsAllowed(attachmentID: attachmentID)
                    else { return }
                    if let data = item.image.jpegData(compressionQuality: 0.9) {
                        SavedPhotosStore.toggle(key: key, imageData: data, ownerID: ownerID)
                        savedPhotoRevision += 1
                    }
                },
                onDelete: {
                    Task {
                        do {
                            guard let latest = vm.messages.first(where: { $0.id == snapshot.id })
                            else { return }
                            try await vm.removeImage(latest, attachmentID: attachmentID)
                        } catch {
                            actionError = error.localizedDescription
                        }
                    }
                }
            )
        } else {
            FullScreenChatImageView(image: item.image)
        }
    }

    private func presentPendingImageForward() {
        guard let message = pendingImageForward else { return }
        pendingImageForward = nil
        forwardingMessage = message
    }

    private func delete(_ message: ChatMessage) async {
        do {
            try await vm.delete(message)
            await AppBadgeCenter.shared.refreshUnread()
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
            letterDraftSuppressed = true
            letterDraftSaveTask?.cancel()
            if let ownerID = session.me?.id {
                // 只清主动结束一方的本机记录，对方手机上的保留。
                await ConversationClearer.clear(ownerID: ownerID, peerID: profile.id)
            }
            session.markUserBlocked(profile.id)
            await AppBadgeCenter.shared.refreshUnread()
            dismiss()
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func block() async {
        do {
            try await API.shared.block(userId: profile.id)
            letterDraftSuppressed = true
            letterDraftSaveTask?.cancel()
            if let ownerID = session.me?.id {
                await ConversationClearer.clear(ownerID: ownerID, peerID: profile.id)
            }
            await AppBadgeCenter.shared.refreshUnread()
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

struct ForwardMessageSheet: View {
    private let sourceUserID: Int
    private let message: ChatMessage
    private let savedImageData: Data?
    private let sourceOwnerID: Int?

    init(sourceUserID: Int, message: ChatMessage) {
        self.sourceUserID = sourceUserID
        self.message = message
        savedImageData = nil
        sourceOwnerID = nil
    }

    /// 已收藏的普通慢信图片已有本机副本，不必依赖原会话仍然存在。
    init(savedImageData: Data, ownerID: Int) {
        sourceUserID = ownerID
        sourceOwnerID = ownerID
        self.savedImageData = savedImageData
        message = ChatMessage(
            id: UUID().uuidString,
            senderId: ownerID,
            recipientId: ownerID,
            content: "",
            createdAt: Date().timeIntervalSince1970 * 1_000,
            kindRaw: ChatMessageKind.image.rawValue,
            images: [],
            voice: nil
        )
    }

    private struct DeliveredForward {
        let recipientID: Int
        let message: ChatMessage
        let media: [String: Data]
    }

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var session: Session
    @State private var companions: [PublicProfile] = []
    @State private var loading = true
    @State private var confirmationTarget: PublicProfile?
    @State private var forwardingToID: Int?
    @State private var error: String?
    @State private var forwardingOwnerID: Int?
    @State private var forwardingToken: String?
    @State private var clientIDs: [Int: String] = [:]
    @State private var deliveredForward: DeliveredForward?

    private var availableCompanions: [PublicProfile] {
        companions.filter {
            $0.id != forwardingOwnerID
                && !session.locallyBlockedUserIDs.contains($0.id)
                && (deliveredForward == nil || deliveredForward?.recipientID == $0.id)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if !message.canForward {
                    // 入口已禁用，这里兜底：阅后即焚与发送中的消息不能转发。
                    Text(message.isBurnAfterRead ? "阅后即焚的信不能转发" : "正在发送，发送完成后再转发")
                        .font(Theme.F.body)
                        .foregroundStyle(Theme.C.textMuted)
                        .padding(Theme.S.xxl)
                } else if loading {
                    ProgressView()
                } else if availableCompanions.isEmpty {
                    Text("还没有可以转发的同频联系人")
                        .font(Theme.F.body)
                        .foregroundStyle(Theme.C.textMuted)
                        .padding(Theme.S.xxl)
                } else {
                    List(availableCompanions) { profile in
                        Button {
                            guard forwardingToID == nil else { return }
                            confirmationTarget = profile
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
        .onChange(of: session.me?.id) { _, ownerID in
            if ownerID != forwardingOwnerID { dismiss() }
        }
        .interactiveDismissDisabled(forwardingToID != nil)
        .confirmationDialog(
            "转发这条消息？",
            isPresented: Binding(
                get: { confirmationTarget != nil },
                set: { if !$0 { confirmationTarget = nil } }
            ),
            titleVisibility: .visible,
            presenting: confirmationTarget
        ) { profile in
            Button("转发") { confirmForward(to: profile) }
            Button("取消", role: .cancel) {}
        } message: { profile in
            Text(L10n.format("将这条消息转发给 %@。", profile.displayName))
        }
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
        guard let ownerID = session.me?.id, let token = TokenStore.token,
              sourceOwnerID == nil || sourceOwnerID == ownerID else {
            dismiss()
            return
        }
        forwardingOwnerID = ownerID
        forwardingToken = token
        do {
            let loaded = try await API.shared.companions().companions
            guard isCurrentSession(ownerID: ownerID, token: token) else { return }
            companions = loaded
        } catch {
            guard isCurrentSession(ownerID: ownerID, token: token) else { return }
            self.error = error.localizedDescription
        }
    }

    private func confirmForward(to profile: PublicProfile) {
        guard message.canForward, forwardingToID == nil else { return }
        guard let ownerID = forwardingOwnerID, let token = forwardingToken,
              isCurrentSession(ownerID: ownerID, token: token) else { return }
        guard !session.locallyBlockedUserIDs.contains(profile.id) else {
            error = L10n.string("这个人不在了")
            return
        }
        forwardingToID = profile.id
        confirmationTarget = nil
        let clientID = clientIDs[profile.id] ?? UUID().uuidString
        clientIDs[profile.id] = clientID
        Task { await forward(to: profile, ownerID: ownerID, token: token, clientID: clientID) }
    }

    private func isCurrentSession(ownerID: Int, token: String) -> Bool {
        session.me?.id == ownerID && TokenStore.token == token && !Task.isCancelled
    }

    private func requireCurrentRecipient(_ profile: PublicProfile, ownerID: Int, token: String) throws {
        guard isCurrentSession(ownerID: ownerID, token: token) else { throw CancellationError() }
        guard !session.locallyBlockedUserIDs.contains(profile.id) else {
            throw APIError.server("这个人不在了")
        }
    }

    private func forward(to profile: PublicProfile, ownerID: Int, token: String, clientID: String) async {
        defer { forwardingToID = nil }
        do {
            try requireCurrentRecipient(profile, ownerID: ownerID, token: token)
            if let deliveredForward, deliveredForward.recipientID == profile.id {
                // 服务端已经接受，重试只补本机落盘，避免重复发送。
                try await ChatLocalStore.shared.save(
                    deliveredForward.message, ownerID: ownerID, peerID: profile.id, media: deliveredForward.media
                )
                if isCurrentSession(ownerID: ownerID, token: token) { dismiss() }
                return
            }
            try await ChatLocalStore.shared.saveProfile(profile, ownerID: ownerID)
            try requireCurrentRecipient(profile, ownerID: ownerID, token: token)
            let sent: ChatMessage
            var localMedia: [String: Data] = [:]
            switch message.kind {
            case .text:
                if let reference = SharedMomentReference(
                    messageText: message.content.trimmingCharacters(in: .whitespacesAndNewlines)
                ) {
                    let detail = try await API.shared.post(id: reference.postID)
                    guard reference.canBeShared(from: detail.post),
                          !session.locallyBlockedUserIDs.contains(detail.post.userId) else {
                        throw APIError.server(L10n.string("这条片刻或附件已无法查看"))
                    }
                }
                try requireCurrentRecipient(profile, ownerID: ownerID, token: token)
                sent = try await API.shared.sendMessage(
                    to: profile.id,
                    content: message.content,
                    clientID: clientID
                )
            case .image:
                let sourceData: [Data]
                if let savedImageData {
                    guard let image = UIImage(data: savedImageData),
                          let prepared = await ChatImagePreparer.prepare(image) else {
                        throw APIError.server("这张图片暂时无法使用，请换一张")
                    }
                    sourceData = [prepared.data]
                } else {
                    sourceData = try await message.chatImages.asyncMap { image in
                        try await ChatLocalStore.shared.mediaData(
                            ownerID: ownerID,
                            peerID: sourceUserID,
                            attachmentID: image.id
                        )
                    }
                }
                var uploadIDs: [String] = []
                for data in sourceData {
                    try requireCurrentRecipient(profile, ownerID: ownerID, token: token)
                    uploadIDs.append(try await API.shared.uploadMessageMedia(
                        to: profile.id,
                        kind: .image,
                        data: data,
                        onProgress: { _ in }
                    ))
                }
                try requireCurrentRecipient(profile, ownerID: ownerID, token: token)
                sent = try await API.shared.sendImageMessage(
                    to: profile.id,
                    imageIDs: uploadIDs,
                    clientID: clientID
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
                try requireCurrentRecipient(profile, ownerID: ownerID, token: token)
                let uploadID = try await API.shared.uploadMessageMedia(
                    to: profile.id,
                    kind: .voice,
                    data: data,
                    durationMs: sourceVoice.durationMs,
                    onProgress: { _ in }
                )
                try requireCurrentRecipient(profile, ownerID: ownerID, token: token)
                sent = try await API.shared.sendVoiceMessage(
                    to: profile.id,
                    voiceID: uploadID,
                    clientID: clientID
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
                        try requireCurrentRecipient(profile, ownerID: ownerID, token: token)
                        let uploadID = try await API.shared.uploadMessageMedia(
                            to: profile.id, kind: .image, data: data, onProgress: { _ in }
                        )
                        uploadSegments.append(ChatLetterSegment(type: "image", id: uploadID))
                        sourceMedia.append(data)
                    } else if segment.isVoice, let voiceID = segment.id {
                        let data = try await ChatLocalStore.shared.mediaData(
                            ownerID: ownerID, peerID: sourceUserID, attachmentID: voiceID
                        )
                        try requireCurrentRecipient(profile, ownerID: ownerID, token: token)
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
                try requireCurrentRecipient(profile, ownerID: ownerID, token: token)
                sent = try await API.shared.sendLetterMessage(
                    to: profile.id, segments: uploadSegments, clientID: clientID
                )
                let sentMediaIDs = sent.letterSegments.compactMap { segment -> String? in
                    (segment.isImage || segment.isVoice) ? segment.id : nil
                }
                guard sentMediaIDs.count == sourceMedia.count else { throw APIError.decoding }
                localMedia = Dictionary(uniqueKeysWithValues: zip(sentMediaIDs, sourceMedia).map {
                    ($0.0, $0.1)
                })
            }
            guard isCurrentSession(ownerID: ownerID, token: token) else { return }
            deliveredForward = DeliveredForward(recipientID: profile.id, message: sent, media: localMedia)
            try await ChatLocalStore.shared.save(
                sent,
                ownerID: ownerID,
                peerID: profile.id,
                media: localMedia
            )
            if isCurrentSession(ownerID: ownerID, token: token) { dismiss() }
        } catch {
            guard isCurrentSession(ownerID: ownerID, token: token) else { return }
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

/// 慢信文字段编辑器（UITextView 封装）。
/// 不用 SwiftUI TextField(axis:.vertical)：它在换行/高度变化时会把光标
/// 重置到最前面且点选定位不可靠。UITextView 原生管理光标与选区，
/// 回车换行、点任意位置、长按选字都按系统行为走。
private struct LetterTextEditor: UIViewRepresentable {
    @Binding var text: String
    var placeholder: String
    /// 直接扩大 UITextView 的可编辑区域，以免外层 frame 只是增加不可点的空白。
    var minimumHeight: CGFloat
    /// 非 nil 且数值变化 = 一次显式聚焦请求；普通更新不改变它。
    var focusToken: Int?
    /// 数值变化 = 一次显式收键盘请求。
    var resignToken: Int
    /// 非 nil 且数值变化 = 一次寄出前强制落字请求（只发给组字段）。
    var commitToken: Int?
    var onFocus: () -> Void
    var onBlur: () -> Void
    var onComposingChange: (Bool) -> Void
    /// 落字完成回调：带令牌与编辑器最终文本，父级核对后写回并恢复寄出。
    var onCommit: (Int, String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.isScrollEnabled = false
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.font = Self.serifFont
        view.textColor = UIColor(red: 0x45 / 255, green: 0x3B / 255, blue: 0x32 / 255, alpha: 1)
        view.tintColor = UIColor(red: 0xBF / 255, green: 0x60 / 255, blue: 0x3D / 255, alpha: 1)
        view.text = text
        let label = UILabel()
        label.text = placeholder
        label.font = Self.serifFont
        label.textColor = UIColor(red: 0x73 / 255, green: 0x6B / 255, blue: 0x62 / 255, alpha: 0.65)
        label.isHidden = !text.isEmpty
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: view.topAnchor),
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor),
        ])
        context.coordinator.placeholderLabel = label
        context.coordinator.handledResignToken = resignToken
        context.coordinator.handledFocusToken = focusToken
        context.coordinator.handledCommitToken = commitToken
        if let focusToken {
            // 聚焦请求可能在编辑器创建前就发出了（插入图片/语音后
            // 新建的续写段）：创建时排队执行，不能把令牌当已处理
            // 吞掉，否则键盘不自动回来、要再点一下。
            context.coordinator.scheduleFocus(
                view, focusToken: focusToken, resignToken: resignToken
            )
        }
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        // 拼音组字（markedText）期间绝不回写 view.text：组字内容尚未
        // 同步进绑定，view.text 与 text 必然不等，回写会打断组字甚至
        // 让键盘降下。等组字落字、绑定同步后再走外部改文逻辑。
        if view.markedTextRange == nil, view.text != text {
            // 外部改文（如 AI 润色填入）时保留光标位置，不跳到最前面。
            let selection = view.selectedRange
            view.text = text
            let location = min(selection.location, (text as NSString).length)
            view.selectedRange = NSRange(location: location, length: 0)
        }
        context.coordinator.placeholderLabel?.text = placeholder
        // 组字期间不碰占位显隐的绑定判断（text 尚未同步），
        // 以编辑器实际内容为准，避免占位闪回。
        context.coordinator.placeholderLabel?.isHidden = !(view.text ?? "").isEmpty
        if let commitToken, context.coordinator.handledCommitToken != commitToken {
            context.coordinator.handledCommitToken = commitToken
            // 寄出前落字：结束组字，最终文本经回调交给父级写回，
            // 父级收到回调才寄出——握手完成，不靠定时猜同步时机。
            // updateUIView 中不直接写状态，异步回调。
            if view.markedTextRange != nil { view.unmarkText() }
            let finalText = view.text ?? ""
            DispatchQueue.main.async { [self] in
                onComposingChange(false)
                onCommit(commitToken, finalText)
            }
        }
        // 只认令牌变化：打字/刷新/onAppear 等普通更新绝不
        // become/resign，拼音组字中键盘不会被状态更新收下去。
        if context.coordinator.handledResignToken != resignToken {
            context.coordinator.handledResignToken = resignToken
            if view.isFirstResponder { view.resignFirstResponder() }
        }
        if let focusToken, context.coordinator.handledFocusToken != focusToken {
            context.coordinator.handledFocusToken = focusToken
            context.coordinator.scheduleFocus(
                view, focusToken: focusToken, resignToken: resignToken
            )
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let width = proposal.width ?? UIScreen.main.bounds.width
        let fitted = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(fitted.height, max(minimumHeight, Self.serifFont.lineHeight)))
    }

    private static var serifFont: UIFont {
        let descriptor = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .body)
            .withDesign(.serif) ?? UIFontDescriptor.preferredFontDescriptor(withTextStyle: .body)
        return UIFont(descriptor: descriptor, size: 16.5)
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: LetterTextEditor
        weak var placeholderLabel: UILabel?
        var handledFocusToken: Int?
        var handledResignToken: Int?
        var handledCommitToken: Int?

        init(_ parent: LetterTextEditor) { self.parent = parent }

        /// 排队执行一次聚焦请求。执行时双核对：聚焦令牌仍指向本段
        /// 且期间没有收键盘请求，才真正 become；否则放弃——收键盘
        /// （返回/润色/语音/寄出）或手动点了别的段之后，排队中的
        /// 聚焦绝不能把键盘弹回或抢走光标。
        func scheduleFocus(_ view: UITextView, focusToken: Int, resignToken: Int) {
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view,
                      parent.focusToken == focusToken,
                      parent.resignToken == resignToken else { return }
                if view.isFirstResponder {
                    // 已在编辑：补报 onFocus 消费这次请求（清目标），
                    // 不让旧令牌留到编辑器重建时再弹键盘。
                    parent.onFocus()
                } else {
                    view.becomeFirstResponder()
                }
            }
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            parent.onFocus()
        }

        func textViewDidChange(_ textView: UITextView) {
            placeholderLabel?.isHidden = !(textView.text ?? "").isEmpty
            // 只回报组字开始/结束（父级有变化才写状态），
            // 不随每个字母触发重渲染。
            let composing = textView.markedTextRange != nil
                && !(textView.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            parent.onComposingChange(composing)
            // 拼音组字期间不同步绑定：每敲一个字母就改 @State 会触发
            // SwiftUI 整页重渲染与草稿自动保存，组字被打断、键盘降下。
            // 落字（markedText 清空）时本方法会再被调用，那时一次同步。
            guard textView.markedTextRange == nil else { return }
            if parent.text != textView.text {
                parent.text = textView.text
            }
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            // 组字中途失焦（如点润色/语音）时把已组内容补同步进绑定，
            // 不让草稿丢字。
            if parent.text != textView.text {
                parent.text = textView.text
            }
            parent.onComposingChange(false)
            parent.onBlur()
        }
    }
}

/// 写信草稿的一段：文字 / 图片 / 语音三选一，数组顺序即信中顺序。
struct LetterDraftBlock: Identifiable {
    let id: UUID
    var text: String?
    var image: PendingChatImage?
    var voice: PendingVoiceMessage?

    init(text: String) { id = UUID(); self.text = text }
    init(image: PendingChatImage) { id = UUID(); self.image = image }
    init(voice: PendingVoiceMessage) { id = UUID(); self.voice = voice }
    // 自动草稿恢复时保留原 id，媒体文件名与段一一对应、不漂移。
    init(id: UUID, text: String) { self.id = id; self.text = text }
    init(id: UUID, image: PendingChatImage) { self.id = id; self.image = image }
    init(id: UUID, voice: PendingVoiceMessage) { self.id = id; self.voice = voice }
}

struct PendingVoiceMessage: Identifiable {
    let id = UUID()
    let data: Data
    let durationMs: Int
}

/// 输入框右侧话筒/发送的纯判定，与界面状态解耦以便单测：
/// - 无文字、无待发图片/语音、不在处理/发送中：话筒；
/// - 图片处理中（哪怕输入框还空着）：置灰发送，防误触录音让
///   语音抢在图片前面发出；处理完再按文字/待发图片状态切换；
/// - 超长：置灰发送（提示另行显示，不截断输入）；
/// - 发送/语音入队中：发送位转圈且禁用；
/// - 语音入队失败后待发语音还在、已不在发送中：发送键恢复
///   可点重试，不假转圈。
enum ChatComposerTrailingButton: Equatable {
    case microphone
    case send(isEnabled: Bool, showsSpinner: Bool)

    var isSendEnabled: Bool {
        if case .send(let isEnabled, _) = self { return isEnabled }
        return false
    }

    var showsSpinner: Bool {
        if case .send(_, let showsSpinner) = self { return showsSpinner }
        return false
    }

    static func resolve(
        draft: String,
        hasPendingImages: Bool,
        preparingImages: Bool,
        isSending: Bool,
        hasPendingVoice: Bool,
        maximumLength: Int
    ) -> ChatComposerTrailingButton {
        let content = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isSending || hasPendingVoice || preparingImages
            || hasPendingImages || !content.isEmpty
        else { return .microphone }
        if isSending {
            return .send(isEnabled: false, showsSpinner: true)
        }
        if hasPendingVoice {
            return .send(isEnabled: !preparingImages, showsSpinner: false)
        }
        let isEnabled = !preparingImages
            && content.count <= maximumLength
            && (hasPendingImages || !content.isEmpty)
        return .send(isEnabled: isEnabled, showsSpinner: false)
    }
}

private struct ChatFullScreenImage: Identifiable {
    let id = UUID()
    let image: UIImage
    /// 普通慢信图片带消息与附件 id，查看器据此收藏/删单图；
    /// 阅后即焚图片两者皆 nil，查看器不显示分享/收藏/删除。
    var message: ChatMessage? = nil
    var attachmentID: String? = nil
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
    /// 与 ownerID 成对观察到的登录令牌：入队投递时据此绑定发送账号。
    /// 只在 load/refresh 拿到 (账号, 令牌) 时更新，投递途中不跟随新账号。
    private var boundToken: String?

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
        boundToken = expectedToken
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
        if self.ownerID != ownerID {
            // 账号已变：旧账号消息不许留在新账号的列表里。
            // 在途投递不靠这里取消，它自己核对绑定令牌。
            messages = []
            hasLoadedLocal = false
            self.ownerID = ownerID
            boundToken = expectedToken
        }
        // 同一账号时不更新 boundToken：换号瞬间 session 账号可能还没
        // 更新、令牌已是新账号的，把新令牌绑到旧账号上会让旧草稿
        // 以新账号发出，同步也会把新账号消息存进旧账号目录。
        // 令牌与绑定不一致就整轮跳过，重新打开会话 load 后恢复。
        guard boundToken == expectedToken else { return }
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
            sendError = L10n.format("一条信息最多 %lld 字", Int64(Self.maximumLength))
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

    func sendImages(
        _ images: [PendingChatImage],
        caption: String = "",
        clientID: String
    ) async -> Bool {
        guard let ownerID,
              (1...ChatImagePreparer.maximumCount).contains(images.count)
        else { return false }
        let text = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= Self.maximumLength else {
            sendError = L10n.format("一条信息最多 %lld 字", Int64(Self.maximumLength))
            return false
        }
        let attachments = images.map { ChatImageAttachment(id: $0.id.uuidString.lowercased()) }
        let queued = ChatMessage.pendingImageMessage(
            id: clientID.lowercased(),
            senderId: ownerID,
            recipientId: profile.id,
            imageIDs: attachments.map(\.id),
            caption: text,
            createdAt: Date().timeIntervalSince1970 * 1_000
        )
        return await queue(
            queued,
            media: Dictionary(uniqueKeysWithValues: zip(attachments, images).map { ($0.0.id, $0.1.data) })
        )
    }

    func sendVoice(_ voice: PendingVoiceMessage) async -> Bool {
        guard let ownerID else {
            sendError = L10n.string("账号状态已变化，请重新打开会话再发送")
            return false
        }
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
    /// 阅后即焚信在投递成功前正文只在本机草稿里（重试需要），
    /// 服务端接受后立即换成灰烬占位，本机不留正文（见 deliver）。
    func sendLetter(_ blocks: [LetterDraftBlock], burnAfterRead: Bool = false) async -> Bool {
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
            sendError = L10n.format("一封信最多 %lld 字", Int64(Self.maximumLength))
            return false
        }
        let preview = segments.first(where: \.isText)?.text ?? L10n.string("[信息]")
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
            segments: segments,
            burnAfterRead: burnAfterRead ? true : nil
        )
        return await queue(queued, media: media)
    }

    func retry(_ message: ChatMessage) async {
        // 重试重新绑定当前账号：只能重试自己账号的待投递消息，
        // 换账号后旧账号的失败消息不许以新账号重试发出。
        guard let binding = ChatDeliveryBinding.make(ownerID: ownerID, token: boundToken),
              binding.owns(message),
              binding.isStillCurrent(currentToken: TokenStore.token)
        else { return }
        await deliver(message.id, binding: binding)
    }

    func delete(_ message: ChatMessage) async throws {
        guard let ownerID else { return }
        // 发送中不可删（与长按菜单/查看器同一禁令，兜底防竞态）。
        guard message.canDeleteLocally else {
            throw APIError.server("正在发送，发送完成后再删除。")
        }
        // 收到的未焚毁焚毁信不能只删本机存根——服务端副本还在，
        // 下次同步会再出现；删除即焚毁（占位 + 服务端确认）。
        if message.isBurnAfterRead, !message.isBurnPlaceholder,
           message.senderId != ownerID {
            if !(await burn(message)) {
                throw APIError.server("焚毁没有完成，这封信还密封着，稍后再试。")
            }
            return
        }
        try await ChatLocalStore.shared.delete(message, ownerID: ownerID, peerID: profile.id)
        messages.removeAll { $0.id == message.id }
        // 会话列表预览即时更新，不等下次进信息页重拉。
        TanzhenDeletionBroadcast.chatMessageDeleted(
            ownerID: ownerID, peerID: profile.id, messageID: message.id
        )
    }

    /// 删慢信里的一张图片：只删该图，信里还有内容则保留信。
    func removeImage(_ message: ChatMessage, attachmentID: String) async throws {
        guard let ownerID else { return }
        // 以当前消息为准核对发送中禁令，快照过期不算数。
        let current = messages.first(where: { $0.id == message.id }) ?? message
        guard current.imageViewerActionsAllowed(attachmentID: attachmentID) else {
            throw APIError.server("正在发送，发送完成后再删除。")
        }
        let updated = try await ChatLocalStore.shared.removeImage(
            messageID: message.id,
            attachmentID: attachmentID,
            ownerID: ownerID,
            peerID: profile.id
        )
        ChatImageLoader.evictCachedImages(
            ownerID: ownerID, peerID: profile.id, attachmentIDs: [attachmentID]
        )
        if let updated {
            if let index = messages.firstIndex(where: { $0.id == message.id }) {
                messages[index] = updated
            }
        } else {
            messages.removeAll { $0.id == message.id }
        }
        // 删单图可能改变最后一条预览（如图片张数/整条没了），同步会话列表。
        TanzhenDeletionBroadcast.chatMessageDeleted(
            ownerID: ownerID, peerID: profile.id, messageID: message.id
        )
    }

    /// 打开一封密封的阅后即焚信：从服务端领取列表里取正文，
    /// 段媒体逐个下载到内存，绝不落盘。取不到时抛错，信保持密封。
    func openBurnLetter(
        _ sealed: ChatMessage
    ) async throws -> (message: ChatMessage, media: [String: Data]) {
        guard let ownerID else { throw APIError.network }
        let pending = try await API.shared.pendingMessages(with: profile.id)
        guard let message = pending.first(where: { $0.id == sealed.id }),
              message.isBurnAfterRead
        else {
            // 服务端已经没有这封信（可能在另一台设备读完焚毁）：
            // 本机存根直接变灰烬占位，不再假装还能打开。
            _ = try? await ChatLocalStore.shared.replaceWithBurnPlaceholder(
                sealed,
                placeholder: .burned,
                burnedAt: Date().timeIntervalSince1970 * 1_000,
                ownerID: ownerID,
                peerID: profile.id
            )
            if let refreshed = try? await ChatLocalStore.shared.messages(
                ownerID: ownerID,
                peerID: profile.id
            ) {
                messages = refreshed
            }
            throw APIError.server("这封信已经不在了，可能已经化作灰烬。")
        }
        var media: [String: Data] = [:]
        for segment in message.letterSegments where segment.isImage || segment.isVoice {
            guard let attachmentID = segment.id, media[attachmentID] == nil else { continue }
            media[attachmentID] = try await API.shared.messageMediaData(
                with: profile.id,
                attachmentID: attachmentID
            )
        }
        return (message, media)
    }

    /// 焚毁一封收到的阅后即焚信：先把本机存根换成灰烬占位
    /// （含删除任何残留媒体文件与图片缓存），再通知服务端删中继副本
    /// 与段媒体。服务端确认失败不回滚本机占位——正文已不在本机，
    /// 下次收件同步凭占位补发 burn（幂等）。返回本机焚毁是否完成。
    func burn(_ message: ChatMessage) async -> Bool {
        guard let ownerID, message.isBurnAfterRead, !message.isBurnPlaceholder else {
            return false
        }
        do {
            let result = try await ChatLocalStore.shared.replaceWithBurnPlaceholder(
                message,
                placeholder: .burned,
                burnedAt: Date().timeIntervalSince1970 * 1_000,
                ownerID: ownerID,
                peerID: profile.id
            )
            ChatImageLoader.evictCachedImages(
                ownerID: ownerID,
                peerID: profile.id,
                attachmentIDs: result.removedAttachmentIDs
            )
            append(result.placeholder)
            // 预览变灰烬占位文案，会话列表即时一致。
            TanzhenDeletionBroadcast.chatMessageDeleted(
                ownerID: ownerID, peerID: profile.id, messageID: message.id
            )
        } catch {
            return false
        }
        try? await API.shared.burnMessages(from: profile.id, ids: [message.id])
        return true
    }

    private func append(_ message: ChatMessage) {
        if let index = messages.firstIndex(where: { $0.id == message.id }) {
            messages[index] = message
        } else {
            messages.append(message)
        }
        messages.sort { $0.createdAt < $1.createdAt }
    }

    /// 只在列表仍属于该账号时更新 UI：换账号后旧投递的成功/失败
    /// 不许写进新账号的聊天列表（本机落盘仍按原账号，见 deliver）。
    private func append(_ message: ChatMessage, ifOwner ownerID: Int) {
        guard self.ownerID == ownerID else { return }
        append(message)
    }

    private func queue(_ message: ChatMessage, media: [String: Data] = [:]) async -> Bool {
        // 入队即绑定发送账号（账号 + 令牌成对）：令牌已变说明账号
        // 状态变了，拒绝入队、草稿保留，绝不拿旧草稿配新令牌发。
        guard let binding = ChatDeliveryBinding.make(ownerID: ownerID, token: boundToken),
              binding.owns(message),
              binding.isStillCurrent(currentToken: TokenStore.token)
        else {
            if ownerID != nil {
                sendError = L10n.string("账号状态已变化，请重新打开会话再发送")
            }
            return false
        }
        // 入队期间置寄出状态，按钮转圈/禁用与真实状态一致；
        // 投递在后台继续，不占用这个标志。
        isSending = true
        defer { isSending = false }
        do {
            try await ChatLocalStore.shared.save(
                message,
                ownerID: binding.ownerID,
                peerID: profile.id,
                media: media
            )
            append(message, ifOwner: binding.ownerID)
            sendError = nil
            Task { [weak self] in await self?.deliver(message.id, binding: binding) }
            return true
        } catch {
            sendError = error.localizedDescription
            return false
        }
    }

    /// 投递全程绑定发送账号：每一步网络动作（每次上传、最终发送）
    /// 前核对令牌仍是入队时的令牌。上传慢时中途换账号，下一步
    /// 立即取消，消息在原账号下标记发送失败、已上传进度保留，
    /// 切回原账号可重试；不留旧令牌按原账号继续发（退出后复活
    /// 旧会话更糟）。已发出的那一步请求在发出时已带原令牌，
    /// 它成功也只落盘到原账号，不进新账号列表。
    private func deliver(_ messageID: String, binding: ChatDeliveryBinding) async {
        guard !deliveringMessageIDs.contains(messageID) else { return }
        let ownerID = binding.ownerID
        // 列表可能已切到新账号：原消息从原账号本机存档里取。
        var original = messages.first(where: { $0.id == messageID })
        if original == nil {
            original = try? await ChatLocalStore.shared.message(
                id: messageID, ownerID: ownerID, peerID: profile.id
            ) ?? nil
        }
        guard let original, original.isPendingDelivery, binding.owns(original) else { return }

        deliveringMessageIDs.insert(messageID)
        defer { deliveringMessageIDs.remove(messageID) }

        func requireCurrentBinding() throws {
            guard binding.isStillCurrent(currentToken: TokenStore.token),
                  !Task.isCancelled
            else { throw CancellationError() }
        }

        var message = original.updatingDelivery(.sending, uploadIDs: original.uploadIDs)
        do {
            try await ChatLocalStore.shared.save(message, ownerID: ownerID, peerID: profile.id)
            append(message, ifOwner: ownerID)

            let sent: ChatMessage
            var localMedia: [String: Data] = [:]
            switch message.kind {
            case .text:
                try requireCurrentBinding()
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
                if uploadIDs.count > sourceData.count { uploadIDs = [] }
                // 逐个上传、逐个落盘进度：中途换账号取消后，
                // 已传的图在原账号重试时不用重传。
                while uploadIDs.count < sourceData.count {
                    try requireCurrentBinding()
                    uploadIDs.append(try await API.shared.uploadMessageMedia(
                        to: profile.id,
                        kind: .image,
                        data: sourceData[uploadIDs.count],
                        onProgress: { _ in }
                    ))
                    message = message.updatingDelivery(.sending, uploadIDs: uploadIDs)
                    try await ChatLocalStore.shared.save(message, ownerID: ownerID, peerID: profile.id)
                    append(message, ifOwner: ownerID)
                }
                try requireCurrentBinding()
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
                    try requireCurrentBinding()
                    uploadIDs = [try await API.shared.uploadMessageMedia(
                        to: profile.id,
                        kind: .voice,
                        data: data,
                        durationMs: voice.durationMs,
                        onProgress: { _ in }
                    )]
                    message = message.updatingDelivery(.sending, uploadIDs: uploadIDs)
                    try await ChatLocalStore.shared.save(message, ownerID: ownerID, peerID: profile.id)
                    append(message, ifOwner: ownerID)
                }
                try requireCurrentBinding()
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
                if uploadIDs.count > mediaSegments.count { uploadIDs = [] }
                while uploadIDs.count < mediaSegments.count {
                    let segment = mediaSegments[uploadIDs.count]
                    try requireCurrentBinding()
                    uploadIDs.append(try await API.shared.uploadMessageMedia(
                        to: profile.id,
                        kind: segment.isVoice ? .voice : .image,
                        data: sourceData[uploadIDs.count],
                        durationMs: segment.isVoice ? segment.durationMs : nil,
                        onProgress: { _ in }
                    ))
                    message = message.updatingDelivery(.sending, uploadIDs: uploadIDs)
                    try await ChatLocalStore.shared.save(message, ownerID: ownerID, peerID: profile.id)
                    append(message, ifOwner: ownerID)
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
                try requireCurrentBinding()
                sent = try await API.shared.sendLetterMessage(
                    to: profile.id,
                    segments: uploadSegments,
                    clientID: message.id,
                    burnAfterRead: message.isBurnAfterRead
                )
                let sentMediaIDs = sent.letterSegments.compactMap { segment -> String? in
                    (segment.isImage || segment.isVoice) ? segment.id : nil
                }
                guard sentMediaIDs.count == sourceData.count else { throw APIError.decoding }
                localMedia = Dictionary(uniqueKeysWithValues: zip(sentMediaIDs, sourceData).map {
                    ($0.0, $0.1)
                })
            }

            if message.isBurnAfterRead {
                // 发送方无服务端副本，发送响应虽回显正文，本机不留：
                // 只存灰烬占位，草稿正文与段媒体文件一并删除。
                // 无法实时感知对方何时焚毁，所以寄出即占位，不等对方读完。
                let result = try await ChatLocalStore.shared.replaceWithBurnPlaceholder(
                    sent,
                    placeholder: .sent,
                    ownerID: ownerID,
                    peerID: profile.id
                )
                if sent.id != message.id {
                    // 占位已落盘，再删草稿那条（连同它的媒体文件）。
                    if let draft = try? await ChatLocalStore.shared.message(
                        id: message.id,
                        ownerID: ownerID,
                        peerID: profile.id
                    ) {
                        try? await ChatLocalStore.shared.delete(
                            draft,
                            ownerID: ownerID,
                            peerID: profile.id
                        )
                    }
                    if self.ownerID == ownerID {
                        messages.removeAll { $0.id == message.id }
                    }
                }
                ChatImageLoader.evictCachedImages(
                    ownerID: ownerID,
                    peerID: profile.id,
                    attachmentIDs: result.removedAttachmentIDs
                        + message.chatImages.map(\.id)
                        + message.letterSegments.compactMap(\.id)
                )
                append(result.placeholder, ifOwner: ownerID)
                return
            }

            try await ChatLocalStore.shared.save(
                sent,
                ownerID: ownerID,
                peerID: profile.id,
                media: localMedia
            )
            append(sent, ifOwner: ownerID)
        } catch {
            // 换账号取消也走这里：原账号下标记失败（含已上传进度），
            // 切回原账号点重试即可；新账号列表不出现这条。
            let failed = message.updatingDelivery(
                .failed,
                uploadIDs: (error as? APIError)?.invalidatesMessageMediaDraft == true ? nil : message.uploadIDs
            )
            try? await ChatLocalStore.shared.save(failed, ownerID: ownerID, peerID: profile.id)
            append(failed, ifOwner: ownerID)
        }
    }
}
