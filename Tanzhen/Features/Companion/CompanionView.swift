import SwiftUI

struct CompanionView: View {
    /// 点邀请推送横幅时 RootView 递增此令牌，本页切到「邀请」分段。
    var invitationRouteToken: Int = 0
    @Binding var selectedTab: AppTab
    private enum Section: CaseIterable, Hashable {
        case contacts
        case invitations

        var title: String {
            switch self {
            case .contacts: L10n.string("联系人")
            case .invitations: L10n.string("邀请")
            }
        }
    }

    @EnvironmentObject private var session: Session
    @StateObject private var vm = CompanionVM()
    @ObservedObject private var badgeCenter = AppBadgeCenter.shared
    @State private var section = Section.contacts
    @State private var showingAdd = false
    @State private var handledInvitationRouteToken = 0
    @State private var withdrawal: IncomingCompanionRequest?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(alignment: .center) {
                    SlowPageTitle(title: "同频")
                    Spacer(minLength: Theme.S.sm)
                    Button {
                        showingAdd = true
                    } label: {
                        Image(systemName: "person.badge.plus")
                    }
                    .orangeToolbarButton(circle: true)
                    .accessibilityLabel("添加同频")
                }
                .frame(minHeight: 59)
                .padding(.horizontal, Theme.S.screenH)
                // 与信息页一致：标题行下留 6，联系人行与信息页横幅上沿对齐。
                .padding(.bottom, 6)
                sectionPicker
                    .padding(.horizontal, Theme.S.screenH)
                    .padding(.bottom, Theme.S.md)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if let error = vm.error, !vm.hasSnapshot {
                            loadError(error)
                        } else if !vm.hasSnapshot {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                                .padding(.top, Theme.S.xxl)
                        } else {
                            if section == .contacts {
                                contacts
                            } else {
                                invitations
                            }
                            if let error = vm.error {
                                loadError(error)
                            }
                        }
                    }
                    .padding(.horizontal, Theme.S.screenH)
                }
                .tabScrollMargins()
                .refreshable { await reload() }
            }
            .tabBackdrop()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showingAdd, onDismiss: refresh) {
                AddCompanionView()
            }
            .confirmationDialog(
                "撤回同频邀请？",
                isPresented: Binding(
                    get: { withdrawal != nil },
                    set: { if !$0 { withdrawal = nil } }
                ),
                titleVisibility: .visible,
                presenting: withdrawal
            ) { request in
                Button("撤回邀请", role: .destructive) {
                    Task { await vm.cancelInvitation(request.id) }
                }
            }
        }
        .task(id: session.me?.id) { await reload() }
        .onChange(of: selectedTab) { _, tab in
            // 进入同频页重拉邀请/联系人，不依赖推送是否送达。
            if tab == .companions { refresh() }
        }
        .onChange(of: badgeCenter.refreshGeneration) { _, _ in
            // 红点全量刷新（前台推送/回前台/轮询/切页签）后列表同步重拉，
            // 邀请列表与红点同源，不再一个新一个旧。
            refresh()
        }
        .onAppear { applyInvitationRoute() }
        .onChange(of: invitationRouteToken) { _, _ in applyInvitationRoute() }
        .onChange(of: visibleIncoming.count) { _, count in
            // 待处理邀请数同步到页签红点/角标：接受/拒绝后才清零，
            // 只是看过邀请列表不清零。
            AppBadgeCenter.shared.updateInviteCount(count)
        }
    }

    private func applyInvitationRoute() {
        guard invitationRouteToken != handledInvitationRouteToken else { return }
        handledInvitationRouteToken = invitationRouteToken
        if invitationRouteToken > 0 {
            section = .invitations
        }
    }

    private var sectionPicker: some View {
        // 设计稿 .subnav：16.5pt 文字页签 + 陶土橙手绘感下划线，高 48、间距 24。
        HStack(spacing: 24) {
            ForEach(Section.allCases, id: \.self) { item in
                Button {
                    section = item
                } label: {
                    HStack(spacing: Theme.S.xs) {
                        Text(item.title)
                        if item == .invitations, !visibleIncoming.isEmpty {
                            Text(visibleIncoming.count.formatted())
                                .font(Theme.F.tiny)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .foregroundStyle(Theme.C.accent)
                                .background(Theme.C.tint, in: Capsule())
                        }
                    }
                    .font(Theme.F.name.weight(section == item ? .semibold : .regular))
                    .foregroundStyle(section == item ? Color(hex: 0x332B25) : Color(hex: 0x847E76))
                    .frame(minHeight: 48)
                    .overlay(alignment: .bottom) {
                        if section == item {
                            Capsule()
                                .fill(Color(hex: 0xD2734A))
                                .frame(height: 3)
                                .padding(.horizontal, 2)
                                .rotationEffect(.degrees(-2))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(section == item ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var contacts: some View {
        // 设计稿 .friends-banner：水彩大图在前，点开看邀请。
        Button {
            section = .invitations
        } label: {
            ConfigurableWatercolorBanner(
                placement: .companion,
                artwork: "WatercolorFriends",
                title: "邀请",
                subtitle: "收到的和发出的，都在这里 ›"
            )
        }
        .buttonStyle(.plain)
        .padding(.bottom, Theme.S.lg)
        .accessibilityLabel("查看同频邀请")

        if visibleCompanions.isEmpty {
            WatercolorEmptyState(
                artwork: "WatercolorRecognition",
                title: "还没有同频的人",
                detail: "对方接受邀请后，你们就可以互发信息。"
            ) {
                Button("通过探真 ID 或二维码添加") { showingAdd = true }
                    .buttonStyle(OutlineButtonStyle())
            }
        } else {
            ForEach(visibleCompanions) { profile in
                // 设计稿 .friend-row：高 81、分隔线、头像 51、信封钮 41 圆。
                HStack(spacing: Theme.S.sm) {
                    profileLink(profile, subtitle: contactSubtitle(profile))

                    NavigationLink {
                        ChatView(profile: profile, directComposer: true)
                    } label: {
                        Image(systemName: "message")
                            .frame(width: 41, height: 41)
                            .foregroundStyle(Color(hex: 0x9E5F44))
                            .background(Color(hex: 0xF9F0E6), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.format("给 %@ 发信息", profile.displayName))
                }
                .frame(minHeight: 81)
                .overlay(alignment: .bottom) { PostRule() }
            }

            // 设计稿底部：二维码缩略图入口，接现有输 ID / 扫码流程。
            Button {
                showingAdd = true
            } label: {
                HStack(spacing: Theme.S.sm) {
                    Image(systemName: "qrcode")
                        .font(.system(size: 19, weight: .medium))
                    Text("添加你认识的人")
                        .font(Theme.F.caption.weight(.semibold))
                }
                .foregroundStyle(Theme.C.accent)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, Theme.S.md)
        }
    }

    @ViewBuilder
    private var invitations: some View {
        if visibleIncoming.isEmpty && visibleOutgoing.isEmpty {
            WatercolorEmptyState(
                artwork: "WatercolorRecognition",
                title: "暂时没有同频邀请",
                detail: "收到和发出的同频邀请都会出现在这里。"
            ) {
                EmptyView()
            }
        } else {
            ForEach(visibleIncoming) { request in
                invitationCard(request, received: true)
            }
            ForEach(visibleOutgoing) { request in
                invitationCard(request, received: false)
            }
        }
    }

    private func invitationCard(_ request: IncomingCompanionRequest, received: Bool) -> some View {
        VStack(alignment: .leading, spacing: Theme.S.md) {
            profileLink(
                request.profile,
                subtitle: L10n.string(received ? "想邀请你成为同频" : "已发出邀请，等待回应")
            )

            if let message = request.requestMessage, !message.isEmpty {
                // 邀请附言也是正文：原生选中复制，与广场/信息一致。
                SelectableText(text: message, color: Theme.C.textSoft)
                    .padding(Theme.S.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.C.fieldSurface, in: RoundedRectangle(cornerRadius: Theme.R.button))
            }

            if received {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Theme.S.sm) {
                        invitationDecision(request)
                    }
                    VStack(spacing: Theme.S.sm) {
                        invitationDecision(request)
                    }
                }
                .disabled(vm.pendingUserIDs.contains(request.id))
            } else {
                Button("撤回邀请") { withdrawal = request }
                    .buttonStyle(OutlineButtonStyle(fullWidth: true))
                    .disabled(vm.pendingUserIDs.contains(request.id))
            }
        }
        .card()
        .padding(.bottom, Theme.S.md)
    }

    @ViewBuilder
    private func invitationDecision(_ request: IncomingCompanionRequest) -> some View {
        Button("暂不认识") { Task { await vm.cancelInvitation(request.id) } }
            .buttonStyle(OutlineButtonStyle(fullWidth: true))
        Button("接受邀请") { Task { await vm.accept(request) } }
            .buttonStyle(PrimaryButtonStyle(fullWidth: true))
    }

    private func profileLink(_ profile: PublicProfile, subtitle: String) -> some View {
        NavigationLink {
            PublicProfileView(publicId: profile.publicId, onRelationshipChanged: refresh)
        } label: {
            HStack(spacing: 14) {
                ProfileAvatar(userID: profile.id, avatarID: profile.avatarId, size: 51)
                VStack(alignment: .leading, spacing: Theme.S.xs) {
                    Text(profile.displayName)
                        .font(Theme.F.bodyLarge)
                        .foregroundStyle(Theme.C.text)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(Theme.F.caption)
                            .foregroundStyle(Theme.C.textMuted)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(L10n.string("查看认识卡"))
    }

    private func contactSubtitle(_ profile: PublicProfile) -> String {
        let topics = profile.interestTags.isEmpty ? profile.tags : profile.interestTags
        return topics.isEmpty ? profile.bio : topics.prefix(2).map { L10n.string($0) }.joined(separator: " · ")
    }

    private func loadError(_ error: String) -> some View {
        VStack(spacing: Theme.S.md) {
            Text(L10n.string(error))
                .font(Theme.F.caption)
                .foregroundStyle(Theme.C.textMuted)
                .multilineTextAlignment(.center)
            Button("重试", action: refresh)
                .buttonStyle(OutlineButtonStyle())
        }
        .frame(maxWidth: .infinity)
        .card()
    }

    private func refresh() {
        Task { await reload() }
    }

    private func reload() async {
        guard let ownerID = session.me?.id else { return }
        await vm.load(ownerID: ownerID)
    }

    private var visibleCompanions: [PublicProfile] {
        vm.companions.filter { !session.locallyBlockedUserIDs.contains($0.id) }
    }

    private var visibleIncoming: [IncomingCompanionRequest] {
        vm.incoming.filter { !session.locallyBlockedUserIDs.contains($0.id) }
    }

    private var visibleOutgoing: [IncomingCompanionRequest] {
        vm.outgoing.filter { !session.locallyBlockedUserIDs.contains($0.id) }
    }
}

@MainActor
final class CompanionVM: ObservableObject {
    @Published private(set) var companions: [PublicProfile] = []
    @Published private(set) var incoming: [IncomingCompanionRequest] = []
    @Published private(set) var outgoing: [IncomingCompanionRequest] = []
    @Published private(set) var pendingUserIDs: Set<Int> = []
    @Published private(set) var error: String?
    @Published private(set) var hasSnapshot = false
    private var activeOwnerID: Int?
    private var didLoadSnapshot = false
    private var loadGeneration = 0

    func load(ownerID: Int) async {
        // 与信息页同一绑定方式：加载绑登录凭证，A 的在途请求
        // 换 B 登录后结果丢弃，不写界面、也不写 A 的本机快照
        // （请求可能实际带着 B 的凭证返回 B 的数据）。
        guard ownerID > 0, let expectedToken = TokenStore.token else { return }
        loadGeneration += 1
        let generation = loadGeneration
        if activeOwnerID != ownerID {
            activeOwnerID = ownerID
            didLoadSnapshot = false
            hasSnapshot = false
            companions = []
            incoming = []
            outgoing = []
            pendingUserIDs = []
        }

        error = nil

        if !didLoadSnapshot {
            let cached = await ContentSnapshotStore.shared.companions(ownerID: ownerID)
            guard isCurrent(generation, ownerID: ownerID, expectedToken: expectedToken) else { return }
            if let cached {
                companions = cached.companions
                incoming = cached.incoming
                outgoing = cached.outgoing
            } else {
                let localProfiles = (try? await ChatLocalStore.shared.profiles(ownerID: ownerID)) ?? []
                guard isCurrent(generation, ownerID: ownerID, expectedToken: expectedToken) else { return }
                companions = localProfiles
            }
            hasSnapshot = true
            didLoadSnapshot = true
        }

        do {
            let list = try await API.shared.companions()
            guard isCurrent(generation, ownerID: ownerID, expectedToken: expectedToken) else { return }
            companions = list.companions
            incoming = list.incoming
            outgoing = list.outgoing
            error = nil
            try? await ContentSnapshotStore.shared.saveCompanions(list, ownerID: ownerID)
        } catch is CancellationError {
            return
        } catch {
            guard isCurrent(generation, ownerID: ownerID, expectedToken: expectedToken) else { return }
            self.error = hasSnapshot ? nil : error.localizedDescription
        }
    }

    private func isCurrent(_ generation: Int, ownerID: Int, expectedToken: String) -> Bool {
        generation == loadGeneration
            && activeOwnerID == ownerID
            && TokenStore.token == expectedToken
            && !Task.isCancelled
    }

    func accept(_ request: IncomingCompanionRequest) async {
        await updateInvitation(request.id, acceptedProfile: request.profile)
    }

    func cancelInvitation(_ userId: Int) async {
        await updateInvitation(userId, acceptedProfile: nil)
    }

    private func updateInvitation(_ userId: Int, acceptedProfile: PublicProfile?) async {
        guard let ownerID = activeOwnerID,
              let expectedToken = TokenStore.token,
              pendingUserIDs.insert(userId).inserted else { return }
        // 接受/拒绝/撤回同样绑凭证：换账号后旧操作的结果
        // 不得写进新账号界面或旧账号快照。
        func isStillCurrent() -> Bool {
            self.activeOwnerID == ownerID && TokenStore.token == expectedToken
        }
        defer {
            if activeOwnerID == ownerID { pendingUserIDs.remove(userId) }
        }

        let publicID = acceptedProfile?.publicId
            ?? incoming.first(where: { $0.id == userId })?.profile.publicId
            ?? outgoing.first(where: { $0.id == userId })?.profile.publicId
        do {
            if acceptedProfile != nil {
                try await API.shared.acceptCompanion(userId: userId)
                Session.current?.unhideUser(userId)
            } else {
                try await API.shared.cancelCompanionInvitation(userId: userId)
            }
            guard isStillCurrent() else { return }
            loadGeneration += 1
            incoming.removeAll { $0.id == userId }
            outgoing.removeAll { $0.id == userId }
            if let acceptedProfile, !companions.contains(where: { $0.id == userId }) {
                companions.insert(acceptedProfile, at: 0)
            }
            await ContentSnapshotStore.shared.invalidateCompanions(ownerID: ownerID)
            if let publicID {
                await ContentSnapshotStore.shared.removeUserLookup(ownerID: ownerID, publicID: publicID)
            }
            guard isStillCurrent() else { return }
            await load(ownerID: ownerID)
        } catch APIError.notFound(let message) {
            guard isStillCurrent() else { return }
            await load(ownerID: ownerID)
            guard isStillCurrent() else { return }
            self.error = message
        } catch {
            guard isStillCurrent() else { return }
            self.error = error.localizedDescription
        }
    }
}
