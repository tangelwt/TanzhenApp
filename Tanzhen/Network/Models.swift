import Foundation

/// 每篇记录由作者自己决定给谁看。
/// "成为同频"不等于"拿到对方全部日记本"——否则写东西时会有压力。
enum Visibility: String, Codable, CaseIterable, Identifiable {
    case `public`
    case companions
    case `private`

    var id: String { rawValue }

    var label: String {
        switch self {
        case .public: L10n.string("公开到遇见")
        case .companions: L10n.string("仅同频的人可见")
        case .private: L10n.string("仅自己可见")
        }
    }

    var icon: String {
        switch self {
        case .public: "sparkles"
        case .companions: "person.2"
        case .private: "lock"
        }
    }
}

enum PostScope: String {
    case recent
    case today
    case mine
}

/// 探真 ID 是可分享的公开身份，不是邮箱或用户名。
///
/// ID 可为 1–16 位英文字母或数字；查找不区分大小写，展示保留填写时的大小写。
enum TanzhenPublicID {
    static func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isLookupValid(_ value: String) -> Bool {
        let id = normalized(value)
        return matches(id, pattern: "^[A-Za-z0-9]{1,16}$")
    }

    static func validationMessage(forCustomID value: String) -> String? {
        let id = normalized(value)
        guard matches(id, pattern: "^[A-Za-z0-9]{1,16}$") else {
            return L10n.string("请输入 1–16 位英文字母或数字")
        }
        return nil
    }

    private static func matches(_ value: String, pattern: String) -> Bool {
        value.range(of: pattern, options: .regularExpression) != nil
    }
}

enum TanzhenLink {
    static func publicID(from url: URL) -> String? {
        guard url.scheme?.lowercased() == "tanzhen", url.host?.lowercased() == "u" else {
            return nil
        }

        let publicID = TanzhenPublicID.normalized(
            url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        )
        guard TanzhenPublicID.isLookupValid(publicID) else { return nil }
        return publicID
    }
}

/// 相机和相册识别到的二维码共用同一套内容解析，避免两条扫码路径行为不一致。
enum TanzhenQRCode {
    static func publicID(from rawValue: String) -> String? {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: value), let publicID = TanzhenLink.publicID(from: url) {
            return publicID
        }

        let publicID = TanzhenPublicID.normalized(value)
        return TanzhenPublicID.isLookupValid(publicID) ? publicID : nil
    }
}

struct Post: Identifiable, Codable, Equatable {
    let id: Int
    let userId: Int
    /// 只由「遇见」接口附带，用来从一段片刻走到对方的认识卡。
    /// 其他记录接口不返回它，避免把可分享的探真 ID 扩散到不需要它的地方。
    let authorPublicId: String?
    /// 遇见接口附带作者当前设置的称呼和头像，所有页面都从同一份个人资料显示身份。
    let authorNickname: String?
    let authorAvatarId: String?
    let mood: String?
    let content: String
    let createdAt: Double
    let visibilityRaw: String?
    /// 只来自服务端 responses 表的轻回应计数；没有互动时为 0，不使用前端样板数据。
    let reactionCount: Int?
    /// 当前用户是否已经对这条片刻点过「理解」；自己的片刻也可以表达一次理解。
    let viewerUnderstood: Bool?
    /// 只有作者的详情页会展示完整的认真回应数量；其他人只看得到自己有权限看的正文。
    let messageCount: Int?
    /// 只有「遇见」接口可能返回；完全由用户主动填写的认识卡得出，绝不来自热度或停留时长。
    let matchReasons: [String]?
    /// 图片不含公开 URL；App 会带登录凭证按记录权限读取。
    let images: [PostImage]?
    /// 片刻附带的一段短视频（可选）。同样不含公开 URL，播放和封面都带登录凭证读取。
    let video: PostVideo?
    /// 遇见和记录卡片最多附带 3 条最新评论；详情页再返回完整评论。
    let comments: [Response]?
    var guestVisible: Bool? = nil

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case authorPublicId = "author_public_id"
        case authorNickname = "author_nickname"
        case authorAvatarId = "author_avatar_id"
        case mood
        case content
        case createdAt = "created_at"
        case visibilityRaw = "visibility"
        case reactionCount = "reaction_count"
        case viewerUnderstood = "viewer_understood"
        case messageCount = "message_count"
        case matchReasons
        case images
        case video
        case comments
        case guestVisible = "guest_visible"
    }

    var date: Date { Date(timeIntervalSince1970: createdAt / 1000) }
    var visibility: Visibility { Visibility(rawValue: visibilityRaw ?? "private") ?? .private }
    var actualReactionCount: Int { reactionCount ?? 0 }
    var hasViewerUnderstood: Bool { viewerUnderstood ?? false }
    var postImages: [PostImage] { images ?? [] }
    var visibleComments: [Response] { comments ?? [] }
    var authorDisplayName: String {
        let value = authorNickname?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? Pseudonym.of(userId) : value
    }

    /// 本地即时同步一条已删除的回应：预览评论移除、回应计数减一。
    /// 被删回应可能不在最多 3 条的预览里，计数仍要减；计数不减到负数。
    /// 只应由删除成功广播调用一次，重复调用会重复减计数，调用方靠
    /// 广播只发一次保证（见 TanzhenDeletionBroadcast）。
    func removingResponse(id responseID: Int) -> Post {
        Post(
            id: id,
            userId: userId,
            authorPublicId: authorPublicId,
            authorNickname: authorNickname,
            authorAvatarId: authorAvatarId,
            mood: mood,
            content: content,
            createdAt: createdAt,
            visibilityRaw: visibilityRaw,
            reactionCount: reactionCount,
            viewerUnderstood: viewerUnderstood,
            messageCount: messageCount.map { max(0, $0 - 1) },
            matchReasons: matchReasons,
            images: images,
            video: video,
            comments: comments?.filter { $0.id != responseID },
            guestVisible: guestVisible
        )
    }
}

extension Array where Element == Post {
    /// 删除片刻广播的统一处理：所有列表都走这里，避免各写一份过滤。
    func removingPost(id postID: Int) -> [Post] {
        filter { $0.id != postID }
    }

    /// 删除回应广播的统一处理：只动目标片刻，其余原样保留顺序。
    func removingResponse(postID: Int, responseID: Int) -> [Post] {
        map { $0.id == postID ? $0.removingResponse(id: responseID) : $0 }
    }
}

struct PostImage: Identifiable, Codable, Hashable {
    let id: Int
}

/// 视频分类：官方科普与用户日常。服务端字段 videoCategory / category 同值。
enum PostVideoCategory: String, Codable, CaseIterable, Identifiable {
    case knowledge
    case daily

    var id: String { rawValue }

    var label: String {
        switch self {
        case .knowledge: L10n.string("科普")
        case .daily: L10n.string("日常")
        }
    }
}

/// 片刻视频的元信息。播放地址不下发，App 按 postId + video.id 带凭证请求：
/// GET /api/posts/{postId}/video/{videoId}（流式，服务端需支持 Range），
/// 封面 GET /api/posts/{postId}/video/{videoId}/poster。
/// 刻意没有播放数 / 点赞数字段。
struct PostVideo: Identifiable, Codable, Equatable {
    let id: Int
    let categoryRaw: String?
    let durationMs: Int?
    let width: Int?
    let height: Int?
    let hasPoster: Bool?

    enum CodingKeys: String, CodingKey {
        case id
        case categoryRaw = "category"
        case durationMs = "duration_ms"
        case width
        case height
        case hasPoster = "has_poster"
    }

    var category: PostVideoCategory {
        PostVideoCategory(rawValue: categoryRaw ?? "") ?? .daily
    }
}

/// 游客片刻不解码探真 ID、站内用户 ID 或互动关系。
struct GuestMoment: Identifiable, Decodable, Equatable {
    let id: Int
    let content: String
    let createdAt: Double
    let authorNickname: String?
    let authorAvatarID: String?
    let images: [PostImage]?

    enum CodingKeys: String, CodingKey {
        case id, content, images
        case createdAt = "created_at"
        case authorNickname = "author_nickname"
        case authorAvatarID = "author_avatar_id"
    }

    var date: Date { Date(timeIntervalSince1970: createdAt / 1_000) }
}

/// 每日一问：慢客厅专属空间，横幅数据来自官方账号最新标记帖，
/// 历史列表来自 GET /api/daily-questions（同字段，images 另带 url，客户端不用）。
struct DailyQuestion: Decodable, Hashable {
    let id: Int
    let question: String
    let content: String
    let createdAt: Double
    let guestVisible: Bool
    let responseCount: Int
    /// 横幅底图（图题结合）：服务端按可见规则下发，游客未开放时为空。
    /// 图片仍走带凭证/游客图片接口按 id 读取，不直接用下发的 url。
    let images: [PostImage]?
    let imageURL: String?
    enum CodingKeys: String, CodingKey {
        case id, question, content, images
        case createdAt = "created_at"
        case guestVisible = "guest_visible"
        case responseCount = "response_count"
        case imageURL = "image_url"
    }

    /// 除 id 外都容缺：某一道旧题少个字段不该让整个历史列表回退。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        question = try c.decodeIfPresent(String.self, forKey: .question) ?? ""
        content = try c.decodeIfPresent(String.self, forKey: .content) ?? ""
        createdAt = try c.decodeIfPresent(Double.self, forKey: .createdAt) ?? 0
        guestVisible = try c.decodeIfPresent(Bool.self, forKey: .guestVisible) ?? false
        responseCount = try c.decodeIfPresent(Int.self, forKey: .responseCount) ?? 0
        images = try c.decodeIfPresent([PostImage].self, forKey: .images)
        imageURL = try c.decodeIfPresent(String.self, forKey: .imageURL)
    }

    var bannerImageID: Int? { images?.first?.id }

    /// 服务端当前使用毫秒时间戳；兼容秒级。
    var date: Date {
        Date(timeIntervalSince1970: createdAt > 10_000_000_000 ? createdAt / 1000 : createdAt)
    }

    /// 列表与横幅显示的问题：question 为空时退回正文第一行。
    var displayQuestion: String {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let firstLine = content
            .split(whereSeparator: \.isNewline)
            .first
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        return firstLine.isEmpty ? L10n.string("每日一问") : firstLine
    }

    /// 历史列表最新在上。服务端已倒序，这里再排一次防旧数据乱序。
    static func newestFirst(_ posts: [DailyQuestion]) -> [DailyQuestion] {
        posts.sorted {
            $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : $0.id > $1.id
        }
    }
}

/// GET /api/daily-questions 的响应。游客只含 guest_visible 的题。
struct DailyQuestionList: Decodable {
    let posts: [DailyQuestion]
}

struct GuestPostDetail: Decodable {
    let post: GuestMoment
    let responses: [GuestResponse]
}

struct GuestResponse: Identifiable, Decodable, Equatable {
    let id: Int
    let message: String?
    let createdAt: Double
    let authorNickname: String?
    let authorAvatarID: String?
    enum CodingKeys: String, CodingKey {
        case id, message
        case createdAt = "created_at"
        case authorNickname = "author_nickname"
        case authorAvatarID = "author_avatar_id"
    }
    var date: Date { Date(timeIntervalSince1970: createdAt / 1_000) }
}

enum SavedMomentsStore {
    static let storageKey = "tanzhen.savedMomentsByUser"

    static func ids(for userID: Int, in data: Data) -> [Int] {
        let lists = try? JSONDecoder().decode([String: [Int]].self, from: data)
        return lists?[String(userID)] ?? []
    }

    static func toggling(_ id: Int, for userID: Int, in data: Data) -> Data {
        guard id > 0, userID > 0 else { return data }
        var lists = (try? JSONDecoder().decode([String: [Int]].self, from: data)) ?? [:]
        let key = String(userID)
        var ids = lists[key] ?? []
        if let index = ids.firstIndex(of: id) {
            ids.remove(at: index)
        } else {
            ids.insert(id, at: 0)
        }
        lists[key] = ids
        return (try? JSONEncoder().encode(lists)) ?? data
    }
}

/// 收藏的图片（慢信图片等）：本地副本，按账号存 Application Support，
/// 出现在「收藏的片刻」页；原信删除不影响收藏副本。key 为来源唯一标识，防重复收藏。
struct SavedPhoto: Identifiable, Codable, Equatable {
    let id: String
    let key: String
    let createdAt: Double
}

enum SavedPhotosStore {
    private static func directory(ownerID: Int) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent(
            TanzhenEnvironment.localName("SavedPhotos"), isDirectory: true
        ).appendingPathComponent(String(ownerID), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func indexURL(ownerID: Int) -> URL {
        directory(ownerID: ownerID).appendingPathComponent("index.json")
    }

    static func photos(ownerID: Int) -> [SavedPhoto] {
        guard let data = try? Data(contentsOf: indexURL(ownerID: ownerID)),
              let list = try? JSONDecoder().decode([SavedPhoto].self, from: data)
        else { return [] }
        return list.sorted { $0.createdAt > $1.createdAt }
    }

    static func isSaved(key: String, ownerID: Int) -> Bool {
        photos(ownerID: ownerID).contains { $0.key == key }
    }

    static func imageData(_ photo: SavedPhoto, ownerID: Int) -> Data? {
        try? Data(contentsOf: directory(ownerID: ownerID).appendingPathComponent("\(photo.id).jpg"))
    }

    /// 收藏/取消收藏切换；返回切换后是否已收藏。
    @discardableResult
    static func toggle(key: String, imageData: Data, ownerID: Int) -> Bool {
        var list = photos(ownerID: ownerID)
        if let index = list.firstIndex(where: { $0.key == key }) {
            let removed = list.remove(at: index)
            try? FileManager.default.removeItem(
                at: directory(ownerID: ownerID).appendingPathComponent("\(removed.id).jpg")
            )
            save(list, ownerID: ownerID)
            return false
        }
        let photo = SavedPhoto(
            id: UUID().uuidString.lowercased(),
            key: key,
            createdAt: Date().timeIntervalSince1970 * 1_000
        )
        do {
            try imageData.write(
                to: directory(ownerID: ownerID).appendingPathComponent("\(photo.id).jpg"),
                options: [.atomic, .completeFileProtectionUnlessOpen]
            )
        } catch { return false }
        list.insert(photo, at: 0)
        save(list, ownerID: ownerID)
        return true
    }

    static func remove(_ photo: SavedPhoto, ownerID: Int) {
        var list = photos(ownerID: ownerID)
        list.removeAll { $0.id == photo.id }
        try? FileManager.default.removeItem(
            at: directory(ownerID: ownerID).appendingPathComponent("\(photo.id).jpg")
        )
        save(list, ownerID: ownerID)
    }

    private static func save(_ list: [SavedPhoto], ownerID: Int) {
        guard let data = try? JSONEncoder().encode(list) else { return }
        try? data.write(to: indexURL(ownerID: ownerID), options: [.atomic, .completeFileProtectionUnlessOpen])
    }
}

/// 慢信自动草稿（本地，无感）：按账号 + 收件人隔离存 Application Support，
/// 文字段顺序与图片/语音本地文件一并保存；退出或杀进程后进同一收件人
/// 写信页自动恢复。寄出成功或手动清空后清除。阅后即焚草稿同样只存本地，
/// 绝不上传。目录文件保护 + 不进备份，与本地快照同一标准。
struct LetterDraftSegment: Codable, Equatable {
    enum Kind: String, Codable {
        case text
        case image
        case voice
    }

    var blockID: String
    var kind: Kind
    var text: String? = nil
    var mediaFile: String? = nil
    var durationMs: Int? = nil
}

struct LetterDraft: Codable, Equatable {
    var segments: [LetterDraftSegment]
    var burnAfterRead: Bool
    var assistantUsed: Bool
    var updatedAt: Double

    private enum CodingKeys: String, CodingKey {
        case segments, burnAfterRead, assistantUsed, updatedAt
    }

    init(segments: [LetterDraftSegment], burnAfterRead: Bool, assistantUsed: Bool, updatedAt: Double) {
        self.segments = segments
        self.burnAfterRead = burnAfterRead
        self.assistantUsed = assistantUsed
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        segments = try container.decode([LetterDraftSegment].self, forKey: .segments)
        // 信纸只写阅后即焚：无论旧草稿标记为何（含普通长信草稿
        // 与无标记旧格式），恢复一律转焚毁，内容保留、绝不误发普通信。
        _ = try container.decodeIfPresent(Bool.self, forKey: .burnAfterRead)
        burnAfterRead = true
        assistantUsed = try container.decodeIfPresent(Bool.self, forKey: .assistantUsed) ?? false
        updatedAt = try container.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0
    }

    /// 有实际内容才值得存：任一媒体段，或任一非空白文字段。
    var hasContent: Bool {
        segments.contains { segment in
            segment.kind != .text
                || !(segment.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
}

/// 图片处理是异步的：去向在选图/拍照那一刻定死，
/// 处理完成时哪怕用户已退出信纸，也只能进当时定的地方，
/// 焚毁信的图片绝不串进普通聊天输入框。
enum ImageInsertDestination: Equatable {
    case letter
    case chat

    static func resolve(captured: ImageInsertDestination?, composerVisibleNow: Bool) -> ImageInsertDestination {
        captured ?? (composerVisibleNow ? .letter : .chat)
    }
}

enum LetterDraftStore {
    private static func directory(ownerID: Int, peerID: Int) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent(
            TanzhenEnvironment.localName("LetterDrafts"), isDirectory: true
        ).appendingPathComponent(String(ownerID), isDirectory: true)
        .appendingPathComponent(String(peerID), isDirectory: true)
    }

    private static func indexURL(ownerID: Int, peerID: Int) -> URL {
        directory(ownerID: ownerID, peerID: peerID).appendingPathComponent("draft.json")
    }

    static func load(ownerID: Int, peerID: Int) -> LetterDraft? {
        guard ownerID > 0, peerID > 0,
              let data = try? Data(contentsOf: indexURL(ownerID: ownerID, peerID: peerID)),
              let draft = try? JSONDecoder().decode(LetterDraft.self, from: data),
              draft.hasContent
        else { return nil }
        return draft
    }

    static func mediaData(fileName: String, ownerID: Int, peerID: Int) -> Data? {
        // 只认本目录内的纯文件名，防路径穿越。
        guard !fileName.contains("/"), !fileName.contains("..") else { return nil }
        return try? Data(
            contentsOf: directory(ownerID: ownerID, peerID: peerID)
                .appendingPathComponent(fileName)
        )
    }

    /// 保存草稿与媒体文件；无实际内容等同清除（手动删光即清）。
    /// media 以文件名 -> 数据传入；已存在且大小相同的文件不重写，
    /// 不再被引用的旧媒体文件顺手清掉。
    static func save(
        _ draft: LetterDraft,
        media: [String: Data],
        ownerID: Int,
        peerID: Int
    ) {
        guard ownerID > 0, peerID > 0 else { return }
        guard draft.hasContent else {
            clear(ownerID: ownerID, peerID: peerID)
            return
        }
        let dir = directory(ownerID: ownerID, peerID: peerID)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: dir.path
        )
        var protectedDirectory = dir
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? protectedDirectory.setResourceValues(values)

        for (fileName, data) in media {
            guard !fileName.contains("/"), !fileName.contains("..") else { continue }
            let url = dir.appendingPathComponent(fileName)
            let existingSize = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int
            if existingSize == data.count { continue }
            try? data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
        }
        let referenced = Set(media.keys).union(["draft.json"])
        if let files = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil
        ) {
            for url in files where !referenced.contains(url.lastPathComponent) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        guard let data = try? JSONEncoder().encode(draft) else { return }
        try? data.write(
            to: indexURL(ownerID: ownerID, peerID: peerID),
            options: [.atomic, .completeFileProtectionUnlessOpen]
        )
    }

    static func clear(ownerID: Int, peerID: Int) {
        guard ownerID > 0, peerID > 0 else { return }
        try? FileManager.default.removeItem(at: directory(ownerID: ownerID, peerID: peerID))
    }
}

/// 遇见静音名单（本地，按账号）：静音后该作者片刻从遇见广场/好友空间隐藏，设置页可取消。
struct MutedAuthor: Identifiable, Codable, Equatable {
    let id: Int
    let name: String
}

enum MutedAuthorsStore {
    static let storageKey = "tanzhen.mutedAuthorsByUser"

    static func authors(for userID: Int, in data: Data) -> [MutedAuthor] {
        let lists = try? JSONDecoder().decode([String: [MutedAuthor]].self, from: data)
        return lists?[String(userID)] ?? []
    }

    static func ids(for userID: Int, in data: Data) -> Set<Int> {
        Set(authors(for: userID, in: data).map(\.id))
    }

    static func muting(_ author: MutedAuthor, for userID: Int, in data: Data) -> Data {
        guard author.id > 0, userID > 0 else { return data }
        var lists = (try? JSONDecoder().decode([String: [MutedAuthor]].self, from: data)) ?? [:]
        let key = String(userID)
        var authors = lists[key] ?? []
        authors.removeAll { $0.id == author.id }
        authors.insert(author, at: 0)
        lists[key] = authors
        return (try? JSONEncoder().encode(lists)) ?? data
    }

    static func unmuting(_ authorID: Int, for userID: Int, in data: Data) -> Data {
        var lists = (try? JSONDecoder().decode([String: [MutedAuthor]].self, from: data)) ?? [:]
        let key = String(userID)
        lists[key]?.removeAll { $0.id == authorID }
        return (try? JSONEncoder().encode(lists)) ?? data
    }
}

/// 拉黑名单（本地持久化，按账号隔离）：拉黑成功后记在这里，
/// 杀 App 重开、退出再登录同一账号，被拉黑者的会话行/未读/
/// 邀请/片刻都不复活；换账号互不影响。服务器拉黑关系为准，
/// 这份名单只管本机隐藏口径，不参与写操作权限判断。
enum BlockedUsersStore {
    static let storageKey = "tanzhen.blockedUsersByOwner"

    static func ids(for ownerID: Int, in data: Data) -> Set<Int> {
        guard ownerID > 0 else { return [] }
        let lists = try? JSONDecoder().decode([String: [Int]].self, from: data)
        return Set((lists?[String(ownerID)] ?? []).filter { $0 > 0 })
    }

    static func blocking(_ userID: Int, for ownerID: Int, in data: Data) -> Data {
        guard userID > 0, ownerID > 0, userID != ownerID else { return data }
        var lists = (try? JSONDecoder().decode([String: [Int]].self, from: data)) ?? [:]
        let key = String(ownerID)
        var ids = lists[key] ?? []
        if !ids.contains(userID) { ids.append(userID) }
        lists[key] = ids
        return (try? JSONEncoder().encode(lists)) ?? data
    }

    /// 注销账号时清掉该账号的名单，不留孤儿记录。
    static func removingAccount(_ ownerID: Int, in data: Data) -> Data {
        guard ownerID > 0 else { return data }
        var lists = (try? JSONDecoder().decode([String: [Int]].self, from: data)) ?? [:]
        lists[String(ownerID)] = nil
        return (try? JSONEncoder().encode(lists)) ?? data
    }
}

struct Response: Identifiable, Codable, Equatable {
    let id: Int
    let postId: Int
    let userId: Int
    let authorPublicId: String?
    let authorNickname: String?
    let authorAvatarId: String?
    let type: String       // understand / thanks / message
    let message: String?
    let createdAt: Double
    let understandingCount: Int?
    let viewerUnderstood: Bool?
    let replyToResponseId: Int?
    let replyToUserId: Int?
    let replyToAuthorNickname: String?

    enum CodingKeys: String, CodingKey {
        case id
        case postId = "post_id"
        case userId = "user_id"
        case authorPublicId = "author_public_id"
        case authorNickname = "author_nickname"
        case authorAvatarId = "author_avatar_id"
        case type, message
        case createdAt = "created_at"
        case understandingCount = "understanding_count"
        case viewerUnderstood = "viewer_understood"
        case replyToResponseId = "reply_to_response_id"
        case replyToUserId = "reply_to_user_id"
        case replyToAuthorNickname = "reply_to_author_nickname"
    }

    var date: Date {
        Date(timeIntervalSince1970: createdAt > 10_000_000_000 ? createdAt / 1000 : createdAt)
    }

    var authorDisplayName: String {
        let value = authorNickname?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? Pseudonym.of(userId) : value
    }

    var actualUnderstandingCount: Int { understandingCount ?? 0 }
    var hasViewerUnderstood: Bool { viewerUnderstood ?? false }
    var replyToAuthorDisplayName: String? {
        guard replyToResponseId != nil else { return nil }
        let value = replyToAuthorNickname?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !value.isEmpty { return value }
        guard let replyToUserId else { return nil }
        return Pseudonym.of(replyToUserId)
    }
}

enum EncounterCommentPreview {
    static let limit = 2

    static func items(from responses: [Response]) -> [Response] {
        Array(responses.filter { $0.type == "message" }.suffix(limit))
    }
}

struct Boundary: Codable, Hashable, Identifiable {
    var k: String          // 例如 "希望聊天时间"
    var v: String          // 例如 "晚上"
    var id: String { k }
}

struct CommunityFitAnswers {
    static let questions = [
        "完美主义，事情要准备充分才肯开始",
        "喜欢问明确问题、想要确定答案，含糊回复会令人不安",
        "易受外界影响，被注视或当众批评反驳时紧张失常",
        "做选择反复权衡、犹豫不决",
        "警惕性高，能从细微之处察觉隐患",
        "洞察敏锐，能迅速捕捉语气、眼神、表情及气氛的微妙变化",
        "内心世界丰富、想法多，思维发散且专注力弱",
        "难以同时处理多项任务，容易焦虑慌乱",
        "别人一句评价会在心里反复琢磨",
        "悲观，且不喜欢身边绝大多数人",
        "讨厌秩序被打乱，擅长有规律的事",
        "易失眠、疲惫、内耗，需要独处恢复精力",
        "易共情、会换位思考，甚至能理解伤害自己的人",
        "噪音和混乱环境令人不舒服",
        "有精神洁癖，对公平、对错、真相较真",
        "情感细腻复杂深刻，情绪波动强烈",
        "对自己要求高，常自我批评反思",
        "责任心过重，宁可自我牺牲也不愿让别人失望",
        "对审美、音乐、艺术氛围感知力较强",
    ]

    var responses = [Bool?](repeating: nil, count: CommunityFitAnswers.questions.count)

    var matchedCount: Int? {
        guard responses.count == Self.questions.count, responses.allSatisfy({ $0 != nil }) else { return nil }
        return responses.filter { $0 == true }.count
    }
}

enum AdmissionChoice: Int, CaseIterable, Hashable {
    case rarely = 0
    case sometimes = 1
    case often = 2
}

/// 加入前的高敏感倾向筛选。
/// 八题必须全部作答；最后两题反向计分，减少连续选择同一答案造成的误判。
struct AdmissionAnswers: Equatable {
    static let questionCount = 8
    static let minimumPassingScore = 10
    private static let reversedQuestionIndexes: Set<Int> = [6, 7]

    var responses = [AdmissionChoice?](repeating: nil, count: questionCount)

    var isComplete: Bool {
        responses.count == Self.questionCount && responses.allSatisfy { $0 != nil }
    }

    var score: Int {
        responses.enumerated().reduce(0) { total, item in
            guard let choice = item.element else { return total }
            let value = Self.reversedQuestionIndexes.contains(item.offset)
                ? AdmissionChoice.often.rawValue - choice.rawValue
                : choice.rawValue
            return total + value
        }
    }

    var passes: Bool {
        isComplete && score >= Self.minimumPassingScore
    }

    var allAffirmed: Bool {
        passes
    }

    // 兼容现有服务端的四项必填门槛：只有通过完整筛选才会全部为 true。
    var sensorySensitivity: Bool { passes }
    var needsRecovery: Bool { passes }
    var slowConnection: Bool { passes }
    var communityBoundary: Bool { passes }

    var requestBody: [String: Bool] {
        [
            "sensorySensitivity": sensorySensitivity,
            "needsRecovery": needsRecovery,
            "slowConnection": slowConnection,
            "communityBoundary": communityBoundary,
        ]
    }
}

/// 第一次注册时由用户主动填写的认识卡。
///
/// 这不是一份可供平台偷偷推测的「画像」：每一项都能被用户看见、修改和关闭匹配。
/// JSON 字段刻意保持 camelCase，与注册接口和后续的可解释匹配共用同一份契约。
struct RegistrationProfile: Equatable {
    var admissionAnswers = AdmissionAnswers()
    var nickname = ""
    /// 只确认成年人，不收集精确生日。
    var adultConfirmed = false
    /// 可选且默认不展示；目前不参与遇见推荐。
    var ageRange: String?
    var connectionIntent = ""
    var pace = ""
    var responseStyle = ""
    var interestTags: [String] = []
    var boundaryNote = ""
    var matchingEnabled = true

    var normalizedNickname: String {
        nickname.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var normalizedBoundaryNote: String? {
        let value = boundaryNote.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    /// 认识卡第二步只收集相处方式；兴趣词属于第三步。
    var isReadyForConnectionStep: Bool {
        !connectionIntent.isEmpty
            && !pace.isEmpty
            && !responseStyle.isEmpty
    }

    /// 首次注册的最小认识卡。边界和年龄段可选，其他内容足以给遇见明确但不过度的方向。
    var isReadyForVerification: Bool {
        admissionAnswers.allAffirmed
            && normalizedNickname.count >= 2
            && adultConfirmed
            && !connectionIntent.isEmpty
            && !pace.isEmpty
            && !responseStyle.isEmpty
            && !interestTags.isEmpty
    }

    func requestCodeBody(email: String) -> [String: Any] {
        var body: [String: Any] = [
            "email": email,
            "admissionAnswers": admissionAnswers.requestBody,
            // 兼容尚未切换到嵌套对象的服务端版本；两种写法表达同一组私密确认。
            "sensorySensitivity": admissionAnswers.sensorySensitivity,
            "needsRecovery": admissionAnswers.needsRecovery,
            "slowConnection": admissionAnswers.slowConnection,
            "communityBoundary": admissionAnswers.communityBoundary,
            "nickname": normalizedNickname,
            "adultConfirmed": adultConfirmed,
            "connectionIntent": connectionIntent,
            "pace": pace,
            "responseStyle": responseStyle,
            "interestTags": interestTags,
            "matchingEnabled": matchingEnabled,
        ]
        if let ageRange, !ageRange.isEmpty {
            body["ageRange"] = ageRange
        }
        body["boundaryNote"] = normalizedBoundaryNote ?? NSNull()
        return body
    }

    func verifyCodeBody(email: String, code: String) -> [String: Any] {
        var body = requestCodeBody(email: email)
        body["code"] = code
        return body
    }

    init() {}

    init(me: Me, adultConfirmed: Bool = true) {
        nickname = me.nickname ?? ""
        self.adultConfirmed = adultConfirmed
        ageRange = me.ageRange
        connectionIntent = me.connectionIntent ?? ""
        pace = me.pace ?? ""
        responseStyle = me.responseStyle ?? ""
        interestTags = me.interestTags ?? []
        boundaryNote = me.boundaryNote ?? ""
        matchingEnabled = me.matchingEnabled ?? true
    }
}

enum RegistrationOptions {
    static let ageRanges = ["18–24", "25–30", "31–40", "41–50", "51+"]
    static let connectionIntents = ["慢慢认识一个同频的人", "分享和交流感受", "练习更自在地相处"]
    static let paces = ["慢一点，不催回复", "有空再聊就好", "愿意稳定地慢慢聊"]
    static let responseStyles = ["认真听我说", "可以给我建议", "安静陪伴就好"]
    static let interestTags = [
        "感受细腻", "容易共情", "喜欢安静", "深度思考", "慢热",
        "需要独处", "喜欢文字", "散步", "音乐", "读书", "电影",
    ]
}

struct Me: Codable, Equatable {
    let id: Int
    let email: String
    let publicId: String
    var bio: String
    var tags: [String]
    var boundaries: [Boundary]
    let postsCount: Int
    let responsesCount: Int
    let joinedDays: Int

    /// 新版注册资料。都做成可选字段，以便老服务升级期间仍可正常登录。
    let nickname: String?
    let avatarId: String?
    let gentleStatus: String?
    let ageRange: String?
    let connectionIntent: String?
    let pace: String?
    let responseStyle: String?
    let interestTags: [String]?
    let boundaryNote: String?
    let matchingEnabled: Bool?
    let profileCompletedAt: Double?
    /// 服务端只回传完成状态或时间，不回传四项原始答案。
    let admissionCompletedAt: Double?
    let communityFitConfirmed: Bool?

    var displayName: String {
        let value = nickname?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? Pseudonym.of(id) : value
    }

    var needsRegistrationCard: Bool {
        profileCompletedAt == nil
            || connectionIntent?.isEmpty != false
            || pace?.isEmpty != false
            || responseStyle?.isEmpty != false
            || (interestTags ?? []).isEmpty
    }

    var hasCompletedCommunityAdaptation: Bool {
        admissionCompletedAt != nil || communityFitConfirmed == true
    }
}

/// 官方账号「慢客厅」：users.id=33。服务端资料目前没有
/// isOfficial 之类标记字段，只能以 id 判定；所有结束同频/
/// 拉黑/清会话入口统一经这里，不再各处写死 33。反馈通道
/// （给探真提意见）直达这个账号，无需同频，绝不能被关掉。
/// 后端若下发 isOfficial 标记，应改为优先认标记、id 兜底。
enum TanzhenOfficialAccount {
    static let userID = 33

    static func isOfficial(_ userID: Int) -> Bool {
        userID == Self.userID
    }
}

/// 清会话墓碑的服务端水位：只认服务端时钟/序号，绝不用本机
/// 时间——本机时钟快几分钟时，拿本机时间比服务端消息时间会
/// 把重新同频后的新消息误判成旧消息并删掉服务端副本。
/// serverTimeMs 来自结束同频/拉黑接口响应体字段（后端若加）
/// 或 HTTP Date 头（服务端时钟，秒级）；maxNumericMessageID
/// 只认服务端明确下发的序号水位，本机不自行推断 id 序号。
struct ConversationClearWatermark: Equatable {
    var serverTimeMs: Double?
    var maxNumericMessageID: Int64?

    init(serverTimeMs: Double? = nil, maxNumericMessageID: Int64? = nil) {
        self.serverTimeMs = serverTimeMs
        self.maxNumericMessageID = maxNumericMessageID
    }

    /// 从接口响应解析水位：响应体字段优先（毫秒/秒/ISO8601
    /// 都认），没有再退到 HTTP Date 头。两者都没有返回空水位，
    /// 调用方退到本机已存消息的最新服务端时间，仍不用本机时钟。
    static func parse(body: Data, dateHeader: String?) -> ConversationClearWatermark {
        var watermark = ConversationClearWatermark()
        if let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
            watermark = parse(object: object)
            if watermark.serverTimeMs == nil,
               let nested = object["data"] as? [String: Any] {
                let inner = parse(object: nested)
                watermark.serverTimeMs = inner.serverTimeMs
                watermark.maxNumericMessageID =
                    watermark.maxNumericMessageID ?? inner.maxNumericMessageID
            }
        }
        if watermark.serverTimeMs == nil, let dateHeader {
            watermark.serverTimeMs = httpDateMs(dateHeader)
        }
        return watermark
    }

    private static func parse(object: [String: Any]) -> ConversationClearWatermark {
        let timeKeys = [
            "serverTime", "server_time", "serverNow", "server_now",
            "clearedAt", "cleared_at", "endedAt", "ended_at",
            "removedAt", "removed_at", "now", "timestamp",
        ]
        var timeMs: Double?
        for key in timeKeys where timeMs == nil {
            timeMs = timestampMs(object[key])
        }
        let idKeys = [
            "clearedThroughMessageId", "cleared_through_message_id",
            "maxMessageId", "max_message_id",
            "lastMessageId", "last_message_id",
            "messageIdWatermark", "message_id_watermark",
        ]
        var maxID: Int64?
        for key in idKeys where maxID == nil {
            if let number = object[key] as? NSNumber,
               CFGetTypeID(number) != CFBooleanGetTypeID() {
                maxID = number.int64Value
            } else if let text = object[key] as? String {
                maxID = Int64(text)
            }
        }
        return ConversationClearWatermark(
            serverTimeMs: timeMs,
            maxNumericMessageID: maxID
        )
    }

    /// 数字时间戳：大于 1e10 按毫秒，否则按秒；字符串认数字
    /// 与 ISO8601（含小数秒）。
    static func timestampMs(_ value: Any?) -> Double? {
        if let number = value as? NSNumber {
            // JSON 布尔也是 NSNumber，不能把 true 当时间戳 1。
            guard CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            let raw = number.doubleValue
            guard raw > 0 else { return nil }
            return raw > 10_000_000_000 ? raw : raw * 1_000
        }
        guard let text = (value as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !text.isEmpty else { return nil }
        if let raw = Double(text) {
            guard raw > 0 else { return nil }
            return raw > 10_000_000_000 ? raw : raw * 1_000
        }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) {
            return date.timeIntervalSince1970 * 1_000
        }
        if let date = ISO8601DateFormatter().date(from: text) {
            return date.timeIntervalSince1970 * 1_000
        }
        return nil
    }

    static func httpDateMs(_ header: String) -> Double? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = formatter.date(from: header) else { return nil }
        return date.timeIntervalSince1970 * 1_000
    }
}

/// 别人扫码或搜索探真ID 之后看到的档案。
/// 刻意只有统计，没有任何正文——ID 会被分享出去，带上内容就等于把日记本给别人。
struct PublicProfile: Codable, Hashable, Identifiable {
    let id: Int
    let publicId: String
    let bio: String
    let tags: [String]
    let boundaries: [Boundary]
    let joinedDays: Int
    let postsCount: Int
    let responsesCount: Int
    let nickname: String?
    let avatarId: String?
    let connectionIntent: String?
    let pace: String?
    let responseStyle: String?
    let interestTags: [String]
    let boundaryNote: String?

    enum CodingKeys: String, CodingKey {
        case id, publicId, bio, tags, boundaries, joinedDays, postsCount, responsesCount, nickname, avatarId
        case connectionIntent, pace, responseStyle, interestTags, boundaryNote
    }

    /// 旧版公开档案没有 boundaries；缺失时按空数组处理，避免旧服务更新期间造成整页解析失败。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        publicId = try c.decode(String.self, forKey: .publicId)
        bio = try c.decodeIfPresent(String.self, forKey: .bio) ?? ""
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        boundaries = try c.decodeIfPresent([Boundary].self, forKey: .boundaries) ?? []
        joinedDays = try c.decodeIfPresent(Int.self, forKey: .joinedDays) ?? 0
        postsCount = try c.decodeIfPresent(Int.self, forKey: .postsCount) ?? 0
        responsesCount = try c.decodeIfPresent(Int.self, forKey: .responsesCount) ?? 0
        nickname = try c.decodeIfPresent(String.self, forKey: .nickname)
        avatarId = try c.decodeIfPresent(String.self, forKey: .avatarId)
        connectionIntent = try c.decodeIfPresent(String.self, forKey: .connectionIntent)
        pace = try c.decodeIfPresent(String.self, forKey: .pace)
        responseStyle = try c.decodeIfPresent(String.self, forKey: .responseStyle)
        interestTags = try c.decodeIfPresent([String].self, forKey: .interestTags) ?? []
        boundaryNote = try c.decodeIfPresent(String.self, forKey: .boundaryNote)
    }

    /// 是否官方账号「慢客厅」（见 TanzhenOfficialAccount）。
    var isOfficial: Bool { TanzhenOfficialAccount.isOfficial(id) }

    var displayName: String {
        let value = nickname?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? Pseudonym.of(id) : value
    }
}

/// 我和某个人的关系状态
enum RelationState: String, Codable {
    case selfUser = "self"
    case companion          // 已经是同频
    case requested          // 我邀请了，等对方
    case incoming           // 对方邀请了我
    case canInvite          // 互相回应够了，可以邀请
    case needsReply         // 还需要继续认真回应（新版遇见接口）
    case tooEarly           // 兼容旧版档案接口
}

struct Relation: Codable {
    let state: RelationState
    let iResponded: Int?
    let theyResponded: Int?
    let need: Int?
}

/// 从哪里认识这个人，会影响同频申请前的边界。
/// 遇见里先认真回应；现实、邀请链接或二维码里，则可以直接发一条有理由的认识请求。
enum CompanionRequestSource: String {
    case direct
    case encounter
}

struct UserLookup: Codable {
    let profile: PublicProfile
    let relation: Relation?
    let latestPost: Post?
    var canInviteFromResponse: Bool? = nil
}

struct CompanionList: Codable {
    let companions: [PublicProfile]
    let incoming: [IncomingCompanionRequest]
    let outgoing: [IncomingCompanionRequest]

    enum CodingKeys: String, CodingKey { case companions, incoming, outgoing }

    init(companions: [PublicProfile], incoming: [IncomingCompanionRequest], outgoing: [IncomingCompanionRequest] = []) {
        self.companions = companions
        self.incoming = incoming
        self.outgoing = outgoing
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        companions = try values.decode([PublicProfile].self, forKey: .companions)
        incoming = try values.decode([IncomingCompanionRequest].self, forKey: .incoming)
        outgoing = try values.decodeIfPresent([IncomingCompanionRequest].self, forKey: .outgoing) ?? []
    }
}

/// 兼容旧服务直接返回档案，以及新服务返回 `{ profile, requestMessage }` 的格式。
struct IncomingCompanionRequest: Codable, Identifiable {
    let profile: PublicProfile
    let requestMessage: String?

    var id: Int { profile.id }

    private enum CodingKeys: String, CodingKey {
        case profile
        case requestMessage
        case requestMessageSnake = "request_message"
        case message
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if c.contains(.profile) {
            profile = try c.decode(PublicProfile.self, forKey: .profile)
        } else {
            profile = try PublicProfile(from: decoder)
        }
        requestMessage = try c.decodeIfPresent(String.self, forKey: .requestMessage)
            ?? c.decodeIfPresent(String.self, forKey: .requestMessageSnake)
            ?? c.decodeIfPresent(String.self, forKey: .message)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(profile, forKey: .profile)
        try c.encodeIfPresent(requestMessage, forKey: .requestMessage)
    }
}

/// 「遇见」页的一张候选卡。内容只用来帮助彼此认识，关系状态始终由后端计算。
struct MeetPerson: Decodable, Identifiable {
    let profile: PublicProfile
    let latestPost: Post?
    let relation: Relation?

    var id: Int { profile.id }
}

struct MeetList: Decodable {
    let people: [MeetPerson]
}

enum ChatMessageKind: String, Codable {
    case text
    case image
    case voice
    /// 邮件式慢信：正文段落间可嵌图片/语音，顺序见 ChatMessage.segments。
    case letter
}

/// 慢信正文的一段。旧消息没有 segments，按原附件式呈现。
struct ChatLetterSegment: Codable, Equatable {
    let type: String
    let text: String?
    let id: String?
    let durationMs: Int?

    private enum CodingKeys: String, CodingKey {
        case type, text, id
        case durationMs = "duration_ms"
    }

    init(type: String, text: String? = nil, id: String? = nil, durationMs: Int? = nil) {
        self.type = type
        self.text = text
        self.id = id
        self.durationMs = durationMs
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decode(String.self, forKey: .type)
        text = try container.decodeIfPresent(String.self, forKey: .text)
        id = try container.decodeIfPresent(ChatAttachmentID.self, forKey: .id)?.value
        durationMs = try container.decodeIfPresent(Int.self, forKey: .durationMs)
    }

    var isText: Bool { type == "text" }
    var isImage: Bool { type == "image" }
    var isVoice: Bool { type == "voice" }
}

/// 未能发出的消息只保存在本机；服务端永远不会收到这两个状态。
enum ChatDeliveryState: String, Codable {
    case sending
    case failed
}

/// 消息附件 ID 在不同数据库迁移阶段可能是整数或随机字符串；客户端统一转成字符串使用。
private struct ChatAttachmentID: Decodable {
    let value: String

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(String.self) {
            self.value = value
        } else if let value = try? container.decode(Int.self) {
            self.value = String(value)
        } else {
            throw DecodingError.typeMismatch(
                String.self,
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "附件 ID 既不是字符串也不是整数"
                )
            )
        }
    }
}

struct ChatImageAttachment: Codable, Identifiable, Equatable {
    let id: String

    private enum CodingKeys: String, CodingKey { case id }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(ChatAttachmentID.self, forKey: .id).value
    }

    init(id: String) {
        self.id = id
    }
}

struct ChatVoiceAttachment: Codable, Identifiable, Equatable {
    let id: String
    let durationMs: Int

    private enum CodingKeys: String, CodingKey {
        case id
        case durationMs = "duration_ms"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(ChatAttachmentID.self, forKey: .id).value
        durationMs = max(0, try container.decodeIfPresent(Int.self, forKey: .durationMs) ?? 0)
    }

    init(id: String, durationMs: Int) {
        self.id = id
        self.durationMs = max(0, durationMs)
    }

    var durationText: String {
        ChatMessage.durationText(milliseconds: durationMs)
    }
}

/// 阅后即焚信在本机焚毁/寄出后留下的占位种类。只存在本机落盘里，
/// 服务端不认识这些字段，收到时忽略即可。
enum ChatBurnPlaceholder: String, Codable {
    /// 收件方读完焚毁：正文与段媒体已从本机删除。
    case burned
    /// 发送方寄出成功：本机不留正文，只留一行寄出占位。
    case sent
    /// 收到的未打开焚毁信在本机的密封存根：只有 id/双方/时间，
    /// 正文与段媒体绝不落盘，打开时才从服务端拉到内存，合上即焚毁。
    case sealed
}

/// 同频后的一封消息。没有在线状态、已读状态或未读计数，避免把聊天变成压力来源。
struct ChatMessage: Codable, Identifiable, Equatable {
    let id: String
    let senderId: Int
    let recipientId: Int
    let content: String
    let createdAt: Double
    let kindRaw: String?
    let images: [ChatImageAttachment]?
    let voice: ChatVoiceAttachment?
    let deliveryStateRaw: String?
    let uploadIDs: [String]?
    let segments: [ChatLetterSegment]?
    /// 阅后即焚标记。服务端契约字段为 burnAfterRead；旧消息没有此字段，按普通信处理。
    let burnAfterRead: Bool?
    /// 本机占位种类（burned / sent / sealed），见 ChatBurnPlaceholder；非占位为 nil。
    let burnPlaceholderRaw: String?
    /// 收件方焚毁时刻（毫秒），占位行显示日期用；发送方占位用 createdAt。
    let burnedAt: Double?

    enum CodingKeys: String, CodingKey {
        case id
        case senderId = "sender_id"
        case recipientId = "recipient_id"
        case content
        case createdAt = "created_at"
        case kindRaw = "kind"
        case images
        case voice
        case deliveryStateRaw = "delivery_state"
        case uploadIDs = "upload_ids"
        case segments
        case burnAfterRead
        // 容错：服务端若按 snake_case 下发也能识别；编码只写 burnAfterRead。
        case burnAfterReadSnake = "burn_after_read"
        case burnPlaceholderRaw = "burn_placeholder"
        case burnedAt = "burned_at"
    }

    init(
        id: String,
        senderId: Int,
        recipientId: Int,
        content: String,
        createdAt: Double,
        kindRaw: String?,
        images: [ChatImageAttachment]?,
        voice: ChatVoiceAttachment?,
        deliveryStateRaw: String? = nil,
        uploadIDs: [String]? = nil,
        segments: [ChatLetterSegment]? = nil,
        burnAfterRead: Bool? = nil,
        burnPlaceholderRaw: String? = nil,
        burnedAt: Double? = nil
    ) {
        self.id = id
        self.senderId = senderId
        self.recipientId = recipientId
        self.content = content
        self.createdAt = createdAt
        self.kindRaw = kindRaw
        self.images = images
        self.voice = voice
        self.deliveryStateRaw = deliveryStateRaw
        self.uploadIDs = uploadIDs
        self.segments = segments
        self.burnAfterRead = burnAfterRead
        self.burnPlaceholderRaw = burnPlaceholderRaw
        self.burnedAt = burnedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(ChatAttachmentID.self, forKey: .id).value
        senderId = try container.decode(Int.self, forKey: .senderId)
        recipientId = try container.decode(Int.self, forKey: .recipientId)
        content = try container.decode(String.self, forKey: .content)
        createdAt = try container.decode(Double.self, forKey: .createdAt)
        kindRaw = try container.decodeIfPresent(String.self, forKey: .kindRaw)
        images = try container.decodeIfPresent([ChatImageAttachment].self, forKey: .images)
        voice = try container.decodeIfPresent(ChatVoiceAttachment.self, forKey: .voice)
        deliveryStateRaw = try container.decodeIfPresent(String.self, forKey: .deliveryStateRaw)
        uploadIDs = try container.decodeIfPresent([String].self, forKey: .uploadIDs)
        segments = try container.decodeIfPresent([ChatLetterSegment].self, forKey: .segments)
        burnAfterRead = try container.decodeIfPresent(Bool.self, forKey: .burnAfterRead)
            ?? container.decodeIfPresent(Bool.self, forKey: .burnAfterReadSnake)
        burnPlaceholderRaw = try container.decodeIfPresent(String.self, forKey: .burnPlaceholderRaw)
        burnedAt = try container.decodeIfPresent(Double.self, forKey: .burnedAt)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(senderId, forKey: .senderId)
        try container.encode(recipientId, forKey: .recipientId)
        try container.encode(content, forKey: .content)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(kindRaw, forKey: .kindRaw)
        try container.encodeIfPresent(images, forKey: .images)
        try container.encodeIfPresent(voice, forKey: .voice)
        try container.encodeIfPresent(deliveryStateRaw, forKey: .deliveryStateRaw)
        try container.encodeIfPresent(uploadIDs, forKey: .uploadIDs)
        try container.encodeIfPresent(segments, forKey: .segments)
        try container.encodeIfPresent(burnAfterRead, forKey: .burnAfterRead)
        try container.encodeIfPresent(burnPlaceholderRaw, forKey: .burnPlaceholderRaw)
        try container.encodeIfPresent(burnedAt, forKey: .burnedAt)
    }

    var isBurnAfterRead: Bool { burnAfterRead == true }

    var burnPlaceholder: ChatBurnPlaceholder? {
        burnPlaceholderRaw.flatMap(ChatBurnPlaceholder.init(rawValue:))
    }

    /// 焚毁/寄出后的一行灰烬占位（sealed 是未打开的密封存根，不算占位行）。
    var isBurnPlaceholder: Bool {
        burnPlaceholder == .burned || burnPlaceholder == .sent
    }

    var isSealedBurnLetter: Bool { isBurnAfterRead && burnPlaceholder == .sealed }

    /// 焚毁占位显示的日期：收件方为焚毁时刻，发送方为寄出时刻。
    var burnPlaceholderDate: Date {
        guard let burnedAt else { return date }
        return Date(timeIntervalSince1970: burnedAt > 10_000_000_000 ? burnedAt / 1000 : burnedAt)
    }

    /// 把一封阅后即焚信变成只留灰烬占位的版本：正文、段落、附件引用全部清空，
    /// 落盘后本机不再有任何可读内容。媒体文件本身由 ChatLocalStore 另行删除。
    func burnPlaceholderMessage(
        _ placeholder: ChatBurnPlaceholder,
        burnedAt: Double? = nil
    ) -> ChatMessage {
        ChatMessage(
            id: id,
            senderId: senderId,
            recipientId: recipientId,
            content: "",
            createdAt: createdAt,
            kindRaw: kindRaw,
            images: [],
            voice: nil,
            deliveryStateRaw: nil,
            uploadIDs: nil,
            segments: [],
            burnAfterRead: true,
            burnPlaceholderRaw: placeholder.rawValue,
            burnedAt: burnedAt ?? self.burnedAt
        )
    }

    var kind: ChatMessageKind {
        if let kindRaw, let kind = ChatMessageKind(rawValue: kindRaw) { return kind }
        if voice != nil { return .voice }
        if !(images ?? []).isEmpty { return .image }
        return .text
    }

    var chatImages: [ChatImageAttachment] { images ?? [] }

    var letterSegments: [ChatLetterSegment] { segments ?? [] }

    var letterText: String {
        letterSegments.filter(\.isText).compactMap(\.text).joined(separator: "\n\n")
    }

    var deliveryState: ChatDeliveryState? {
        deliveryStateRaw.flatMap(ChatDeliveryState.init(rawValue:))
    }

    var isPendingDelivery: Bool { deliveryState != nil }

    /// 长按菜单与图片查看器共用的同一禁令：阅后即焚不可转发，
    /// 发送中附件 id 还会变（本地 id 换服务端 id），不可转发。
    var canForward: Bool { !isBurnAfterRead && deliveryState != .sending }

    /// 发送中不可删：投递任务还在用本地媒体文件与附件 id，
    /// 删掉会让投递写回一条已删消息或误删文件。发送失败后可删。
    var canDeleteLocally: Bool { deliveryState != .sending }

    /// 图片查看器（转发/收藏/删单图）是否可用：与长按菜单同一禁令，
    /// 且这张图必须仍在这条消息里（投递完成换 id 后旧查看器失效，
    /// 关掉重开才有动作，避免拿旧本地 id 转发/删除）。
    func imageViewerActionsAllowed(attachmentID: String) -> Bool {
        guard canForward, canDeleteLocally else { return false }
        return chatImages.contains { $0.id == attachmentID }
            || letterSegments.contains { $0.isImage && $0.id == attachmentID }
    }

    /// 聊天输入框图文同发：无文字时保持原图片消息；有文字时用
    /// letter segments 同气泡承载（图片段在前、文字段在后，顺序
    /// 即显示顺序）。服务端对旧版按段拆成图片/文字多条，不丢图
    /// 不丢字；整条一个 clientID，失败重试不重复。
    static func pendingImageMessage(
        id: String,
        senderId: Int,
        recipientId: Int,
        imageIDs: [String],
        caption: String,
        createdAt: Double
    ) -> ChatMessage {
        let text = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        let attachments = imageIDs.map { ChatImageAttachment(id: $0) }
        guard !text.isEmpty else {
            return ChatMessage(
                id: id,
                senderId: senderId,
                recipientId: recipientId,
                content: "[图片]",
                createdAt: createdAt,
                kindRaw: ChatMessageKind.image.rawValue,
                images: attachments,
                voice: nil,
                deliveryStateRaw: ChatDeliveryState.sending.rawValue
            )
        }
        return ChatMessage(
            id: id,
            senderId: senderId,
            recipientId: recipientId,
            content: text,
            createdAt: createdAt,
            kindRaw: ChatMessageKind.letter.rawValue,
            images: attachments,
            voice: nil,
            deliveryStateRaw: ChatDeliveryState.sending.rawValue,
            segments: imageIDs.map { ChatLetterSegment(type: "image", id: $0) }
                + [ChatLetterSegment(type: "text", text: text)]
        )
    }

    func updatingDelivery(
        _ deliveryState: ChatDeliveryState?,
        uploadIDs: [String]? = nil
    ) -> ChatMessage {
        ChatMessage(
            id: id,
            senderId: senderId,
            recipientId: recipientId,
            content: content,
            createdAt: createdAt,
            kindRaw: kindRaw,
            images: images,
            voice: voice,
            deliveryStateRaw: deliveryState?.rawValue,
            uploadIDs: uploadIDs,
            segments: segments,
            burnAfterRead: burnAfterRead,
            burnPlaceholderRaw: burnPlaceholderRaw,
            burnedAt: burnedAt
        )
    }

    var previewText: String {
        // 阅后即焚信在收件箱/列表预览里绝不露正文，打开前只看到标记。
        if burnPlaceholder == .burned {
            return L10n.string("一封信已经化作灰烬")
        }
        if burnPlaceholder == .sent {
            return L10n.string("一封阅后即焚的信已经寄出")
        }
        if isBurnAfterRead {
            return L10n.string("一封阅后即焚的信")
        }
        switch kind {
        case .text:
            return SharedMomentReference(messageText: content)?.previewText ?? content
        case .image:
            let count = chatImages.count
            return count > 1 ? L10n.format("[图片] %lld 张", Int64(count)) : L10n.string("[图片]")
        case .voice:
            guard let voice else { return L10n.string("[语音]") }
            return L10n.format("[语音] %@", voice.durationText)
        case .letter:
            let text = letterText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { return text }
            if letterSegments.contains(where: \.isImage) { return L10n.string("[图片]") }
            if letterSegments.contains(where: \.isVoice) { return L10n.string("[语音]") }
            return content
        }
    }

    static func durationText(milliseconds: Int) -> String {
        let totalSeconds = max(0, Int((Double(milliseconds) / 1_000).rounded()))
        return String(format: "%d:%02d", totalSeconds / 60, totalSeconds % 60)
    }

    /// 服务端当前使用毫秒时间戳；兼容测试或迁移时传入的秒级时间戳。
    var date: Date {
        Date(timeIntervalSince1970: createdAt > 10_000_000_000 ? createdAt / 1000 : createdAt)
    }
}

/// 同频聊天列表的一项。不返回未读数、在线或最后活跃时间。
struct Conversation: Decodable, Identifiable {
    let profile: PublicProfile
    let lastMessage: ChatMessage?

    var id: Int { profile.id }
}

struct ConversationList: Decodable {
    let conversations: [Conversation]
}

struct MessageList: Decodable {
    let messages: [ChatMessage]
}

/// 已同频的人当前公开给所有同频关系的唯一轻轻说明。
struct GentleStatusState: Decodable, Equatable {
    let gentleStatus: String?
}

struct SentMessage: Decodable {
    let message: ChatMessage
}

struct PostDetail: Codable {
    let post: Post
    let responses: [Response]
}

struct PostList: Decodable {
    let posts: [Post]
}

struct PublicMoments: Codable {
    let profile: PublicProfile
    let posts: [Post]
    let access: PersonalSpaceAccess?

    init(profile: PublicProfile, posts: [Post], access: PersonalSpaceAccess? = nil) {
        self.profile = profile
        self.posts = posts
        self.access = access
    }
}

enum PersonalSpaceAccess: String, Codable {
    case preview
    case companion
    case owner = "self"
}

/// 创建记录接口返回的刚写入内容。
struct CreatedPost: Decodable {
    let post: Post
}

/// 写入回应接口返回的服务端记录，不在客户端伪造一条本地互动。
struct CreatedResponse: Decodable {
    let response: Response
}

/// 自动分配的昵称，用户不能自己起。只为了让人能分清"这是同一个人"，
/// 不是让人经营形象——所以顺序必须和网页版一致，同一个 id 两端显示同一个名字。
enum Pseudonym {
    private static let names = [
        "风停了", "一只小岛", "静静", "晚安呀", "浅浅", "一片叶子", "慢慢来",
        "远方来信", "轻轻地", "小满", "雾里", "晴天见", "安静的海", "小树",
    ]
    static func of(_ userId: Int) -> String {
        let name = userId > 0 ? names[(userId - 1) % names.count] : names[0]
        return L10n.string(name)
    }
}

/// 全 App 统一时间显示：7 天内相对时间，超过 7 天 yy.MM.dd（如 26.12.25，
/// 两位数补零、无后缀、四语共用同一格式）。
enum RelativeTime {
    static func of(_ date: Date) -> String {
        let s = Int(Date().timeIntervalSince(date))
        if s < 60 { return L10n.string("刚刚") }
        if s < 3600 { return L10n.format("%lld分钟前", Int64(s / 60)) }
        if s < 86400 { return L10n.format("%lld小时前", Int64(s / 3600)) }
        if s < 2 * 86400 { return L10n.string("昨天") }
        if s < 7 * 86400 { return L10n.format("%lld天前", Int64(s / 86400)) }
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%02d.%02d.%02d", (c.year ?? 0) % 100, c.month ?? 0, c.day ?? 0)
    }
}


extension Array where Element == Conversation {
    /// 删消息/删单图/焚毁后会话预览即时更新：只换目标会话的
    /// 最后一条并按时间重排；最后一条没了的会话仍保留在数组里，
    /// 由列表的 startedConversations 过滤隐藏，与全量加载口径一致。
    func updatingLastMessage(_ lastMessage: ChatMessage?, forPeerID peerID: Int) -> [Conversation] {
        map { conversation in
            conversation.profile.id == peerID
                ? Conversation(profile: conversation.profile, lastMessage: lastMessage)
                : conversation
        }
        .sorted { ($0.lastMessage?.createdAt ?? 0) > ($1.lastMessage?.createdAt ?? 0) }
    }
}

/// 一次聊天投递绑定的发送账号：入队那一刻的账号 id 与登录令牌成对定死。
/// API 每次请求都现读 TokenStore，上传慢时中途换账号，后续请求会带
/// 新账号令牌——所以投递每一步网络动作前都要核对令牌没变。
/// 令牌变了就取消投递、消息在原账号下标记发送失败（切回原账号可重试），
/// 绝不留着旧令牌按原账号继续发：退出登录后复活旧会话比失败更糟。
struct ChatDeliveryBinding: Equatable {
    let ownerID: Int
    let token: String

    static func make(ownerID: Int?, token: String?) -> ChatDeliveryBinding? {
        guard let ownerID, ownerID > 0, let token, !token.isEmpty else { return nil }
        return ChatDeliveryBinding(ownerID: ownerID, token: token)
    }

    /// 这条待投递消息是否属于绑定账号（重试也只能重试自己的）。
    func owns(_ message: ChatMessage) -> Bool {
        message.senderId == ownerID
    }

    func isStillCurrent(currentToken: String?) -> Bool {
        currentToken == token
    }
}

/// 聊天页标已读的可见门：页面真正出现在眼前才标。
/// 切页签、被其他页面盖住、App 不在前台时，后台同步到的新消息
/// 必须保留未读红点，回到可见才清。
enum ChatReadVisibility {
    static func shouldMarkRead(appeared: Bool, sceneActive: Bool, covered: Bool) -> Bool {
        appeared && sceneActive && !covered
    }
}

extension Notification.Name {
    /// 片刻删除成功广播（userInfo["postId"]）：任一删除路径成功后统一发，
    /// 广场/好友空间/记录/个人空间列表收到即移除，不等下次刷新。
    static let tanzhenPostDeleted = Notification.Name("tanzhen.post.deleted")
    /// 回应删除成功广播（userInfo["postId"] / ["responseId"]）：
    /// 广场卡片预览与回应计数即时更新。
    static let tanzhenResponseDeleted = Notification.Name("tanzhen.response.deleted")
    /// 聊天消息本地删除/删单图/焚毁占位广播
    /// （userInfo["ownerId"] / ["peerId"] / ["messageId"]）：
    /// 会话列表收到即重读该会话最后一条，预览即时一致。
    static let tanzhenChatMessageDeleted = Notification.Name("tanzhen.chat.message.deleted")
    /// 整个会话被清除广播（结束同频/拉黑，
    /// userInfo["ownerId"] / ["peerId"]）：底层还开着的聊天页
    /// 收到即清内存消息/草稿/待发图片并禁用发送，返回时退出，
    /// 不许点发送把已清会话复活。
    static let tanzhenConversationCleared = Notification.Name("tanzhen.conversation.cleared")
}

/// 所有删除路径统一走这里广播，避免某条路径只删自己列表、
/// 其他列表还留着已删内容。每个删除成功只发一次。
enum TanzhenDeletionBroadcast {
    static func postDeleted(postID: Int, center: NotificationCenter = .default) {
        guard postID > 0 else { return }
        center.post(name: .tanzhenPostDeleted, object: nil, userInfo: ["postId": postID])
    }

    static func responseDeleted(postID: Int, responseID: Int, center: NotificationCenter = .default) {
        guard postID > 0, responseID > 0 else { return }
        center.post(
            name: .tanzhenResponseDeleted,
            object: nil,
            userInfo: ["postId": postID, "responseId": responseID]
        )
    }

    static func chatMessageDeleted(
        ownerID: Int,
        peerID: Int,
        messageID: String,
        center: NotificationCenter = .default
    ) {
        guard ownerID > 0, peerID > 0 else { return }
        center.post(
            name: .tanzhenChatMessageDeleted,
            object: nil,
            userInfo: ["ownerId": ownerID, "peerId": peerID, "messageId": messageID]
        )
    }

    static func conversationCleared(
        ownerID: Int,
        peerID: Int,
        center: NotificationCenter = .default
    ) {
        guard ownerID > 0, peerID > 0 else { return }
        center.post(
            name: .tanzhenConversationCleared,
            object: nil,
            userInfo: ["ownerId": ownerID, "peerId": peerID]
        )
    }

    static func conversationClear(
        from userInfo: [AnyHashable: Any]?
    ) -> (ownerID: Int, peerID: Int)? {
        guard let ownerID = userInfo?["ownerId"] as? Int,
              let peerID = userInfo?["peerId"] as? Int else { return nil }
        return (ownerID, peerID)
    }

    static func postID(from userInfo: [AnyHashable: Any]?) -> Int? {
        userInfo?["postId"] as? Int
    }

    static func responseDeletion(from userInfo: [AnyHashable: Any]?) -> (postID: Int, responseID: Int)? {
        guard let postID = userInfo?["postId"] as? Int,
              let responseID = userInfo?["responseId"] as? Int else { return nil }
        return (postID, responseID)
    }

    static func chatMessageDeletion(
        from userInfo: [AnyHashable: Any]?
    ) -> (ownerID: Int, peerID: Int, messageID: String)? {
        guard let ownerID = userInfo?["ownerId"] as? Int,
              let peerID = userInfo?["peerId"] as? Int else { return nil }
        return (ownerID, peerID, userInfo?["messageId"] as? String ?? "")
    }
}
