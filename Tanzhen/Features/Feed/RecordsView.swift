import SwiftUI

struct RecordsView: View {
    /// 从“我的”页进入时复用外层导航，避免嵌套 NavigationStack 让返回按钮消失。
    var embedded: Bool
    @StateObject private var vm: RecordsVM
    @State private var postPendingDeletion: Post?
    @State private var postPendingPublicVisibility: Post?
    @State private var postPendingGuestVisibility: Post?
    @EnvironmentObject private var session: Session

    init(embedded: Bool = false, initialPost: Post? = nil) {
        self.embedded = embedded
        _vm = StateObject(wrappedValue: RecordsVM(initialPost: initialPost))
    }

    var body: some View {
        Group {
            if embedded {
                recordsContent
            } else {
                NavigationStack {
                    recordsContent
                }
            }
        }
        .task(id: session.me?.id) {
            guard let ownerID = session.me?.id else { return }
            await vm.load(ownerID: ownerID)
        }
        .onReceive(NotificationCenter.default.publisher(for: .tanzhenPostDeleted)) { note in
            if let postID = TanzhenDeletionBroadcast.postID(from: note.userInfo) {
                vm.removeDeletedPost(id: postID)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .tanzhenResponseDeleted)) { note in
            if let deletion = TanzhenDeletionBroadcast.responseDeletion(from: note.userInfo) {
                vm.removeDeletedResponse(postID: deletion.postID, responseID: deletion.responseID)
            }
        }
    }

    private var recordsContent: some View {
            ZStack {
                Theme.C.bg.ignoresSafeArea()

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("我的记录")
                                .font(Theme.F.heading)
                                .foregroundStyle(Theme.C.text)
                            Text("你写下的片刻都留在这里。放到遇见里的内容，会按发布时间进入统一片刻池。")
                                .font(Theme.F.caption)
                                .foregroundStyle(Theme.C.textMuted)
                                .lineSpacing(3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, Theme.S.sm)

                        if let error = vm.error, !vm.posts.isEmpty {
                            Text(L10n.string(error))
                                .font(Theme.F.caption)
                                .foregroundStyle(Theme.C.danger)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        if vm.loading && vm.posts.isEmpty {
                            ProgressView().padding(.top, Theme.S.huge)
                        } else if let error = vm.error, vm.posts.isEmpty {
                            VStack(spacing: Theme.S.md) {
                                Text(L10n.string(error))
                                    .font(Theme.F.body)
                                    .foregroundStyle(Theme.C.textMuted)
                                    .multilineTextAlignment(.center)
                                Button("重试") {
                                    guard let ownerID = session.me?.id else { return }
                                    Task { await vm.load(ownerID: ownerID) }
                                }
                                    .buttonStyle(OutlineButtonStyle())
                            }
                            .padding(.top, Theme.S.huge)
                        } else if vm.posts.isEmpty {
                            VStack(alignment: .leading, spacing: Theme.S.md) {
                                Text("你还没有留下片刻。")
                                    .font(Theme.F.body)
                                    .foregroundStyle(Theme.C.text)
                                Text("想写的时候，去“遇见”右上角。你可以只写给自己，或放到遇见里。")
                                    .font(Theme.F.caption)
                                    .foregroundStyle(Theme.C.textMuted)
                                    .lineSpacing(4)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .card()
                            .padding(.top, Theme.S.lg)
                        } else {
                            ForEach(vm.posts) { post in
                                VStack(alignment: .leading, spacing: Theme.S.xs) {
                                    NavigationLink(value: post.id) {
                                        PostCard(post: post, showsVisibility: true)
                                    }
                                    .buttonStyle(.plain)

                                    HStack {
                                        Menu {
                                            ForEach(Visibility.allCases) { visibility in
                                                Button {
                                                    if visibility == .public, post.visibility != .public {
                                                        postPendingPublicVisibility = post
                                                    } else {
                                                        updateVisibility(post, to: visibility)
                                                    }
                                                } label: {
                                                    Label(
                                                        visibility.label,
                                                        systemImage: post.visibility == visibility
                                                            ? "checkmark"
                                                            : visibility.icon
                                                    )
                                                }
                                                .disabled(post.visibility == visibility)
                                            }
                                            if post.visibility == .public {
                                                Button {
                                                    if post.guestVisible == true {
                                                        updateVisibility(post, to: .public, guestVisible: false)
                                                    } else {
                                                        postPendingGuestVisibility = post
                                                    }
                                                } label: {
                                                    Label(
                                                        L10n.string(post.guestVisible == true ? "停止向访客展示" : "也允许未登录访客看到"),
                                                        systemImage: post.guestVisible == true ? "eye.slash" : "eye"
                                                    )
                                                }
                                            }
                                        } label: {
                                            Label(post.visibility.label, systemImage: post.visibility.icon)
                                                .font(Theme.F.caption)
                                                .foregroundStyle(Theme.C.textMuted)
                                        }
                                        .disabled(vm.updatingPostID == post.id)

                                        Spacer()

                                        Button(role: .destructive) {
                                            postPendingDeletion = post
                                        } label: {
                                            Label("删除", systemImage: "trash")
                                                .font(Theme.F.caption)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.horizontal, Theme.S.sm)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, Theme.S.screenH)
                    .padding(.bottom, Theme.S.huge)
                }
                .refreshable {
                    guard let ownerID = session.me?.id else { return }
                    await vm.load(ownerID: ownerID)
                }
            }
            .navigationDestination(for: Int.self) { id in
                PostDetailView(postId: id, source: .records)
            }
            .confirmationDialog(
                "删除这条片刻？",
                isPresented: Binding(
                    get: { postPendingDeletion != nil },
                    set: { if !$0 { postPendingDeletion = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("删除", role: .destructive) {
                    if let post = postPendingDeletion {
                        postPendingDeletion = nil
                        guard let ownerID = session.me?.id else { return }
                        Task { await vm.delete(post, ownerID: ownerID) }
                    }
                }
            } message: {
                Text("文字、图片和收到的回应都会删除，无法恢复。")
            }
            .confirmationDialog(
                "公开到遇见？",
                isPresented: Binding(
                    get: { postPendingPublicVisibility != nil },
                    set: { if !$0 { postPendingPublicVisibility = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("公开到遇见") {
                    if let post = postPendingPublicVisibility {
                        postPendingPublicVisibility = nil
                        updateVisibility(post, to: .public)
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("公开后，所有登录用户都能在遇见里看到这条片刻。原发布时间不会改变。")
            }
            .confirmationDialog(
                "也允许未登录访客看到？",
                isPresented: Binding(
                    get: { postPendingGuestVisibility != nil },
                    set: { if !$0 { postPendingGuestVisibility = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("允许访客查看") {
                    guard let post = postPendingGuestVisibility else { return }
                    postPendingGuestVisibility = nil
                    updateVisibility(post, to: .public, guestVisible: true)
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("未登录访客也能看到这条片刻。你可以随时撤回。")
            }
    }

    private func updateVisibility(_ post: Post, to visibility: Visibility, guestVisible: Bool? = nil) {
        guard let ownerID = session.me?.id else { return }
        Task { await vm.updateVisibility(post, to: visibility, ownerID: ownerID, guestVisible: guestVisible) }
    }
}

@MainActor
final class RecordsVM: ObservableObject {
    @Published var posts: [Post]
    @Published var loading = false
    @Published var error: String?
    @Published private(set) var updatingPostID: Int?
    private var activeOwnerID: Int?
    private var loadGeneration = 0

    init(initialPost: Post? = nil) {
        posts = initialPost.map { [$0] } ?? []
    }

    func load(ownerID: Int) async {
        guard ownerID > 0 else { return }
        loadGeneration += 1
        let generation = loadGeneration
        if let activeOwnerID, activeOwnerID != ownerID {
            posts = []
        }
        activeOwnerID = ownerID

        if let cached = await ContentSnapshotStore.shared.posts(ownerID: ownerID, kind: .ownPosts) {
            guard isCurrent(generation, ownerID: ownerID) else { return }
            var merged = Dictionary(uniqueKeysWithValues: cached.map { ($0.id, $0) })
            posts.forEach { merged[$0.id] = $0 }
            posts = merged.values.sorted { $0.createdAt > $1.createdAt }
        }

        loading = posts.isEmpty
        defer {
            if generation == loadGeneration, activeOwnerID == ownerID {
                loading = false
            }
        }
        do {
            let refreshed = try await API.shared.posts(scope: .mine)
            guard isCurrent(generation, ownerID: ownerID) else { return }
            posts = refreshed
            try? await ContentSnapshotStore.shared.savePosts(
                refreshed,
                ownerID: ownerID,
                kind: .ownPosts
            )
            error = nil
        } catch {
            guard isCurrent(generation, ownerID: ownerID) else { return }
            self.error = posts.isEmpty ? error.localizedDescription : nil
        }
    }

    func delete(_ post: Post, ownerID: Int) async {
        guard post.userId == ownerID else { return }
        do {
            try await API.shared.deletePost(id: post.id)
            // 统一广播：本列表、广场/好友空间、个人空间即时一致。
            TanzhenDeletionBroadcast.postDeleted(postID: post.id)
            guard activeOwnerID == ownerID else { return }
            error = nil
            await ContentSnapshotStore.shared.removePost(ownerID: ownerID, postID: post.id)
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// 删除成功广播：即时移除，并让在途刷新失效。
    /// 必须同时复位 loading，否则撞上刷新会永久转圈。
    func removeDeletedPost(id: Int) {
        loadGeneration += 1
        loading = false
        posts = posts.removingPost(id: id)
        if let ownerID = activeOwnerID {
            Task { await ContentSnapshotStore.shared.removePost(ownerID: ownerID, postID: id) }
        }
    }

    /// 删回应广播：计数与预览即时更新，在途刷新失效并复位 loading。
    func removeDeletedResponse(postID: Int, responseID: Int) {
        loadGeneration += 1
        loading = false
        posts = posts.removingResponse(postID: postID, responseID: responseID)
    }

    func updateVisibility(_ post: Post, to visibility: Visibility, ownerID: Int, guestVisible: Bool? = nil) async {
        guard updatingPostID == nil,
              post.visibility != visibility || (guestVisible != nil && guestVisible != post.guestVisible) else { return }
        updatingPostID = post.id
        defer {
            if updatingPostID == post.id {
                updatingPostID = nil
            }
        }
        do {
            let updated = try await API.shared.updatePostVisibility(id: post.id, visibility: visibility, guestVisible: guestVisible)
            guard activeOwnerID == ownerID else { return }
            loadGeneration += 1
            loading = false
            if let index = posts.firstIndex(where: { $0.id == updated.id }) {
                posts[index] = updated
            }
            try? await ContentSnapshotStore.shared.savePosts(
                posts,
                ownerID: ownerID,
                kind: .ownPosts
            )
            await ContentSnapshotStore.shared.removePostDetail(ownerID: ownerID, postID: post.id)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func isCurrent(_ generation: Int, ownerID: Int) -> Bool {
        generation == loadGeneration && activeOwnerID == ownerID && !Task.isCancelled
    }
}
