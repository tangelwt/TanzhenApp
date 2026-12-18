import SwiftUI
import UIKit

@main
struct TanzhenApp: App {
    @UIApplicationDelegateAdaptor(TanzhenAppDelegate.self) private var appDelegate
    @StateObject private var session = Session()

    init() {
        Self.configureAppearance()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(session)
                .defaultAppStorage(TanzhenEnvironment.defaults)
                .tint(Theme.C.accent)
                .preferredColorScheme(.light)   // 第一版只做浅色，先把一种做好
        }
    }

    private static func configureAppearance() {
        // iOS 26 draws the navigation and tab bars with the system glass material.
        if #available(iOS 26, *) { return }

        let primary = UIColor(Theme.C.text)
        let muted = UIColor(Theme.C.textMuted)
        let accent = UIColor(Theme.C.accent)
        let surface = UIColor(Theme.C.surface)
        let border = UIColor(Theme.C.border)

        let navigation = UINavigationBarAppearance()
        navigation.configureWithOpaqueBackground()
        navigation.backgroundColor = surface
        navigation.shadowColor = border
        navigation.titleTextAttributes = [
            .foregroundColor: primary,
            .font: roundedFont(size: 17, weight: Theme.F.usesLatinFonts ? .semibold : .medium, textStyle: .headline)
        ]
        navigation.largeTitleTextAttributes = [
            .foregroundColor: primary,
            .font: roundedFont(size: 32, weight: Theme.F.usesLatinFonts ? .bold : .medium, textStyle: .largeTitle)
        ]
        UINavigationBar.appearance().standardAppearance = navigation
        UINavigationBar.appearance().scrollEdgeAppearance = navigation
        UINavigationBar.appearance().compactAppearance = navigation

        let item = UITabBarItemAppearance()
        item.normal.iconColor = muted
        item.normal.titleTextAttributes = [
            .foregroundColor: muted,
            .font: roundedFont(size: 10.5, weight: .semibold, textStyle: .caption2)
        ]
        item.selected.iconColor = accent
        item.selected.titleTextAttributes = [
            .foregroundColor: accent,
            .font: roundedFont(size: 10.5, weight: .bold, textStyle: .caption2)
        ]

        let tabs = UITabBarAppearance()
        tabs.configureWithOpaqueBackground()
        tabs.backgroundColor = surface
        tabs.shadowColor = border
        tabs.stackedLayoutAppearance = item
        tabs.inlineLayoutAppearance = item
        tabs.compactInlineLayoutAppearance = item
        UITabBar.appearance().standardAppearance = tabs
        UITabBar.appearance().scrollEdgeAppearance = tabs
    }

    private static func roundedFont(size: CGFloat, weight: UIFont.Weight, textStyle: UIFont.TextStyle) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        let rounded = base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: size) } ?? base
        return UIFontMetrics(forTextStyle: textStyle).scaledFont(for: rounded)
    }
}

@MainActor
final class Session: ObservableObject {
    @Published var me: Me? {
        didSet { MeCache.save(me) }
    }
    @Published var isSignedIn: Bool = TokenStore.token != nil
    @Published private(set) var locallyBlockedUserIDs: Set<Int> = []
    @Published private(set) var isRestoringProfile = false
    @Published private(set) var profileRestoreError: String?

    /// 今天选过的心情。选过之后这一天就直接进"今天"，不再拦一次。
    @Published var todayMood: String?
    private let moodKey = "tanzhen.mood.date"
    private let moodValKey = "tanzhen.mood.value"
    private var authGeneration = 0

    init() {
        let hasToken = TokenStore.token != nil
        let cachedMe = hasToken ? MeCache.load() : nil
        me = cachedMe
        isRestoringProfile = hasToken && cachedMe == nil
        restoreTodayMood()
    }

    func refresh() async {
        authGeneration += 1
        let generation = authGeneration
        guard let expectedToken = TokenStore.token else {
            isSignedIn = false
            me = nil
            isRestoringProfile = false
            profileRestoreError = nil
            return
        }
        if me == nil { isRestoringProfile = true }
        profileRestoreError = nil
        do {
            let current = try await API.shared.me()
            guard isCurrentAuth(generation, expectedToken: expectedToken) else { return }
            me = current
            isSignedIn = true
            isRestoringProfile = false
            profileRestoreError = nil
            await receivePendingChats(
                ownerID: current.id,
                expectedToken: expectedToken,
                generation: generation
            )
            if AppBadgeCenter.shared.ownerID == current.id {
                await AppBadgeCenter.shared.refresh(blockedIDs: locallyBlockedUserIDs)
            }
        } catch APIError.server(let msg) where msg.contains("失效") || msg.contains("停用") {
            guard isCurrentAuth(generation, expectedToken: expectedToken) else { return }
            isRestoringProfile = false
            await signOut()
        } catch {
            // 网络问题不要把人踢下线
            guard isCurrentAuth(generation, expectedToken: expectedToken) else { return }
            isRestoringProfile = false
            if me == nil { profileRestoreError = error.localizedDescription }
        }
    }

    func signOut() async {
        // 先让所有旧请求失效，避免退出期间的返回值重新写回会话。
        authGeneration += 1
        // token 还在时注销这台设备的推送登记，并清图标角标。
        await PushManager.shared.handleSignOut()
        await API.shared.signOut()
        isSignedIn = false
        me = nil
        isRestoringProfile = false
        profileRestoreError = nil
        todayMood = nil
        locallyBlockedUserIDs = []
        TanzhenEnvironment.defaults.removeObject(forKey: moodKey)
    }

    func markUserBlocked(_ userID: Int) {
        guard userID > 0 else { return }
        locallyBlockedUserIDs.insert(userID)
    }

    /// 每次确认登录状态后先收取内存中转消息。只有完整写入本机后，收件回执才会让服务器清除它。
    private func receivePendingChats(ownerID: Int, expectedToken: String, generation: Int) async {
        guard isCurrentAuth(generation, expectedToken: expectedToken) else { return }
        if let conversations = try? await API.shared.conversations() {
            guard isCurrentAuth(generation, expectedToken: expectedToken) else { return }
            for conversation in conversations {
                try? await ChatLocalStore.shared.saveProfile(conversation.profile, ownerID: ownerID)
                guard isCurrentAuth(generation, expectedToken: expectedToken) else { return }
            }
        }
        guard isCurrentAuth(generation, expectedToken: expectedToken) else { return }
        try? await ChatInbox.shared.sync(ownerID: ownerID, expectedToken: expectedToken)
    }

    private func isCurrentAuth(_ generation: Int, expectedToken: String) -> Bool {
        generation == authGeneration
            && TokenStore.token == expectedToken
            && !Task.isCancelled
    }

    // MARK: - 今日心情

    func setTodayMood(_ mood: String) {
        todayMood = mood
        TanzhenEnvironment.defaults.set(todayKey(), forKey: moodKey)
        TanzhenEnvironment.defaults.set(mood, forKey: moodValKey)
    }

    private func restoreTodayMood() {
        if TanzhenEnvironment.defaults.string(forKey: moodKey) == todayKey() {
            todayMood = TanzhenEnvironment.defaults.string(forKey: moodValKey)
        }
    }

    private func todayKey() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }
}

private enum MeCache {
    private static var fileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(TanzhenEnvironment.localName("TanzhenProfile"), isDirectory: true)
            .appendingPathComponent("me.json")
    }

    static func load() -> Me? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(Me.self, from: data)
    }

    static func save(_ me: Me?) {
        guard let me else {
            try? FileManager.default.removeItem(at: fileURL)
            return
        }
        let directory = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: directory.path
        )
        var protectedDirectory = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? protectedDirectory.setResourceValues(values)
        guard let data = try? JSONEncoder().encode(me) else { return }
        try? data.write(to: fileURL, options: [.atomic, .completeFileProtectionUnlessOpen])
    }
}

enum PostSnapshotKind: String {
    case encounters
    case ownPosts = "own-posts"
}

/// 遇见、自己的片刻和同频关系都以服务器为准，但先保留一份按账号隔离的本机快照。
/// 页面可以先显示上一次成功读取的内容，再在后台刷新；快照不参与写操作的权限判断。
actor ContentSnapshotStore {
    static let shared = ContentSnapshotStore()

    private let rootURL: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(rootURL: URL? = nil) {
        if let rootURL {
            self.rootURL = rootURL
        } else {
            self.rootURL = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            )[0].appendingPathComponent(TanzhenEnvironment.localName("TanzhenSnapshots"), isDirectory: true)
        }
        encoder.outputFormatting = [.sortedKeys]
    }

    func posts(ownerID: Int, kind: PostSnapshotKind) -> [Post]? {
        read([Post].self, ownerID: ownerID, fileName: "\(kind.rawValue).json")
    }

    func savePosts(_ posts: [Post], ownerID: Int, kind: PostSnapshotKind) throws {
        try write(posts, ownerID: ownerID, fileName: "\(kind.rawValue).json")
    }

    func companions(ownerID: Int) -> CompanionList? {
        read(CompanionList.self, ownerID: ownerID, fileName: "companions.json")
    }

    func saveCompanions(_ list: CompanionList, ownerID: Int) throws {
        try write(list, ownerID: ownerID, fileName: "companions.json")
    }

    func invalidateCompanions(ownerID: Int) {
        guard ownerID > 0 else { return }
        try? FileManager.default.removeItem(
            at: accountURL(ownerID: ownerID).appendingPathComponent("companions.json")
        )
    }

    func userLookup(ownerID: Int, publicID: String) -> UserLookup? {
        guard let key = publicIDKey(publicID) else { return nil }
        return read(UserLookup.self, ownerID: ownerID, fileName: "user-\(key).json")
    }

    func saveUserLookup(_ lookup: UserLookup, ownerID: Int, publicID: String) throws {
        guard let key = publicIDKey(publicID) else { return }
        try write(lookup, ownerID: ownerID, fileName: "user-\(key).json")
    }

    func publicMoments(ownerID: Int, publicID: String) -> PublicMoments? {
        guard let key = publicIDKey(publicID) else { return nil }
        return read(PublicMoments.self, ownerID: ownerID, fileName: "moments-\(key).json")
    }

    func savePublicMoments(_ moments: PublicMoments, ownerID: Int, publicID: String) throws {
        guard let key = publicIDKey(publicID) else { return }
        try write(moments, ownerID: ownerID, fileName: "moments-\(key).json")
    }

    func postDetail(ownerID: Int, postID: Int) -> PostDetail? {
        guard postID > 0 else { return nil }
        return read(PostDetail.self, ownerID: ownerID, fileName: "post-\(postID).json")
    }

    func savePostDetail(_ detail: PostDetail, ownerID: Int) throws {
        try write(detail, ownerID: ownerID, fileName: "post-\(detail.post.id).json")
    }

    /// 写操作成功后同步清掉相关快照，避免下次离线打开又看见已经删除的内容。
    func removePost(ownerID: Int, postID: Int) {
        guard ownerID > 0, postID > 0 else { return }
        for kind in [PostSnapshotKind.encounters, .ownPosts] {
            guard let cached = posts(ownerID: ownerID, kind: kind) else { continue }
            try? savePosts(cached.filter { $0.id != postID }, ownerID: ownerID, kind: kind)
        }

        let directory = accountURL(ownerID: ownerID)
        try? FileManager.default.removeItem(
            at: directory.appendingPathComponent("post-\(postID).json")
        )
        updateMomentFiles(in: directory) { moments in
            PublicMoments(
                profile: moments.profile,
                posts: moments.posts.filter { $0.id != postID },
                access: moments.access
            )
        }
    }

    /// 删回应成功后同步列表快照（广场/记录/个人空间的预览评论与计数），
    /// 避免下次离线打开又看见已删除的回应。详情快照由详情页自己
    /// 保存更新后的版本，这里不重复改，避免计数减两次。
    func removeResponse(ownerID: Int, postID: Int, responseID: Int) {
        guard ownerID > 0, postID > 0, responseID > 0 else { return }
        for kind in [PostSnapshotKind.encounters, .ownPosts] {
            guard let cached = posts(ownerID: ownerID, kind: kind),
                  cached.contains(where: { $0.id == postID }) else { continue }
            try? savePosts(
                cached.removingResponse(postID: postID, responseID: responseID),
                ownerID: ownerID,
                kind: kind
            )
        }
        updateMomentFiles(in: accountURL(ownerID: ownerID)) { moments in
            PublicMoments(
                profile: moments.profile,
                posts: moments.posts.removingResponse(postID: postID, responseID: responseID),
                access: moments.access
            )
        }
    }

    func removeUserLookup(ownerID: Int, publicID: String) {
        guard ownerID > 0, let key = publicIDKey(publicID) else { return }
        try? FileManager.default.removeItem(
            at: accountURL(ownerID: ownerID).appendingPathComponent("user-\(key).json")
        )
    }

    func removePublicMoments(ownerID: Int, publicID: String) {
        guard ownerID > 0, let key = publicIDKey(publicID) else { return }
        try? FileManager.default.removeItem(
            at: accountURL(ownerID: ownerID).appendingPathComponent("moments-\(key).json")
        )
    }

    func removePostDetail(ownerID: Int, postID: Int) {
        guard ownerID > 0, postID > 0 else { return }
        try? FileManager.default.removeItem(
            at: accountURL(ownerID: ownerID).appendingPathComponent("post-\(postID).json")
        )
    }

    /// 拉黑后清掉人物、公开片刻、同频列表和该作者的详情快照。
    func removeUser(ownerID: Int, userID: Int, publicID: String) {
        guard ownerID > 0, userID > 0 else { return }
        let directory = accountURL(ownerID: ownerID)
        if let key = publicIDKey(publicID) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent("user-\(key).json"))
            try? FileManager.default.removeItem(at: directory.appendingPathComponent("moments-\(key).json"))
        }

        if let cached = posts(ownerID: ownerID, kind: .encounters) {
            try? savePosts(
                cached.filter { $0.userId != userID },
                ownerID: ownerID,
                kind: .encounters
            )
        }
        if let cached = companions(ownerID: ownerID) {
            let filtered = CompanionList(
                companions: cached.companions.filter { $0.id != userID },
                incoming: cached.incoming.filter { $0.profile.id != userID },
                outgoing: cached.outgoing.filter { $0.profile.id != userID }
            )
            try? saveCompanions(filtered, ownerID: ownerID)
        }

        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ) else { return }
        for url in files where url.lastPathComponent.hasPrefix("post-") {
            guard let data = try? Data(contentsOf: url),
                  let detail = try? decoder.decode(PostDetail.self, from: data),
                  detail.post.userId == userID else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    func removeAccount(ownerID: Int) {
        guard ownerID > 0 else { return }
        try? FileManager.default.removeItem(at: accountURL(ownerID: ownerID))
    }

    private func read<T: Decodable>(_ type: T.Type, ownerID: Int, fileName: String) -> T? {
        guard ownerID > 0 else { return nil }
        let url = accountURL(ownerID: ownerID).appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(type, from: data)
    }

    private func write<T: Encodable>(_ value: T, ownerID: Int, fileName: String) throws {
        guard ownerID > 0 else { return }
        let directory = accountURL(ownerID: ownerID)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: directory.path
        )
        var protectedDirectory = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? protectedDirectory.setResourceValues(values)
        let data = try encoder.encode(value)
        try data.write(
            to: directory.appendingPathComponent(fileName),
            options: [.atomic, .completeFileProtectionUnlessOpen]
        )
    }

    private func accountURL(ownerID: Int) -> URL {
        rootURL.appendingPathComponent(String(ownerID), isDirectory: true)
    }

    private func publicIDKey(_ publicID: String) -> String? {
        let normalized = TanzhenPublicID.normalized(publicID)
        return TanzhenPublicID.isLookupValid(normalized) ? normalized.lowercased() : nil
    }

    private func updateMomentFiles(
        in directory: URL,
        transform: (PublicMoments) -> PublicMoments
    ) {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ) else { return }
        for url in files where url.lastPathComponent.hasPrefix("moments-") {
            guard let data = try? Data(contentsOf: url),
                  let moments = try? decoder.decode(PublicMoments.self, from: data),
                  let encoded = try? encoder.encode(transform(moments)) else { continue }
            try? encoded.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
        }
    }
}
