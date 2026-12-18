import SwiftUI

struct TodayView: View {
    @EnvironmentObject var session: Session
    @StateObject private var vm = FeedVM()
    @State private var composing = false

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.C.bg.ignoresSafeArea()

                ScrollView {
                    LazyVStack(spacing: Theme.S.lg) {
                        header

                        if vm.loading && vm.posts.isEmpty {
                            ProgressView().padding(.top, Theme.S.huge)
                        } else if let error = vm.error, vm.posts.isEmpty {
                            VStack(spacing: Theme.S.md) {
                                Text(L10n.string(error))
                                    .font(Theme.F.body)
                                    .foregroundStyle(Theme.C.textMuted)
                                    .multilineTextAlignment(.center)
                                Button("重试") { Task { await vm.load() } }
                                    .buttonStyle(OutlineButtonStyle())
                            }
                            .padding(.top, Theme.S.huge)
                        } else if vm.posts.isEmpty {
                            Text("这里还很安静，第一句话可以是你的。")
                                .font(Theme.F.body)
                                .foregroundStyle(Theme.C.textMuted)
                                .padding(.top, Theme.S.huge)
                        } else {
                            ForEach(vm.posts) { post in
                                NavigationLink(value: post.id) {
                                    PostCard(post: post)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(L10n.format("%@写的内容", post.authorDisplayName))
                            }
                        }

                        // 刻意不做无限加载：今天的内容看完就是看完了
                        if !vm.posts.isEmpty {
                            Text("看完了。回去生活吧。")
                                .font(Theme.F.caption)
                                .foregroundStyle(Theme.C.textMuted)
                                .padding(.vertical, Theme.S.xxl)
                        }
                    }
                    .padding(.horizontal, Theme.S.screenH)
                    .padding(.bottom, Theme.S.huge)
                }
                .refreshable { await vm.load() }

                writeButton
            }
            .navigationDestination(for: Int.self) { id in
                PostDetailView(postId: id)
            }
            .sheet(isPresented: $composing) {
                ComposeView(defaultMood: session.todayMood) {
                    Task { await vm.load() }
                }
            }
        }
        .task { await vm.load() }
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

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("🌿 探真").font(Theme.F.heading).foregroundStyle(Theme.C.text)
                Spacer()
            }
            Text("在这里，慢慢做真实的自己。")
                .font(Theme.F.caption)
                .foregroundStyle(Theme.C.textMuted)
        }
        .padding(.top, Theme.S.sm)
        .padding(.bottom, Theme.S.sm)
    }

    private var writeButton: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                Button {
                    composing = true
                } label: {
                    HStack(spacing: Theme.S.sm) {
                        Image(systemName: "pencil")
                        Text("写下今天")
                    }
                    .font(Theme.F.button)
                    .foregroundStyle(.white)
                    .padding(.vertical, 13)
                    .padding(.horizontal, 22)
                    .background(Theme.C.accentBtn)
                    .clipShape(Capsule())
                    .shadow(color: Color.black.opacity(0.12), radius: 10, y: 4)
                }
                .accessibilityLabel("写下今天")
                .accessibilityIdentifier("composeButton")
                .padding(.trailing, Theme.S.xl)
                .padding(.bottom, Theme.S.xl)
            }
        }
    }
}

@MainActor
final class FeedVM: ObservableObject {
    @Published var posts: [Post] = []
    @Published var loading = false
    @Published var error: String?
    private var loadGeneration = 0

    func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        loading = true
        defer {
            if generation == loadGeneration { loading = false }
        }
        do {
            let refreshed = try await API.shared.posts(scope: .today)
            guard generation == loadGeneration, !Task.isCancelled else { return }
            posts = refreshed
            error = nil
        } catch {
            guard generation == loadGeneration, !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
    }

    /// 删除广播：即时移除/更新，在途刷新失效并复位 loading 不转圈。
    func removeDeletedPost(id: Int) {
        loadGeneration += 1
        loading = false
        posts = posts.removingPost(id: id)
    }

    func removeDeletedResponse(postID: Int, responseID: Int) {
        loadGeneration += 1
        loading = false
        posts = posts.removingResponse(postID: postID, responseID: responseID)
    }
}

// MARK: - 卡片

struct PostCard: View {
    let post: Post
    var showsVisibility = false
    @EnvironmentObject private var session: Session

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                ProfileAvatar(
                    userID: post.userId,
                    avatarID: showsVisibility ? session.me?.avatarId : post.authorAvatarId,
                    size: 40
                )
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: Theme.S.xs) {
                        Text(showsVisibility ? (session.me?.displayName ?? L10n.string("我")) : post.authorDisplayName)
                            .font(Theme.F.name)
                            .foregroundStyle(Theme.C.text)

                        if let mood = post.mood, !mood.isEmpty {
                            Text(L10n.string(mood))
                                .font(Theme.F.tiny)
                                .foregroundStyle(Theme.C.textSoft)
                                .padding(.vertical, 2)
                                .padding(.horizontal, 7)
                                .background(Theme.moodColor(for: mood).opacity(0.28))
                                .clipShape(Capsule())
                        }
                    }
                    HStack(spacing: 5) {
                        Text(RelativeTime.of(post.date))
                        // 只有作者自己的记录页标记可见范围，避免把其他人的片刻变成状态标签。
                        if showsVisibility {
                            Image(systemName: post.visibility.icon).font(.system(size: 9))
                            Text(post.visibility.label)
                        }
                    }
                    .font(Theme.F.tiny)
                    .foregroundStyle(Theme.C.textMuted)
                }
                Spacer()
            }
            .padding(.bottom, 11)

            if !post.content.isEmpty {
                // 与广场正文一致：原生选中复制（长按跳选择、拖把手蓝高亮）。
                // 正文轻点不再进详情，进详情点卡片其余区域。
                SelectableText(text: post.content)
            }

            if let video = post.video {
                PostVideoView(postID: post.id, video: video, allowsShare: post.visibility == .public)
                    .padding(.top, 13)
            }

            if !post.postImages.isEmpty {
                PostImagesView(postID: post.id, images: post.postImages, allowsShare: post.visibility == .public)
                    .padding(.top, 13)
            }

            // 卡片不放不可验证的“理解 / 回应”样板。只有服务端确实保存过的轻回应才显示计数；
            // 认真回应的正文和当前可见的真实互动都在详情页里。
            if post.actualReactionCount > 0 {
                Label("\(post.actualReactionCount) 个理解", systemImage: "heart")
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.textMuted)
                    .padding(.top, Theme.S.lg)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 19)
        .padding(.bottom, 6)
        .overlay(alignment: .bottom) { PostRule() }
        .contentShape(Rectangle())
    }
}
