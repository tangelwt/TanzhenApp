import SwiftUI
import UIKit

/// 「遇见」是已登录探真人共享的公开片刻流。
/// 是否同频不改变公开片刻的可见性；任一方向拉黑后，双方才不再互相看见。
struct MeetView: View {
    @EnvironmentObject private var session: Session
    @Binding var pendingReplyID: Int
    @Binding var pendingIntent: String
    let openRecognitionCard: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(TodayEncounterPause.storageKey) private var encounterPauseDays = Data()
    @StateObject private var vm = EncounterVM()
    @State private var composing = false
    @State private var resumedReply: GuestReplyHandoff?
    @State private var currentDay = Date()
    /// 0 = 广场（公开片刻），1 = 好友空间（仅同频好友可见的片刻）。
    @State private var segment = 0
    /// 横幅点进去的提问历史；带上当天这道题，接口失败时回退它的单题详情。
    @State private var dailyQuestionHistory: DailyQuestion?
    /// 格式筛选（设计稿 Show moments）：默认全部，不持久化，每次进遇见都是全部。
    @State private var formatFilter: MomentFormatFilter = .all
    @State private var showingFormatFilter = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .center) {
                        SlowPageTitle(title: "遇见")
                        Spacer(minLength: Theme.S.sm)
                        Button {
                            composing = true
                        } label: {
                            Label("写片刻", systemImage: "square.and.pencil")
                                .labelStyle(.titleAndIcon)
                        }
                        .orangeToolbarButton()
                        .accessibilityLabel("写下一段片刻")
                    }
                    .frame(minHeight: 59)
                    .padding(.bottom, 6)
                    if encounterIsPaused {
                        pausedContent
                            .padding(.top, Theme.S.sm)
                    } else {
                        SlowQuestionBanner { daily in dailyQuestionHistory = daily }
                        HStack(spacing: 0) {
                            SlowSubnav(titles: ["广场", "好友空间"], selection: $segment)
                            Button {
                                showingFormatFilter = true
                            } label: {
                                Image(systemName: "slider.horizontal.3")
                                    .font(.system(size: 18, weight: .regular))
                                    .foregroundStyle(formatFilter == .all ? Theme.C.textSoft : Theme.C.accent)
                                    .frame(width: 44, height: 48)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("显示片刻")
                        }
                        .padding(.top, 14)
                        momentPool
                        if needsIntroductionCard {
                            introductionPrompt
                                .padding(.top, Theme.S.lg)
                        }
                    }
                }
                .padding(.horizontal, Theme.S.screenH)
            }
            .tabScrollMargins()
            .refreshable { await reload() }
            .tabBackdrop()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showingFormatFilter) {
                formatFilterSheet
                    .presentationDetents([.height(340)])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $composing) {
                ComposeView(defaultMood: nil) {
                    Task { await reload() }
                }
            }
            .navigationDestination(item: $dailyQuestionHistory) { daily in
                DailyQuestionHistoryView(fallback: daily, isGuest: false, onReply: nil)
            }
            .navigationDestination(item: $resumedReply) { reply in
                if reply.intent.isEmpty {
                    GuestAuthorHandoffView(postID: reply.postID)
                } else {
                    PostDetailView(
                        postId: reply.postID, source: .encounter, focusReplyOnAppear: true,
                        allowCachedContent: false, guestReplyIntent: reply.intent
                    )
                }
            }
        }
        .task(id: session.me?.id) { await reload() }
        .task(id: pendingReplyID) {
            guard pendingReplyID > 0 else { return }
            resumedReply = GuestReplyHandoff(postID: pendingReplyID, intent: pendingIntent)
            pendingReplyID = 0
            pendingIntent = ""
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in currentDay = Date() }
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
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { currentDay = Date() }
        }
    }

    private var encounterIsPaused: Bool {
        TodayEncounterPause.isActive(for: session.me?.id, in: encounterPauseDays, now: currentDay)
    }

    private var pausedContent: some View {
        VStack(alignment: .leading, spacing: Theme.S.md) {
            Text("今日已满").font(Theme.F.heading)
            Text("遇见已暂停，明天会自动恢复。")
                .font(Theme.F.caption)
                .foregroundStyle(Theme.C.textMuted)
            Button("恢复遇见") {
                guard let ownerID = session.me?.id else { return }
                encounterPauseDays = TodayEncounterPause.setting(false, for: ownerID, in: encounterPauseDays, now: currentDay)
                Task { await reload() }
            }
            .buttonStyle(OutlineButtonStyle())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    @ViewBuilder
    private var momentPool: some View {
        if vm.loading && currentPosts.isEmpty && !vm.hasSnapshot {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.top, Theme.S.huge)
        } else if let error = currentError, currentPosts.isEmpty, !vm.hasSnapshot {
            loadError(error)
        } else if currentPosts.isEmpty {
            emptyState
            if let error = currentError {
                refreshError(error)
            }
        } else {
            ForEach(currentPosts) { post in
                timelinePost(post)
            }

            if let error = currentError {
                refreshError(error)
            }

            Text(segment == 1 ? "好友空间先读到这里。慢慢来，不用一直往下刷。" : "今天先读到这里。这里没有热榜，也不需要一直往下刷。")
                .font(Theme.F.caption)
                .foregroundStyle(Theme.C.textMuted)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
                .padding(.vertical, Theme.S.xl)
        }
    }

    @ViewBuilder
    private func timelinePost(_ post: Post) -> some View {
        if vm.isOwn(post) {
            EncounterPostCard(post: post, allowsAvatarNavigation: false, isOwn: true, allowsSharing: segment == 0) {
                Task { await vm.deleteOwnPost(post) }
            }
        } else {
            VStack(alignment: .leading, spacing: Theme.S.sm) {
                EncounterPostCard(post: post, allowsSharing: segment == 0)

                if let reasons = post.matchReasons?.filter({ !$0.isEmpty }), !reasons.isEmpty {
                    Label(
                        L10n.format("推荐给你：%@", reasons.map { L10n.string($0) }.joined(separator: " · ")),
                        systemImage: "leaf"
                    )
                        .font(Theme.F.tiny)
                        .foregroundStyle(Theme.C.textMuted)
                        .padding(.horizontal, Theme.S.sm)
                }
            }
        }
    }

    private var needsIntroductionCard: Bool {
        session.me?.needsRegistrationCard == true
    }

    private var introductionPrompt: some View {
        VStack(alignment: .leading, spacing: Theme.S.md) {
            Label("也留一张认识卡吧", systemImage: "person.text.rectangle")
                .font(Theme.F.name)
                .foregroundStyle(Theme.C.text)
            Text("片刻让人读到你的此刻；认识卡让想靠近的人知道该怎样和你相处。")
                .font(Theme.F.caption)
                .foregroundStyle(Theme.C.textMuted)
                .lineSpacing(4)
            Button("去填写认识卡", action: openRecognitionCard)
            .buttonStyle(OutlineButtonStyle())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func loadError(_ error: String) -> some View {
        VStack(spacing: Theme.S.md) {
            Text(L10n.string(error))
                .font(Theme.F.body)
                .foregroundStyle(Theme.C.textMuted)
                .multilineTextAlignment(.center)
            Button("重试") { Task { await reload() } }
                .buttonStyle(OutlineButtonStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Theme.S.huge)
    }

    private func refreshError(_ error: String) -> some View {
        HStack(spacing: Theme.S.sm) {
            Text(L10n.format("有些片刻暂时没加载出来：%@", error))
                .font(Theme.F.tiny)
                .foregroundStyle(Theme.C.textMuted)
            Spacer()
            Button("重试") { Task { await reload() } }
                .font(Theme.F.caption)
                .foregroundStyle(Theme.C.accent)
        }
        .card(padding: Theme.S.md)
    }

    private func reload() async {
        guard let ownerID = session.me?.id else { return }
        await vm.load(ownerID: ownerID)
    }

    @AppStorage(MutedAuthorsStore.storageKey) private var mutedAuthors = Data()

    private var currentPosts: [Post] {
        let source = segment == 1 ? vm.friendPosts : vm.timelinePosts
        let mutedIDs = session.me.map { MutedAuthorsStore.ids(for: $0.id, in: mutedAuthors) } ?? []
        return source.filter {
            !session.locallyBlockedUserIDs.contains($0.userId)
                && !mutedIDs.contains($0.userId)
                && formatFilter.matches($0)
        }
    }

    private var currentError: String? {
        segment == 1 ? vm.friendError : vm.poolError
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: Theme.S.sm) {
            if formatFilter != .all {
                Text("这个格式下暂时没有片刻。")
                    .font(Theme.F.body)
                    .foregroundStyle(Theme.C.text)
                Text("换个格式看看，或者回到全部慢慢读。")
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.textMuted)
                    .lineSpacing(4)
                Button("显示全部格式") { formatFilter = .all }
                    .buttonStyle(OutlineButtonStyle())
                    .padding(.top, Theme.S.xs)
            } else {
            Text(segment == 1 ? "好友空间还很安静。" : "这里暂时很安静。")
                .font(Theme.F.body)
                .foregroundStyle(Theme.C.text)
            Text(segment == 1
                 ? "同频好友写给彼此看的片刻会出现在这里。先去广场遇见一个人，或写一段只给同频好友看的话。"
                 : "不是每一刻都需要被立刻看见。晚一点再来，或先写下属于你的这一刻。")
                .font(Theme.F.caption)
                .foregroundStyle(Theme.C.textMuted)
                .lineSpacing(4)
            Button("写下一段片刻") { composing = true }
                .buttonStyle(OutlineButtonStyle())
                .padding(.top, Theme.S.xs)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .padding(.top, Theme.S.lg)
    }

    /// 设计稿 Show moments：底部 sheet，衬线标题 + 关闭 X，选项行 + 选中打勾。
    private var formatFilterSheet: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("显示片刻")
                    .font(Theme.F.heading)
                    .foregroundStyle(Theme.C.text)
                Spacer()
                Button {
                    showingFormatFilter = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.C.textSoft)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
            }
            .padding(.bottom, Theme.S.sm)

            ForEach(MomentFormatFilter.allCases, id: \.self) { option in
                if option != .all {
                    Rectangle().fill(Theme.C.border).frame(height: 1)
                }
                Button {
                    formatFilter = option
                    showingFormatFilter = false
                } label: {
                    HStack {
                        Text(L10n.string(option.title))
                            .font(Theme.F.body)
                            .foregroundStyle(Theme.C.text)
                        Spacer()
                        if formatFilter == option {
                            Image(systemName: "checkmark")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.C.accent)
                        }
                    }
                    .frame(minHeight: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(formatFilter == option ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.S.xl)
        .padding(.top, Theme.S.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.C.bg)
    }
}

/// 遇见格式筛选：本地按帖子图片/视频字段分，不改服务端。
enum MomentFormatFilter: CaseIterable {
    case all, textOnly, photos, videos

    var title: String {
        switch self {
        case .all: return "全部格式"
        case .textOnly: return "纯文字"
        case .photos: return "图片"
        case .videos: return "视频"
        }
    }

    func matches(_ post: Post) -> Bool {
        let hasPhotos = !(post.images?.isEmpty ?? true)
        let hasVideo = post.video != nil
        switch self {
        case .all: return true
        case .textOnly: return !hasPhotos && !hasVideo
        case .photos: return hasPhotos
        case .videos: return hasVideo
        }
    }
}

struct GuestReplyHandoff: Hashable {
    let postID: Int
    let intent: String
}

struct GuestEncounterView: View {
    let onSignIn: () -> Void
    let onProfile: (Int) -> Void
    let onReply: (Int) -> Void

    @Environment(\.scenePhase) private var scenePhase
    @State private var moments: [GuestMoment] = []
    @State private var loading = true
    @State private var failed = false
    @State private var loadGeneration = 0
    /// 横幅点进去的提问历史；游客列表只含向访客开放的题。
    @State private var dailyQuestionHistory: DailyQuestion?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .center) {
                        SlowPageTitle(title: "遇见")
                        Spacer(minLength: Theme.S.sm)
                        Button("注册或登录", action: onSignIn)
                            .orangeToolbarButton()
                    }
                    .frame(minHeight: 59)
                    .padding(.bottom, 6)
                    SlowQuestionBanner { daily in
                        // 游客也先看历史列表（只含开放题）；今天这道未开放时，
                        // 列表页仍留注册回应入口，不把人直接推去注册。
                        dailyQuestionHistory = daily
                    }
                    .padding(.bottom, Theme.S.sm)

                    if loading {
                        ProgressView().frame(maxWidth: .infinity)
                    } else if failed {
                        Text("访客片刻暂时无法加载。")
                            .font(Theme.F.body)
                            .foregroundStyle(Theme.C.textSoft)
                        Button("重试") { Task { await load() } }
                            .buttonStyle(OutlineButtonStyle())
                    } else if moments.isEmpty {
                        Text("暂时没有向访客开放的片刻。")
                            .font(Theme.F.body)
                            .foregroundStyle(Theme.C.textSoft)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .card()
                    } else {
                        ForEach(moments) { moment in
                            momentCard(moment)
                        }
                    }
                }
                .padding(.horizontal, Theme.S.screenH)
                .padding(.bottom, Theme.S.huge)
            }
            .background(Theme.C.bg.ignoresSafeArea())
            .refreshable { await load() }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
        }
        .navigationDestination(item: $dailyQuestionHistory) { daily in
            DailyQuestionHistoryView(fallback: daily, isGuest: true, onReply: onReply)
        }
        .task(id: scenePhase) {
            if scenePhase == .active { await load() }
        }
    }

    private func momentCard(_ moment: GuestMoment) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            NavigationLink {
                VStack(spacing: Theme.S.lg) {
                    ProfileAvatar(userID: 0, avatarID: moment.authorAvatarID, size: 72)
                        .accessibilityHidden(true)
                    Text(moment.authorNickname ?? L10n.string("探真人"))
                        .font(Theme.F.heading)
                    Button("登录后可以查看认识卡") { onProfile(moment.id) }
                        .buttonStyle(PrimaryButtonStyle())
                }
                .padding(Theme.S.xl)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(Theme.C.bg)
                .navigationTitle("认识卡")
            } label: {
                HStack(spacing: Theme.S.md) {
                    ProfileAvatar(userID: 0, avatarID: moment.authorAvatarID, size: 40)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Theme.S.xs) {
                        Text(moment.authorNickname ?? L10n.string("探真人"))
                            .font(Theme.F.name)
                        Text(RelativeTime.of(moment.date))
                            .font(Theme.F.tiny)
                            .foregroundStyle(Theme.C.textMuted)
                    }
                }
                .foregroundStyle(Theme.C.text)
            }
            .buttonStyle(.plain)
            if !moment.content.isEmpty {
                SelectableText(text: moment.content)
            }
            ForEach(moment.images ?? []) { image in
                GuestMomentImage(postID: moment.id, imageID: image.id)
            }
            Button { onReply(moment.id) } label: {
                Label("回应", systemImage: "bubble.left")
                    .reactionChip(active: false)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 19)
        .padding(.bottom, 6)
        .overlay(alignment: .bottom) { PostRule() }
    }

    private func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        moments = []
        loading = true
        failed = false
        defer { if loadGeneration == generation { loading = false } }
        do {
            let result = try await API.shared.guestMoments()
            guard loadGeneration == generation, !Task.isCancelled else { return }
            moments = result
        } catch is CancellationError {
            return
        } catch {
            guard loadGeneration == generation, !Task.isCancelled else { return }
            failed = true
        }
    }
}

private struct GuestAuthorHandoffView: View {
    let postID: Int
    @Environment(\.dismiss) private var dismiss
    @State private var authorID: String?
    @State private var error: String?

    var body: some View {
        Group {
            if let authorID {
                PublicProfileView(publicId: authorID, requestSource: .encounter)
            } else if let error {
                VStack(spacing: Theme.S.md) {
                    Text(L10n.string(error))
                    Button("返回") { dismiss() }
                        .buttonStyle(OutlineButtonStyle())
                }
                .padding(Theme.S.lg)
            } else {
                ProgressView()
            }
        }
        .task {
            do {
                let post = try await API.shared.post(id: postID).post
                if let publicID = post.authorPublicId, !publicID.isEmpty {
                    authorID = publicID
                } else {
                    error = "暂时无法查看认识卡"
                }
            } catch is CancellationError {
                return
            } catch let failure {
                error = failure.localizedDescription
            }
        }
    }
}

private struct GuestMomentImage: View {
    let postID: Int
    let imageID: Int
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                // 设计稿 .moment-media：统一长方形裁切，点开看原规格。
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity)
                    .aspectRatio(350.0 / 193.0, contentMode: .fit)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: Theme.R.button))
                    .accessibilityLabel("片刻图片")
            }
        }
        .task(id: imageID) {
            if let cached = PostImageRepository.cachedImage(postID: postID, imageID: imageID) {
                image = cached
                return
            }
            guard let loaded = try? await PostImageRepository.shared.image(
                postID: postID, imageID: imageID, guestVisible: true
            ), !Task.isCancelled else { return }
            image = loaded
        }
    }
}

struct EncounterPostCard: View {
    let post: Post
    var allowsAvatarNavigation = true
    var isOwn = false
    var allowsSharing = true
    var onDelete: (() -> Void)?

    @EnvironmentObject private var session: Session
    @AppStorage(SavedMomentsStore.storageKey) private var savedMoments = Data()
    @State private var understood: Bool
    @State private var reactionCount: Int
    @State private var comments: [Response]
    @State private var sending = false
    @State private var feedback: String?
    @State private var showingDeleteConfirmation = false
    @State private var showingOptions = false
    @State private var shareAfterOptions = false
    @State private var showingShare = false
    @State private var showingReportConfirmation = false
    @State private var profileDestination: String?
    @State private var showingDetailFromBodyTap = false
    @AppStorage(MutedAuthorsStore.storageKey) private var mutedAuthors = Data()

    init(
        post: Post,
        allowsAvatarNavigation: Bool = true,
        isOwn: Bool = false,
        allowsSharing: Bool = true,
        onDelete: (() -> Void)? = nil
    ) {
        self.post = post
        self.allowsAvatarNavigation = allowsAvatarNavigation
        self.isOwn = isOwn
        self.allowsSharing = allowsSharing
        self.onDelete = onDelete
        _understood = State(initialValue: post.hasViewerUnderstood)
        _reactionCount = State(initialValue: post.actualReactionCount)
        _comments = State(initialValue: post.visibleComments)
    }

    private var responseCount: Int { max(post.messageCount ?? 0, comments.count) }
    private var previewComments: [Response] { EncounterCommentPreview.items(from: comments) }
    private var canShare: Bool {
        allowsSharing && session.me != nil && post.visibility == .public && !session.locallyBlockedUserIDs.contains(post.userId)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            preview

            HStack(spacing: 24) {
                Button {
                    Task { await understand() }
                } label: {
                    Label(
                        reactionCount > 0 ? L10n.format("理解 %lld", Int64(reactionCount)) : L10n.string("理解"),
                        systemImage: understood ? "heart.fill" : "heart"
                    )
                    .reactionChip(active: understood)
                }
                .buttonStyle(.plain)
                .disabled(sending)

                NavigationLink {
                    detailDestination(focusReply: !isOwn)
                } label: {
                    Label(
                        responseCount > 0 ? L10n.format("回应 %lld", Int64(responseCount)) : L10n.string("回应"),
                        systemImage: "bubble.left"
                    )
                        .reactionChip(active: responseCount > 0)
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)

                if !isOwn, let ownerID = session.me?.id {
                    let saved = SavedMomentsStore.ids(for: ownerID, in: savedMoments).contains(post.id)
                    Button {
                        savedMoments = SavedMomentsStore.toggling(post.id, for: ownerID, in: savedMoments)
                    } label: {
                        Label(L10n.string(saved ? "取消收藏片刻" : "收藏片刻"), systemImage: saved ? "bookmark.fill" : "bookmark")
                            .labelStyle(.iconOnly)
                            .reactionChip(active: saved)
                    }
                    .buttonStyle(.plain)
                }
            }

            if responseCount > 0 {
                VStack(alignment: .leading, spacing: Theme.S.sm) {
                    ForEach(previewComments) { comment in
                        commentPreview(comment)
                    }

                    NavigationLink {
                        detailDestination(focusReply: false)
                    } label: {
                        HStack(spacing: Theme.S.xs) {
                            Text(responseCount > previewComments.count
                                 ? L10n.format("查看全部 %lld 条回应", Int64(responseCount))
                                 : L10n.format("查看 %lld 条回应", Int64(responseCount)))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .font(Theme.F.tiny)
                        .foregroundStyle(Theme.C.accent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            if let feedback {
                Text(L10n.string(feedback))
                    .font(Theme.F.tiny)
                    .foregroundStyle(Theme.C.textMuted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 19)
        .padding(.bottom, 6)
        .overlay(alignment: .bottom) { PostRule() }
        .onChange(of: post.actualReactionCount) { _, count in
            reactionCount = count
        }
        .onChange(of: post.hasViewerUnderstood) { _, value in
            understood = value
        }
        .onChange(of: post.visibleComments) { _, fresh in
            comments = fresh
        }
        .confirmationDialog("删除这条片刻？", isPresented: $showingDeleteConfirmation, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                onDelete?()
            }
        } message: {
            Text("文字、图片和收到的回应都会删除，无法恢复。")
        }
        .sheet(isPresented: $showingOptions, onDismiss: {
            if shareAfterOptions {
                shareAfterOptions = false
                showingShare = true
            }
        }) {
            optionsSheet
                .presentationDetents([.height(canShare ? 420 : 360)])
                .presentationDragIndicator(.hidden)
        }
        .sheet(isPresented: $showingShare) {
            if canShare, let reference = SharedMomentReference(postID: post.id) {
                MomentShareSheet(reference: reference)
            }
        }
        .confirmationDialog("举报这条内容？", isPresented: $showingReportConfirmation, titleVisibility: .visible) {
            Button("确定举报", role: .destructive) { Task { await reportPost() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("举报是匿名的，对方不会知道是谁举报的。我们会人工查看。")
        }
        .navigationDestination(item: $profileDestination) { publicID in
            PublicProfileView(publicId: publicID, requestSource: .encounter)
        }
        .navigationDestination(isPresented: $showingDetailFromBodyTap) {
            detailDestination(focusReply: false)
        }
    }

    /// 设计稿 Moment options：底部 sheet，衬线标题 + 关闭 X，图标行 + 分隔线。
    private var optionsSheet: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("片刻选项")
                    .font(Theme.F.heading)
                    .foregroundStyle(Theme.C.text)
                Spacer()
                Button {
                    showingOptions = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.C.textSoft)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
            }
            .padding(.bottom, Theme.S.sm)

            if canShare {
                optionRow(icon: "square.and.arrow.up", title: L10n.string("分享片刻")) {
                    shareAfterOptions = true
                    showingOptions = false
                }
                optionDivider
            }

            if isOwn {
                if let publicID = session.me?.publicId, !publicID.isEmpty {
                    optionRow(icon: "person", title: L10n.string("查看我的认识卡")) {
                        showingOptions = false
                        profileDestination = publicID
                    }
                    optionDivider
                }
                saveOptionRow
                if onDelete != nil {
                    optionDivider
                    optionRow(icon: "trash", title: L10n.string("删除片刻"), isDanger: true) {
                        showingOptions = false
                        showingDeleteConfirmation = true
                    }
                }
            } else {
                if let publicID = post.authorPublicId, !publicID.isEmpty {
                    optionRow(icon: "person", title: L10n.string("查看认识卡")) {
                        showingOptions = false
                        profileDestination = publicID
                    }
                    optionDivider
                }
                saveOptionRow
                optionDivider
                optionRow(
                    icon: "speaker.slash",
                    title: L10n.format("在遇见中静音 %@", post.authorDisplayName)
                ) {
                    if let ownerID = session.me?.id {
                        mutedAuthors = MutedAuthorsStore.muting(
                            MutedAuthor(id: post.userId, name: post.authorDisplayName),
                            for: ownerID,
                            in: mutedAuthors
                        )
                        feedback = L10n.format("已静音 %@，可在设置里取消", post.authorDisplayName)
                    }
                    showingOptions = false
                }
                optionDivider
                optionRow(icon: "flag", title: L10n.string("举报这条内容"), isDanger: true) {
                    showingOptions = false
                    showingReportConfirmation = true
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.S.xl)
        .padding(.top, Theme.S.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.C.bg)
    }

    @ViewBuilder
    private var saveOptionRow: some View {
        if let ownerID = session.me?.id {
            let saved = SavedMomentsStore.ids(for: ownerID, in: savedMoments).contains(post.id)
            optionRow(
                icon: saved ? "bookmark.fill" : "bookmark",
                title: L10n.string(saved ? "取消收藏片刻" : "收藏片刻")
            ) {
                savedMoments = SavedMomentsStore.toggling(post.id, for: ownerID, in: savedMoments)
                showingOptions = false
            }
        }
    }

    private func optionRow(icon: String, title: String, isDanger: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Theme.S.md) {
                Image(systemName: icon)
                    .font(.system(size: 18))
                    .frame(width: 24)
                Text(title)
                    .font(Theme.F.body)
                Spacer(minLength: 0)
            }
            .foregroundStyle(isDanger ? Theme.C.danger : Theme.C.text)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var optionDivider: some View {
        Divider().overlay(Theme.C.borderSoft)
    }

    private func reportPost() async {
        do {
            try await API.shared.report(postId: post.id, reason: "用户举报")
            feedback = L10n.string("举报已收到，我们会人工查看。")
        } catch {
            feedback = error.localizedDescription
        }
    }

    private func commentPreview(_ comment: Response) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            commentAuthor(comment)

            Text("：")
                .font(Theme.F.caption)
                .foregroundStyle(Theme.C.textSoft)

            NavigationLink {
                detailDestination(focusReply: false)
            } label: {
                Text(commentPreviewMessage(comment))
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.textSoft)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: Theme.S.sm)

            Text(RelativeTime.of(comment.date))
                .font(Theme.F.tiny)
                .foregroundStyle(Theme.C.textMuted)
                .lineLimit(1)
                .fixedSize()
        }
    }

    private func commentPreviewMessage(_ comment: Response) -> String {
        if let name = comment.replyToAuthorDisplayName {
            return L10n.format("回复 %@：%@", name, comment.message ?? "")
        }
        return comment.message ?? ""
    }

    @ViewBuilder
    private func commentAuthor(_ comment: Response) -> some View {
        if let publicID = comment.authorPublicId, !publicID.isEmpty {
            NavigationLink {
                PublicProfileView(publicId: publicID, requestSource: .encounter)
            } label: {
                HStack(spacing: 5) {
                    ProfileAvatar(userID: comment.userId, avatarID: comment.authorAvatarId, size: 28)
                    Text(comment.authorDisplayName)
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.accent)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.format("查看 %@ 的认识卡", comment.authorDisplayName))
        } else {
            HStack(spacing: 5) {
                ProfileAvatar(userID: comment.userId, avatarID: comment.authorAvatarId, size: 28)
                Text(comment.authorDisplayName)
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.accent)
            }
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: Theme.S.md) {
                if isOwn {
                    NavigationLink {
                        RecordsView(embedded: true)
                    } label: {
                        identity
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("进入我的空间")
                } else if allowsAvatarNavigation, let publicID = post.authorPublicId {
                    NavigationLink {
                        PublicProfileView(publicId: publicID, requestSource: .encounter)
                    } label: {
                        identity
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.format("查看 %@ 的认识卡", post.authorDisplayName))
                } else {
                    identity
                }
                Spacer()
                Button {
                    showingOptions = true
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.C.textSoft)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("片刻选项")
            }
            .padding(.bottom, 11)

            if !post.content.isEmpty {
                // 正文点按进详情、长按原生选中复制：单点手势挂在
                // UITextView 上且不吞触摸，与长按选区靠时长区分。
                SelectableText(text: post.content, onTap: { showingDetailFromBodyTap = true })
            }

            if let video = post.video {
                PostVideoView(postID: post.id, video: video, allowsShare: canShare)
                    .padding(.top, Theme.S.md)
            }

            if !post.postImages.isEmpty {
                PostImagesView(postID: post.id, images: post.postImages, allowsShare: canShare)
                    .padding(.top, 13)
            }

        }
    }

    @ViewBuilder
    private func detailDestination(focusReply: Bool) -> some View {
        PostDetailView(
            postId: post.id,
            authorPublicId: post.authorPublicId,
            source: isOwn ? .records : .encounter,
            focusReplyOnAppear: focusReply,
            allowsSharing: allowsSharing
        )
    }

    private var identity: some View {
        HStack(alignment: .top, spacing: 12) {
            ProfileAvatar(
                userID: post.userId,
                avatarID: isOwn ? session.me?.avatarId : post.authorAvatarId,
                size: 40
            )
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: Theme.S.xs) {
                    Text(isOwn ? (session.me?.displayName ?? L10n.string("我")) : post.authorDisplayName)
                        .font(Theme.F.name)
                        .foregroundStyle(Theme.C.text)

                    if isOwn {
                        Text("我")
                            .font(Theme.F.tiny)
                            .foregroundStyle(Theme.C.accent)
                            .padding(.vertical, 2)
                            .padding(.horizontal, 6)
                            .background(Theme.C.accentSoft)
                            .clipShape(Capsule())
                    }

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
                Text(RelativeTime.of(post.date))
                    .font(Theme.F.tiny)
                    .foregroundStyle(Theme.C.textMuted)
            }
        }
    }

    private func understand() async {
        sending = true
        defer { sending = false }
        do {
            if understood {
                try await API.shared.removeUnderstanding(postId: post.id)
                understood = false
                reactionCount = max(0, reactionCount - 1)
                feedback = L10n.string("已取消理解")
            } else {
                _ = try await API.shared.respond(postId: post.id, type: "understand")
                understood = true
                reactionCount += 1
                feedback = L10n.string("已表达理解")
            }
        } catch {
            feedback = error.localizedDescription
        }
    }

}

enum EncounterPostPool {
    static func merged(encounterPosts: [Post], ownPosts: [Post]) -> [Post] {
        let visibleOwnPosts = ownPosts.filter {
            $0.visibility == .public
        }
        return (encounterPosts + visibleOwnPosts).sorted { left, right in
            left.createdAt != right.createdAt ? left.createdAt > right.createdAt : left.id > right.id
        }
    }
}

@MainActor
private final class EncounterVM: ObservableObject {
    @Published var posts: [Post] = []
    @Published var companionPosts: [Post] = []
    @Published var ownPosts: [Post] = []
    @Published var loading = false
    @Published var error: String?
    @Published var ownPostsError: String?
    @Published var companionError: String?
    @Published private(set) var hasSnapshot = false
    private var activeOwnerID: Int?
    private var didLoadSnapshot = false
    private var loadGeneration = 0
    var timelinePosts: [Post] {
        EncounterPostPool.merged(encounterPosts: posts, ownPosts: ownPosts)
    }

    var poolError: String? {
        error ?? ownPostsError
    }

    /// 好友空间：同频好友发的仅同频可见帖 + 自己发的同类帖，去重后按时间排。
    var friendPosts: [Post] {
        var merged = Dictionary(uniqueKeysWithValues: companionPosts.map { ($0.id, $0) })
        for post in ownPosts where post.visibility == .companions {
            merged[post.id] = post
        }
        return merged.values.sorted {
            $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : $0.id > $1.id
        }
    }

    var friendError: String? {
        companionError ?? ownPostsError
    }

    func isOwn(_ post: Post) -> Bool {
        ownPosts.contains { $0.id == post.id }
    }

    func load(ownerID: Int) async {
        guard ownerID > 0 else { return }
        loadGeneration += 1
        let generation = loadGeneration
        if activeOwnerID != ownerID {
            activeOwnerID = ownerID
            didLoadSnapshot = false
            hasSnapshot = false
            posts = []
            companionPosts = []
            ownPosts = []
        }

        loading = true
        error = nil
        ownPostsError = nil
        defer {
            if generation == loadGeneration, activeOwnerID == ownerID {
                loading = false
            }
        }

        if !didLoadSnapshot {
            async let cachedEncounters = ContentSnapshotStore.shared.posts(
                ownerID: ownerID,
                kind: .encounters
            )
            async let cachedOwnPosts = ContentSnapshotStore.shared.posts(
                ownerID: ownerID,
                kind: .ownPosts
            )
            let cached = await (cachedEncounters, cachedOwnPosts)
            guard isCurrent(generation, ownerID: ownerID) else { return }
            if let cachedPosts = cached.0 {
                posts = cachedPosts
                hasSnapshot = true
            }
            if let cachedPosts = cached.1 {
                ownPosts = cachedPosts
                hasSnapshot = true
            }
            didLoadSnapshot = true
        }

        async let encounterRequest = API.shared.encounters()
        async let ownPostsRequest = API.shared.posts(scope: .mine)
        async let companionRequest = API.shared.companionFeed()

        do {
            let loadedPosts = try await encounterRequest
            guard isCurrent(generation, ownerID: ownerID) else { return }
            posts = loadedPosts
            error = nil
            hasSnapshot = true
            try? await ContentSnapshotStore.shared.savePosts(
                loadedPosts,
                ownerID: ownerID,
                kind: .encounters
            )
        } catch is CancellationError {
            return
        } catch {
            guard isCurrent(generation, ownerID: ownerID) else { return }
            // 已有本机快照时，后台刷新失败不能把网络错误重新塞回页面。
            self.error = hasSnapshot ? nil : error.localizedDescription
        }

        do {
            let loadedCompanions = try await companionRequest
            guard isCurrent(generation, ownerID: ownerID) else { return }
            companionPosts = loadedCompanions
            companionError = nil
        } catch is CancellationError {
            return
        } catch {
            guard isCurrent(generation, ownerID: ownerID) else { return }
            companionError = companionPosts.isEmpty ? error.localizedDescription : nil
        }

        do {
            let loadedOwnPosts = try await ownPostsRequest
            guard isCurrent(generation, ownerID: ownerID) else { return }
            ownPosts = loadedOwnPosts
            ownPostsError = nil
            hasSnapshot = true
            try? await ContentSnapshotStore.shared.savePosts(
                loadedOwnPosts,
                ownerID: ownerID,
                kind: .ownPosts
            )
        } catch is CancellationError {
            return
        } catch {
            guard isCurrent(generation, ownerID: ownerID) else { return }
            ownPostsError = hasSnapshot ? nil : error.localizedDescription
        }
    }

    private func isCurrent(_ generation: Int, ownerID: Int) -> Bool {
        generation == loadGeneration && activeOwnerID == ownerID && !Task.isCancelled
    }

    func deleteOwnPost(_ post: Post) async {
        guard let ownerID = activeOwnerID, post.userId == ownerID else { return }
        do {
            try await API.shared.deletePost(id: post.id)
            // 统一广播：本页三列表、记录、个人空间即时一致。
            // 广播会同步回到 removeDeletedPost（含 loading 复位）。
            TanzhenDeletionBroadcast.postDeleted(postID: post.id)
            guard activeOwnerID == ownerID else { return }
            ownPostsError = nil
            await ContentSnapshotStore.shared.removePost(ownerID: ownerID, postID: post.id)
        } catch {
            ownPostsError = error.localizedDescription
        }
    }

    /// 删除成功广播：三个列表一并移除，并让在途刷新失效。
    /// 必须同时复位 loading：在途 load 的 defer 因 generation 已变
    /// 不再复位，漏了这里删片刻撞上刷新会永久转圈。
    func removeDeletedPost(id: Int) {
        loadGeneration += 1
        loading = false
        posts = posts.removingPost(id: id)
        ownPosts = ownPosts.removingPost(id: id)
        companionPosts = companionPosts.removingPost(id: id)
        if let ownerID = activeOwnerID {
            Task { await ContentSnapshotStore.shared.removePost(ownerID: ownerID, postID: id) }
        }
    }

    /// 删回应广播：卡片预览评论与回应计数即时更新；
    /// 同样让在途刷新失效并复位 loading，旧响应不许把回应放回来。
    func removeDeletedResponse(postID: Int, responseID: Int) {
        loadGeneration += 1
        loading = false
        posts = posts.removingResponse(postID: postID, responseID: responseID)
        ownPosts = ownPosts.removingResponse(postID: postID, responseID: responseID)
        companionPosts = companionPosts.removingResponse(postID: postID, responseID: responseID)
    }
}


extension DailyQuestion: Identifiable {}

/// 每日一问提问历史：横幅点进来，最新在上，点某道题进现有帖子详情。
/// 接口失败（或登录用户拿到空列表）时原地回退横幅当天这道题的单题详情，
/// 与改版前行为一致，不把人留在错误页。游客列表只含向访客开放的题；
/// 今天这道未开放时，页首留注册回应入口。
private struct DailyQuestionHistoryView: View {
    let fallback: DailyQuestion
    let isGuest: Bool
    let onReply: ((Int) -> Void)?

    @State private var posts: [DailyQuestion]?
    @State private var fellBack = false
    @State private var loadGeneration = 0
    /// 慢客厅官方账号资料（只为作者行头像）：每日一问接口不下发作者头像，
    /// 登录用户按官方探真 ID 查一次资料拿 avatarId；游客头像接口需登录，
    /// 且游客修剪非插画头像，保持占位图。
    @State private var officialProfile: PublicProfile?

    var body: some View {
        Group {
            if fellBack {
                fallbackContent
            } else if let posts {
                historyList(posts)
            } else {
                ZStack {
                    Theme.C.bg.ignoresSafeArea()
                    ProgressView()
                }
                .navigationTitle("每日一问")
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .task {
            async let questions: Void = load()
            async let official: Void = loadOfficialProfile()
            _ = await (questions, official)
        }
    }

    private func loadOfficialProfile() async {
        guard !isGuest, officialProfile == nil else { return }
        // 慢客厅官方账号探真 ID（users.id=33）。
        if let lookup = try? await API.shared.lookup(publicId: "9U3VFS3L") {
            officialProfile = lookup.profile
        }
    }

    private func historyList(_ posts: [DailyQuestion]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.S.md) {
                VStack(alignment: .leading, spacing: Theme.S.xs) {
                    Label("慢客厅 · 每日一问", systemImage: "sunset")
                        .font(Theme.F.caption.weight(.semibold))
                        .foregroundStyle(Theme.C.accentDeep)
                        .accessibilityAddTraits(.isHeader)
                    Text("以前的问题也在这里，慢慢翻。")
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.textMuted)
                }
                .padding(.bottom, Theme.S.xs)

                if isGuest, !fallback.guestVisible {
                    todayReplyCard
                }

                if posts.isEmpty {
                    Text("暂时还没有向访客开放的往期问题。")
                        .font(Theme.F.body)
                        .foregroundStyle(Theme.C.textSoft)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .card()
                } else {
                    ForEach(Array(posts.enumerated()), id: \.offset) { index, post in
                        spread(post, isLatest: index == 0)
                    }
                }
            }
            .padding(.horizontal, Theme.S.screenH)
            .padding(.vertical, Theme.S.lg)
            .padding(.bottom, Theme.S.huge)
        }
        .background(Theme.C.bg.ignoresSafeArea())
        .refreshable { await load() }
        .navigationTitle("每日一问")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// 每日一问铺开呈现：与广场帖子同一版式——作者行、问题正文、
    /// 整幅配图、回应行、底部分隔线，不折叠成列表行。
    private func spread(_ post: DailyQuestion, isLatest: Bool) -> some View {
        VStack(alignment: .leading, spacing: Theme.S.md) {
            HStack(spacing: Theme.S.md) {
                if let officialProfile {
                    ProfileAvatar(userID: officialProfile.id, avatarID: officialProfile.avatarId, size: 40)
                } else {
                    ZStack {
                        Theme.C.tint
                        Image(systemName: "sunset")
                            .font(.system(size: 17, weight: .light))
                            .foregroundStyle(Theme.C.accentDeep)
                    }
                    .frame(width: 40, height: 40)
                    .clipShape(Circle())
                    .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: Theme.S.xs) {
                    Text("慢客厅")
                        .font(Theme.F.name)
                        .foregroundStyle(Theme.C.text)
                    Text(RelativeTime.of(post.date))
                        .font(Theme.F.tiny)
                        .foregroundStyle(Theme.C.textMuted)
                }

                Spacer(minLength: 0)

                if isLatest {
                    Text("最新")
                        .font(Theme.F.tiny)
                        .foregroundStyle(Theme.C.accentDeep)
                        .padding(.vertical, 2)
                        .padding(.horizontal, 7)
                        .background(Theme.C.tint)
                        .clipShape(Capsule())
                        .fixedSize()
                }
            }

            SelectableText(text: post.displayQuestion)

            if post.bannerImageID != nil {
                DailyQuestionBannerImage(post: post)
            }

            HStack(spacing: 24) {
                NavigationLink {
                    destination(for: post)
                } label: {
                    Label(
                        post.responseCount > 0
                            ? L10n.format("回应 %lld", Int64(post.responseCount))
                            : L10n.string("回应"),
                        systemImage: "bubble.left"
                    )
                    .reactionChip(active: post.responseCount > 0)
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 19)
        .padding(.bottom, 6)
        .overlay(alignment: .bottom) { PostRule() }
    }

    /// 游客看不到今天这道题的回应时，仍能从这里走注册回应流程。
    private var todayReplyCard: some View {
        VStack(alignment: .leading, spacing: Theme.S.sm) {
            Text("今天的问题")
                .font(Theme.F.tiny.weight(.semibold))
                .foregroundStyle(Theme.C.accentDeep)
            SelectableText(text: fallback.displayQuestion, size: 16.5, weight: .semibold, lineSpacing: 3)
            Button { onReply?(fallback.id) } label: {
                Label("回应", systemImage: "bubble.left").reactionChip(active: false)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.S.lg)
        .background(Theme.C.tint.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous)
                .stroke(Theme.C.border, lineWidth: 1)
        )
    }

    @ViewBuilder
    private var fallbackContent: some View {
        if isGuest {
            if fallback.guestVisible {
                GuestDailyQuestionView(daily: fallback, onReply: onReply ?? { _ in })
            } else {
                ScrollView {
                    todayReplyCard
                        .padding(.horizontal, Theme.S.screenH)
                        .padding(.vertical, Theme.S.lg)
                }
                .background(Theme.C.bg.ignoresSafeArea())
                .navigationTitle("每日一问")
                .navigationBarTitleDisplayMode(.inline)
            }
        } else {
            PostDetailView(postId: fallback.id, source: .encounter, focusReplyOnAppear: false)
        }
    }

    @ViewBuilder
    private func destination(for post: DailyQuestion) -> some View {
        if isGuest {
            GuestDailyQuestionView(daily: post, onReply: onReply ?? { _ in })
        } else {
            PostDetailView(postId: post.id, source: .encounter, focusReplyOnAppear: false)
        }
    }

    private func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        do {
            let fetched = try await API.shared.dailyQuestions()
            guard generation == loadGeneration, !Task.isCancelled else { return }
            if fetched.isEmpty, posts?.isEmpty != false, !isGuest || fallback.guestVisible {
                // 横幅明明有题、列表却空：按接口异常处理，回退单题详情。
                // 游客且今天未开放时空列表是正常状态，留在列表页。
                fellBack = true
            } else if !fetched.isEmpty || posts == nil {
                posts = fetched
            }
        } catch is CancellationError {
            return
        } catch {
            guard generation == loadGeneration, !Task.isCancelled else { return }
            // 已有列表时刷新失败不打断阅读；首次失败回退单题详情。
            if posts == nil { fellBack = true }
        }
    }
}

/// 每日一问整幅配图：与广场帖子媒体同一长方形裁切（350×193），
/// 取图规则与横幅一致（开放走游客接口，否则带凭证）。
private struct DailyQuestionBannerImage: View {
    let post: DailyQuestion
    @EnvironmentObject private var session: Session
    @AppStorage(SavedMomentsStore.storageKey) private var savedMoments = Data()
    @State private var image: UIImage?
    @State private var fullScreen: FullScreenImage?
    @State private var shareReference: SharedMomentReference?

    var body: some View {
        ZStack {
            Theme.C.tint
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "sunset")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(Theme.C.accentDeep.opacity(0.65))
            }
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(350.0 / 193.0, contentMode: .fit)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: Theme.R.button, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            if let image { fullScreen = FullScreenImage(image: image, mediaID: post.bannerImageID) }
        }
        .fullScreenCover(item: $fullScreen) { item in
            // 每日一问：登录后可分享原图引用、收藏这条问题。
            MomentImageViewer(
                image: item.image,
                reference: session.me == nil ? nil : shareReference,
                isFavorite: session.me.map {
                    SavedMomentsStore.ids(for: $0.id, in: savedMoments).contains(post.id)
                },
                onToggleFavorite: session.me.map { me in
                    { savedMoments = SavedMomentsStore.toggling(post.id, for: me.id, in: savedMoments) }
                }
            )
        }
        .accessibilityLabel("每日一问配图")
        .accessibilityAddTraits(.isButton)
        .task(id: post.id) { await load() }
        .task(id: "\(session.me?.id ?? 0):\(post.id)") { await checkShareVisibility() }
    }

    private func checkShareVisibility() async {
        shareReference = nil
        guard let ownerID = session.me?.id, let token = TokenStore.token,
              let imageID = post.bannerImageID,
              let reference = SharedMomentReference(postID: post.id, attachment: .image(imageID)),
              let detail = try? await API.shared.post(id: post.id),
              session.me?.id == ownerID, TokenStore.token == token, !Task.isCancelled,
              reference.canBeShared(from: detail.post),
              !session.locallyBlockedUserIDs.contains(detail.post.userId) else { return }
        shareReference = reference
    }

    private func load() async {
        guard let imageID = post.bannerImageID else { return }
        if let cached = PostImageRepository.cachedImage(postID: post.id, imageID: imageID) {
            image = cached
            return
        }
        guard let loaded = try? await PostImageRepository.shared.image(
            postID: post.id, imageID: imageID, guestVisible: post.guestVisible
        ), !Task.isCancelled else { return }
        image = loaded
    }
}

/// 游客看每日一问详情：只读回应，回应走注册流程。
private struct GuestDailyQuestionView: View {
    let daily: DailyQuestion
    let onReply: (Int) -> Void
    @State private var detail: GuestPostDetail?
    @State private var failed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.S.lg) {
                VStack(alignment: .leading, spacing: Theme.S.sm) {
                    Label("慢客厅 · 每日一问", systemImage: "sunset")
                        .font(Theme.F.caption.weight(.semibold))
                        .foregroundStyle(Theme.C.accentDeep)
                    SelectableText(text: daily.content)
                    if daily.bannerImageID != nil {
                        DailyQuestionBannerImage(post: daily)
                    }
                    Button { onReply(daily.id) } label: {
                        Label("回应", systemImage: "bubble.left").reactionChip(active: false)
                    }
                    .buttonStyle(.plain)
                }
                PostRule()
                if let detail {
                    if detail.responses.isEmpty {
                        Text("还没有回应。想起的时候，说一句就好。")
                            .font(Theme.F.caption)
                            .foregroundStyle(Theme.C.textMuted)
                    }
                    ForEach(detail.responses) { response in
                        VStack(alignment: .leading, spacing: Theme.S.xs) {
                            HStack(spacing: Theme.S.sm) {
                                ProfileAvatar(userID: 0, avatarID: response.authorAvatarID, size: 28)
                                Text(response.authorNickname ?? L10n.string("探真人"))
                                    .font(Theme.F.caption.weight(.semibold))
                                    .foregroundStyle(Theme.C.text)
                                Text(RelativeTime.of(response.date))
                                    .font(Theme.F.tiny)
                                    .foregroundStyle(Theme.C.textMuted)
                            }
                            SelectableText(text: response.message ?? "", color: Theme.C.textSoft)
                        }
                    }
                } else if failed {
                    Text("回应暂时无法加载。")
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.textMuted)
                } else {
                    ProgressView()
                }
            }
            .padding(.horizontal, Theme.S.screenH)
            .padding(.vertical, Theme.S.lg)
        }
        .background(Theme.C.bg.ignoresSafeArea())
        .navigationTitle("每日一问")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                detail = try await API.shared.guestPostDetail(postID: daily.id)
            } catch {
                failed = true
            }
        }
    }
}
