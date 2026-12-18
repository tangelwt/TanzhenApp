import SwiftUI

/// 慢信按设计稿 Letters：邮筒水彩横幅 + 收件箱/已寄出 + 信件列表。
/// 联系人管理留在「同频」，避免两个页面做同一件事。
struct MessagesView: View {
    @Binding var selectedTab: AppTab
    @EnvironmentObject private var session: Session
    @StateObject private var vm = MessagesVM()
    /// 0 = 收件箱（全部有往来的人，点进去看完整历史），1 = 已寄出（最近一封是我寄出的）。
    @State private var segment = 0
    @State private var showingWritePicker = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .center) {
                        SlowPageTitle(title: "慢信")
                        Spacer(minLength: Theme.S.sm)
                        Button {
                            showingWritePicker = true
                        } label: {
                            Image(systemName: "square.and.pencil")
                        }
                        .orangeToolbarButton(circle: true)
                        .accessibilityLabel("写一封慢信")
                    }
                    .frame(minHeight: 59)
                    .padding(.bottom, 6)
                    ConfigurableWatercolorBanner(
                        placement: .messages,
                        artwork: "WatercolorEmptyLetters",
                        title: "准备好时\n再回就好。"
                    )
                    SlowSubnav(titles: ["收件箱", "已寄出"], selection: $segment)
                        .padding(.top, 14)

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
                            HStack(spacing: Theme.S.sm) {
                                NavigationLink {
                                    ChatView(profile: conversation.profile)
                                } label: {
                                    conversationRow(conversation)
                                }
                                .buttonStyle(.plain)

                                NavigationLink {
                                    ChatView(profile: conversation.profile, directComposer: true)
                                } label: {
                                    Image(systemName: "envelope")
                                        .frame(width: 44, height: 44)
                                        .foregroundStyle(Color(hex: 0x9E5F44))
                                        .background(Color(hex: 0xF9F0E6), in: Circle())
                                        .contentShape(Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(L10n.format("给 %@ 写慢信", conversation.profile.displayName))
                            }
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
                WriteLetterPickerSheet()
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
        }
        .task(id: session.me?.id) { PushManager.shared.askGentlyIfNeeded(); await reload() }
    }

    private var visibleConversations: [Conversation] {
        vm.startedConversations.filter { conversation in
            guard !session.locallyBlockedUserIDs.contains(conversation.profile.id) else { return false }
            guard segment == 1 else { return true }
            guard let last = conversation.lastMessage, let me = session.me?.id else { return false }
            return last.senderId == me
        }
    }

    private var emptyState: some View {
        WatercolorEmptyState(
            artwork: "WatercolorEmptyLetters",
            title: segment == 1 ? "还没有寄出的信" : "还没有慢信",
            detail: segment == 1
                ? "点右上角的钢笔，给同频的人写第一封信。"
                : "去「同频」里找一位联系人，留下一句想说的话。"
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
    }

    private func conversationRow(_ conversation: Conversation) -> some View {
        HStack(spacing: 13) {
            ProfileAvatar(
                userID: conversation.profile.id,
                avatarID: conversation.profile.avatarId,
                size: 48
            )

            VStack(alignment: .leading, spacing: Theme.S.xs) {
                HStack(spacing: Theme.S.sm) {
                    Text(segment == 1
                         ? L10n.format("寄给 %@", conversation.profile.displayName)
                         : conversation.profile.displayName)
                        .font(Theme.F.name)
                        .foregroundStyle(Theme.C.text)
                    // 未打开的阅后即焚信在收件箱先露标记，预览不露正文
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
                    .font(Theme.F.caption)
                    .foregroundStyle(Color(hex: 0x736B62))
                    .lineSpacing(3)
                    .lineLimit(2)
            }

            Spacer(minLength: Theme.S.sm)

            if let lastMessage = conversation.lastMessage {
                Text(RelativeTime.of(lastMessage.date))
                    .font(Theme.F.tiny)
                    .foregroundStyle(Theme.C.textMuted)
            }
        }
        .padding(.vertical, 20)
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

/// 右上角钢笔：先选一位同频的人，再进入写信页（信纸自动聚焦）。
private struct WriteLetterPickerSheet: View {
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
                        Text("慢信是写给同频的人的。先去遇见一个人，成为同频后再写信。")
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
                                    Image(systemName: "envelope")
                                        .foregroundStyle(Theme.C.accent)
                                }
                                .padding(.vertical, 14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .overlay(alignment: .bottom) { PostRule() }
                            .accessibilityLabel(L10n.format("给 %@ 写慢信", profile.displayName))
                        }
                    }
                }
                .padding(.horizontal, Theme.S.screenH)
            }
            .background(Theme.C.bg.ignoresSafeArea())
            .navigationTitle("写给谁")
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
        loading = true
        error = nil
        do {
            let list = try await API.shared.companions()
            companions = list.companions.filter {
                !session.locallyBlockedUserIDs.contains($0.id)
            }
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
}
