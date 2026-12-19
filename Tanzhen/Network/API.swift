import Foundation
import Security

enum ChatMediaUploadKind: String {
    case image
    case voice
}

/// 慢信「帮我想想」的两种模式。只出现在慢信对话内，不进遇见广场。
enum AssistantPolishMode: String {
    /// 润色用户已经写好的草稿。
    case polish
    /// 根据用户主动填写的上下文，想一句开口的话。
    case opener
}

/// POST /api/assistant/polish 的响应。
/// 服务端未启用（没配 DeepSeek）时返回 { "enabled": false }，前端优雅提示，不报错。
struct AssistantPolishResult: Decodable, Equatable {
    let enabled: Bool?
    let suggestions: [String]?

    var isEnabled: Bool { enabled ?? true }
    /// 只展示前 3 条，空建议不算数。
    var usableSuggestions: [String] {
        var seen = Set<String>()
        return (suggestions ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
            .prefix(3)
            .map { $0 }
    }
}

/// 后台横幅配置（同频 / 慢信）：运营在服务器端更换图片与文案，
/// 节日时统一换、过期自动恢复。服务端只返回当前生效的配置，
/// 客户端再按时间窗核对一遍缓存，过期缓存不显示。
struct RemoteBanner: Codable, Equatable {
    let imageUrl: String?
    let title: String?
    let subtitle: String?
    let startsAt: String?
    let endsAt: String?

    var startDate: Date? { startsAt.flatMap { ISO8601DateFormatter().date(from: $0) } }
    var endDate: Date? { endsAt.flatMap { ISO8601DateFormatter().date(from: $0) } }

    func isActive(now: Date = Date()) -> Bool {
        let formatter = ISO8601DateFormatter()
        if let startsAt, let start = formatter.date(from: startsAt), now < start { return false }
        if let endsAt, let end = formatter.date(from: endsAt), now > end { return false }
        return true
    }
}

struct BannersResponse: Codable, Equatable {
    struct Banners: Codable, Equatable {
        let companion: RemoteBanner?
        let messages: RemoteBanner?
    }
    let banners: Banners
}

/// 待上传的片刻视频（已压缩为 MP4）。
struct PostVideoUpload {
    let fileURL: URL
    let posterData: Data?
    let category: PostVideoCategory
    let durationMs: Int
    let width: Int?
    let height: Int?
}

/// 带登录凭证的媒体地址，供 AVPlayer 使用（视频不走公开 URL）。
struct AuthorizedMedia {
    let url: URL
    let authorization: String?
}

enum APIError: LocalizedError {
    case server(String)
    case notFound(String)
    case network
    case decoding

    var errorDescription: String? {
        switch self {
        case .server(let msg): L10n.string(msg)
        case .notFound(let msg): L10n.string(msg)
        case .network: L10n.string("网络好像有点问题，稍后再试")
        case .decoding: L10n.string("数据格式不对")
        }
    }

    var invalidatesMessageMediaDraft: Bool {
        guard case .server(let message) = self else { return false }
        return message == "有媒体已经失效，请重新选择"
    }
}

enum TanzhenEnvironment {
    static let base = API.serviceBase(
        configuredOrigin: Bundle.main.object(forInfoDictionaryKey: "TanzhenAPIOrigin") as? String
    )

    static let defaults: UserDefaults = base == API.serviceBase(configuredOrigin: nil)
        ? .standard
        : UserDefaults(suiteName: "com.aipeini.tanzhen.beta")!

    static func localName(_ name: String, serviceBase: URL = TanzhenEnvironment.base) -> String {
        serviceBase == API.serviceBase(configuredOrigin: nil) ? name : "\(name).beta"
    }
}

/// 登录凭证存 Keychain，不放 UserDefaults——UserDefaults 是明文 plist，
/// 备份和越狱设备上都能直接读到。
enum TokenStore {
    private static let service = TanzhenEnvironment.localName("com.aipeini.tanzhen")
    private static let account = "session-token"

    static var token: String? {
        get {
            let q: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne,
            ]
            var out: AnyObject?
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
                  let data = out as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        }
        set {
            let q: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
            ]
            SecItemDelete(q as CFDictionary)
            guard let newValue, let data = newValue.data(using: .utf8) else { return }
            var add = q
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(add as CFDictionary, nil)
        }
    }
}

actor API {
    static let shared = API()

    private let base = TanzhenEnvironment.base
    private let avatarCache = NSCache<NSString, NSData>()
    /// 同一张头像常会同时出现在导航、消息和同频页。合并并发读取，避免它们各自下载一遍。
    private var avatarLoads: [String: Task<Data, Error>] = [:]
    private let decoder = JSONDecoder()
    private let session: URLSession
    private let avatarCacheDirectory: URL

    static func serviceBase(configuredOrigin: String?) -> URL {
        let production = URL(string: "https://aipeini.cn/")!
        guard let configuredOrigin,
              var components = URLComponents(string: configuredOrigin),
              components.scheme?.lowercased() == "https", components.host != nil,
              components.user == nil, components.password == nil, components.query == nil, components.fragment == nil else {
            return production
        }
        if !components.path.hasSuffix("/") { components.path += "/" }
        return components.url ?? production
    }

    static func requestURL(_ path: String, base: URL) -> URL? {
        guard path.hasPrefix("/"), !path.hasPrefix("//") else { return nil }
        return URL(string: String(path.dropFirst()), relativeTo: base)?.absoluteURL
    }

    private init() {
        var cacheDirectory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(TanzhenEnvironment.localName("TanzhenMedia"), isDirectory: true)
            .appendingPathComponent("Avatars", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: cacheDirectory.path
        )
        var cacheValues = URLResourceValues()
        cacheValues.isExcludedFromBackup = true
        try? cacheDirectory.setResourceValues(cacheValues)
        avatarCacheDirectory = cacheDirectory
        avatarCache.countLimit = 64
        avatarCache.totalCostLimit = 16 * 1_024 * 1_024

        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        // 页面已有本地快照时网络只负责后台更新；离线时应尽快返回，不能挂住界面二十秒。
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration)
    }

    // MARK: - 底层

    private func request<T: Decodable>(
        _ path: String,
        method: String = "GET",
        body: [String: Any]? = nil,
        authorized: Bool = true,
        timeout: TimeInterval = 10,
        as type: T.Type
    ) async throws -> T {
        let data = try await raw(path, method: method, body: body, authorized: authorized, timeout: timeout)
        if T.self == Empty.self { return Empty() as! T }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIError.decoding
        }
    }

    @discardableResult
    private func raw(
        _ path: String,
        method: String = "GET",
        body: [String: Any]? = nil,
        authorized: Bool = true,
        timeout: TimeInterval = 10
    ) async throws -> Data {
        try await rawWithWatermark(
            path, method: method, body: body,
            authorized: authorized, timeout: timeout
        ).data
    }

    /// 同 raw，另带服务端水位（响应体时间字段优先，HTTP Date
    /// 头兜底）：结束同频/拉黑清会话墓碑只认服务端时钟，
    /// 本机时钟快慢都不许影响新旧消息判定。
    private func rawWithWatermark(
        _ path: String,
        method: String = "GET",
        body: [String: Any]? = nil,
        authorized: Bool = true,
        timeout: TimeInterval = 10,
        captureWatermark: Bool = false
    ) async throws -> (data: Data, watermark: ConversationClearWatermark) {
        guard let url = Self.requestURL(path, base: base) else {
            throw APIError.network
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeout
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        if authorized, let t = TokenStore.token {
            req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization")
        }

        let data: Data
        let resp: URLResponse
        do {
            (data, resp) = try await session.data(for: req)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw APIError.network
        }

        guard let http = resp as? HTTPURLResponse else { throw APIError.network }
        if !(200..<300).contains(http.statusCode) {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            if http.statusCode == 404 {
                throw APIError.notFound(msg ?? "内容已经不在了")
            }
            throw APIError.server(msg ?? L10n.format("出错了（%lld）", http.statusCode))
        }
        // 只有结束同频/拉黑需要水位，其他请求不解析响应体。
        return (
            data,
            captureWatermark
                ? ConversationClearWatermark.parse(
                    body: data,
                    dateHeader: http.value(forHTTPHeaderField: "Date")
                )
                : ConversationClearWatermark()
        )
    }

    struct Empty: Decodable {}

    // MARK: - 登录

    struct CodeSent: Decodable { let ok: Bool; let devCode: String? }
    struct TokenResp: Decodable { let token: String }

    func requestCode(email: String) async throws -> CodeSent {
        try await request("/api/auth/request-code", method: "POST",
                          body: ["email": email], authorized: false, as: CodeSent.self)
    }

    func verifyCode(email: String, code: String) async throws {
        let r = try await request("/api/auth/verify-code", method: "POST",
                                  body: ["email": email, "code": code],
                                  authorized: false, as: TokenResp.self)
        TokenStore.token = r.token
    }

    func requestCommunityRegistrationCode(email: String, adultConfirmed: Bool) async throws -> CodeSent {
        try await request(
            "/api/auth/register/request-code", method: "POST",
            body: ["email": email, "adultConfirmed": adultConfirmed, "registrationVersion": 2],
            authorized: false, as: CodeSent.self
        )
    }

    func verifyCommunityRegistrationCode(email: String, code: String, adultConfirmed: Bool) async throws {
        let response = try await request(
            "/api/auth/register/verify-code", method: "POST",
            body: ["email": email, "code": code, "adultConfirmed": adultConfirmed, "registrationVersion": 2],
            authorized: false, as: TokenResp.self
        )
        TokenStore.token = response.token
    }

    /// 新用户的验证码和登录验证码分开走两组接口。
    /// 登录接口绝不创建账号；只有完成认识卡并验证邮箱后才会注册。
    func requestRegistrationCode(email: String, profile: RegistrationProfile) async throws -> CodeSent {
        try await request(
            "/api/auth/register/request-code",
            method: "POST",
            body: profile.requestCodeBody(email: email),
            authorized: false,
            as: CodeSent.self
        )
    }

    func verifyRegistrationCode(email: String, code: String, profile: RegistrationProfile) async throws {
        let r = try await request(
            "/api/auth/register/verify-code",
            method: "POST",
            body: profile.verifyCodeBody(email: email, code: code),
            authorized: false,
            as: TokenResp.self
        )
        TokenStore.token = r.token
    }

    /// 尽力撤销当前设备会话；断网时仍清掉本机 Keychain，避免误以为已经退出。
    func signOut() async {
        if TokenStore.token != nil {
            _ = try? await raw("/api/auth/sign-out", method: "POST")
        }
        TokenStore.token = nil
    }

    var isSignedIn: Bool { TokenStore.token != nil }

    // MARK: - 温和推送

    func registerPushToken(_ token: String, environment: String) async throws {
        _ = try await raw("/api/devices/push-token", method: "POST",
                          body: ["token": token, "environment": environment])
    }

    /// 带 token 只注销这台设备；不带则注销该账号全部设备（服务端语义）。
    /// 只注销本设备 token。拿不到本机 token 时什么都不做，
    /// 绝不发无 token 的注销请求（服务端旧逻辑会删账号下全部设备）。
    func unregisterPushToken(token: String? = nil) async throws {
        guard let token, !token.isEmpty else { return }
        _ = try await raw("/api/devices/push-token", method: "DELETE", body: ["token": token])
    }

    // MARK: - 我

    func me() async throws -> Me {
        try await request("/api/me", as: Me.self)
    }

    func updateIllustratedAvatar(_ slug: String) async throws -> Me {
        try await request("/api/me/avatar", method: "PATCH", body: ["illustration": slug], as: Me.self)
    }

    func updateProfile(bio: String?, tags: [String]?, boundaries: [Boundary]?) async throws -> Me {
        var body: [String: Any] = [:]
        if let bio { body["bio"] = bio }
        if let tags { body["tags"] = tags }
        if let boundaries { body["boundaries"] = boundaries.map { ["k": $0.k, "v": $0.v] } }
        return try await request("/api/me", method: "PATCH", body: body, as: Me.self)
    }

    func updateGentleStatus(_ gentleStatus: String?) async throws -> Me {
        try await request(
            "/api/me/gentle-status",
            method: "PATCH",
            body: ["gentleStatus": gentleStatus ?? NSNull()],
            as: Me.self
        )
    }

    func updateAvatar(_ data: Data) async throws -> Me {
        let updated = try await request(
            "/api/me/avatar",
            method: "PUT",
            body: ["data": data.base64EncodedString()],
            as: Me.self
        )
        if let avatarId = updated.avatarId {
            cacheAvatarData(data, userID: updated.id, avatarID: avatarId)
        }
        return updated
    }

    func avatarData(userID: Int, avatarID: String) async throws -> Data {
        let key = avatarCacheKey(userID: userID, avatarID: avatarID)
        if let cached = avatarCache.object(forKey: key as NSString) { return cached as Data }
        if let cached = diskAvatarData(userID: userID, avatarID: avatarID) {
            avatarCache.setObject(cached as NSData, forKey: key as NSString, cost: cached.count)
            return cached
        }
        if let load = avatarLoads[key] { return try await load.value }

        let load = Task { try await self.raw("/api/users/\(userID)/avatar/\(avatarID)") }
        avatarLoads[key] = load
        do {
            let data = try await load.value
            cacheAvatarData(data, userID: userID, avatarID: avatarID)
            avatarLoads[key] = nil
            return data
        } catch {
            avatarLoads[key] = nil
            throw error
        }
    }

    private func avatarCacheKey(userID: Int, avatarID: String) -> String {
        "\(userID):\(avatarID)"
    }

    private func avatarDiskURL(userID: Int, avatarID: String) -> URL? {
        guard userID > 0,
              !avatarID.isEmpty,
              avatarID.allSatisfy({ character in
                  character.isASCII && (character.isLetter || character.isNumber || character == "-")
              }) else { return nil }
        return avatarCacheDirectory.appendingPathComponent("\(userID)-\(avatarID).jpg")
    }

    private func diskAvatarData(userID: Int, avatarID: String) -> Data? {
        guard let url = avatarDiskURL(userID: userID, avatarID: avatarID),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              data.starts(with: [0xff, 0xd8]) else { return nil }
        return data
    }

    private func cacheAvatarData(_ data: Data, userID: Int, avatarID: String) {
        let key = avatarCacheKey(userID: userID, avatarID: avatarID)
        avatarCache.setObject(data as NSData, forKey: key as NSString, cost: data.count)
        guard data.starts(with: [0xff, 0xd8]),
              let url = avatarDiskURL(userID: userID, avatarID: avatarID) else { return }
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
            removeOldAvatarFiles(userID: userID, keeping: url)
        } catch {
            // 内存中的新头像仍可立即显示；磁盘写入失败时保留上一张离线头像。
        }
    }

    func removeLocalAvatarData(userID: Int) {
        guard userID > 0 else { return }
        avatarCache.removeAllObjects()
        let prefix = "\(userID):"
        let keys = avatarLoads.keys.filter { $0.hasPrefix(prefix) }
        for key in keys {
            avatarLoads.removeValue(forKey: key)?.cancel()
        }
        removeOldAvatarFiles(userID: userID, keeping: nil)
    }

    private func removeOldAvatarFiles(userID: Int, keeping keptURL: URL?) {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: avatarCacheDirectory,
            includingPropertiesForKeys: nil
        ) else { return }
        let prefix = "\(userID)-"
        for file in files where file.lastPathComponent.hasPrefix(prefix) && file != keptURL {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// 修改用户主动填写的认识卡。邮箱和成年人确认只在注册时处理，不能在此改写。
    func updateRegistrationProfile(_ profile: RegistrationProfile) async throws -> Me {
        var body: [String: Any] = [
            "nickname": profile.normalizedNickname,
            "adultConfirmed": true,
            "connectionIntent": profile.connectionIntent,
            "pace": profile.pace,
            "responseStyle": profile.responseStyle,
            "interestTags": profile.interestTags,
            "matchingEnabled": profile.matchingEnabled,
            "boundaryNote": profile.normalizedBoundaryNote ?? NSNull(),
        ]
        if let ageRange = profile.ageRange, !ageRange.isEmpty {
            body["ageRange"] = ageRange
        } else {
            body["ageRange"] = NSNull()
        }
        return try await request("/api/me", method: "PATCH", body: body, as: Me.self)
    }

    /// 探真 ID 是可分享、可搜索的公开身份。查找不区分大小写，展示保留用户填写的样式。
    func updatePublicID(_ publicID: String) async throws -> Me {
        let normalized = TanzhenPublicID.normalized(publicID)
        if let message = TanzhenPublicID.validationMessage(forCustomID: normalized) {
            throw APIError.server(message)
        }
        return try await request(
            "/api/me/public-id",
            method: "PATCH",
            body: ["publicId": normalized],
            as: Me.self
        )
    }

    /// 注销账号：App Store 强制要求，删掉之后不可恢复
    func deleteAccount() async throws {
        _ = try await raw("/api/me", method: "DELETE")
        TokenStore.token = nil
    }

    /// 所有设备（包括当前设备）会在下次请求时失效。
    func signOutAllOtherDevices() async throws {
        _ = try await raw("/api/me/logout-all", method: "POST")
        TokenStore.token = nil
    }

    // MARK: - 内容

    func posts(scope: PostScope = .recent) async throws -> [Post] {
        let path = scope == .recent ? "/api/posts" : "/api/posts?scope=\(scope.rawValue)"
        return try await request(path, as: PostList.self).posts
    }

    func post(id: Int) async throws -> PostDetail {
        try await request("/api/posts/\(id)", as: PostDetail.self)
    }

    func publicMoments(publicID: String) async throws -> PublicMoments {
        let id = TanzhenPublicID.normalized(publicID)
        guard TanzhenPublicID.isLookupValid(id),
              let escaped = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            throw APIError.server("探真 ID 格式不对")
        }
        return try await request("/api/users/\(escaped)/posts", as: PublicMoments.self)
    }

    /// 直接返回刚保存的记录，供调用方在发布成功后立即更新界面。
    func createPost(content: String, mood: String?, visibility: Visibility, imageIDs: [String] = [], guestVisible: Bool = false) async throws -> Post {
        var body: [String: Any] = ["content": content, "visibility": visibility.rawValue]
        if let mood { body["mood"] = mood }
        if !imageIDs.isEmpty { body["imageIds"] = imageIDs }
        if visibility == .public && guestVisible { body["guestVisible"] = true }
        return try await request(
            "/api/posts",
            method: "POST",
            body: body,
            as: CreatedPost.self
        ).post
    }

    func updatePostVisibility(id: Int, visibility: Visibility, guestVisible: Bool? = nil) async throws -> Post {
        var body: [String: Any] = ["visibility": visibility.rawValue]
        if let guestVisible { body["guestVisible"] = visibility == .public && guestVisible }
        return try await request(
            "/api/posts/\(id)",
            method: "PATCH",
            body: body,
            as: CreatedPost.self
        ).post
    }

    func deletePost(id: Int) async throws {
        _ = try await raw("/api/posts/\(id)", method: "DELETE")
    }

    func uploadPostImage(_ data: Data) async throws -> String {
        struct UploadResponse: Decodable {
            struct Upload: Decodable { let id: String }
            let upload: Upload
        }
        return try await request(
            "/api/post-images",
            method: "POST",
            body: ["data": data.base64EncodedString()],
            as: UploadResponse.self
        ).upload.id
    }

    func postImageData(postID: Int, imageID: Int) async throws -> Data {
        try await raw("/api/posts/\(postID)/images/\(imageID)")
    }

    /// 带视频发布片刻：POST /api/posts，multipart/form-data。
    ///
    /// 文本字段：content、visibility（public/companions/private）、mood（可选）、
    /// guestVisible（"true"，仅公开且允许访客时带）、imageIds（可选，JSON 数组字符串，
    /// 先走 /api/post-images 拿到的图片 id）、videoCategory（knowledge/daily）、
    /// videoDurationMs、videoWidth / videoHeight（可选）。
    /// 文件字段：video（video/mp4，必填）、poster（image/jpeg，可选封面）。
    /// 响应与普通发布一致：{ "post": { ..., "video": { "id", "category",
    /// "duration_ms", "width", "height", "has_poster" } } }。
    /// 服务端仍须复核 60 秒 / 50MB，前端校验只是提前提示。
    func createPostWithVideo(
        content: String,
        mood: String?,
        visibility: Visibility,
        imageIDs: [String] = [],
        guestVisible: Bool = false,
        video: PostVideoUpload,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> Post {
        guard let url = Self.requestURL("/api/posts", base: base) else {
            throw APIError.network
        }

        var fields: [(String, String)] = [
            ("content", content),
            ("visibility", visibility.rawValue),
            ("videoCategory", video.category.rawValue),
            ("videoDurationMs", String(video.durationMs)),
        ]
        if let mood { fields.append(("mood", mood)) }
        if visibility == .public && guestVisible { fields.append(("guestVisible", "true")) }
        if !imageIDs.isEmpty,
           let data = try? JSONSerialization.data(withJSONObject: imageIDs),
           let json = String(data: data, encoding: .utf8) {
            fields.append(("imageIds", json))
        }
        if let width = video.width { fields.append(("videoWidth", String(width))) }
        if let height = video.height { fields.append(("videoHeight", String(height))) }

        let boundary = "tanzhen-\(UUID().uuidString)"
        let bodyURL = try Self.makeMultipartBodyFile(
            boundary: boundary,
            fields: fields,
            video: video
        )
        defer { try? FileManager.default.removeItem(at: bodyURL) }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        // 50MB 在弱网下需要更长的时间；进度条会让用户知道还在传。
        request.timeoutInterval = 300
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        if let token = TokenStore.token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let data: Data
        let response: URLResponse
        do {
            let result = try await MessageMediaUploadTask(onProgress: onProgress)
                .upload(request: request, fileURL: bodyURL)
            data = result.0
            response = result.1
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw APIError.network
        }

        guard let http = response as? HTTPURLResponse else { throw APIError.network }
        guard (200..<300).contains(http.statusCode) else {
            let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            if http.statusCode == 404 {
                throw APIError.notFound(message ?? "内容已经不在了")
            }
            throw APIError.server(message ?? L10n.format("出错了（%lld）", http.statusCode))
        }
        guard let decoded = try? decoder.decode(CreatedPost.self, from: data) else {
            throw APIError.decoding
        }
        return decoded.post
    }

    /// 把 multipart 请求体写到临时文件再上传，避免 50MB 视频整段进内存。
    private static func makeMultipartBodyFile(
        boundary: String,
        fields: [(String, String)],
        video: PostVideoUpload
    ) throws -> URL {
        let bodyURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("tanzhen-multipart-\(UUID().uuidString).bin")
        guard FileManager.default.createFile(atPath: bodyURL.path, contents: nil) else {
            throw APIError.network
        }
        let handle = try FileHandle(forWritingTo: bodyURL)
        defer { try? handle.close() }

        func write(_ string: String) throws {
            try handle.write(contentsOf: Data(string.utf8))
        }

        for (name, value) in fields {
            try write("--\(boundary)\r\n")
            try write("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
            try write("\(value)\r\n")
        }

        try write("--\(boundary)\r\n")
        try write("Content-Disposition: form-data; name=\"video\"; filename=\"video.mp4\"\r\n")
        try write("Content-Type: video/mp4\r\n\r\n")
        let videoHandle = try FileHandle(forReadingFrom: video.fileURL)
        defer { try? videoHandle.close() }
        while let chunk = try videoHandle.read(upToCount: 1_024 * 1_024), !chunk.isEmpty {
            try handle.write(contentsOf: chunk)
        }
        try write("\r\n")

        if let posterData = video.posterData, !posterData.isEmpty {
            try write("--\(boundary)\r\n")
            try write("Content-Disposition: form-data; name=\"poster\"; filename=\"poster.jpg\"\r\n")
            try write("Content-Type: image/jpeg\r\n\r\n")
            try handle.write(contentsOf: posterData)
            try write("\r\n")
        }

        try write("--\(boundary)--\r\n")
        return bodyURL
    }

    /// 视频播放地址：GET /api/posts/{postId}/video/{videoId}。
    /// 服务端需按片刻可见性鉴权并支持 Range 请求，AVPlayer 才能边下边播。
    func postVideoPlayback(postID: Int, videoID: Int) -> AuthorizedMedia? {
        guard postID > 0, videoID > 0,
              let url = Self.requestURL("/api/posts/\(postID)/video/\(videoID)", base: base)
        else { return nil }
        return AuthorizedMedia(
            url: url,
            authorization: TokenStore.token.map { "Bearer \($0)" }
        )
    }

    /// 视频封面：GET /api/posts/{postId}/video/{videoId}/poster（JPEG）。
    func postVideoPosterData(postID: Int, videoID: Int) async throws -> Data {
        guard postID > 0, videoID > 0 else { throw APIError.server("这个视频不在了") }
        return try await raw("/api/posts/\(postID)/video/\(videoID)/poster")
    }

    // MARK: - 慢信 AI 助手（DeepSeek）

    /// POST /api/assistant/polish，body { "mode": "polish"|"opener", "text": "..." }。
    /// 响应 { "suggestions": ["...", "..."] }（2–3 条），或服务端未启用时
    /// { "enabled": false }。只发送用户在助手里确认的文字，不带聊天记录；
    /// 建议只回填输入框，绝不由这里直接发送慢信。
    func assistantPolish(mode: AssistantPolishMode, text: String) async throws -> AssistantPolishResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw APIError.server(mode == .polish ? "先写一点草稿，我再帮你润色" : "先简单说说你想聊什么")
        }
        // 第三方模型生成需要时间，给足超时，避免 10 秒默认超时误杀。
        return try await request(
            "/api/assistant/polish",
            method: "POST",
            body: ["mode": mode.rawValue, "text": trimmed],
            timeout: 60,
            as: AssistantPolishResult.self
        )
    }

    /// 服务端返回刚刚实际写入的回应；详情页随后会再次读取，以服务端状态为准。
    func respond(
        postId: Int,
        type: String,
        message: String? = nil,
        replyToResponseId: Int? = nil,
        guestReplyIntent: String? = nil
    ) async throws -> Response {
        var body: [String: Any] = ["type": type]
        if let message { body["message"] = message }
        if let replyToResponseId { body["replyToResponseId"] = replyToResponseId }
        if let guestReplyIntent, !guestReplyIntent.isEmpty { body["guestReplyIntent"] = guestReplyIntent }
        return try await request(
            "/api/posts/\(postId)/responses",
            method: "POST",
            body: body,
            as: CreatedResponse.self
        ).response
    }

    func removeUnderstanding(postId: Int) async throws {
        _ = try await raw("/api/posts/\(postId)/responses/understand", method: "DELETE")
    }

    func understand(responseId: Int) async throws {
        _ = try await raw("/api/responses/\(responseId)/understand", method: "POST")
    }

    func removeUnderstanding(responseId: Int) async throws {
        _ = try await raw("/api/responses/\(responseId)/understand", method: "DELETE")
    }

    func report(postId: Int, reason: String) async throws {
        _ = try await raw("/api/posts/\(postId)/report", method: "POST", body: ["reason": reason])
    }

    func deleteResponse(responseId: Int) async throws {
        _ = try await raw("/api/responses/\(responseId)", method: "DELETE")
    }

    func report(responseId: Int, reason: String) async throws {
        _ = try await raw("/api/responses/\(responseId)/report", method: "POST", body: ["reason": reason])
    }

    func report(userId: Int, reason: String) async throws {
        guard userId > 0 else { throw APIError.server("这个人不在了") }
        _ = try await raw("/api/users/\(userId)/report", method: "POST", body: ["reason": reason])
    }

    func report(message: ChatMessage, from userId: Int, reason: String) async throws {
        guard userId > 0 else { throw APIError.server("这个人不在了") }
        // 举报会把正文作为证据留存，与阅后即焚的承诺冲突：入口禁用，这里再兜底。
        guard !message.isBurnAfterRead else {
            throw APIError.server("阅后即焚的信不能举报，正文不会被留作证据")
        }
        var body: [String: Any] = [
            "messageId": message.id,
            "kind": message.kind.rawValue,
            "content": message.kind == .letter ? message.letterText : message.content,
            "reason": reason,
        ]
        if message.kind == .letter {
            body["segments"] = message.letterSegments.map { segment -> [String: Any] in
                var item: [String: Any] = ["type": segment.type]
                if let text = segment.text { item["text"] = text }
                if let id = segment.id { item["id"] = id }
                return item
            }
        }
        _ = try await raw("/api/messages/\(userId)/report", method: "POST", body: body)
    }

    // MARK: - 同频

    func lookup(publicId: String) async throws -> UserLookup {
        let pid = TanzhenPublicID.normalized(publicId)
        guard TanzhenPublicID.isLookupValid(pid) else {
            throw APIError.server("探真 ID 格式不对")
        }
        guard let esc = pid.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            throw APIError.server("ID 格式不对")
        }
        return try await request("/api/users/\(esc)", as: UserLookup.self)
    }

    func requestCompanion(
        userId: Int,
        source: CompanionRequestSource = .direct,
        message: String? = nil
    ) async throws {
        var body: [String: Any] = ["userId": userId, "source": source.rawValue]
        let trimmedMessage = message?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedMessage, !trimmedMessage.isEmpty {
            body["message"] = trimmedMessage
        }
        _ = try await raw("/api/companions/request", method: "POST", body: body)
    }

    func acceptCompanion(userId: Int) async throws {
        _ = try await raw("/api/companions/accept", method: "POST", body: ["userId": userId])
    }

    func requestProfileCompanion(to userId: Int, connectionPoint: String? = nil, message: String? = nil) async throws {
        var body: [String: Any] = ["userId": userId, "source": "profile"]
        if let connectionPoint { body["connectionPoint"] = connectionPoint }
        if let message { body["message"] = message }
        _ = try await raw("/api/companions/request", method: "POST", body: body)
    }

    func cancelCompanionInvitation(userId: Int) async throws {
        _ = try await raw("/api/companions/\(userId)?pendingOnly=true", method: "DELETE")
    }

    /// 拒绝邀请和解除同频是同一个动作。返回服务端水位供
    /// 清会话墓碑使用（见 ConversationClearWatermark）。
    /// 官方账号「慢客厅」不能结束同频：反馈通道不许被关。
    @discardableResult
    func removeCompanion(userId: Int) async throws -> ConversationClearWatermark {
        guard !TanzhenOfficialAccount.isOfficial(userId) else {
            throw APIError.server("官方账号不能结束同频或拉黑")
        }
        return try await rawWithWatermark(
            "/api/companions/\(userId)", method: "DELETE",
            captureWatermark: true
        ).watermark
    }

    func companions() async throws -> CompanionList {
        try await request("/api/companions", as: CompanionList.self)
    }

    func gentleStatus(for userId: Int) async throws -> GentleStatusState {
        guard userId > 0 else { throw APIError.server("这个人不在了") }
        return try await request(
            "/api/companions/\(userId)/gentle-status",
            as: GentleStatusState.self
        )
    }

    func companionFeed() async throws -> [Post] {
        try await request("/api/companions/feed", as: PostList.self).posts
    }

    // MARK: - 遇见 / 同频聊天

    /// 旧版人物卡接口，保留给兼容路径使用。
    func meet() async throws -> [MeetPerson] {
        try await request("/api/meet", as: MeetList.self).people
    }

    /// 其他未互相拉黑成员的全部公开片刻；是否同频不影响可见性。
    func encounters() async throws -> [Post] {
        try await request("/api/encounters", as: PostList.self).posts
    }

    /// 后台横幅配置：公开只读，游客也可读，不带凭证。
    func banners() async throws -> BannersResponse.Banners {
        try await request("/api/banners", authorized: false, as: BannersResponse.self).banners
    }

    func bannerImage(path: String) async throws -> Data {
        guard path.hasPrefix("/api/banners/image/") else { throw APIError.network }
        return try await raw(path, authorized: false)
    }

    func dailyQuestion() async throws -> DailyQuestion? {
        struct Payload: Decodable { let post: DailyQuestion? }
        // 带凭证（有则带、无则游客）：登录用户可取横幅图，游客仅开放时有图。
        return try await request("/api/daily-question", as: Payload.self).post
    }

    /// 每日一问历史：最新在上。带凭证（有则带、无则游客），
    /// 游客服务端只返回 guest_visible 的题。
    func dailyQuestions() async throws -> [DailyQuestion] {
        let posts = try await request("/api/daily-questions", as: DailyQuestionList.self).posts
        return DailyQuestion.newestFirst(posts)
    }

    func guestPostDetail(postID: Int) async throws -> GuestPostDetail {
        try await request("/api/guest/posts/\(postID)", authorized: false, as: GuestPostDetail.self)
    }

    func guestMoments() async throws -> [GuestMoment] {
        struct GuestFeed: Decodable { let posts: [GuestMoment] }
        return try await request("/api/guest/meet", authorized: false, as: GuestFeed.self).posts
    }

    func guestPostImage(postID: Int, imageID: Int) async throws -> Data {
        try await raw("/api/guest/posts/\(postID)/images/\(imageID)", authorized: false)
    }

    func recordGuestReplyIntent(id: String, postID: Int) async throws {
        _ = try await raw("/api/guest/reply-intents", method: "POST", body: ["id": id, "postId": postID], authorized: false)
    }

    /// 仅返回已成为同频的人；刻意没有在线、已读或未读计数。
    func conversations() async throws -> [Conversation] {
        try await request("/api/messages", as: ConversationList.self).conversations
    }

    func pendingMessages(with userId: Int) async throws -> [ChatMessage] {
        guard userId > 0 else { throw APIError.server("这个人不在了") }
        return try await request("/api/messages/\(userId)", as: MessageList.self).messages
    }

    func pendingMessages() async throws -> [ChatMessage] {
        try await request("/api/messages/inbox", as: MessageList.self).messages
    }

    func acknowledgeMessages(from userId: Int, ids: [String]) async throws {
        guard userId > 0, !ids.isEmpty else { return }
        _ = try await raw(
            "/api/messages/\(userId)/ack",
            method: "POST",
            body: ["messageIds": ids]
        )
    }

    func sendMessage(to userId: Int, content: String, clientID: String) async throws -> ChatMessage {
        guard userId > 0 else { throw APIError.server("这个人不在了") }
        let message = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { throw APIError.server("写点什么再发送吧") }
        guard UUID(uuidString: clientID) != nil else { throw APIError.server("消息参数不对") }
        return try await request(
            "/api/messages/\(userId)",
            method: "POST",
            body: ["content": message, "clientId": clientID],
            as: SentMessage.self
        ).message
    }

    func uploadMessageMedia(
        to userId: Int,
        kind: ChatMediaUploadKind,
        data: Data,
        durationMs: Int? = nil,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> String {
        guard userId > 0 else { throw APIError.server("这个人不在了") }
        guard !data.isEmpty else { throw APIError.server("附件内容为空，请重新选择") }

        var body: [String: Any] = [
            "type": kind.rawValue,
            "data": data.base64EncodedString(),
        ]
        if kind == .voice, let durationMs {
            body["durationMs"] = durationMs
        }

        guard let url = Self.requestURL("/api/messages/\(userId)/uploads", base: base),
              let bodyData = try? JSONSerialization.data(withJSONObject: body)
        else { throw APIError.network }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        if let token = TokenStore.token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let data: Data
        let response: URLResponse
        do {
            let result = try await MessageMediaUploadTask(onProgress: onProgress)
                .upload(request: request, body: bodyData)
            data = result.0
            response = result.1
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw APIError.network
        }

        guard let http = response as? HTTPURLResponse else { throw APIError.network }
        guard (200..<300).contains(http.statusCode) else {
            let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            if http.statusCode == 404 {
                throw APIError.notFound(message ?? "内容已经不在了")
            }
            throw APIError.server(message ?? L10n.format("出错了（%lld）", http.statusCode))
        }

        struct UploadResponse: Decodable {
            struct Upload: Decodable { let id: String }
            let upload: Upload
        }
        guard let decoded = try? decoder.decode(UploadResponse.self, from: data) else {
            throw APIError.decoding
        }
        return decoded.upload.id
    }

    func sendImageMessage(to userId: Int, imageIDs: [String], clientID: String) async throws -> ChatMessage {
        guard userId > 0 else { throw APIError.server("这个人不在了") }
        guard (1...4).contains(imageIDs.count) else {
            throw APIError.server("一次请选择 1 到 4 张图片")
        }
        guard UUID(uuidString: clientID) != nil else { throw APIError.server("媒体参数不对，请重新选择") }
        return try await request(
            "/api/messages/\(userId)",
            method: "POST",
            body: [
                "type": ChatMediaUploadKind.image.rawValue,
                "imageIds": imageIDs,
                "clientId": clientID,
            ],
            as: SentMessage.self
        ).message
    }

    func sendVoiceMessage(to userId: Int, voiceID: String, clientID: String) async throws -> ChatMessage {
        guard userId > 0 else { throw APIError.server("这个人不在了") }
        guard !voiceID.isEmpty else { throw APIError.server("语音附件已经失效，请重新录制") }
        guard UUID(uuidString: clientID) != nil else { throw APIError.server("媒体参数不对，请重新选择") }
        return try await request(
            "/api/messages/\(userId)",
            method: "POST",
            body: [
                "type": ChatMediaUploadKind.voice.rawValue,
                "voiceId": voiceID,
                "clientId": clientID,
            ],
            as: SentMessage.self
        ).message
    }

    /// 邮件式慢信：segments 顺序即正文顺序，媒体 id 为已上传的 upload id。
    /// burnAfterRead 为 true 时带 burnAfterRead:true；普通信不带该字段，
    /// 旧服务端也能照常收信。
    func sendLetterMessage(
        to userId: Int,
        segments: [ChatLetterSegment],
        clientID: String,
        burnAfterRead: Bool = false
    ) async throws -> ChatMessage {
        guard userId > 0 else { throw APIError.server("这个人不在了") }
        guard !segments.isEmpty, segments.count <= 20 else {
            throw APIError.server("这封信的内容有点多，请分开寄")
        }
        guard UUID(uuidString: clientID) != nil else { throw APIError.server("媒体参数不对，请重新选择") }
        let bodySegments: [[String: Any]] = segments.map { segment in
            switch segment.type {
            case "image":
                return ["type": "image", "id": segment.id ?? ""]
            case "voice":
                return ["type": "voice", "id": segment.id ?? ""]
            default:
                return ["type": "text", "text": segment.text ?? ""]
            }
        }
        var body: [String: Any] = [
            "type": ChatMessageKind.letter.rawValue,
            "segments": bodySegments,
            "clientId": clientID,
        ]
        if burnAfterRead {
            body["burnAfterRead"] = true
        }
        return try await request(
            "/api/messages/\(userId)",
            method: "POST",
            body: body,
            as: SentMessage.self
        ).message
    }

    /// 收件方读完阅后即焚信、离开信件页后确认焚毁：
    /// POST /api/messages/:userId/burn（userId 为发送方），
    /// 服务端删除中继副本与段媒体，幂等。失败时本机已是灰烬占位，
    /// 下次收件同步看到占位会再补发一次（见 ChatInbox）。
    func burnMessages(from userId: Int, ids: [String]) async throws {
        guard userId > 0, !ids.isEmpty,
              ids.allSatisfy({ id in
                  !id.isEmpty
                      && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
              })
        else { throw APIError.server("消息参数不对") }
        _ = try await raw(
            "/api/messages/\(userId)/burn",
            method: "POST",
            body: ["messageIds": ids]
        )
    }

    func messageMediaData(with userId: Int, attachmentID: String) async throws -> Data {
        guard userId > 0,
              !attachmentID.isEmpty,
              attachmentID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })
        else { throw APIError.server("附件参数不对") }
        return try await raw("/api/messages/\(userId)/media/\(attachmentID)")
    }

    // MARK: - 拉黑

    func block(userId: Int) async throws {
        // 官方账号「慢客厅」不能拉黑：菜单已隐藏，这里兜底，
        // 任何路径误调用都不许关掉意见反馈通道。
        guard !TanzhenOfficialAccount.isOfficial(userId) else {
            throw APIError.server("官方账号不能结束同频或拉黑")
        }
        let expectedToken = TokenStore.token
        let watermark = try await rawWithWatermark(
            "/api/users/\(userId)/block", method: "POST",
            captureWatermark: true
        ).watermark
        // 三条拉黑路径（聊天页/片刻详情/认识卡）统一口径：
        // 接口成功即持久化本机拉黑名单并清会话/草稿/快照/红点，
        // 不靠每个页面自觉——聊天页路径此前漏记名单，
        // 详情/认识卡路径此前不清会话行，重启后都会复活。
        await MainActor.run {
            Session.current?.recordBlockedUser(
                userId, expectedToken: expectedToken, watermark: watermark
            )
        }
    }

    func unblock(userId: Int) async throws {
        _ = try await raw("/api/users/\(userId)/block", method: "DELETE")
    }
}

/// `URLSession.data(for:)` 不暴露请求体上传进度；这个小型委托只负责一笔媒体上传。
private final class MessageMediaUploadTask: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (Double) -> Void
    private var continuation: CheckedContinuation<(Data, URLResponse), Error>?
    private var response: URLResponse?
    private var receivedData = Data()
    private var session: URLSession?

    init(onProgress: @escaping @Sendable (Double) -> Void) {
        self.onProgress = onProgress
    }

    func upload(request: URLRequest, body: Data) async throws -> (Data, URLResponse) {
        try await withCheckedThrowingContinuation { continuation in
            let session = prepare(continuation: continuation)
            session.uploadTask(with: request, from: body).resume()
        }
    }

    /// 视频等大文件从磁盘上传，不整段读进内存。
    func upload(request: URLRequest, fileURL: URL) async throws -> (Data, URLResponse) {
        try await withCheckedThrowingContinuation { continuation in
            let session = prepare(continuation: continuation)
            session.uploadTask(with: request, fromFile: fileURL).resume()
        }
    }

    private func prepare(
        continuation: CheckedContinuation<(Data, URLResponse), Error>
    ) -> URLSession {
        self.continuation = continuation
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
        self.session = session
        onProgress(0)
        return session
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        guard totalBytesExpectedToSend > 0 else { return }
        onProgress(min(1, Double(totalBytesSent) / Double(totalBytesExpectedToSend)))
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        self.response = response
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        receivedData.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let continuation = continuation
        self.continuation = nil
        defer {
            session.finishTasksAndInvalidate()
            self.session = nil
        }

        if let error {
            continuation?.resume(throwing: error)
        } else if let response {
            onProgress(1)
            continuation?.resume(returning: (receivedData, response))
        } else {
            continuation?.resume(throwing: URLError(.badServerResponse))
        }
    }
}
