import SwiftUI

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
    /// 默认从「遇见」开始：它是产品的入口；消息和同频是关系建立后的去处。
    @State private var selectedTab: AppTab = .meet
    @State private var showingRecognitionCard = false

    var body: some View {
        TabView(selection: $selectedTab) {
            MeetView(pendingReplyID: $pendingReplyID, pendingIntent: $pendingIntent) {
                selectedTab = .profile
                showingRecognitionCard = true
            }
                .tabItem { Label("遇见", systemImage: selectedTab == .meet ? "leaf.fill" : "leaf") }
                .tag(AppTab.meet)

            CompanionView()
                .tabItem { Label("同频", systemImage: selectedTab == .companions ? "person.2.fill" : "person.2") }
                .tag(AppTab.companions)

            MessagesView(selectedTab: $selectedTab)
                .tabItem { Label("慢信", systemImage: selectedTab == .messages ? "envelope.fill" : "envelope") }
                .tag(AppTab.messages)

            ProfileView(showingRecognitionCard: $showingRecognitionCard)
                .tabItem { Label("我的角落", systemImage: selectedTab == .profile ? "person.fill" : "person") }
                .tag(AppTab.profile)
        }
        .tint(Theme.C.clay)
        .environment(\.symbolVariants, .none)
    }
}
