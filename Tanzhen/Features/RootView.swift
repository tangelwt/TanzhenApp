import SwiftUI
import UIKit

struct RootView: View {
    @EnvironmentObject var session: Session
    @State private var linkedPublicID: String?
    @State private var showingGuestAccess = false
    @AppStorage("tanzhen.pendingGuestReply") private var pendingReplyID = 0
    @AppStorage("tanzhen.pendingGuestReplyIntent") private var pendingIntent = ""
    @State private var latestGuestReply: GuestReplyHandoff?

    var body: some View {
        ZStack {
            Theme.C.bg.ignoresSafeArea()

            if !session.isSignedIn {
                GuestEncounterView(
                    onSignIn: { showingGuestAccess = true },
                    onProfile: { postID in
                        linkedPublicID = nil
                        pendingIntent = ""
                        pendingReplyID = postID
                        showingGuestAccess = true
                    },
                    onReply: { postID in
                        linkedPublicID = nil
                        let intent: String
                        if let latestGuestReply, latestGuestReply.postID == postID {
                            intent = latestGuestReply.intent
                        } else {
                            intent = UUID().uuidString.lowercased()
                        }
                        latestGuestReply = GuestReplyHandoff(postID: postID, intent: intent)
                        pendingIntent = intent
                        pendingReplyID = postID
                        showingGuestAccess = true
                        Task { try? await API.shared.recordGuestReplyIntent(id: intent, postID: postID) }
                    }
                )
            } else if session.me == nil {
                profileRecovery
            } else {
                MainTabView(pendingReplyID: $pendingReplyID, pendingIntent: $pendingIntent)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: session.isSignedIn)
        .task { await session.refresh() }
        .onChange(of: session.isSignedIn) { _, signedIn in
            if signedIn { showingGuestAccess = false }
        }
        .onOpenURL { url in
            guard let publicID = TanzhenLink.publicID(from: url) else { return }
            linkedPublicID = publicID
            if !session.isSignedIn {
                pendingReplyID = 0
                pendingIntent = ""
                showingGuestAccess = true
            }
        }
        .sheet(isPresented: linkedProfilePresented) {
            if let linkedPublicID {
                NavigationStack {
                    PublicProfileView(publicId: linkedPublicID)
                }
            }
        }
        .sheet(isPresented: $showingGuestAccess, onDismiss: {
            if !session.isSignedIn, TokenStore.token == nil {
                pendingReplyID = 0
                pendingIntent = ""
            }
        }) {
            SignInView(onClose: { showingGuestAccess = false })
        }
    }

    private var profileRecovery: some View {
        VStack(spacing: Theme.S.lg) {
            if session.isRestoringProfile {
                ProgressView()
                Text("正在恢复你的本机资料…")
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.textMuted)
            } else {
                Image(systemName: "person.crop.circle.badge.exclamationmark")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(Theme.C.textMuted)
                Text(L10n.string(session.profileRestoreError ?? "暂时无法恢复账号资料"))
                    .font(Theme.F.body)
                    .foregroundStyle(Theme.C.textMuted)
                    .multilineTextAlignment(.center)
                Button("重试") { Task { await session.refresh() } }
                    .buttonStyle(OutlineButtonStyle())
            }
        }
        .padding(Theme.S.xxl)
    }

    private var linkedProfilePresented: Binding<Bool> {
        Binding(
            get: { session.isSignedIn && linkedPublicID != nil },
            set: { if !$0 { linkedPublicID = nil } }
        )
    }
}

enum AppTab: Hashable {
    case messages
    case companions
    case meet
    case profile
}

struct MainTabView: View {
    @Binding var pendingReplyID: Int
    @Binding var pendingIntent: String
    @EnvironmentObject private var session: Session
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var badgeCenter = AppBadgeCenter.shared
    @ObservedObject private var pushManager = PushManager.shared
    @ObservedObject private var pushRouter = PushRouter.shared
    /// 默认从「遇见」开始：它是产品的入口；信息和同频是关系建立后的去处。
    @State private var selectedTab: AppTab = .meet
    @State private var showingRecognitionCard = false
    @State private var pendingChatPeerID: Int?
    @State private var invitationRouteToken = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            MeetView(pendingReplyID: $pendingReplyID, pendingIntent: $pendingIntent) {
                selectedTab = .profile
                showingRecognitionCard = true
            }
                .tabItem { Label { Text("遇见") } icon: { tabIcon(selected: selectedTab == .meet, outline: "leaf", filled: "leaf.fill") } }
                .tag(AppTab.meet)

            CompanionView(invitationRouteToken: invitationRouteToken, selectedTab: $selectedTab)
                .tabItem { Label { Text("同频") } icon: { tabIcon(selected: selectedTab == .companions, outline: "person.2", filled: "person.2.fill") } }
                .badge(badgeCenter.pendingInviteCount > 0
                    ? Text("\(badgeCenter.pendingInviteCount)") : Text?.none)
                .tag(AppTab.companions)

            MessagesView(selectedTab: $selectedTab, pendingChatPeerID: $pendingChatPeerID)
                .tabItem { Label { Text("信息") } icon: { tabIcon(selected: selectedTab == .messages, outline: "message", filled: "message.fill") } }
                .badge(badgeCenter.totalUnread > 0
                    ? Text("\(badgeCenter.totalUnread)") : Text?.none)
                .tag(AppTab.messages)

            ProfileView(showingRecognitionCard: $showingRecognitionCard)
                .tabItem { Label { Text("我的角落") } icon: { tabIcon(selected: selectedTab == .profile, outline: "person", filled: "person.fill") } }
                .tag(AppTab.profile)
        }
        .tint(Theme.C.clay)
        .environment(\.symbolVariants, .none)
        .alert("温和提醒", isPresented: explanationPresented) {
            Button("好，开启") { PushManager.shared.confirmExplanation() }
            Button("先不用", role: .cancel) { PushManager.shared.declineExplanation() }
        } message: {
            Text("有人想认识你、有人给你写信时，轻轻提醒你一次。不带正文，你也可以随时在设置里关掉。")
        }
        .task(id: session.me?.id) {
            guard let ownerID = session.me?.id else { return }
            PushManager.shared.registerIfEnabled(ownerID: ownerID)
            PushManager.shared.ensureBadgePermissionIfEnabled()
            await badgeCenter.activate(
                ownerID: ownerID,
                blockedIDs: session.locallyBlockedUserIDs
            )
            consumePushRoute()
        }
        .onChange(of: scenePhase) { _, phase in
            // 回到前台刷新邀请/未读红点与角标（后台期间可能有新邀请/信息），
            // 列表随 refreshGeneration 同步重拉；顺带补登记推送 token。
            guard phase == .active, let ownerID = session.me?.id else { return }
            PushManager.shared.registerIfEnabled(ownerID: ownerID)
            Task {
                await badgeCenter.refresh(blockedIDs: session.locallyBlockedUserIDs)
            }
        }
        .onChange(of: selectedTab) { _, _ in
            // 切页签也全量刷新：不依赖推送，进同频/信息看到的就是最新，
            // 红点、邀请列表、信息列表同源同步。
            guard session.me != nil else { return }
            Task {
                await badgeCenter.refresh(blockedIDs: session.locallyBlockedUserIDs)
            }
        }
        .task(id: foregroundPollKey) {
            // 前台轮询：用户关了系统通知权限时没有推送可依赖，
            // 停在遇见页也要能靠红点知道有新邀请/新信息。
            guard scenePhase == .active, session.me != nil else { return }
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(45))
                } catch {
                    return
                }
                guard scenePhase == .active, session.me != nil else { return }
                await badgeCenter.refresh(blockedIDs: session.locallyBlockedUserIDs)
            }
        }
        .onChange(of: pushRouter.pendingRoute) { _, route in
            guard route != nil else { return }
            consumePushRoute()
        }
    }

    private var foregroundPollKey: String {
        "\(session.me?.id ?? 0)-\(scenePhase == .active)"
    }

    private var explanationPresented: Binding<Bool> {
        Binding(
            get: { pushManager.explanationPending },
            set: { if !$0 { PushManager.shared.declineExplanation() } }
        )
    }

    /// 点系统通知后的去向：邀请进同频邀请分段，信息进信息页/对应会话。
    /// 消费时校验当前账号与通知目标一致，不一致丢弃（换账号串路由）。
    private func consumePushRoute() {
        guard let route = pushRouter.consume(currentOwnerID: session.me?.id) else { return }
        switch route {
        case .invitations:
            selectedTab = .companions
            invitationRouteToken += 1
        case .messages:
            selectedTab = .messages
        case .conversation(let peerID):
            selectedTab = .messages
            pendingChatPeerID = peerID
        }
    }

    /// iOS 26 液态玻璃 TabBar 会把 SF Symbol 自动换成实心变体，symbolVariants .none 压不住。
    /// 把描边符号渲染成定色图片喂给 tabItem，系统不再做变体替换：未选中黑色空心，选中橙色实心。
    private func tabIcon(selected: Bool, outline: String, filled: String) -> Image {
        let config = UIImage.SymbolConfiguration(pointSize: 15.75, weight: .regular)
        let name = selected ? filled : outline
        let color = selected ? UIColor(Theme.C.clay) : UIColor.black
        let image = UIImage(systemName: name, withConfiguration: config)?
            .withTintColor(color, renderingMode: .alwaysOriginal)
        return Image(uiImage: image ?? UIImage())
    }
}
