import SwiftUI

/// 消息只放已经开始的对话；联系人管理留在「同频」，避免两个页面做同一件事。
struct MessagesView: View {
    @Binding var selectedTab: AppTab
    @EnvironmentObject private var session: Session
    @StateObject private var vm = MessagesVM()

    var body: some View {
        NavigationStack {
            Group {
                if vm.loading && vm.conversations.isEmpty && !vm.hasLoadedLocal {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error = vm.error, vm.conversations.isEmpty, !vm.hasLoadedLocal {
                    failedState(error)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if visibleConversations.isEmpty {
                    ScrollView {
                        emptyState
                            .padding(.horizontal, Theme.S.screenH)
                            .padding(.top, Theme.S.sm)
                    }
                    .tabScrollMargins()
                    .refreshable { await reload() }
                } else {
                    List {
                        ForEach(visibleConversations) { conversation in
                            NavigationLink {
                                ChatView(profile: conversation.profile)
                            } label: {
                                conversationRow(conversation)
                            }
                            .listRowBackground(Theme.C.bg)
                            .listRowSeparatorTint(Theme.C.border)
                            .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .tabScrollMargins()
                    .refreshable { await reload() }
                }
            }
            .tabBackdrop()
            .navigationTitle("慢信")
            .navigationBarTitleDisplayMode(.inline)
        }
        .task(id: session.me?.id) { await reload() }
    }

    private var visibleConversations: [Conversation] {
        vm.startedConversations.filter { !session.locallyBlockedUserIDs.contains($0.profile.id) }
    }

    private var emptyState: some View {
        WatercolorEmptyState(
            artwork: "WatercolorEmptyLetters",
            title: "还没有慢信",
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
    }

    private func conversationRow(_ conversation: Conversation) -> some View {
        HStack(spacing: 13) {
            ProfileAvatar(
                userID: conversation.profile.id,
                avatarID: conversation.profile.avatarId,
                size: 48
            )

            VStack(alignment: .leading, spacing: Theme.S.xs) {
                Text(conversation.profile.displayName)
                    .font(Theme.F.name)
                    .foregroundStyle(Theme.C.text)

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
