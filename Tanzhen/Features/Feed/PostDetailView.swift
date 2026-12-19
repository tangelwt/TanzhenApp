import SwiftUI
import UIKit

struct PostDetailView: View {
    let postId: Int
    let authorPublicId: String?
    let source: Source
    let focusReplyOnAppear: Bool
    let allowCachedContent: Bool
    let guestReplyIntent: String?
    let allowsSharing: Bool

    enum Source: Equatable {
        /// 从别人资料或兼容页面进入的公开片刻，仍可回应。
        case general
        /// 我自己的记录只用于回看，不出现“回应自己”或举报操作。
        case records
        case encounter
    }

    init(
        postId: Int,
        authorPublicId: String? = nil,
        source: Source = .general,
        focusReplyOnAppear: Bool = false,
        allowCachedContent: Bool = true,
        guestReplyIntent: String? = nil,
        allowsSharing: Bool = true
    ) {
        self.postId = postId
        self.authorPublicId = authorPublicId
        self.source = source
        self.focusReplyOnAppear = focusReplyOnAppear
        self.allowCachedContent = allowCachedContent
        self.guestReplyIntent = guestReplyIntent
        self.allowsSharing = allowsSharing
    }

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var session: Session
    @State private var detail: PostDetail?
    @State private var loading = true
    @State private var error: String?
    @State private var messageText = ""
    @State private var showMessageBox = false
    @State private var replyingTo: Response?
    @State private var responding = false
    @State private var understandingResponseID: Int?
    @State private var responsePendingReport: Response?
    @State private var responsePendingDelete: Response?
    @State private var showDeletePostConfirm = false
    @State private var toast: String?
    @State private var showReport = false
    @State private var showBlockConfirm = false
    @State private var showingShare = false
    @State private var activeLoadKey = ""
    @State private var loadGeneration = 0
    @FocusState private var messageFieldFocused: Bool
    @AppStorage(SavedMomentsStore.storageKey) private var savedMoments = Data()

    /// 标题按作者区分，不按入口：从遇见或记录点进自己的片刻都叫「我的片刻」。
    /// 记录入口只进自己的片刻，详情未加载完时先按它判断，避免标题闪跳。
    private var isOwnPost: Bool {
        source == .records || (detail != nil && detail?.post.userId == session.me?.id)
    }

    var body: some View {
        ZStack {
            Theme.C.bg.ignoresSafeArea()

            if loading {
                ProgressView()
            } else if let detail {
                content(detail)
            } else {
                VStack(spacing: Theme.S.md) {
                    Text(L10n.string(error ?? "这条已经不在了"))
                        .font(Theme.F.body)
                        .foregroundStyle(Theme.C.textMuted)
                    Button("返回") { dismiss() }
                        .buttonStyle(OutlineButtonStyle())
                }
            }

            if let toast {
                VStack {
                    Spacer()
                    Text(L10n.string(toast))
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.toastForeground)
                        .padding(.vertical, 10).padding(.horizontal, 18)
                        .background(Theme.C.toastBackground)
                        .clipShape(Capsule())
                        .padding(.bottom, Theme.S.huge)
                }
                .transition(.opacity)
            }
        }
        .safeAreaInset(edge: .bottom) {
            // 自己的片刻也要能回复：底部回应栏不分作者。
            if detail != nil {
                replyBar
            }
        }
        .navigationTitle(L10n.string(isOwnPost ? "我的片刻" : "遇见的片刻"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let d = detail {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if canShare(d.post) {
                            Button("分享片刻", systemImage: "square.and.arrow.up") { showingShare = true }
                        }
                        if d.post.userId == session.me?.id {
                            Button("删除片刻", systemImage: "trash", role: .destructive) {
                                showDeletePostConfirm = true
                            }
                        } else if source != .records {
                            Button("举报这条内容", systemImage: "flag") { showReport = true }
                            // 官方账号「慢客厅」（每日一问）不能拉黑：
                            // 意见反馈通道不许被关。普通用户不受影响。
                            if !TanzhenOfficialAccount.isOfficial(d.post.userId) {
                                Button("拉黑这个人", systemImage: "hand.raised", role: .destructive) {
                                    showBlockConfirm = true
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .orangeToolbarButton(circle: true)
                    .id(d.post.id)
                }
            }
        }
        .sheet(isPresented: $showingShare) {
            if let detail, canShare(detail.post), let reference = SharedMomentReference(postID: detail.post.id) {
                MomentShareSheet(reference: reference)
            }
        }
        .confirmationDialog("举报这条内容？", isPresented: $showReport, titleVisibility: .visible) {
            Button("确定举报", role: .destructive) { Task { await report() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("举报是匿名的，对方不会知道是谁举报的。我们会人工查看。")
        }
        .confirmationDialog(
            "举报这条回应？",
            isPresented: Binding(
                get: { responsePendingReport != nil },
                set: { if !$0 { responsePendingReport = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("确定举报", role: .destructive) {
                guard let response = responsePendingReport else { return }
                responsePendingReport = nil
                Task { await report(response) }
            }
            Button("取消", role: .cancel) { responsePendingReport = nil }
        } message: {
            Text("举报是匿名的，对方不会知道是谁举报的。我们会人工查看这条回应。")
        }
        .confirmationDialog("删除这条片刻？", isPresented: $showDeletePostConfirm, titleVisibility: .visible) {
            Button("删除", role: .destructive) { Task { await deletePost() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("文字、图片和收到的回应都会删除，无法恢复。")
        }
        .confirmationDialog(
            "删除这条回应？",
            isPresented: Binding(
                get: { responsePendingDelete != nil },
                set: { if !$0 { responsePendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                guard let response = responsePendingDelete else { return }
                responsePendingDelete = nil
                Task { await deleteResponse(response) }
            }
            Button("取消", role: .cancel) { responsePendingDelete = nil }
        } message: {
            Text("删除后无法恢复。")
        }
        .confirmationDialog("拉黑这个人？", isPresented: $showBlockConfirm, titleVisibility: .visible) {
            Button("拉黑", role: .destructive) { Task { await block() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("拉黑后，你们看不到彼此的公开片刻、不能继续发送消息。你的聊天记录将被清除，对方手机上的记录保留。")
        }
        .task(id: "\(session.me?.id ?? 0):\(postId)") {
            let loaded = await load()
            if (loaded || (allowCachedContent && detail != nil)), focusReplyOnAppear {
                openMessageBox(replyingTo: nil)
            }
        }
    }

    // MARK: - 内容

    private func canShare(_ post: Post) -> Bool {
        allowsSharing && session.me != nil && post.visibility == .public && !session.locallyBlockedUserIDs.contains(post.userId)
    }

    private func content(_ d: PostDetail) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    authorRow(for: d.post)
                    .padding(.bottom, 11)

                    if !d.post.content.isEmpty {
                        SelectableText(text: d.post.content, size: 16.5)
                    }

                    if let video = d.post.video {
                        PostVideoView(postID: d.post.id, video: video, expanded: true, allowsShare: canShare(d.post))
                            .padding(.top, Theme.S.md)
                    }

                    if !d.post.postImages.isEmpty {
                        PostImagesView(postID: d.post.id, images: d.post.postImages, expanded: true, allowsShare: canShare(d.post))
                            .padding(.top, 13)
                    }

                    if let mood = d.post.mood, !mood.isEmpty {
                        Text("# \(L10n.string(mood))")
                            .font(Theme.F.caption)
                            .foregroundStyle(Theme.C.textSoft)
                            .padding(.vertical, 5).padding(.horizontal, 10)
                            .background(Theme.moodColor(for: mood).opacity(0.28))
                            .clipShape(Capsule())
                            .padding(.top, Theme.S.md)
                    }

                    respondRow(d).padding(.top, Theme.S.xl)

                }
                .padding(.top, 11)
                .padding(.bottom, 1)

                interactionSection(d)
            }
            .padding(.horizontal, Theme.S.screenH)
            .padding(.bottom, Theme.S.huge)
        }
        // 回应输入框在底部：点内容区空白收键盘、下滑拖动交互式
        // 收键盘。simultaneous 不抢图片/头像/按钮点击。
        .scrollDismissesKeyboard(.interactively)
        .simultaneousGesture(TapGesture().onEnded {
            if messageFieldFocused { messageFieldFocused = false }
        })
    }

    /// 互动列表只使用详情接口返回的 responses。没有真实记录时保持空白，
    /// 不用演示文案或客户端占位项制造“有人回应过”的错觉。
    private func interactionSection(_ d: PostDetail) -> some View {
        let writtenResponses = d.responses.filter { $0.type == "message" }
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L10n.string(source == .records ? "收到的回应" : "全部回应"))
                    .font(Theme.F.heading)
                    .foregroundStyle(Theme.C.text)
                Spacer()
                if !writtenResponses.isEmpty {
                    Text("\(writtenResponses.count) 条")
                        .font(Theme.F.tiny)
                        .foregroundStyle(Theme.C.textMuted)
                }
            }

            if writtenResponses.isEmpty {
                VStack(alignment: .leading, spacing: Theme.S.xs) {
                    Text(L10n.string(source == .records ? "暂时还没有收到回应。" : "暂时还没有回应。"))
                        .font(Theme.F.body)
                        .foregroundStyle(Theme.C.text)
                    Text("没有回应时，就让这里保持安静。")
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.textMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    // 设计稿 .reply：回复之间不加中间间隔线，靠留白分开。
                    ForEach(writtenResponses) { response in
                        responseRow(response)
                    }
                }
            }
        }
        .padding(.top, 18)
        .padding(.bottom, 15)
    }

    @ViewBuilder
    private func authorRow(for post: Post) -> some View {
        if let linkID = authorLinkID(for: post) {
            NavigationLink {
                PublicProfileView(publicId: linkID, requestSource: .encounter)
            } label: {
                authorIdentity(post)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.format("看看 %@ 的认识卡", post.authorDisplayName))
        } else {
            authorIdentity(post)
        }
    }

    private func authorLinkID(for post: Post) -> String? {
        guard source == .encounter, post.userId != session.me?.id,
              let value = post.authorPublicId ?? authorPublicId, !value.isEmpty else { return nil }
        return value
    }

    private func authorIdentity(_ post: Post) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ProfileAvatar(
                userID: post.userId,
                avatarID: source == .records ? session.me?.avatarId : post.authorAvatarId,
                size: 40
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(source == .records ? (session.me?.displayName ?? L10n.string("我")) : post.authorDisplayName)
                    .font(Theme.F.name).foregroundStyle(Theme.C.text)
                Text(RelativeTime.of(post.date))
                    .font(Theme.F.tiny).foregroundStyle(Theme.C.textMuted)
                if authorLinkID(for: post) != nil {
                    Text("看看 ta 的认识卡")
                        .font(Theme.F.tiny)
                        .foregroundStyle(Theme.C.accent)
                }
            }
            Spacer()
            if authorLinkID(for: post) != nil {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.C.textMuted)
                    .padding(.top, 4)
            }
        }
    }

    private func respondRow(_ detail: PostDetail) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 24) {
                if detail.post.userId == session.me?.id {
                    // 自己的片刻：只展示收到的理解数，不给自己点理解。
                    HStack(spacing: 7) {
                        Image(systemName: "heart")
                            .font(.system(size: 20))
                        Text(detail.post.actualReactionCount > 0
                            ? L10n.format("理解 %lld", Int64(detail.post.actualReactionCount))
                            : L10n.string("理解"))
                            .font(.system(size: 13.5, weight: .medium))
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .foregroundStyle(Color(hex: 0x726A60))
                    .frame(minHeight: 44)
                } else {
                    actionButton(
                        detail.post.hasViewerUnderstood ? "已理解" : "理解",
                        detail.post.hasViewerUnderstood ? "heart.fill" : "heart",
                        active: detail.post.hasViewerUnderstood
                    ) {
                        Task { await respond("understand") }
                    }
                }
                actionButton("回应", "bubble.left", active: showMessageBox) {
                    openMessageBox(replyingTo: nil)
                }
                Spacer(minLength: 0)
                if let ownerID = session.me?.id {
                    let saved = SavedMomentsStore.ids(for: ownerID, in: savedMoments).contains(detail.post.id)
                    Button {
                        savedMoments = SavedMomentsStore.toggling(detail.post.id, for: ownerID, in: savedMoments)
                    } label: {
                        Image(systemName: saved ? "bookmark.fill" : "bookmark")
                            .font(.system(size: 20))
                            .foregroundStyle(saved ? Theme.C.accent : Color(hex: 0x726A60))
                            .frame(width: 44, height: 44, alignment: .trailing)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.string(saved ? "取消收藏片刻" : "收藏片刻"))
                }
            }
            .frame(height: 54)
            Divider().overlay(Theme.C.border)
        }
        .disabled(responding)
        .opacity(responding ? 0.55 : 1)
    }

    private func actionButton(
        _ title: String,
        _ icon: String,
        active: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 20))
                Text(L10n.string(title))
                    .font(.system(size: 13.5, weight: .medium))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(active ? Theme.C.accent : Color(hex: 0x726A60))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var replyBar: some View {
        VStack(alignment: .leading, spacing: Theme.S.xs) {
            if let replyingTo {
                HStack(spacing: Theme.S.xs) {
                    Text("回复 \(replyingTo.authorDisplayName)")
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.accent)
                    Spacer()
                    Button { closeMessageBox() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.C.textMuted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("取消回复")
                }
            }
            HStack(alignment: .bottom, spacing: 10) {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: "feather")
                        .font(.system(size: 19))
                        .foregroundStyle(Color(hex: 0x877E72))
                    TextField(
                        L10n.string(replyingTo == nil ? "写下你的回应…" : "写下对这条回应的回复"),
                        text: $messageText,
                        axis: .vertical
                    )
                    .font(.system(size: 15))
                    .lineLimit(1...4)
                    .disabled(responding)
                    .focused($messageFieldFocused)
                }
                .padding(.vertical, 11).padding(.horizontal, 16)
                .background(Color(hex: 0xF4F0EA))
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                Button { Task { await respond("message") } } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 20, weight: .semibold))
                        .frame(width: 44, height: 44)
                }
                .foregroundStyle(.white)
                .background(
                    responding || messageText.trimmingCharacters(in: .whitespaces).isEmpty
                        ? Color(hex: 0xD58A68) : Theme.C.terra,
                    in: Circle()
                )
                .buttonStyle(.plain)
                .disabled(responding || messageText.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel("发送")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 13)
        .padding(.bottom, 8)
        .background(Theme.C.bg)
        .overlay(alignment: .top) { Divider().overlay(Theme.C.border) }
    }

    private func responseRow(_ r: Response) -> some View {
        // 设计稿 .reply：头像 37，名字与时间一行，正文在名字下方，不加间隔线。
        HStack(alignment: .top, spacing: 12) {
            responseAvatar(r)

            VStack(alignment: .leading, spacing: Theme.S.xs) {
                HStack(alignment: .center, spacing: Theme.S.sm) {
                    responseAuthorName(r)
                    Spacer(minLength: Theme.S.sm)
                    Text(RelativeTime.of(r.date))
                        .font(Theme.F.tiny)
                        .foregroundStyle(Theme.C.textMuted)
                        .lineLimit(1)
                        .fixedSize()
                    // X 式入口：时间旁「…」点开删除/举报/复制，整行长按同一菜单。
                    Menu {
                        responseMenuItems(r)
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.C.textMuted)
                            .frame(width: 44, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.string("回应操作"))
                }

                // 正文不再长按选字，复制走菜单，避免与整行长按菜单打架。
                Text(responseMessage(r))
                    .font(Theme.F.body)
                    .foregroundStyle(Theme.C.text)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: Theme.S.md) {
                    Button {
                        openMessageBox(replyingTo: r)
                    } label: {
                        Label("回应", systemImage: "bubble.left")
                            .font(Theme.F.tiny)
                            .foregroundStyle(Theme.C.textMuted)
                    }
                    .buttonStyle(.plain)

                    Button {
                        Task { await toggleUnderstanding(for: r) }
                    } label: {
                        Label(
                            r.actualUnderstandingCount > 0
                                ? L10n.format("理解 %lld", Int64(r.actualUnderstandingCount))
                                : L10n.string("理解"),
                            systemImage: r.hasViewerUnderstood ? "heart.fill" : "heart"
                        )
                        .font(Theme.F.tiny)
                        .foregroundStyle(r.hasViewerUnderstood ? Theme.C.accent : Theme.C.textMuted)
                    }
                    .buttonStyle(.plain)
                    .disabled(understandingResponseID == r.id)

                    if understandingResponseID == r.id {
                        ProgressView().controlSize(.mini)
                    }
                    Spacer()
                }
            }
        }
        .padding(.top, 17)
        .contentShape(Rectangle())
        // 整行长按同一菜单：头像/名字/正文/空白都可，回应/理解按钮点按不被抢。
        .contextMenu {
            responseMenuItems(r)
        }
    }

    @ViewBuilder
    private func responseMenuItems(_ r: Response) -> some View {
        Button("复制", systemImage: "doc.on.doc") {
            UIPasteboard.general.string = r.message ?? ""
            flash("已复制")
        }
        if r.userId == session.me?.id {
            Button("删除回应", systemImage: "trash", role: .destructive) {
                responsePendingDelete = r
            }
        } else {
            Button("举报这条回应", systemImage: "flag", role: .destructive) {
                responsePendingReport = r
            }
        }
    }

    @ViewBuilder
    private func responseAvatar(_ response: Response) -> some View {
        if let publicID = response.authorPublicId, !publicID.isEmpty {
            NavigationLink {
                PublicProfileView(publicId: publicID, requestSource: .encounter)
            } label: {
                ProfileAvatar(userID: response.userId, avatarID: response.authorAvatarId, size: 37)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.format("查看 %@ 的认识卡", response.authorDisplayName))
        } else {
            ProfileAvatar(userID: response.userId, avatarID: response.authorAvatarId, size: 37)
        }
    }

    @ViewBuilder
    private func responseAuthorName(_ response: Response) -> some View {
        if let publicID = response.authorPublicId, !publicID.isEmpty {
            NavigationLink {
                PublicProfileView(publicId: publicID, requestSource: .encounter)
            } label: {
                Text(response.authorDisplayName)
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.accent)
                    .lineLimit(1)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.format("查看 %@ 的认识卡", response.authorDisplayName))
        } else {
            Text(response.authorDisplayName)
                .font(Theme.F.caption)
                .foregroundStyle(Theme.C.text)
                .lineLimit(1)
        }
    }

    private func responseMessage(_ response: Response) -> String {
        if let name = response.replyToAuthorDisplayName {
            return L10n.format("回复 %@：%@", name, response.message ?? "")
        }
        return response.message ?? ""
    }

    // MARK: - 动作

    private func openMessageBox(replyingTo response: Response?) {
        withAnimation {
            replyingTo = response
            showMessageBox = true
        }
        Task { @MainActor in
            await Task.yield()
            messageFieldFocused = true
        }
    }

    private func closeMessageBox() {
        messageFieldFocused = false
        withAnimation {
            showMessageBox = false
            replyingTo = nil
            messageText = ""
        }
    }

    private func toggleUnderstanding(for response: Response) async {
        guard understandingResponseID == nil else { return }
        understandingResponseID = response.id
        defer { understandingResponseID = nil }
        do {
            if response.hasViewerUnderstood {
                try await API.shared.removeUnderstanding(responseId: response.id)
            } else {
                try await API.shared.understand(responseId: response.id)
            }
            let refreshed = await load()
            let message = response.hasViewerUnderstood ? "已取消理解" : "已表达理解"
            flash(refreshed ? message : "已保存，稍后会同步")
        } catch {
            flash(error.localizedDescription)
        }
    }

    @discardableResult
    private func load() async -> Bool {
        guard let ownerID = session.me?.id else {
            loading = false
            return false
        }
        let loadKey = "\(ownerID):\(postId)"
        loadGeneration += 1
        let generation = loadGeneration
        if activeLoadKey != loadKey {
            activeLoadKey = loadKey
            detail = nil
            error = nil
        }
        if allowCachedContent, detail == nil,
           let cached = await ContentSnapshotStore.shared.postDetail(
               ownerID: ownerID,
               postID: postId
           ) {
            guard isCurrent(generation, key: loadKey) else { return false }
            detail = cached
        }

        loading = detail == nil
        defer {
            if generation == loadGeneration, activeLoadKey == loadKey {
                loading = false
            }
        }
        do {
            let refreshed = try await API.shared.post(id: postId)
            guard isCurrent(generation, key: loadKey) else { return false }
            detail = refreshed
            try? await ContentSnapshotStore.shared.savePostDetail(refreshed, ownerID: ownerID)
            error = nil
            return true
        } catch APIError.notFound(let message) {
            guard isCurrent(generation, key: loadKey) else { return false }
            detail = nil
            self.error = message
            await ContentSnapshotStore.shared.removePostDetail(ownerID: ownerID, postID: postId)
            return false
        } catch {
            guard isCurrent(generation, key: loadKey) else { return false }
            self.error = detail == nil ? error.localizedDescription : nil
            return false
        }
    }

    private func isCurrent(_ generation: Int, key: String) -> Bool {
        generation == loadGeneration && activeLoadKey == key && !Task.isCancelled
    }

    private func respond(_ type: String) async {
        guard !responding else { return }
        if type == "understand", detail?.post.hasViewerUnderstood == true {
            responding = true
            defer { responding = false }
            do {
                try await API.shared.removeUnderstanding(postId: postId)
                let refreshed = await load()
                flash(refreshed ? "已取消理解" : "已取消，稍后会同步")
            } catch {
                flash(error.localizedDescription)
            }
            return
        }
        do {
            let msg = type == "message"
                ? messageText.trimmingCharacters(in: .whitespacesAndNewlines) : nil
            if type == "message" && (msg?.isEmpty ?? true) { return }
            let replyTarget = type == "message" ? replyingTo : nil
            responding = true
            defer { responding = false }

            let savedResponse = try await API.shared.respond(
                postId: postId,
                type: type,
                message: msg,
                replyToResponseId: replyTarget?.id,
                guestReplyIntent: type == "message" ? guestReplyIntent : nil
            )
            // 先放入服务器刚返回的记录，随后完整刷新计数与可见范围。
            if let detail, !detail.responses.contains(where: { $0.id == savedResponse.id }) {
                let updated = PostDetail(post: detail.post, responses: detail.responses + [savedResponse])
                self.detail = updated
                if let ownerID = session.me?.id {
                    try? await ContentSnapshotStore.shared.savePostDetail(updated, ownerID: ownerID)
                }
            }
            messageText = ""
            withAnimation {
                showMessageBox = false
                replyingTo = nil
            }
            let refreshed = await load()
            let successMessage: String
            if type == "message" {
                successMessage = replyTarget == nil
                    ? (detail?.post.userId == session.me?.id ? "已发送" : "已发送；现在可到 ta 的认识卡邀请同频")
                    : L10n.format("已回应 %@", replyTarget?.authorDisplayName ?? L10n.string("这条回应"))
            } else if type == "understand" {
                successMessage = "已表达理解"
            } else {
                successMessage = "已回应"
            }
            flash(refreshed ? successMessage : "已保存，稍后会同步")
        } catch {
            flash(error.localizedDescription)
        }
    }

    private func deletePost() async {
        // 只删自己的：菜单已按作者显示，这里再兜底核对。
        guard detail?.post.userId == session.me?.id else { return }
        do {
            try await API.shared.deletePost(id: postId)
            // 统一广播给广场/好友空间/记录/个人空间即时移除，
            // 返回时不再看见已删除的片刻。
            TanzhenDeletionBroadcast.postDeleted(postID: postId)
            if let ownerID = session.me?.id {
                await ContentSnapshotStore.shared.removePost(ownerID: ownerID, postID: postId)
                await ContentSnapshotStore.shared.removePostDetail(ownerID: ownerID, postID: postId)
            }
            dismiss()
        } catch { flash(error.localizedDescription) }
    }

    private func deleteResponse(_ response: Response) async {
        // 只删自己的回应：长按菜单已按作者显示，这里再兜底核对。
        guard response.userId == session.me?.id else { return }
        do {
            try await API.shared.deleteResponse(responseId: response.id)
            if let detail {
                let updated = PostDetail(
                    post: detail.post.removingResponse(id: response.id),
                    responses: detail.responses.filter { $0.id != response.id }
                )
                self.detail = updated
                if let ownerID = session.me?.id {
                    try? await ContentSnapshotStore.shared.savePostDetail(updated, ownerID: ownerID)
                    await ContentSnapshotStore.shared.removeResponse(
                        ownerID: ownerID, postID: postId, responseID: response.id
                    )
                }
            }
            // 统一广播：广场卡片预览评论与回应计数即时更新。
            TanzhenDeletionBroadcast.responseDeleted(postID: postId, responseID: response.id)
            flash("已删除回应")
        } catch { flash(error.localizedDescription) }
    }

    private func report() async {
        do {
            try await API.shared.report(postId: postId, reason: "用户举报")
            flash("已收到，会有人看")
        } catch { flash(error.localizedDescription) }
    }

    private func report(_ response: Response) async {
        do {
            try await API.shared.report(responseId: response.id, reason: "用户举报")
            flash("已收到，会有人看")
        } catch { flash(error.localizedDescription) }
    }

    private func block() async {
        guard let uid = detail?.post.userId,
              !TanzhenOfficialAccount.isOfficial(uid) else { return }
        do {
            try await API.shared.block(userId: uid)
            if let ownerID = session.me?.id {
                await ContentSnapshotStore.shared.removeUser(
                    ownerID: ownerID,
                    userID: uid,
                    publicID: detail?.post.authorPublicId ?? authorPublicId ?? ""
                )
            }
            session.markUserBlocked(uid)
            dismiss()
        } catch { flash(error.localizedDescription) }
    }

    private func flash(_ s: String) {
        withAnimation { toast = L10n.string(s) }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation { toast = nil }
        }
    }
}
