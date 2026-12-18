import SwiftUI

/// 信息：会话列表（微信式），点进去是气泡聊天流。
/// 未读数只记在本机并显示红点，绝不向对方显示已读回执。
/// 联系人管理留在「同频」，避免两个页面做同一件事。
struct MessagesView: View {
    @Binding var selectedTab: AppTab
    /// 点系统通知直达会话时由 RootView 写入对方 id，消费后清掉。
    @Binding var pendingChatPeerID: Int?
    @EnvironmentObject private var session: Session
    @StateObject private var vm = MessagesVM()
    @ObservedObject private var badgeCenter = AppBadgeCenter.shared
    @State private var showingWritePicker = false
    @State private var routedProfile: PublicProfile?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .center) {
                        SlowPageTitle(title: "信息")
                        Spacer(minLength: Theme.S.sm)
                        Button {
                            showingWritePicker = true
                        } label: {
                            Image(systemName: "square.and.pencil")
                        }
                        .orangeToolbarButton(circle: true)
                        .accessibilityLabel("发信息")
                    }
                    .frame(minHeight: 59)
                    .padding(.bottom, 6)
                    ConfigurableWatercolorBanner(
                        placement: .messages,
                        artwork: "WatercolorEmptyLetters",
                        title: "想说话时\n直接发就好。"
                    )
                    .padding(.bottom, 6)

                    if vm.loading && vm.conversations.isEmpty && !vm.hasLoadedLocal {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.top, Theme.S.huge)
                    } else if let error = vm.error, vm.conversations.isEmpty, !vm.hasLoadedLocal {
                        failedState(error)
                            .frame(maxWidth: .infinity)
                    } else if visibleConversations.isEmpty {
                        emptyState
                            .padding(.top, Theme.S.sm)
                    } else {
                        ForEach(visibleConversations) { conversation in
                            NavigationLink {
                                ChatView(profile: conversation.profile)
                            } label: {
                                conversationRow(conversation)
                            }
                            .buttonStyle(.plain)
                            .overlay(alignment: .bottom) { PostRule() }
                        }
                    }
                }
                .padding(.horizontal, Theme.S.screenH)
            }
            .tabScrollMargins()
            .refreshable { await reload() }
            .tabBackdrop()
            .sheet(isPresented: $showingWritePicker) {
                WriteMessagePickerSheet()
            }
            .navigationDestination(item: $routedProfile) { profile in
                ChatView(profile: profile)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
        }
        .task(id: session.me?.id) {
            explainForLegacyUserIfOnMessagesTab()
            await reload()
            await consumePendingChatRoute()
        }
        .onChange(of: selectedTab) { _, tab in
            // 老用户补问推送权限的时机：真正打开「信息」页时说明一次，
            // 从未问过新流程才问，拒绝不再追问。TabView 可能预创建
            // 本页，不能一进 App 就弹窗。
            if tab == .messages {
                PushManager.shared.explainForLegacyUserIfNeeded()
                // 进入信息页重拉会话列表，不依赖推送是否送达；
                // 关了系统通知权限的用户靠这里和红点知道有新信息。
                Task { await reload() }
            }
        }
        .onChange(of: badgeCenter.refreshGeneration) { _, _ in
            // 红点全量刷新后会话列表同步重拉，与红点同源。
            Task { await reload() }
        }
        .onChange(of: pendingChatPeerID) { _, peerID in
            guard peerID != nil else { return }
            Task { await consumePendingChatRoute() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .tanzhenChatMessageDeleted)) { note in
            // 删消息/删单图/焚毁后预览即时更新，不等下次进信息页。
            guard let deletion = TanzhenDeletionBroadcast.chatMessageDeletion(from: note.userInfo),
                  deletion.ownerID == session.me?.id else { return }
            Task { await vm.refreshPreview(ownerID: deletion.ownerID, peerID: deletion.peerID) }
        }
    }

    private func explainForLegacyUserIfOnMessagesTab() {
        if selectedTab == .messages {
            PushManager.shared.explainForLegacyUserIfNeeded()
        }
    }

    private var visibleConversations: [Conversation] {
        vm.startedConversations.filter {
            !session.locallyBlockedUserIDs.contains($0.profile.id)
        }
    }

    /// 点信息系统通知：尽量直达对应会话；本机还没这个人的资料时
    /// 先同步再找，实在找不到就停在信息列表（不假装打开了）。
    private func consumePendingChatRoute() async {
        guard let peerID = pendingChatPeerID else { return }
        pendingChatPeerID = nil
        // 路由绑账号：同步期间换了账号就丢弃，不能在新账号下
        // 打开旧通知指向的会话；被拉黑的人也不直达。
        guard let ownerID = session.me?.id,
              let expectedToken = TokenStore.token,
              !session.locallyBlockedUserIDs.contains(peerID) else { return }
        await reload()
        guard session.me?.id == ownerID, TokenStore.token == expectedToken else { return }
        if let conversation = vm.conversations.first(where: { $0.profile.id == peerID }) {
            routedProfile = conversation.profile
            return
        }
        if let list = try? await API.shared.companions(),
           session.me?.id == ownerID, TokenStore.token == expectedToken,
           let profile = list.companions.first(where: { $0.id == peerID }) {
            routedProfile = profile
        }
    }

    private var emptyState: some View {
        WatercolorEmptyState(
            artwork: "WatercolorEmptyLetters",
            title: "还没有信息",
            detail: "去「同频」里找一位联系人，留下一句想说的话。"
        ) {
            Button("去同频") {
                selectedTab = .companions
            }
            .buttonStyle(OutlineButtonStyle())

            if let error = vm.error {
                Text(L10n.format("新消息暂时没有同步：%@", error))
                    .font(Theme.F.tiny)
                    .foregroundStyle(Theme.C.textMuted)
                    .multilineTextAlignment(.center)
                Button("重试同步") {
                    Task { await reload() }
                }
                .buttonStyle(OutlineButtonStyle())
            }
        }
    }

    private func failedState(_ error: String) -> some View {
        VStack(spacing: Theme.S.md) {
            Text(L10n.string(error))
                .font(Theme.F.body)
                .foregroundStyle(Theme.C.textMuted)
            Button("重试") {
                Task { await reload() }
            }
                .buttonStyle(OutlineButtonStyle())
        }
        .padding(Theme.S.xxl)
    }

    private func reload() async {
        guard let ownerID = session.me?.id else { return }
        await vm.load(ownerID: ownerID)
        await AppBadgeCenter.shared.refreshUnread()
    }

    private func conversationRow(_ conversation: Conversation) -> some View {
        let unread = badgeCenter.unreadByPeer[conversation.profile.id] ?? 0
        return HStack(spacing: 13) {
            ProfileAvatar(
                userID: conversation.profile.id,
                avatarID: conversation.profile.avatarId,
                size: 48
            )

            VStack(alignment: .leading, spacing: Theme.S.xs) {
                HStack(spacing: Theme.S.sm) {
                    Text(conversation.profile.displayName)
                        .font(Theme.F.name)
                        .foregroundStyle(Theme.C.text)
                    // 未打开的阅后即焚信先露标记，预览不露正文
                    // （previewText 对焚毁信只返回标记文案）。
                    if let last = conversation.lastMessage,
                       last.isBurnAfterRead, !last.isBurnPlaceholder {
                        Label("阅后即焚", systemImage: "flame")
                            .font(Theme.F.tiny)
                            .foregroundStyle(Theme.C.accentDeep)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Theme.C.accentSoft, in: Capsule())
                    }
                }

                Text(conversation.lastMessage?.previewText ?? "")
                    .font(unread > 0 ? Theme.F.caption.weight(.semibold) : Theme.F.caption)
                    .foregroundStyle(unread > 0 ? Theme.C.text : Color(hex: 0x736B62))
                    .lineSpacing(3)
                    .lineLimit(1)
            }

            Spacer(minLength: Theme.S.sm)

            VStack(alignment: .trailing, spacing: 6) {
                if let lastMessage = conversation.lastMessage {
                    Text(RelativeTime.of(lastMessage.date))
                        .font(Theme.F.tiny)
                        .foregroundStyle(Theme.C.textMuted)
                }
                if unread > 0 {
                    Text(unread > 99 ? "99+" : "\(unread)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .frame(minWidth: 20, minHeight: 20)
                        .background(Theme.C.danger, in: Capsule())
                        .accessibilityLabel(L10n.format("%lld 条未读信息", Int64(unread)))
                }
            }
        }
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

@MainActor
private final class MessagesVM: ObservableObject {
    @Published var conversations: [Conversation] = []
    @Published var loading = false
    @Published var error: String?
    @Published private(set) var hasLoadedLocal = false
    private var activeOwnerID: Int?
    private var loadGeneration = 0

    var startedConversations: [Conversation] {
        conversations.filter { $0.lastMessage != nil }
    }

    func load(ownerID: Int) async {
        guard ownerID > 0, let expectedToken = TokenStore.token else { return }
        loadGeneration += 1
        let generation = loadGeneration
        if activeOwnerID != ownerID {
            activeOwnerID = ownerID
            conversations = []
            hasLoadedLocal = false
        }

        loading = true
        error = nil
        defer {
            if generation == loadGeneration, activeOwnerID == ownerID {
                loading = false
            }
        }

        var profiles = (try? await ChatLocalStore.shared.profiles(ownerID: ownerID)) ?? []
        await publish(
            profiles: profiles,
            ownerID: ownerID,
            generation: generation,
            expectedToken: expectedToken
        )
        guard isCurrent(generation, ownerID: ownerID, expectedToken: expectedToken) else { return }
        hasLoadedLocal = true

        var networkError: String?
        do {
            let remote = try await API.shared.conversations()
            guard isCurrent(generation, ownerID: ownerID, expectedToken: expectedToken) else { return }
            profiles = remote.map(\.profile)
            for profile in profiles {
                try? await ChatLocalStore.shared.saveProfile(profile, ownerID: ownerID)
                guard isCurrent(generation, ownerID: ownerID, expectedToken: expectedToken) else { return }
            }
            try await ChatInbox.shared.sync(ownerID: ownerID, expectedToken: expectedToken)
        } catch is CancellationError {
            return
        } catch {
            networkError = error.localizedDescription
        }

        await publish(
            profiles: profiles,
            ownerID: ownerID,
            generation: generation,
            expectedToken: expectedToken
        )
        guard isCurrent(generation, ownerID: ownerID, expectedToken: expectedToken) else { return }
        // 本地成功读到“空列表”也是有效状态；后台同步失败不能把它改成错误页。
        error = hasLoadedLocal ? nil : networkError
    }

    /// 只刷新一个会话的预览（删消息广播）：重读本机最后一条并重排。
    /// 让在途全量加载失效并复位 loading，旧 publish 不许把已删
    /// 消息的预览写回来，也不永久转圈；资料部分下次 reload 补齐。
    func refreshPreview(ownerID: Int, peerID: Int) async {
        guard activeOwnerID == ownerID else { return }
        loadGeneration += 1
        let generation = loadGeneration
        loading = false
        let lastMessages = (try? await ChatLocalStore.shared.lastMessages(ownerID: ownerID)) ?? [:]
        guard generation == loadGeneration, activeOwnerID == ownerID else { return }
        conversations = conversations.updatingLastMessage(lastMessages[peerID], forPeerID: peerID)
        hasLoadedLocal = true
    }

    private func publish(
        profiles: [PublicProfile],
        ownerID: Int,
        generation: Int,
        expectedToken: String
    ) async {
        let lastMessages = (try? await ChatLocalStore.shared.lastMessages(ownerID: ownerID)) ?? [:]
        guard isCurrent(generation, ownerID: ownerID, expectedToken: expectedToken) else { return }
        conversations = profiles
            .map { Conversation(profile: $0, lastMessage: lastMessages[$0.id]) }
            .sorted {
                ($0.lastMessage?.createdAt ?? 0) > ($1.lastMessage?.createdAt ?? 0)
            }
    }

    private func isCurrent(_ generation: Int, ownerID: Int, expectedToken: String) -> Bool {
        generation == loadGeneration
            && activeOwnerID == ownerID
            && TokenStore.token == expectedToken
            && !Task.isCancelled
    }
}

/// 右上角钢笔：先选一位同频的人，再直达聊天输入框。
private struct WriteMessagePickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var session: Session
    @State private var companions: [PublicProfile] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if loading {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.top, Theme.S.huge)
                    } else if let error {
                        VStack(spacing: Theme.S.md) {
                            Text(L10n.string(error))
                                .font(Theme.F.body)
                                .foregroundStyle(Theme.C.textMuted)
                                .multilineTextAlignment(.center)
                            Button("重试") { Task { await load() } }
                                .buttonStyle(OutlineButtonStyle())
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, Theme.S.huge)
                    } else if companions.isEmpty {
                        Text("信息是发给同频的人的。先去遇见一个人，成为同频后再发信息。")
                            .font(Theme.F.body)
                            .foregroundStyle(Theme.C.textMuted)
                            .lineSpacing(4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .card()
                    } else {
                        ForEach(companions) { profile in
                            NavigationLink {
                                ChatView(profile: profile, directComposer: true)
                            } label: {
                                HStack(spacing: 14) {
                                    ProfileAvatar(userID: profile.id, avatarID: profile.avatarId, size: 48)
                                    Text(profile.displayName)
                                        .font(Theme.F.name)
                                        .foregroundStyle(Theme.C.text)
                                    Spacer(minLength: 0)
                                    Image(systemName: "message")
                                        .foregroundStyle(Theme.C.accent)
                                }
                                .padding(.vertical, 14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .overlay(alignment: .bottom) { PostRule() }
                            .accessibilityLabel(L10n.format("给 %@ 发信息", profile.displayName))
                        }
                    }
                }
                .padding(.horizontal, Theme.S.screenH)
            }
            .background(Theme.C.bg.ignoresSafeArea())
            .navigationTitle("发给谁")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(Theme.C.textMuted)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(Theme.R.sheet)
        .task { await load() }
    }

    private func load() async {
        // 与同频/信息列表同一绑定：换账号后旧请求结果丢弃。
        guard let ownerID = session.me?.id,
              let expectedToken = TokenStore.token else {
            loading = false
            return
        }
        loading = true
        error = nil
        do {
            let list = try await API.shared.companions()
            guard session.me?.id == ownerID, TokenStore.token == expectedToken else { return }
            companions = list.companions.filter {
                !session.locallyBlockedUserIDs.contains($0.id)
            }
        } catch is CancellationError {
            return
        } catch {
            guard session.me?.id == ownerID, TokenStore.token == expectedToken else { return }
            self.error = error.localizedDescription
        }
        loading = false
    }
}
