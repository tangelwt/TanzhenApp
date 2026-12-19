import Combine
import Foundation
import Network
import UIKit
import UserNotifications

/// token 登记决策：已开启、已登录、有 token，且尚未为当前账号
/// 登记过同一个 token 时才发登记请求。换账号后 lastRegistered
/// 被清掉，必须为新账号重新登记。
enum PushRegistrationDecision {
    static func shouldRegister(
        isEnabled: Bool,
        ownerID: Int?,
        hasAuthToken: Bool,
        token: String?,
        lastRegisteredToken: String?,
        lastRegisteredOwnerID: Int?
    ) -> Bool {
        guard isEnabled, let ownerID, ownerID > 0, hasAuthToken,
              let token, !token.isEmpty else { return false }
        return !(lastRegisteredToken == token && lastRegisteredOwnerID == ownerID)
    }
}

/// 推送注销补发决策：注销失败会持久化待补发，下次启动确认登录、
/// 回到前台、联网恢复或重新登录时再补。没有登录凭证时只能等；
/// 同一账号又重新开启推送时，重新登记就是最新意图，旧的待注销作废，
/// 不能补发把刚登记好的又注销掉；换了账号则仍要补发，
/// 尽量把这台设备从旧账号的登记里摘掉。
enum PushUnregisterRetryDecision {
    enum Action: Equatable {
        case none
        case wait
        case clear
        case send
    }

    static func action(
        pendingToken: String?,
        pendingOwnerID: Int?,
        currentOwnerID: Int?,
        hasAuthToken: Bool,
        isEnabled: Bool,
        currentDeviceToken: String?
    ) -> Action {
        guard let pendingToken, !pendingToken.isEmpty else { return .none }
        guard hasAuthToken else { return .wait }
        if isEnabled,
           let pendingOwnerID, pendingOwnerID > 0,
           pendingOwnerID == currentOwnerID,
           pendingToken == currentDeviceToken {
            return .clear
        }
        return .send
    }
}

/// 红点刷新代次守卫：全量刷新合并串行执行，本地先发生的
/// 接受/拒绝邀请、读完信息、拉黑、退出登录都会推进本地代次；
/// 旧刷新回来时只要本地代次变过，它的结果就作废并补跑一轮，
/// 绝不把已清掉的红点复活。
struct BadgeRefreshGate: Equatable {
    private(set) var localMutationGeneration = 0

    mutating func noteLocalMutation() {
        localMutationGeneration += 1
    }

    func mayWrite(capturedMutationGeneration: Int) -> Bool {
        capturedMutationGeneration == localMutationGeneration
    }
}

/// 温和推送：只在收到信息、收到同频邀请时提醒一次，不带正文。
/// 注册完成时先说明用途再申请权限；老用户在下次打开「信息」页时补问一次；
/// 拒绝后不再追问，设置页开关保留。角标 = 待处理邀请 + 未读信息，
/// 未读只记在本机，绝不向对方显示已读回执。
@MainActor
final class PushManager: NSObject, ObservableObject {
    static let shared = PushManager()

    @Published private(set) var isEnabled = false
    /// 用途说明弹窗是否待展示（RootView 挂载 alert）。持久化，
    /// 注册流程里置位、主界面出现后展示，不会丢。
    @Published var explanationPending = false

    private let askedKey = "tanzhen.push.asked"
    private let enabledKey = "tanzhen.push.enabled"
    private let explainedKey = "tanzhen.push.explained.v2"
    private let explanationPendingKey = "tanzhen.push.explanationPending.v2"
    private let badgeRequestedKey = "tanzhen.push.badgeRequested.v2"
    private let deviceTokenKey = "tanzhen.push.deviceToken"
    /// 注销失败的待补发记录（设备 token + 当时账号）：持久化，
    /// 杀 App/退出登录后还在，下次有登录凭证时补发，成功才清。
    private let pendingUnregisterTokenKey = "tanzhen.push.pendingUnregisterToken"
    private let pendingUnregisterOwnerKey = "tanzhen.push.pendingUnregisterOwnerID"
    private var defaults: UserDefaults { TanzhenEnvironment.defaults }
    private let pathMonitor = NWPathMonitor()
    private var wasPathSatisfied = false

    /// 注册时序：当前账号、代次与已登记记录。
    /// APNs 回调可能晚于登录/退出/换账号到达，必须按当前账号与代次
    /// 核对后再登记，绝不把 token 记到旧账号；注册/注销串行执行，
    /// 退出注销排在在途注册之后，不会被迟到的注册重新登记回来。
    private(set) var currentOwnerID: Int?
    private var registrationGeneration = 0
    private var lastRegisteredToken: String?
    private var lastRegisteredOwnerID: Int?
    private var operationChain: Task<Void, Never>?

    override init() {
        super.init()
        isEnabled = defaults.bool(forKey: enabledKey)
        explanationPending = defaults.bool(forKey: explanationPendingKey)
        // 联网恢复时补发失败过的注销（没有登录凭证时决策会让它继续等）。
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            Task { @MainActor [weak self] in
                guard let self else { return }
                let recovered = satisfied && !self.wasPathSatisfied
                self.wasPathSatisfied = satisfied
                if recovered { self.retryPendingUnregisterIfNeeded() }
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "tanzhen.push.path-monitor"))
    }

    // MARK: - 权限时机

    /// 注册完成时调用：先弹用途说明，用户同意才走系统申请。
    func explainAfterRegistration() {
        explainIfNeeded()
    }

    /// 老用户补问：从未走过新说明流程、系统也还没定夺时，
    /// 在下次打开「信息」页时说明一次；拒绝后不再追问。
    func explainForLegacyUserIfNeeded() {
        explainIfNeeded()
    }

    private func explainIfNeeded() {
        guard !defaults.bool(forKey: explainedKey), !explanationPending else { return }
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            guard settings.authorizationStatus == .notDetermined,
                  !defaults.bool(forKey: explainedKey) else { return }
            // 注册刚完成时登录 sheet 还在收起，稍等再弹说明，避免被吞。
            try? await Task.sleep(for: .milliseconds(800))
            guard !defaults.bool(forKey: explainedKey), !explanationPending else { return }
            explanationPending = true
            defaults.set(true, forKey: explanationPendingKey)
        }
    }

    /// 用户在说明弹窗点了「好，开启」：这时才申请系统权限（含角标）。
    func confirmExplanation() {
        defaults.set(true, forKey: explainedKey)
        explanationPending = false
        defaults.set(false, forKey: explanationPendingKey)
        Task {
            let granted = (try? await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            defaults.set(true, forKey: askedKey)
            defaults.set(true, forKey: badgeRequestedKey)
            applyEnabled(granted)
        }
    }

    /// 用户在说明弹窗点了「先不用」：记下已说明，永不再追问；
    /// 以后想开走设置页开关（那时系统权限还没被问过，仍可申请）。
    func declineExplanation() {
        guard !defaults.bool(forKey: explainedKey) else {
            explanationPending = false
            defaults.set(false, forKey: explanationPendingKey)
            return
        }
        defaults.set(true, forKey: explainedKey)
        explanationPending = false
        defaults.set(false, forKey: explanationPendingKey)
    }

    /// 设置页开关。
    func setEnabled(_ enabled: Bool) {
        defaults.set(true, forKey: explainedKey)
        explanationPending = false
        defaults.set(false, forKey: explanationPendingKey)
        guard enabled else {
            applyEnabled(false)
            return
        }
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            switch settings.authorizationStatus {
            case .notDetermined:
                let granted = (try? await UNUserNotificationCenter.current()
                    .requestAuthorization(options: [.alert, .sound, .badge])) ?? false
                defaults.set(true, forKey: askedKey)
                defaults.set(true, forKey: badgeRequestedKey)
                applyEnabled(granted)
            case .denied:
                // 系统层已拒绝：开关回落，不假装已开启；用户需去系统设置改。
                applyEnabled(false)
            default:
                applyEnabled(true)
            }
        }
    }

    private func applyEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: enabledKey)
        isEnabled = enabled
        if enabled {
            ensureRegistered()
            registerForRemoteNotifications()
        } else {
            registrationGeneration += 1
            lastRegisteredToken = nil
            lastRegisteredOwnerID = nil
            enqueueUnregister(ownerID: currentOwnerID)
        }
    }

    /// 已开启推送的老用户：旧流程申请时没有 .badge，补申请一次角标权限。
    /// 系统若已授权通常直接通过；真机需确认不会重复弹窗。
    func ensureBadgePermissionIfEnabled() {
        guard isEnabled, !defaults.bool(forKey: badgeRequestedKey) else { return }
        defaults.set(true, forKey: badgeRequestedKey)
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            if settings.authorizationStatus == .authorized
                || settings.authorizationStatus == .provisional {
                _ = try? await UNUserNotificationCenter.current()
                    .requestAuthorization(options: [.alert, .sound, .badge])
            }
            registerForRemoteNotifications()
        }
    }

    /// 登录态确认后调用（带账号）：换账号时代次递增、旧登记作废，
    /// 本机已有 token 直接登记到新账号，不等 APNs 回调；
    /// 同时向系统要一次最新 token，回调到达后按新账号核对登记。
    /// 回到前台也可重复调用：已登记一致时不重复发请求，
    /// 上次登记失败则在这里补上。
    func registerIfEnabled(ownerID: Int) {
        guard ownerID > 0 else { return }
        if currentOwnerID != ownerID {
            currentOwnerID = ownerID
            registrationGeneration += 1
            lastRegisteredToken = nil
            lastRegisteredOwnerID = nil
        }
        // 先补发失败过的注销，再登记当前账号：两者走同一串行队列，
        // 顺序不会反；同一账号重新开启时补发决策会直接作废旧记录。
        retryPendingUnregisterIfNeeded()
        guard isEnabled else { return }
        ensureRegistered()
        if lastRegisteredOwnerID != ownerID || defaults.string(forKey: deviceTokenKey) == nil {
            registerForRemoteNotifications()
        }
    }

    func registerForRemoteNotifications() {
        UIApplication.shared.registerForRemoteNotifications()
    }

    func didRegister(deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        defaults.set(token, forKey: deviceTokenKey)
        // 未登录/已退出时只存 token 不登记；登录确认后 registerIfEnabled
        // 会把已存 token 登记到当时账号，不会记到旧账号头上。
        retryPendingUnregisterIfNeeded()
        ensureRegistered()
    }

    /// 把已存 token 登记到当前账号（串行、核代次、成功才记已登记）。
    private func ensureRegistered() {
        guard isEnabled,
              let ownerID = currentOwnerID,
              let token = defaults.string(forKey: deviceTokenKey), !token.isEmpty,
              PushRegistrationDecision.shouldRegister(
                  isEnabled: isEnabled,
                  ownerID: ownerID,
                  hasAuthToken: TokenStore.token != nil,
                  token: token,
                  lastRegisteredToken: lastRegisteredToken,
                  lastRegisteredOwnerID: lastRegisteredOwnerID
              ) else { return }
        let generation = registrationGeneration
        #if DEBUG
        let environment = "sandbox"
        #else
        let environment = "production"
        #endif
        enqueue { [weak self] in
            guard let self,
                  self.registrationGeneration == generation,
                  self.currentOwnerID == ownerID,
                  self.isEnabled,
                  TokenStore.token != nil else { return }
            do {
                try await API.shared.registerPushToken(token, environment: environment)
                guard self.registrationGeneration == generation,
                      self.currentOwnerID == ownerID else { return }
                self.lastRegisteredToken = token
                self.lastRegisteredOwnerID = ownerID
                // 同一账号同 token 已重新登记成功：旧的待注销作废，
                // 不能之后补发把刚登记好的注销掉。
                if self.defaults.string(forKey: self.pendingUnregisterTokenKey) == token,
                   self.defaults.integer(forKey: self.pendingUnregisterOwnerKey) == ownerID {
                    self.clearPendingUnregister()
                }
            } catch {
                // 登记失败不记已登记：下次回前台/登录确认时补登记。
            }
        }
    }

    /// 只注销这台设备的登记，不影响同一账号的其他设备。
    /// 串行排在在途注册之后执行，迟到的注册不会把注销掉的登记写回。
    /// 失败不吞掉：持久化待补发，下次启动确认登录/回前台/联网/
    /// 重新登录时补发，成功（或服务器说登记已不存在）才清记录。
    @discardableResult
    private func enqueueUnregister(ownerID: Int?) -> Task<Void, Never> {
        let token = defaults.string(forKey: deviceTokenKey)
        return enqueue { [weak self] in
            guard let self, let token, !token.isEmpty else { return }
            do {
                try await API.shared.unregisterPushToken(token: token)
                if self.defaults.string(forKey: self.pendingUnregisterTokenKey) == token {
                    self.clearPendingUnregister()
                }
            } catch APIError.notFound(_) {
                // 登记已经不在服务器上了，目的已达到，不再补发。
                if self.defaults.string(forKey: self.pendingUnregisterTokenKey) == token {
                    self.clearPendingUnregister()
                }
            } catch {
                self.persistPendingUnregister(token: token, ownerID: ownerID)
            }
        }
    }

    /// 补发失败过的注销。触发点：登录确认/回前台
    /// （registerIfEnabled）、APNs token 到达、联网恢复。
    /// 与登记走同一串行队列，先补注销再登记，顺序不反。
    func retryPendingUnregisterIfNeeded() {
        let pendingToken = defaults.string(forKey: pendingUnregisterTokenKey)
        let pendingOwnerRaw = defaults.integer(forKey: pendingUnregisterOwnerKey)
        let action = PushUnregisterRetryDecision.action(
            pendingToken: pendingToken,
            pendingOwnerID: pendingOwnerRaw > 0 ? pendingOwnerRaw : nil,
            currentOwnerID: currentOwnerID,
            hasAuthToken: TokenStore.token != nil,
            isEnabled: isEnabled,
            currentDeviceToken: defaults.string(forKey: deviceTokenKey)
        )
        switch action {
        case .none, .wait:
            return
        case .clear:
            clearPendingUnregister()
        case .send:
            guard let pendingToken else { return }
            let pendingOwnerID = pendingOwnerRaw > 0 ? pendingOwnerRaw : nil
            enqueue { [weak self] in
                guard let self else { return }
                // 排队期间可能已重新登记/已补发成功，执行前再核对一次：
                // 记录已清就不再发；同账号已重新开启登记就作废旧记录。
                guard self.defaults.string(forKey: self.pendingUnregisterTokenKey) == pendingToken
                else { return }
                if self.isEnabled,
                   let pendingOwnerID,
                   pendingOwnerID == self.currentOwnerID,
                   pendingToken == self.defaults.string(forKey: self.deviceTokenKey) {
                    self.clearPendingUnregister()
                    return
                }
                guard TokenStore.token != nil else { return }
                do {
                    try await API.shared.unregisterPushToken(token: pendingToken)
                    if self.defaults.string(forKey: self.pendingUnregisterTokenKey) == pendingToken {
                        self.clearPendingUnregister()
                    }
                } catch APIError.notFound(_) {
                    if self.defaults.string(forKey: self.pendingUnregisterTokenKey) == pendingToken {
                        self.clearPendingUnregister()
                    }
                } catch {
                    // 继续保留待补发记录，下个触发点再试。
                }
            }
        }
    }

    private func persistPendingUnregister(token: String, ownerID: Int?) {
        defaults.set(token, forKey: pendingUnregisterTokenKey)
        defaults.set(ownerID ?? 0, forKey: pendingUnregisterOwnerKey)
    }

    private func clearPendingUnregister() {
        defaults.removeObject(forKey: pendingUnregisterTokenKey)
        defaults.removeObject(forKey: pendingUnregisterOwnerKey)
    }

    /// 退出登录/注销账号前调用（登录凭证还在、账号还在时
    /// 注销本机登记），并清角标与待处理通知路由。
    /// 先递增代次并清当前账号，在途/迟到的注册回调全部作废。
    /// 已注销过（currentOwnerID 已清）时不重复发：注销账号流程
    /// 先调这里、删账号后再走退出登录，第二次不能拿已失效的
    /// 凭证再注销一遍、把待补发记录的账号冲掉。
    func handleSignOut() async {
        registrationGeneration += 1
        let ownerID = currentOwnerID
        currentOwnerID = nil
        lastRegisteredToken = nil
        lastRegisteredOwnerID = nil
        PushRouter.shared.clear()
        if ownerID != nil {
            await enqueueUnregister(ownerID: ownerID).value
        }
        AppBadgeCenter.shared.clearForSignOut()
    }

    /// 注册/注销串行队列：后排的操作等先排的完成再执行。
    @discardableResult
    private func enqueue(_ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = operationChain
        let task = Task { @MainActor in
            await previous?.value
            await operation()
        }
        operationChain = task
        return task
    }
}

// MARK: - 推送路由

enum PushRoute: Equatable {
    case invitations
    case messages
    case conversation(peerID: Int)
}

/// 待处理通知路由必须绑账号：通知是发给当时那个账号的，
/// 退出登录清掉；跳转前校验当前账号与通知目标账号一致，
/// 不一致（换了账号登录）直接丢弃，绝不串到新账号。
/// 目标账号优先取推送里带的收件人 id；推送没带时绑点通知
/// 那一刻的登录凭证——换账号必然换凭证，校验同样成立；
/// 点通知时已退出登录（无凭证）的路由直接丢弃。
struct PendingPushRoute: Equatable {
    let route: PushRoute
    let targetOwnerID: Int?
    let expectedToken: String?

    func matches(currentOwnerID: Int?, currentToken: String?) -> Bool {
        guard let currentOwnerID, currentOwnerID > 0,
              let currentToken, !currentToken.isEmpty else { return false }
        if let targetOwnerID, targetOwnerID > 0, targetOwnerID != currentOwnerID {
            return false
        }
        if let expectedToken, expectedToken != currentToken {
            return false
        }
        // 目标账号与凭证都无从核对的路由不跳：宁可停在原页。
        return targetOwnerID != nil || expectedToken != nil
    }
}

/// 点系统通知后的去向：解析 userInfo 的 type / fromUserId，
/// RootView 消费后切页签；信息类尽量直达对应会话，拿不到 id 就进「信息」页。
@MainActor
final class PushRouter: ObservableObject {
    static let shared = PushRouter()

    @Published private(set) var pendingRoute: PendingPushRoute?

    func handle(userInfo: [AnyHashable: Any]) {
        // 已退出登录还点旧通知：路由无主，直接丢弃，
        // 不能等下个账号登录后串过去。
        guard let token = TokenStore.token, !token.isEmpty else {
            pendingRoute = nil
            return
        }
        let type = userInfo["type"] as? String
        let fromUserID = Self.intValue(userInfo, keys: ["fromUserId", "from_user_id"])
        let targetOwnerID = Self.intValue(
            userInfo,
            keys: ["toUserId", "to_user_id", "recipientId", "recipient_id", "ownerId", "owner_id"]
        )
        if let route = Self.route(type: type, fromUserID: fromUserID) {
            pendingRoute = PendingPushRoute(
                route: route,
                targetOwnerID: targetOwnerID,
                expectedToken: token
            )
        }
    }

    /// 跳转前消费：当前账号与通知目标不一致就丢弃并清掉。
    func consume(currentOwnerID: Int?) -> PushRoute? {
        defer { pendingRoute = nil }
        guard let pendingRoute,
              pendingRoute.matches(
                  currentOwnerID: currentOwnerID,
                  currentToken: TokenStore.token
              ) else { return nil }
        return pendingRoute.route
    }

    func clear() {
        pendingRoute = nil
    }

    private static func intValue(_ userInfo: [AnyHashable: Any], keys: [String]) -> Int? {
        for key in keys {
            if let value = (userInfo[key] as? NSNumber)?.intValue, value > 0 {
                return value
            }
            if let value = (userInfo[key] as? String).flatMap(Int.init), value > 0 {
                return value
            }
        }
        return nil
    }

    nonisolated static func route(type: String?, fromUserID: Int?) -> PushRoute? {
        switch type {
        case "companion_invite":
            return .invitations
        case "slow_letter", "message", "chat_message":
            if let fromUserID, fromUserID > 0 {
                return .conversation(peerID: fromUserID)
            }
            return .messages
        default:
            return nil
        }
    }
}

// MARK: - 未读与角标

/// 本机已读水位：某会话里读到哪一条（时间 + id）。只存本机，
/// 不上报、不回执，对方永远看不到。
struct UnreadWatermark: Equatable {
    let createdAt: Double
    let messageID: String
}

enum UnreadCounter {
    /// 未读 = 对方发的、非轻轻说明、非灰烬占位、晚于升级基线与已读水位的消息。
    /// 密封的阅后即焚信算未读（还没打开）；焚毁占位不算。
    static func unreadCount(
        messages: [ChatMessage],
        ownerID: Int,
        watermark: UnreadWatermark?,
        baseline: Double
    ) -> Int {
        messages.filter { message in
            guard message.senderId != ownerID,
                  !message.isBurnPlaceholder,
                  !GentleStatusMessage.isStatusMessage(message.content),
                  message.createdAt > baseline else { return false }
            guard let watermark else { return true }
            return message.createdAt > watermark.createdAt
                || (message.createdAt == watermark.createdAt && message.id > watermark.messageID)
        }.count
    }

    static func latestIncoming(messages: [ChatMessage], ownerID: Int) -> UnreadWatermark? {
        messages
            .filter {
                $0.senderId != ownerID
                    && !$0.isBurnPlaceholder
                    && !GentleStatusMessage.isStatusMessage($0.content)
            }
            .max {
                $0.createdAt < $1.createdAt
                    || ($0.createdAt == $1.createdAt && $0.id < $1.id)
            }
            .map { UnreadWatermark(createdAt: $0.createdAt, messageID: $0.id) }
    }

    static func badgeTotal(pendingInvites: Int, unreadByPeer: [Int: Int]) -> Int {
        max(0, pendingInvites)
            + unreadByPeer.values.reduce(0) { $0 + max(0, $1) }
    }
}

/// 页签红点与图标角标的唯一数据源：
/// 待处理邀请数（服务器为准，接受/拒绝后才清零，看过不清零）
/// + 本机未读信息数（进会话读完清零）。
@MainActor
final class AppBadgeCenter: ObservableObject {
    static let shared = AppBadgeCenter()

    @Published private(set) var pendingInviteCount = 0
    @Published private(set) var unreadByPeer: [Int: Int] = [:]
    /// 每次从服务器全量刷新完成递增：同频/信息列表监听它同步重拉，
    /// 红点与列表同源，不再红点变了列表还是旧的。
    @Published private(set) var refreshGeneration = 0
    private(set) var ownerID: Int?
    private var blockedIDs: Set<Int> = []
    /// 刷新合并：同一时刻只跑一轮全量刷新，期间的新请求
    /// （回前台/切页签/45 秒轮询/前台推送）合并成尾随一轮，
    /// 不并发、不排队堆积；旧结果靠代次守卫作废（见 gate）。
    private var refreshTask: Task<Void, Never>?
    private var refreshAgainRequested = false
    private var gate = BadgeRefreshGate()
    private var unreadSequence = 0

    private var defaults: UserDefaults { TanzhenEnvironment.defaults }

    var totalUnread: Int { unreadByPeer.values.reduce(0, +) }
    var badgeTotal: Int {
        UnreadCounter.badgeTotal(pendingInvites: pendingInviteCount, unreadByPeer: unreadByPeer)
    }

    /// 登录后激活：首次激活记升级基线，基线之前的历史不算未读，
    /// 避免老用户一升级满屏红点；之后的新消息正常计数。
    func activate(ownerID: Int, blockedIDs: Set<Int>) async {
        guard ownerID > 0 else { return }
        if self.ownerID != ownerID {
            self.ownerID = ownerID
            pendingInviteCount = 0
            unreadByPeer = [:]
            gate.noteLocalMutation()
        }
        if defaults.object(forKey: baselineKey(ownerID)) == nil {
            defaults.set(Date().timeIntervalSince1970 * 1_000, forKey: baselineKey(ownerID))
        }
        await refresh(blockedIDs: blockedIDs)
    }

    /// 拉邀请数 + 从服务器收取新信息 + 重算本机未读，并同步图标角标。
    /// 前台收到推送/回到前台都走这里：必须先把服务器中转的新信息
    /// 落到本机再数未读，只数本机旧存量的话新信息红点不会出现。
    /// 邀请/收取失败时保留旧数，不把红点误清。
    /// 并发调用合并：已有一轮在跑时只记「再跑一轮」并等它跑完，
    /// 后来者等到的结果一定不早于自己的调用时刻。
    func refresh(blockedIDs: Set<Int>? = nil) async {
        if let blockedIDs { self.blockedIDs = blockedIDs }
        if let refreshTask {
            refreshAgainRequested = true
            await refreshTask.value
            return
        }
        let task = Task { @MainActor in
            await self.performRefreshLoop()
        }
        refreshTask = task
        await task.value
    }

    private func performRefreshLoop() async {
        repeat {
            refreshAgainRequested = false
            await performRefresh()
        } while refreshAgainRequested
        refreshTask = nil
    }

    private func performRefresh() async {
        guard let ownerID else { return }
        let capturedMutation = gate.localMutationGeneration
        if let list = try? await API.shared.companions() {
            guard self.ownerID == ownerID else {
                // 刷新期间换了账号：旧结果丢弃，为新账号补跑一轮。
                refreshAgainRequested = true
                return
            }
            if gate.mayWrite(capturedMutationGeneration: capturedMutation) {
                pendingInviteCount = list.incoming.filter {
                    !self.blockedIDs.contains($0.profile.id)
                }.count
                applyBadge()
            } else {
                // 刷新期间本地已接受/拒绝邀请（红点已清）或拉黑了人：
                // 这份旧列表不能把红点复活，补跑一轮拿最新数。
                refreshAgainRequested = true
            }
        }
        guard self.ownerID == ownerID else {
            refreshAgainRequested = true
            return
        }
        try? await ChatInbox.shared.sync(ownerID: ownerID)
        guard self.ownerID == ownerID else {
            refreshAgainRequested = true
            return
        }
        await refreshUnread()
        guard self.ownerID == ownerID else {
            refreshAgainRequested = true
            return
        }
        refreshGeneration += 1
    }

    func refreshUnread() async {
        guard let ownerID else { return }
        unreadSequence += 1
        let sequence = unreadSequence
        // 读本机消息期间本地状态变了（读完清零/拉黑/换账号）就重读：
        // 旧快照算出的未读不能覆盖刚清掉的红点。
        while true {
            let capturedMutation = gate.localMutationGeneration
            let byPeer = (try? await ChatLocalStore.shared.messagesByPeer(ownerID: ownerID)) ?? [:]
            guard self.ownerID == ownerID, sequence == unreadSequence else { return }
            guard gate.mayWrite(capturedMutationGeneration: capturedMutation) else { continue }
            let baseline = defaults.double(forKey: baselineKey(ownerID))
            let watermarks = loadWatermarks(ownerID: ownerID)
            var counts: [Int: Int] = [:]
            for (peerID, messages) in byPeer {
                // 拉黑的人不计未读：与信息列表隐藏口径一致，
                // 免得红点亮着却找不到是哪条。
                if blockedIDs.contains(peerID) { continue }
                let count = UnreadCounter.unreadCount(
                    messages: messages,
                    ownerID: ownerID,
                    watermark: watermarks[peerID],
                    baseline: baseline
                )
                if count > 0 { counts[peerID] = count }
            }
            unreadByPeer = counts
            applyBadge()
            return
        }
    }

    /// 同频页已拿到最新邀请列表时直接同步（接受/拒绝后立即清零对应红点）。
    /// 这是本地最新事实：推进代次，在途旧刷新回来时不得覆盖它。
    func updateInviteCount(_ count: Int) {
        gate.noteLocalMutation()
        pendingInviteCount = max(0, count)
        applyBadge()
    }

    /// 拉黑名单变化时同步口径：被拉黑者的未读立即摘掉，
    /// 在途旧刷新作废并补跑（邀请数也要按新名单重算）。
    func applyBlockedIDs(_ blockedIDs: Set<Int>, ownerID: Int) {
        guard self.ownerID == ownerID else { return }
        self.blockedIDs = blockedIDs
        gate.noteLocalMutation()
        unreadByPeer = unreadByPeer.filter { !blockedIDs.contains($0.key) }
        applyBadge()
        Task { await refresh(blockedIDs: blockedIDs) }
    }

    /// 进会话且看到最新消息后调用：水位推进到最新一条对方消息。
    /// 推进代次：在途旧未读刷新回来时不得把清掉的红点复活。
    func markRead(peerID: Int, messages: [ChatMessage]) {
        guard let ownerID,
              let latest = UnreadCounter.latestIncoming(messages: messages, ownerID: ownerID)
        else { return }
        gate.noteLocalMutation()
        var watermarks = loadWatermarks(ownerID: ownerID)
        if let existing = watermarks[peerID],
           existing.createdAt > latest.createdAt
            || (existing.createdAt == latest.createdAt && existing.messageID >= latest.messageID) {
            // 水位只进不退。
        } else {
            watermarks[peerID] = latest
            saveWatermarks(watermarks, ownerID: ownerID)
        }
        if unreadByPeer[peerID] != nil {
            unreadByPeer[peerID] = nil
            applyBadge()
        }
    }

    /// 会话被清除（主动结束同频/拉黑）：摘掉该对方未读与水位，
    /// 红点立即消失，在途旧刷新不得复活。
    func forgetPeer(_ peerID: Int, ownerID: Int) {
        guard self.ownerID == ownerID else { return }
        gate.noteLocalMutation()
        var watermarks = loadWatermarks(ownerID: ownerID)
        if watermarks.removeValue(forKey: peerID) != nil {
            saveWatermarks(watermarks, ownerID: ownerID)
        }
        if unreadByPeer.removeValue(forKey: peerID) != nil {
            applyBadge()
        }
    }

    func clearForSignOut() {
        ownerID = nil
        blockedIDs = []
        pendingInviteCount = 0
        unreadByPeer = [:]
        gate.noteLocalMutation()
        unreadSequence += 1
        applyBadge()
    }

    private func applyBadge() {
        let total = badgeTotal
        Task {
            try? await UNUserNotificationCenter.current().setBadgeCount(total)
        }
    }

    private func baselineKey(_ ownerID: Int) -> String {
        "tanzhen.unread.baseline.\(ownerID)"
    }

    private func watermarksKey(_ ownerID: Int) -> String {
        "tanzhen.unread.watermarks.\(ownerID)"
    }

    private func loadWatermarks(ownerID: Int) -> [Int: UnreadWatermark] {
        guard let raw = defaults.dictionary(forKey: watermarksKey(ownerID)) as? [String: String]
        else { return [:] }
        var result: [Int: UnreadWatermark] = [:]
        for (peer, value) in raw {
            guard let peerID = Int(peer),
                  let separator = value.firstIndex(of: "|"),
                  let createdAt = Double(value[..<separator]) else { continue }
            result[peerID] = UnreadWatermark(
                createdAt: createdAt,
                messageID: String(value[value.index(after: separator)...])
            )
        }
        return result
    }

    private func saveWatermarks(_ watermarks: [Int: UnreadWatermark], ownerID: Int) {
        let raw = Dictionary(uniqueKeysWithValues: watermarks.map {
            (String($0.key), "\($0.value.createdAt)|\($0.value.messageID)")
        })
        defaults.set(raw, forKey: watermarksKey(ownerID))
    }
}

final class TanzhenAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        Task { @MainActor in PushManager.shared.didRegister(deviceToken: deviceToken) }
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        // 静默失败：推送是锦上添花，绝不打扰用户。
    }

    /// App 在前台时不弹窗：靠页签红点提示，不重复打扰；
    /// 但要刷新红点计数，后台/关闭时才由系统通知弹窗（唯一弹窗）。
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        Task { @MainActor in
            await AppBadgeCenter.shared.refresh()
        }
        return []
    }

    /// 后台被静默推送唤醒时也收取新信息并刷新红点（不弹窗）。
    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        Task { @MainActor in
            await AppBadgeCenter.shared.refresh()
            completionHandler(.newData)
        }
    }

    /// 点系统通知：解析去向，RootView 切页签/进会话。
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        Task { @MainActor in
            PushRouter.shared.handle(userInfo: userInfo)
            await AppBadgeCenter.shared.refresh()
        }
        completionHandler()
    }
}
