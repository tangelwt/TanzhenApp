import SwiftUI

/// 消息只放已经开始的对话；联系人管理留在「同频」，避免两个页面做同一件事。
struct MessagesView: View {
    @Binding var selectedTab: AppTab
    @EnvironmentObject private var session: Session
    @StateObject private var vm = MessagesVM()

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.C.bg.ignoresSafeArea()

                if vm.loading && vm.conversations.isEmpty && !vm.hasLoadedLocal {
                    ProgressView()
                } else if let error = vm.error, vm.conversations.isEmpty, !vm.hasLoadedLocal {
                    failedState(error)
                } else if visibleConversations.isEmpty {
                    emptyState
                } else {
                    List {
                        ForEach(visibleConversations) { conversation in
                            NavigationLink {
                                ChatView(profile: conversation.profile)
                            } label: {
                                conversationRow(conversation)
                            }
                            .listRowBackground(Theme.C.surface)
                            .listRowSeparatorTint(Theme.C.borderSoft)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .refreshable {
                        guard let ownerID = session.me?.id else { return }
                        await vm.load(ownerID: ownerID)
                    }
                }
            }
            .navigationTitle("慢信")
            .navigationBarTitleDisplayMode(.inline)
        }
        .task(id: session.me?.id) {
            guard let ownerID = session.me?.id else { return }
            await vm.load(ownerID: ownerID)
        }
    }

    private var visibleConversations: [Conversation] {
        vm.startedConversations.filter { !session.locallyBlockedUserIDs.contains($0.profile.id) }
    }

    private var emptyState: some View {
        VStack(spacing: Theme.S.md) {
            Image("WatercolorEmptyLetters")
                .resizable()
                .scaledToFill()
                .frame(height: 116)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: Theme.R.card))
                .accessibilityHidden(true)
            Text("还没有慢信")
                .font(Theme.F.body)
                .foregroundStyle(Theme.C.text)
            Text("去「同频」里找一位联系人，留下一句想说的话。")
                .font(Theme.F.caption)
                .foregroundStyle(Theme.C.textMuted)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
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
                    Task {
                        guard let ownerID = session.me?.id else { return }
                        await vm.load(ownerID: ownerID)
                    }
                }
                .buttonStyle(OutlineButtonStyle())
            }
        }
        .padding(Theme.S.xxl)
    }

    private func failedState(_ error: String) -> some View {
        VStack(spacing: Theme.S.md) {
            Text(L10n.string(error))
                .font(Theme.F.body)
                .foregroundStyle(Theme.C.textMuted)
            Button("重试") {
                Task {
                    guard let ownerID = session.me?.id else { return }
                    await vm.load(ownerID: ownerID)
                }
            }
                .buttonStyle(OutlineButtonStyle())
        }
        .padding(Theme.S.xxl)
    }

    private func conversationRow(_ conversation: Conversation) -> some View {
        HStack(spacing: Theme.S.md) {
            ProfileAvatar(
                userID: conversation.profile.id,
                avatarID: conversation.profile.avatarId,
                size: 46
            )

            VStack(alignment: .leading, spacing: Theme.S.xs) {
                Text(conversation.profile.displayName)
                    .font(Theme.F.name)
                    .foregroundStyle(Theme.C.text)

                Text(conversation.lastMessage?.previewText ?? "")
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.textMuted)
                    .lineLimit(1)
            }

            Spacer(minLength: Theme.S.sm)

            if let lastMessage = conversation.lastMessage {
                Text(RelativeTime.of(lastMessage.date))
                    .font(Theme.F.tiny)
                    .foregroundStyle(Theme.C.textMuted)
            }
        }
        .padding(.vertical, Theme.S.xs)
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
