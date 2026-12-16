import SwiftUI

/// 从认识卡进入的个人空间：陌生人只预览最近三条公开片刻，同频后可看完整可见内容。
struct PublicMomentsView: View {
    let publicID: String
    let displayName: String

    @EnvironmentObject private var session: Session
    @State private var moments: PublicMoments?
    @State private var loading = true
    @State private var error: String?
    @State private var activeLoadKey = ""
    @State private var loadGeneration = 0

    var body: some View {
        ZStack {
            Theme.C.bg.ignoresSafeArea()

            if loading {
                ProgressView()
            } else if let moments {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Theme.S.lg) {
                        header(moments.profile)

                        if moments.posts.isEmpty {
                            Text(L10n.string(moments.access == .preview
                                ? "ta 暂时没有公开到遇见的片刻。"
                                : "ta 暂时没有对你可见的片刻。"))
                                .font(Theme.F.caption)
                                .foregroundStyle(Theme.C.textMuted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .card()
                        } else {
                            ForEach(moments.posts) { post in
                                EncounterPostCard(post: post, allowsAvatarNavigation: false)
                            }
                        }
                    }
                    .padding(.horizontal, Theme.S.screenH)
                    .padding(.vertical, Theme.S.lg)
                }
                .refreshable { await load() }
            } else {
                VStack(spacing: Theme.S.md) {
                    Text(L10n.string(error ?? "暂时打不开 ta 的片刻"))
                        .font(Theme.F.body)
                        .foregroundStyle(Theme.C.textMuted)
                    Button("重试") { Task { await load() } }
                        .buttonStyle(OutlineButtonStyle())
                }
            }
        }
        .navigationTitle(L10n.format("%@的片刻", displayName))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(session.me?.id ?? 0):\(publicID)") { await load() }
    }

    private func header(_ profile: PublicProfile) -> some View {
        HStack(spacing: Theme.S.md) {
            ProfileAvatar(userID: profile.id, avatarID: profile.avatarId, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(profile.displayName)
                    .font(Theme.F.heading)
                    .foregroundStyle(Theme.C.text)
                Text(L10n.string(moments?.access == .preview
                    ? "同频前可看最近 3 条公开片刻"
                    : "公开和对你可见的片刻"))
                    .font(Theme.F.tiny)
                    .foregroundStyle(Theme.C.textMuted)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func load() async {
        guard let ownerID = session.me?.id else { return }
        let loadKey = "\(ownerID):\(TanzhenPublicID.normalized(publicID))"
        loadGeneration += 1
        let generation = loadGeneration
        if activeLoadKey != loadKey {
            activeLoadKey = loadKey
            moments = nil
            error = nil
        }
        if moments == nil,
           let cached = await ContentSnapshotStore.shared.publicMoments(
               ownerID: ownerID,
               publicID: publicID
           ) {
            guard isCurrent(generation, key: loadKey) else { return }
            moments = cached
        }

        loading = moments == nil
        defer {
            if generation == loadGeneration, activeLoadKey == loadKey {
                loading = false
            }
        }
        do {
            let refreshed = try await API.shared.publicMoments(publicID: publicID)
            guard isCurrent(generation, key: loadKey) else { return }
            moments = refreshed
            try? await ContentSnapshotStore.shared.savePublicMoments(
                refreshed,
                ownerID: ownerID,
                publicID: publicID
            )
            error = nil
        } catch APIError.notFound(let message) {
            guard isCurrent(generation, key: loadKey) else { return }
            moments = nil
            self.error = message
            await ContentSnapshotStore.shared.removePublicMoments(
                ownerID: ownerID,
                publicID: publicID
            )
        } catch {
            guard isCurrent(generation, key: loadKey) else { return }
            self.error = moments == nil ? error.localizedDescription : nil
        }
    }

    private func isCurrent(_ generation: Int, key: String) -> Bool {
        generation == loadGeneration && activeLoadKey == key && !Task.isCancelled
    }
}
