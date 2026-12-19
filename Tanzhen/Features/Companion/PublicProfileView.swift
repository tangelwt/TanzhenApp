import SwiftUI
import UIKit

struct PublicProfileView: View {
    private struct MomentDestination: Hashable {
        let postID: Int
        let publicID: String
        let focusReply: Bool
    }

    private enum Confirmation {
        case report
        case block
        case withdraw
        case endCompanionship

        var title: String {
            switch self {
            case .report: L10n.string("举报这个人？")
            case .block: L10n.string("拉黑这个人？")
            case .withdraw: L10n.string("撤回同频邀请？")
            case .endCompanionship: L10n.string("结束同频？")
            }
        }

        var action: String {
            switch self {
            case .report: L10n.string("确定举报")
            case .block: L10n.string("拉黑")
            case .withdraw: L10n.string("撤回邀请")
            case .endCompanionship: L10n.string("结束同频")
            }
        }

        var detail: String? {
            switch self {
            case .report: L10n.string("举报是匿名的。我们会人工查看 ta 的认识卡和公开资料。")
            case .block: L10n.string("拉黑后，你们看不到彼此的公开片刻、不能继续发送消息。你的聊天记录将被清除，对方手机上的记录保留。")
            case .withdraw: nil
            case .endCompanionship: L10n.string("你的聊天记录将被清除，对方手机上的记录保留。")
            }
        }
    }

    let publicId: String
    let requestSource: CompanionRequestSource
    var onRelationshipChanged: (() -> Void)?

    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var lookup: UserLookup?
    @State private var loading = true
    @State private var error: String?
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?
    @State private var confirmation: Confirmation?
    @State private var momentDestination: MomentDestination?
    @State private var showInvitationComposer = false
    @State private var relationshipRefreshNeeded = false
    @State private var isUpdatingRelationship = false
    @State private var activeLoadKey = ""
    @State private var loadGeneration = 0

    init(
        publicId: String,
        requestSource: CompanionRequestSource = .direct,
        onRelationshipChanged: (() -> Void)? = nil
    ) {
        self.publicId = publicId
        self.requestSource = requestSource
        self.onRelationshipChanged = onRelationshipChanged
    }

    var body: some View {
        ZStack {
            Theme.C.bg.ignoresSafeArea()

            // 只认真正拉黑：结束同频的本次隐藏不藏认识卡，
            // 从聊天页结束返回这里时关系已刷新，可重新邀请。
            if let lookup, !session.isPersistentlyBlocked(lookup.profile.id) {
                content(lookup)
            } else if loading {
                ProgressView()
                    .tint(Theme.C.accent)
            } else {
                VStack(spacing: Theme.S.md) {
                    Text(L10n.string(error ?? "没有找到这个人"))
                        .font(Theme.F.body)
                        .foregroundStyle(Theme.C.textMuted)
                        .multilineTextAlignment(.center)
                    if session.me != nil {
                        Button("重试") { Task { await load() } }
                            .buttonStyle(OutlineButtonStyle())
                    }
                }
                .padding(Theme.S.screenH)
            }

            if let toast {
                Text(toast)
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.toastForeground)
                    .padding(.vertical, 10)
                    .padding(.horizontal, 18)
                    .background(Theme.C.toastBackground, in: Capsule())
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, Theme.S.screenH)
                    .padding(.bottom, Theme.S.huge)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .allowsHitTesting(false)
            }
        }
        .navigationTitle("认识卡")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $momentDestination) { moment in
            PostDetailView(
                postId: moment.postID,
                authorPublicId: moment.publicID,
                source: moment.focusReply || requestSource == .encounter ? .encounter : .general,
                focusReplyOnAppear: moment.focusReply
            )
        }
        .onChange(of: momentDestination) { previous, current in
            if previous != nil, current == nil {
                Task { await load() }
            }
        }
        .toolbar {
            if let lookup, lookup.profile.id != session.me?.id,
               !session.isPersistentlyBlocked(lookup.profile.id) {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("举报这个人", systemImage: "flag") { confirmation = .report }
                        // 官方账号「慢客厅」不能拉黑：反馈通道不许被关。
                        if !lookup.profile.isOfficial {
                            Button("拉黑这个人", systemImage: "hand.raised", role: .destructive) {
                                confirmation = .block
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .orangeToolbarButton(circle: true)
                    .accessibilityLabel("认识卡选项")
                }
            }
        }
        .confirmationDialog(
            confirmation?.title ?? "",
            isPresented: Binding(
                get: { confirmation != nil },
                set: { if !$0 { confirmation = nil } }
            ),
            titleVisibility: .visible,
            presenting: confirmation
        ) { choice in
            Button(choice.action, role: .destructive) {
                Task { await confirm(choice) }
            }
            Button("取消", role: .cancel) {}
        } message: { choice in
            if let detail = choice.detail { Text(detail) }
        }
        .sheet(isPresented: $showInvitationComposer) {
            if let profile = lookup?.profile {
                ProfileInvitationComposer(profile: profile) {
                    Task { await relationshipChanged(message: "已发送同频邀请") }
                }
            }
        }
        .task(id: "\(session.me?.id ?? 0):\(publicId)") { await load() }
        .onChange(of: session.locallyBlockedUserIDs) { _, blockedIDs in
            // 底层/上层聊天页结束同频或拉黑后，关系状态已变：
            // 刷新认识卡，不停留在旧的同频按钮上。
            if let id = lookup?.profile.id, blockedIDs.contains(id) {
                Task { await load() }
            }
        }
    }

    private func content(_ lookup: UserLookup) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                cover(lookup.profile)

                VStack(spacing: Theme.S.xl) {
                    identity(lookup.profile)
                    profileDetails(lookup.profile)

                    if lookup.relation?.state != .selfUser {
                        if let post = lookup.latestPost {
                            latestPublicPost(post, author: lookup.profile.publicId)
                        }
                        personalSpaceLink(lookup)
                    }

                    if dynamicTypeSize.isAccessibilitySize {
                        relationActions(lookup)
                    }
                }
                .padding(.horizontal, Theme.S.screenH)
                .padding(.bottom, Theme.S.xxl)
            }
        }
        .refreshable { await load() }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !dynamicTypeSize.isAccessibilitySize {
                relationActions(lookup)
                    .padding(.horizontal, Theme.S.screenH)
                    .padding(.vertical, Theme.S.md)
                    .background {
                        Theme.C.bg
                            .shadow(color: Theme.C.shadow, radius: 5, y: -3)
                            .ignoresSafeArea(edges: .bottom)
                    }
            }
        }
    }

    private func cover(_ profile: PublicProfile) -> some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                GeometryReader { geometry in
                    Image("WatercolorRecognition")
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                        .accessibilityHidden(true)
                }
                .frame(height: 183)
                .background(Theme.C.accentSoft)

                Color.clear.frame(height: 48)
            }

            ProfileAvatar(userID: profile.id, avatarID: profile.avatarId, size: 98)
                .padding(5)
                .background(Theme.C.bg, in: Circle())
                .shadow(color: Theme.C.shadow, radius: 5, y: 2)
                .accessibilityHidden(true)
        }
        .padding(.bottom, Theme.S.sm)
    }

    private func identity(_ profile: PublicProfile) -> some View {
        VStack(spacing: Theme.S.sm) {
            Text(profile.displayName)
                .font(.system(.title, design: .serif, weight: Theme.F.usesLatinFonts ? .semibold : .medium))
                .foregroundStyle(Theme.C.text)
                .accessibilityAddTraits(.isHeader)

            Button {
                UIPasteboard.general.string = profile.publicId
                flash("已复制探真 ID")
            } label: {
                Label("探真 ID \(profile.publicId)", systemImage: "doc.on.doc")
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.textMuted)
            }
            .buttonStyle(.plain)
            .accessibilityHint(L10n.string("复制探真 ID"))

            if let bio = RecognitionConnectionPoint.filled(profile.bio) {
                SelectableText(text: bio, color: Theme.C.textSoft)
            }

            let topics = RecognitionConnectionPoint.topics(in: profile)
            if !topics.isEmpty {
                FlowRow(spacing: 9) {
                    ForEach(topics, id: \.self) { topic in
                        Text(L10n.string(topic))
                            .font(Theme.F.caption)
                            .foregroundStyle(Color(hex: 0x865630))
                            .padding(.vertical, 7)
                            .padding(.horizontal, 13)
                            .background(Color(hex: 0xF8EAD9), in: Capsule())
                    }
                }
                .padding(.top, Theme.S.xs)
            }
        }
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
    }

    private func profileDetails(_ profile: PublicProfile) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let intent = RecognitionConnectionPoint.filled(profile.connectionIntent) {
                trait("想建立的连接", value: L10n.string(intent), icon: "person.2")
            }
            if let pace = RecognitionConnectionPoint.pace.value(in: profile) {
                trait("相处节奏", value: pace, icon: "leaf")
            }
            if let response = RecognitionConnectionPoint.responseStyle.value(in: profile) {
                trait("回应方式", value: response, icon: "envelope")
            }

            let note = RecognitionConnectionPoint.filled(profile.boundaryNote)
            let boundaries = ([note].compactMap { $0 } + RecognitionConnectionPoint.boundaries(in: profile))
                .joined(separator: "\n")
            if !boundaries.isEmpty {
                trait("相处边界", value: boundaries, icon: "moon")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func trait(_ title: String, value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider().overlay(Theme.C.border)
            HStack(alignment: .top, spacing: 16) {
                Image(systemName: icon)
                    .font(Theme.F.body)
                    .foregroundStyle(Theme.C.accent)
                    .frame(width: 37, height: 37)
                    .background(Theme.C.accentSoft, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Theme.S.xs) {
                    Text(L10n.string(title))
                        .font(Theme.F.name)
                        .foregroundStyle(Theme.C.text)
                    SelectableText(text: value, size: 13.5, weight: .medium, color: Theme.C.textSoft, lineSpacing: 4)
                }
            }
            .padding(.top, 16)
            .padding(.bottom, 17)
        }
    }

    private func latestPublicPost(_ post: Post, author: String) -> some View {
        Button {
            momentDestination = MomentDestination(postID: post.id, publicID: author, focusReply: false)
        } label: {
            VStack(alignment: .leading, spacing: Theme.S.sm) {
                HStack {
                    Text("最近的公开片刻")
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.accent)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(Theme.F.tiny)
                        .foregroundStyle(Theme.C.textMuted)
                }
                if !post.content.isEmpty {
                    Text(post.content)
                        .font(Theme.F.body)
                        .foregroundStyle(Theme.C.text)
                        .lineSpacing(Theme.bodyLineSpacing)
                        .lineLimit(4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
        .buttonStyle(.plain)
    }

    private func personalSpaceLink(_ lookup: UserLookup) -> some View {
        NavigationLink {
            PublicMomentsView(publicID: lookup.profile.publicId, displayName: lookup.profile.displayName)
        } label: {
            Label(
                L10n.string(lookup.relation?.state == .companion ? "进入 ta 的空间" : "查看 ta 的片刻"),
                systemImage: "rectangle.stack"
            )
        }
        .buttonStyle(OutlineButtonStyle(fullWidth: true))
        .accessibilityHint(
            L10n.string(lookup.relation?.state == .companion
                ? "可查看公开和仅同频的人可见的片刻"
                : "同频前可查看最近三条公开片刻")
        )
    }

    private func relationActions(_ l: UserLookup) -> some View {
        VStack(spacing: Theme.S.sm) {
            if relationshipRefreshNeeded {
                Button("查看最新邀请状态") { Task { await load() } }
                    .buttonStyle(OutlineButtonStyle(fullWidth: true))
            } else {
                switch l.relation?.state {
                case .companion:
                    NavigationLink {
                        ChatView(profile: l.profile)
                    } label: {
                        Label("发信息", systemImage: "message")
                    }
                    .buttonStyle(PrimaryButtonStyle(fullWidth: true))
                    // 官方账号「慢客厅」不能结束同频（反馈通道）。
                    if !l.profile.isOfficial {
                        Button("结束同频") { confirmation = .endCompanionship }
                            .font(Theme.F.caption)
                            .foregroundStyle(Theme.C.textMuted)
                    }

                case .incoming:
                    Text("ta 邀请你成为同频")
                        .font(Theme.F.name)
                        .foregroundStyle(Theme.C.text)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: Theme.S.sm) { incomingDecision(l.profile.id) }
                        VStack(spacing: Theme.S.sm) { incomingDecision(l.profile.id) }
                    }

                case .requested:
                    Text("已发出邀请，等待回应")
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.textMuted)
                    Button("撤回邀请") { confirmation = .withdraw }
                        .buttonStyle(OutlineButtonStyle(fullWidth: true))

                case .canInvite, .needsReply, .tooEarly:
                    invitationAction(l)

                case .selfUser:
                    NavigationLink {
                        PersonalProfileView()
                    } label: {
                        Label("编辑认识卡", systemImage: "pencil")
                    }
                    .buttonStyle(OutlineButtonStyle(fullWidth: true))

                case .none:
                    Text("暂时无法查看同频状态")
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.textMuted)
                }
            }
        }
        .disabled(isUpdatingRelationship)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func incomingDecision(_ id: Int) -> some View {
        Button("暂不认识") {
            Task { await cancelInvitation(id, message: nil) }
        }
        .buttonStyle(OutlineButtonStyle(fullWidth: true))
        Button("接受邀请") {
            Task {
                await updateRelationship(message: "你们成为同频了") {
                    try await API.shared.acceptCompanion(userId: id)
                    session.unhideUser(id)
                }
            }
        }
        .buttonStyle(PrimaryButtonStyle(fullWidth: true))
    }

    @ViewBuilder
    private func invitationAction(_ l: UserLookup) -> some View {
        if let post = l.latestPost {
            if l.canInviteFromResponse == true {
                Button("邀请成为同频") {
                    let id = l.profile.id
                    Task {
                        await updateRelationship(message: "已发送同频邀请") {
                            try await API.shared.requestProfileCompanion(to: id)
                        }
                    }
                }
                .buttonStyle(PrimaryButtonStyle(fullWidth: true))
            } else {
                Text("先给 ta 的一段公开片刻留一句认真回应，再发出邀请。")
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.textMuted)
                    .multilineTextAlignment(.center)
                Button("去片刻回应") {
                    momentDestination = MomentDestination(
                        postID: post.id, publicID: l.profile.publicId, focusReply: true
                    )
                }
                .buttonStyle(PrimaryButtonStyle(fullWidth: true))
            }
        } else if !RecognitionConnectionPoint.available(for: l.profile).isEmpty {
            Button("邀请成为同频") { showInvitationComposer = true }
                .buttonStyle(PrimaryButtonStyle(fullWidth: true))
        } else {
            Text("ta 的认识卡还没有可选的共鸣点")
                .font(Theme.F.caption)
                .foregroundStyle(Theme.C.textMuted)
                .multilineTextAlignment(.center)
        }
    }

    private func load() async {
        guard let ownerID = session.me?.id else {
            lookup = nil
            loading = false
            error = "登录后可以查看认识卡"
            return
        }
        let loadKey = "\(ownerID):\(TanzhenPublicID.normalized(publicId))"
        loadGeneration += 1
        let generation = loadGeneration
        if activeLoadKey != loadKey {
            activeLoadKey = loadKey
            lookup = nil
            relationshipRefreshNeeded = false
            error = nil
        }

        loading = lookup == nil
        defer {
            if generation == loadGeneration, activeLoadKey == loadKey {
                loading = false
            }
        }

        if lookup == nil {
            let cached = await ContentSnapshotStore.shared.userLookup(ownerID: ownerID, publicID: publicId)
            guard isCurrent(generation, key: loadKey) else { return }
            lookup = cached
        }

        do {
            let refreshed = try await API.shared.lookup(publicId: publicId)
            guard isCurrent(generation, key: loadKey) else { return }
            lookup = refreshed
            error = nil
            relationshipRefreshNeeded = false
            try? await ContentSnapshotStore.shared.saveUserLookup(refreshed, ownerID: ownerID, publicID: publicId)
        } catch APIError.notFound(let message) {
            guard isCurrent(generation, key: loadKey) else { return }
            lookup = nil
            self.error = message
            await ContentSnapshotStore.shared.removeUserLookup(ownerID: ownerID, publicID: publicId)
        } catch {
            guard isCurrent(generation, key: loadKey) else { return }
            self.error = lookup == nil ? error.localizedDescription : nil
        }
    }

    private func isCurrent(_ generation: Int, key: String) -> Bool {
        generation == loadGeneration && activeLoadKey == key && !Task.isCancelled
    }

    private func confirm(_ confirmation: Confirmation) async {
        guard let id = lookup?.profile.id else { return }
        switch confirmation {
        case .report:
            await reportUser(id)
        case .block:
            await block(id)
        case .withdraw:
            await cancelInvitation(id, message: "已撤回邀请")
        case .endCompanionship:
            await endCompanionship(id)
        }
    }

    /// 结束同频：与聊天页入口同一统一收尾（隐藏会话 + 清
    /// 记录/草稿/墓碑 + 清快照，底层聊天页收到信号清内存
    /// 禁用发送），完成后退出认识卡——会话已隐藏，留在本页
    /// 只会看到被隐藏的空状态。只清主动结束一方，对方保留；
    /// 重新同频后主动方从零开始。
    private func endCompanionship(_ id: Int) async {
        guard !isUpdatingRelationship,
              let profile = lookup?.profile, !profile.isOfficial else { return }
        isUpdatingRelationship = true
        defer { isUpdatingRelationship = false }
        do {
            let watermark = try await API.shared.removeCompanion(userId: id)
            await session.finishEndingCompanionship(
                peerID: id, publicID: publicId, watermark: watermark
            )
            onRelationshipChanged?()
            dismiss()
        } catch {
            await load()
            onRelationshipChanged?()
            flash(error.localizedDescription)
        }
    }

    private func cancelInvitation(_ id: Int, message: String?) async {
        await updateRelationship(message: message) {
            try await API.shared.cancelCompanionInvitation(userId: id)
        }
    }

    private func updateRelationship(message: String?, action: () async throws -> Void) async {
        guard !isUpdatingRelationship else { return }
        isUpdatingRelationship = true
        defer { isUpdatingRelationship = false }

        do {
            try await action()
            await relationshipChanged(message: message)
        } catch {
            await load()
            onRelationshipChanged?()
            flash(error.localizedDescription)
        }
    }

    private func relationshipChanged(message: String?) async {
        relationshipRefreshNeeded = true
        loadGeneration += 1
        if let ownerID = session.me?.id {
            await ContentSnapshotStore.shared.invalidateCompanions(ownerID: ownerID)
            await ContentSnapshotStore.shared.removeUserLookup(ownerID: ownerID, publicID: publicId)
        }
        await load()
        onRelationshipChanged?()
        if let message { flash(message) }
    }

    private func block(_ id: Int) async {
        guard !TanzhenOfficialAccount.isOfficial(id) else { return }
        do {
            try await API.shared.block(userId: id)
            if let ownerID = session.me?.id, let profile = lookup?.profile {
                await ContentSnapshotStore.shared.removeUser(
                    ownerID: ownerID,
                    userID: profile.id,
                    publicID: profile.publicId
                )
            }
            session.markUserBlocked(id)
            onRelationshipChanged?()
            dismiss()
        } catch {
            flash(error.localizedDescription)
        }
    }

    private func reportUser(_ id: Int) async {
        do {
            try await API.shared.report(userId: id, reason: "用户举报")
            flash("已收到，会有人看")
        } catch {
            flash(error.localizedDescription)
        }
    }

    private func flash(_ message: String) {
        toastTask?.cancel()
        withAnimation { toast = L10n.string(message) }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            withAnimation { toast = nil }
        }
    }
}

/// 手动输入探真ID 找人
struct LookupView: View {
    @State private var text = ""
    @State private var searchedPublicID: String?
    @FocusState private var focused: Bool

    private var publicID: String {
        TanzhenPublicID.normalized(text)
    }

    private var canLookup: Bool {
        TanzhenPublicID.isLookupValid(publicID)
    }

    var body: some View {
        ZStack {
            Theme.C.bg.ignoresSafeArea()
            VStack(spacing: Theme.S.lg) {
                Text("输入对方的探真 ID")
                    .font(Theme.F.body)
                    .foregroundStyle(Theme.C.text)
                Text("ID 不区分大小写，可为 1–16 位英文字母或数字")
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.textMuted)

                TextField("例如 mori 或 A", text: $text)
                    .accessibilityLabel("探真 ID")
                    .keyboardType(.asciiCapable)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit(search)
                    .multilineTextAlignment(.center)
                    .font(.system(size: 20, weight: .medium, design: .monospaced))
                    .focused($focused)
                    .padding(.vertical, 14)
                    .background(Theme.C.surface)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.R.button))
                    .overlay {
                        RoundedRectangle(cornerRadius: Theme.R.button)
                            .stroke(Theme.C.border, lineWidth: 1)
                    }

                Button("找找看", action: search)
                    .buttonStyle(PrimaryButtonStyle(fullWidth: true))
                    .disabled(!canLookup)

                Spacer()
            }
            .padding(Theme.S.xxl)
        }
        .navigationTitle("找一个人")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $searchedPublicID) { searchedPublicID in
            PublicProfileView(publicId: searchedPublicID)
        }
        .onAppear { focused = true }
    }

    private func search() {
        guard canLookup else { return }
        focused = false
        searchedPublicID = publicID
    }
}
