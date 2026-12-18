import Foundation
import SwiftUI
import UIKit

/// 第一版设计稿：偏白暖奶油纸面 + 陶土橙；绿色只留给心情天气小图标一类极小点缀。
/// 色值对照 tanzhen-design-review/v1/src/index.css。
enum Theme {

    // MARK: - 颜色

    enum C {
        static let bg              = Color(hex: 0xFFFEFC) // --paper
        static let surface         = Color(hex: 0xFFFCF5)
        static let surfaceMuted    = Color(hex: 0xF5F1EB) // .field
        static let text            = Color(hex: 0x332F29)
        static let textSoft        = Color(hex: 0x665F56) // .trait p
        static let textMuted       = Color(hex: 0x847E74) // --color-muted
        static let textDecorative  = Color(hex: 0xA49B90) // chevron
        static let clay            = Color(hex: 0xBF603D)
        static let terra           = Color(hex: 0xC96945) // --terra，主按钮/填满按钮
        static let tint            = Color(hex: 0xFBE4D6) // --tint，浅橙底（今日已满等）
        static let accentDeep      = Color(hex: 0x934527) // .question-label
        static let secondaryText   = Color(hex: 0x984A2F) // .secondary 文字
        static let weatherSurface  = Color(hex: 0xF9F2E8) // .weather
        static let accent          = Color(hex: 0xBF603D) // --color-accent
        static let accentBtn       = terra
        static let accentSoft      = Color(hex: 0xF9EEE4) // .secondary
        static let accentMuted     = Color(hex: 0xF8DCCA) // 选中标签底
        static let accentDisabled  = Color(hex: 0xE9DED2) // .primary:disabled
        static let leaf            = Color(hex: 0x566943) // 仅极小点缀（标签/心情）
        static let leafSoft        = Color(hex: 0xE9EEDF)
        static let onAccent        = Color.white
        static let fieldSurface    = Color(hex: 0xF4F0EA) // .reply-bar label
        static let chatOutgoing    = accentBtn
        static let chatIncoming    = Color(hex: 0xF9F3E8) // .stationery
        static let toastBackground = text
        static let toastForeground = Color.white
        static let border          = Color(hex: 0xECE7DF) // --rule
        static let borderSoft      = Color(hex: 0xEBE6DD) // .tab-bar border
        static let success         = leaf
        static let danger          = Color(hex: 0xA24C45)
        static let shadow          = text.opacity(0.04)

        static let moodBlue        = Color(hex: 0x87B5D4)
        static let moodYellow      = Color(hex: 0xF0C67B)
        static let moodGreen       = Color(hex: 0xA8C5A0)
        static let moodMist        = Color(hex: 0xB5C8E8)
        static let moodPink        = Color(hex: 0xD4A5B5)
        static let moodCoral       = Color(hex: 0xF4A69E)
        static let moodLavender    = Color(hex: 0xC4A3D5)
        static let moodTeal        = Color(hex: 0x8FB8AD)
        static let avatarStart     = Color(hex: 0xF8E3D0)
        static let avatarEnd       = Color(hex: 0xEFE7CC)
    }

    // MARK: - 间距（4 的倍数，保持节奏一致）

    enum S {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 20
        static let xxl: CGFloat = 24
        static let huge: CGFloat = 40

        /// 屏幕左右安全边距
        static let screenH: CGFloat = 20
    }

    // MARK: - 圆角

    enum R {
        static let card: CGFloat = 20
        static let button: CGFloat = 16 // .field / .moment-media
        static let pill: CGFloat = 999
        static let sheet: CGFloat = 32 // .sheet
        static let media: CGFloat = 16
        static let stationery: CGFloat = 14
    }

    // MARK: - 字体

    enum F {
        // 中文界面沿用系统字体，拉丁界面使用与设计稿相同的标题、正文字体。
        static let usesLatinFonts = Bundle.main.preferredLocalizations.first == "en"

        static let brand      = serif(.title3, size: 20, weight: .semibold)
        static let title      = serif(.title2, size: 24, weight: .semibold)
        static let heading    = serif(.title3, size: 20, weight: .semibold)
        static let name       = sans(.subheadline, size: 16.5, weight: .semibold) // .byline b
        static let body       = sans(.body, size: 16) // .post-body p
        static let bodyLarge  = sans(.body, size: 16.5, weight: .medium) // .stationery
        static let caption    = sans(.caption, size: 13.5, weight: .medium) // .actions
        static let tiny       = sans(.caption2, size: 12.5, weight: .medium) // small
        static let button     = sans(.body, size: 16, weight: .semibold) // .primary
        static let question   = serif(.title3, size: 21, weight: .semibold) // .question-text

        private static func serif(_ style: Font.TextStyle, size: CGFloat, weight: Font.Weight) -> Font {
            // 中文回退系统宋体，semibold 显得粗重：大标题最多 medium，其余 regular；英文 Lora 不变。
            guard usesLatinFonts else {
                let zhWeight: Font.Weight = weight == .semibold || weight == .bold ? (size >= 24 ? .medium : .regular) : weight
                return .system(style, design: .serif, weight: zhWeight)
            }
            return .custom("Lora-Regular", size: size, relativeTo: style).weight(weight)
        }

        private static func sans(_ style: Font.TextStyle, size: CGFloat, weight: Font.Weight = .regular) -> Font {
            // 中文正文保持 regular 不加粗（按钮 semibold 保留可读性）；英文不变。
            guard usesLatinFonts else {
                let zhWeight: Font.Weight = (weight == .medium && size >= 16) ? .regular : weight
                return .system(style, weight: zhWeight)
            }
            return .custom("DMSans-9ptRegular", size: size, relativeTo: style).weight(weight)
        }
    }

    /// 正文行距：SwiftUI 的 lineSpacing 是"行间额外增加的量"，不是倍数
    static let bodyLineSpacing: CGFloat = 4 // 16pt 正文约 23.5 行高（.post-body p）
    static let disabledOpacity: CGFloat = 0.45

    static func moodColor(for value: String) -> Color {
        let palette = [
            C.moodBlue, C.moodYellow, C.moodGreen, C.moodMist,
            C.moodPink, C.moodCoral, C.moodLavender, C.moodTeal
        ]
        let seed = value.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return palette[seed % palette.count]
    }
}

/// 本机遇见页的当天暂停状态。个人角落和遇见使用同一份按账号保存的日期。
enum TodayEncounterPause {
    static let storageKey = "tanzhen.encounter.pauseDayByUser"

    static func isActive(for userID: Int?, in data: Data, now: Date = Date()) -> Bool {
        DailyDeviceValue.value(for: userID, in: data, now: now) != nil
    }

    static func setting(_ active: Bool, for userID: Int, in data: Data, now: Date = Date()) -> Data {
        DailyDeviceValue.setting(active ? "paused" : nil, for: userID, in: data, now: now)
    }
}

/// 同一设备上的记录按账号保存，并在本地日历换日时失效。
enum DailyDeviceValue {
    private struct Entry: Codable {
        let day: String
        let value: String
    }

    static func value(for userID: Int?, in data: Data, now: Date) -> String? {
        guard let userID, let entry = entries(in: data)[String(userID)], entry.day == dayKey(now) else {
            return nil
        }
        return entry.value
    }

    static func setting(_ value: String?, for userID: Int, in data: Data, now: Date) -> Data {
        let day = dayKey(now)
        var updated = entries(in: data).filter { $0.value.day == day }
        updated[String(userID)] = value.map { Entry(day: day, value: $0) }
        return (try? JSONEncoder().encode(updated)) ?? data
    }

    private static func entries(in data: Data) -> [String: Entry] {
        (try? JSONDecoder().decode([String: Entry].self, from: data)) ?? [:]
    }
    private static func dayKey(_ date: Date) -> String {
        let day = Calendar.current.dateComponents([.era, .year, .month, .day], from: date)
        return [day.era, day.year, day.month, day.day].compactMap { $0 }.map { String($0) }.joined(separator: "-")
    }
}

/// 每日一问横幅：慢客厅专属空间。优先显示官方账号当天的问题，
/// 点击进入提问历史列表（最新在上，再点某道题看回应）；
/// 无官方题时回退静态轮换题，不可点。
struct SlowQuestionBanner: View {
    var onAnswer: ((DailyQuestion) -> Void)? = nil
    @Environment(\.scenePhase) private var scenePhase
    @State private var today = Date()
    @State private var daily: DailyQuestion?
    @State private var bannerImage: UIImage?

    private static let questions = [
        "今天有什么小小的善意留在了你心里？",
        "今天，你在哪里找到了一点安静？",
        "今天有没有一个瞬间，让你觉得自己可以慢一点？",
        "最近有哪一件小事，让你觉得自己被懂了？",
        "此刻，你想给自己留一句什么话？"
    ]

    private var question: String {
        if let daily { return daily.question }
        let day = Calendar.current.ordinality(of: .day, in: .era, for: today) ?? 1
        return Self.questions[(day - 1) % Self.questions.count]
    }

    var body: some View {
        let paper = Color(hex: 0xFAE8CC) // .question 底

        VStack(alignment: .leading, spacing: 11) {
            Label(daily == nil ? "慢慢一问" : "慢客厅 · 每日一问", systemImage: "sunset")
                .font(Theme.F.caption.weight(.semibold))
                .foregroundStyle(Theme.C.accentDeep)
                .accessibilityAddTraits(.isHeader)
            Text(L10n.string(question))
                .font(Theme.F.question)
                .foregroundStyle(Color(hex: 0x443222))
                .lineSpacing(3)
                .frame(maxWidth: 290, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if let daily, onAnswer != nil {
                // 设计稿 .join 靠左下：按钮锚在横幅左下角（左/下各留
                // 横幅内边距 20），问题行数少时中间留白由 Spacer 吃掉，
                // 不再紧跟问题文字、下面空一大截。
                Spacer(minLength: 0)
                Button {
                    onAnswer?(daily)
                } label: {
                    HStack(spacing: 10) {
                        Text("Answer")
                        Image(systemName: "arrow.right")
                    }
                        .font(Theme.F.caption.weight(.semibold))
                        .foregroundStyle(Theme.C.accentDeep)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 26)
                        .background(Theme.C.surface.opacity(0.75))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("查看每日一问往期问题")
            }
        }
        // 内容区至少 154 高（横幅 194 - 上下内边距各 20），
        // Spacer 才能把 Answer 推到左下角。
        .frame(maxWidth: .infinity, minHeight: 154, alignment: .topLeading)
        .padding(Theme.S.xl)
        .frame(maxWidth: .infinity, minHeight: 194, alignment: .topLeading)
        .background {
            GeometryReader { proxy in
                Group {
                    if let bannerImage {
                        // 图题结合：运营图作底，裁切填满 + 柔和遮罩保文字可读。
                        Image(uiImage: bannerImage)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image("WatercolorSlowQuestion")
                            .resizable()
                            .scaledToFill()
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottom)
                .clipped()
                .overlay {
                    LinearGradient(
                        colors: [paper.opacity(0.78), paper.opacity(0.48), paper.opacity(0.14)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                }
                .accessibilityHidden(true)
            }
            .background(paper)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.R.card))
        .contentShape(Rectangle())
        .onTapGesture {
            if let daily { onAnswer?(daily) }
        }
        .task { await loadDaily() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            today = Date()
            Task { await loadDaily() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                today = Date()
                Task { await loadDaily() }
            }
        }
    }

    private func loadDaily() async {
        if let fetched = try? await API.shared.dailyQuestion() {
            daily = fetched
            await loadBannerImage(for: fetched)
        }
    }

    private func loadBannerImage(for daily: DailyQuestion) async {
        guard let imageID = daily.bannerImageID else {
            bannerImage = nil
            return
        }
        // 统一走图片缓存（内存+磁盘）：重进页面同步命中，不再重新下载闪烁。
        if let cached = PostImageRepository.cachedImage(postID: daily.id, imageID: imageID) {
            bannerImage = cached
            return
        }
        guard let image = try? await PostImageRepository.shared.image(
            postID: daily.id, imageID: imageID, guestVisible: daily.guestVisible
        ), !Task.isCancelled, self.daily?.id == daily.id else { return }
        bannerImage = image
    }
}

struct WatercolorEmptyState<Actions: View>: View {
    let artwork: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                Image(artwork)
                    .resizable()
                    .scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
            }
            .frame(height: 104)
            .accessibilityHidden(true)

            VStack(spacing: Theme.S.md) {
                VStack(spacing: Theme.S.xs) {
                    Text(title)
                        .font(Theme.F.heading)
                        .foregroundStyle(Theme.C.text)
                        .accessibilityAddTraits(.isHeader)
                    Text(detail)
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.textSoft)
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

                actions()
            }
            .padding(Theme.S.lg)
            .frame(maxWidth: .infinity)
        }
        .card(padding: 0)
    }
}

/// 设计稿标题右上的三片水滴叶（源 SVG viewBox 24，.title-sprig）：
/// M4 14Q1-1 7 1Q11 2 4 14M8 16Q14 0 19 5Q22 9 8 16M11 19Q25 13 23 19Q22 22 11 19
/// 三片自左下向右上扇形扩散。按路径实际包围盒（x 3…23.25、y 0.765…20.5）
/// 等比缩放居中填满给定 rect，尖端不被裁切。
private struct TitleSprigShape: Shape {
    func path(in rect: CGRect) -> Path {
        let source = CGRect(x: 3, y: 0.765, width: 20.25, height: 19.735)
        let scale = min(rect.width / source.width, rect.height / source.height)
        let origin = CGPoint(
            x: rect.midX - (source.minX + source.width / 2) * scale,
            y: rect.midY - (source.minY + source.height / 2) * scale
        )
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
        }

        var path = Path()
        // 左片
        path.move(to: point(4, 14))
        path.addQuadCurve(to: point(7, 1), control: point(1, -1))
        path.addQuadCurve(to: point(4, 14), control: point(11, 2))
        path.closeSubpath()
        // 中片
        path.move(to: point(8, 16))
        path.addQuadCurve(to: point(19, 5), control: point(14, 0))
        path.addQuadCurve(to: point(8, 16), control: point(22, 9))
        path.closeSubpath()
        // 右片
        path.move(to: point(11, 19))
        path.addQuadCurve(to: point(23, 19), control: point(25, 13))
        path.addQuadCurve(to: point(11, 19), control: point(22, 22))
        path.closeSubpath()
        return path
    }
}

/// 四主页统一标题：左对齐 32pt 衬线大标题 + 右上三片陶土橙水滴叶
/// （设计稿 Encounter/Companions/Slow letters/Me 同一元素）。
/// 水滴叶约标题字号一半（16pt），贴标题右上角、略微上移。
struct SlowPageTitle: View {
    let title: String
    var body: some View {
        HStack(alignment: .top, spacing: 5) {
            Text(L10n.string(title))
                .font(.system(size: 32, weight: .medium, design: .serif))
                .foregroundStyle(Theme.C.text)
                .accessibilityAddTraits(.isHeader)
            TitleSprigShape()
                .fill(Color(hex: 0xD78151))
                .frame(width: 16, height: 16)
                .padding(.top, 3)
                .accessibilityHidden(true)
        }
    }
}

/// 设计稿 .subnav：16.5pt 文字页签 + 陶土橙手绘感下划线，高 48、间距 24。
struct SlowSubnav: View {
    let titles: [String]
    @Binding var selection: Int

    var body: some View {
        HStack(spacing: 24) {
            ForEach(titles.indices, id: \.self) { index in
                Button {
                    selection = index
                } label: {
                    Text(L10n.string(titles[index]))
                        .font(Theme.F.name.weight(selection == index ? .semibold : .regular))
                        .foregroundStyle(selection == index ? Color(hex: 0x332B25) : Color(hex: 0x847E76))
                        .frame(minHeight: 48)
                        .overlay(alignment: .bottom) {
                            if selection == index {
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
                .accessibilityAddTraits(selection == index ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .frame(height: 48)
    }
}

/// 设计稿 .friends-banner / .mail-banner：143 高水彩大图 + 左侧衬线字。
/// 图缓慢漂移，像水彩在呼吸；开启「减弱动态效果」时静止。
struct WatercolorBanner: View {
    let artwork: String
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey?
    /// 后台横幅覆盖：有值时用后台图与文案，没有就用内置水彩与原文案。
    var remoteImage: UIImage? = nil
    var remoteTitle: String? = nil
    var remoteSubtitle: String? = nil
    var useRemoteText = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drifting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Group {
                if useRemoteText, let remoteTitle, !remoteTitle.isEmpty {
                    Text(verbatim: remoteTitle)
                } else {
                    Text(title)
                }
            }
            .font(.system(.title2, design: .serif, weight: Theme.F.usesLatinFonts ? .semibold : .medium))
            .foregroundStyle(Color(hex: 0x443222))
            .fixedSize(horizontal: false, vertical: true)
            if useRemoteText {
                if let remoteSubtitle, !remoteSubtitle.isEmpty {
                    Text(verbatim: remoteSubtitle)
                        .font(Theme.F.caption)
                        .foregroundStyle(Color(hex: 0x665F56))
                }
            } else if let subtitle {
                Text(subtitle)
                    .font(Theme.F.caption)
                    .foregroundStyle(Color(hex: 0x665F56))
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity, minHeight: 143, alignment: .topLeading)
        .background {
            GeometryReader { proxy in
                Group {
                    if let remoteImage {
                        Image(uiImage: remoteImage).resizable()
                    } else {
                        Image(artwork).resizable()
                    }
                }
                    .scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .scaleEffect(drifting && !reduceMotion ? 1.06 : 1.0)
                    .offset(x: drifting && !reduceMotion ? -6 : 0)
                    .clipped()
                    .overlay {
                        LinearGradient(
                            colors: [Color(hex: 0xFFF1DC).opacity(0.75), Color.clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    }
                    .accessibilityHidden(true)
            }
            .background(Color(hex: 0xFAE8CC))
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous))
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 7).repeatForever(autoreverses: true)) {
                drifting = true
            }
        }
    }
}

/// 后台可更换横幅：同频 / 慢信共用。打开时拉 /api/banners，
/// 有生效配置用后台图+文案，没有/拉不到/过期用内置水彩兜底。
/// 上次配置与图片缓存在本机，避免每次打开先闪一下旧图。
enum BannerPlacement: String {
    case companion
    case messages
}

@MainActor
final class BannerConfigStore: ObservableObject {
    static let shared = BannerConfigStore()

    @Published private(set) var banners: BannersResponse.Banners?
    @Published private(set) var images: [String: UIImage] = [:]
    private var lastSuccessAt: Date?
    private var lastFailureAt: Date?
    private var isLoading = false
    /// 到期/生效边界定时刷新：用户停在页面不动，横幅到 endsAt
    /// 也要自动恢复兜底图，不能等下次重绘。两页共用一个任务，
    /// 每次配置变化先取消旧的，不重复、不泄漏。
    private var boundaryTask: Task<Void, Never>?

    private var cacheKey: String { TanzhenEnvironment.localName("remoteBanners.v1") }
    private var imageDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TanzhenBanners", isDirectory: true)
    }

    private init() {
        if let data = TanzhenEnvironment.defaults.data(forKey: cacheKey),
           let cached = try? JSONDecoder().decode(BannersResponse.Banners.self, from: data) {
            banners = cached
            for banner in [cached.companion, cached.messages] {
                if let banner, banner.isActive(), let path = banner.imageUrl,
                   let image = cachedImage(for: path) {
                    images[path] = image
                }
            }
            scheduleBoundaryRefresh()
        }
    }

    func activeBanner(for placement: BannerPlacement) -> RemoteBanner? {
        let banner = placement == .companion ? banners?.companion : banners?.messages
        guard let banner, banner.isActive() else { return nil }
        return banner
    }

    func load(force: Bool = false) async {
        // 成功后 5 分钟内不重复拉；失败只短节流 30 秒防刷，
        // 下次进页面就能重试，不被一次失败锁五分钟。
        if !force {
            if let lastSuccessAt, Date().timeIntervalSince(lastSuccessAt) < 300 { return }
            if let lastFailureAt, Date().timeIntervalSince(lastFailureAt) < 30 { return }
        }
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        guard let fetched = try? await API.shared.banners() else {
            lastFailureAt = Date()
            return
        }
        lastSuccessAt = Date()
        lastFailureAt = nil
        banners = fetched
        scheduleBoundaryRefresh()
        if let data = try? JSONEncoder().encode(fetched) {
            TanzhenEnvironment.defaults.set(data, forKey: cacheKey)
        }
        for banner in [fetched.companion, fetched.messages] {
            guard let banner, let path = banner.imageUrl, images[path] == nil else { continue }
            if let cached = cachedImage(for: path) {
                images[path] = cached
            } else if let data = try? await API.shared.bannerImage(path: path),
                      let image = UIImage(data: data) {
                images[path] = image
                try? FileManager.default.createDirectory(at: imageDirectory, withIntermediateDirectories: true)
                try? data.write(to: imageDirectory.appendingPathComponent((path as NSString).lastPathComponent))
            }
        }
    }

    /// 在最近的生效/到期边界醒来：先触发重绘让过期横幅立刻
    /// 回到兜底图，再强制拉一次新配置（可能有下一档节日图）。
    private func scheduleBoundaryRefresh() {
        boundaryTask?.cancel()
        let now = Date()
        let boundaries = [banners?.companion, banners?.messages]
            .compactMap { $0 }
            .flatMap { [$0.startDate, $0.endDate] }
            .compactMap { $0 }
            .filter { $0 > now }
        guard let next = boundaries.min() else { return }
        let delay = next.timeIntervalSince(now) + 0.5
        boundaryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            // 同值赋值也会触发 @Published，页面随即按 isActive
            // 重算，过期横幅当场恢复兜底。
            banners = banners
            await load(force: true)
        }
    }

    private func cachedImage(for path: String) -> UIImage? {
        let file = imageDirectory.appendingPathComponent((path as NSString).lastPathComponent)
        guard let data = try? Data(contentsOf: file) else { return nil }
        return UIImage(data: data)
    }
}

struct ConfigurableWatercolorBanner: View {
    let placement: BannerPlacement
    let artwork: String
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey?
    @ObservedObject private var store = BannerConfigStore.shared

    var body: some View {
        let remote = store.activeBanner(for: placement)
        WatercolorBanner(
            artwork: artwork,
            title: title,
            subtitle: subtitle,
            remoteImage: remote?.imageUrl.flatMap { store.images[$0] },
            remoteTitle: remote?.title,
            remoteSubtitle: remote?.subtitle,
            useRemoteText: remote != nil
        )
        .task { await store.load() }
    }
}

/// 明确的横向分割线。Divider 在某些容器里会按竖向排布，
/// 帖子流里统一用它，避免出现竖线。
struct PostRule: View {
    var body: some View {
        Rectangle()
            .fill(Theme.C.border)
            .frame(height: 1)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
    }
}

// MARK: - 便捷构造

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red:   Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue:  Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}

// MARK: - 复用样式

/// 卡片：极淡描边 + 几乎看不见的阴影
struct CardStyle: ViewModifier {
    var padding: CGFloat = Theme.S.lg
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(Theme.C.surface)
            .clipShape(RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous)
                    .stroke(Theme.C.border, lineWidth: 1)
            )
            .shadow(color: Theme.C.shadow, radius: 6, y: 1)
    }
}

extension View {
    func card(padding: CGFloat = Theme.S.lg) -> some View {
        modifier(CardStyle(padding: padding))
    }

    @ViewBuilder
    func tabScrollMargins() -> some View {
        if #available(iOS 26, *) {
            contentMargins(.bottom, Theme.S.huge, for: .scrollContent)
                .scrollEdgeEffectStyle(.hard, for: .bottom)
                .scrollEdgeEffectStyle(.hard, for: .top)
        } else {
            contentMargins(.bottom, Theme.S.huge, for: .scrollContent)
        }
    }

    /// 页面底色统一铺满，包括底部导航栏下方，不再垫异色长条。
    func tabBackdrop() -> some View {
        background(Theme.C.bg, ignoresSafeAreaEdges: .all)
    }
}

/// 主按钮
struct PrimaryButtonStyle: ButtonStyle {
    var fullWidth: Bool = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.F.button)
            .foregroundStyle(isEnabled ? .white : Color(hex: 0x83766D))
            .padding(.vertical, 10)
            .padding(.horizontal, fullWidth ? 0 : 18)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 52)
            .background(isEnabled ? Theme.C.accentBtn : Theme.C.accentDisabled)
            .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

/// 次按钮（描边）
struct OutlineButtonStyle: ButtonStyle {
    var fullWidth: Bool = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.F.button)
            .foregroundStyle(isEnabled ? Theme.C.secondaryText : Theme.C.textDecorative)
            .padding(.vertical, 10)
            .padding(.horizontal, fullWidth ? 0 : 18)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 52)
            .background(Theme.C.accentSoft)
            .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// 片刻底部互动行（设计稿 .actions：13.5pt 纯文字行，无胶囊底）。
struct ReactionChipModifier: ViewModifier {
    var active = false
    var isDanger = false
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .font(Theme.F.caption)
            .foregroundStyle(isDanger ? Theme.C.danger : (active ? Theme.C.accent : Color(hex: 0x726A60)))
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.55)
    }
}

extension View {
    func reactionChip(active: Bool = false, isDanger: Bool = false) -> some View {
        modifier(ReactionChipModifier(active: active, isDanger: isDanger))
    }
}

extension View {
    /// 右上角按钮：规则圆（图标）/ 胶囊（文字），陶土橙填满、白字。
    func orangeToolbarButton(circle: Bool = false) -> some View {
        self.buttonStyle(.borderedProminent)
            .buttonBorderShape(circle ? .circle : .capsule)
            .tint(Theme.C.terra)
    }
}

/// 原生可选文字：长按跳出选择、拖动两端把手、中间蓝色高亮、菜单复制，
/// 与系统备忘录同一套手势。SwiftUI Text 的 textSelection 放在
/// NavigationLink/Button 里会被点击手势吞掉，所以正文统一走 UITextView。
struct SelectableText: UIViewRepresentable {
    let text: String
    var size: CGFloat = 16
    var weight: UIFont.Weight = .regular
    var serif = false
    var color: Color = Theme.C.text
    var lineSpacing: CGFloat = Theme.bodyLineSpacing
    var selectable = true
    /// 点按回调（如广场正文点按进详情）。长按仍走原生选中复制，
    /// 两者靠手势时长区分；已有选区时点按只取消选区，不触发回调。
    var onTap: (() -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onTap: (() -> Void)?

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended,
                  let view = gesture.view as? UITextView,
                  view.selectedRange.length == 0 else { return }
            onTap?()
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool { true }
    }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.dataDetectorTypes = []
        view.adjustsFontForContentSizeCategory = true
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let tap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap(_:))
        )
        // 不吞触摸：长按选中、拖把手仍由 UITextView 原生处理。
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.onTap = onTap
        view.isSelectable = selectable
        if view.text != text || view.attributedText == nil {
            view.attributedText = attributed
        }
        view.accessibilityLabel = text
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 320
        let fitted = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: ceil(fitted.height))
    }

    private var attributed: NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        return NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: UIColor(color),
            .paragraphStyle: paragraph
        ])
    }

    private var font: UIFont {
        let base: UIFont
        if serif {
            let descriptor = UIFont.systemFont(ofSize: size, weight: weight)
                .fontDescriptor.withDesign(.serif)
            base = descriptor.map { UIFont(descriptor: $0, size: size) }
                ?? UIFont.systemFont(ofSize: size, weight: weight)
        } else if Theme.F.usesLatinFonts,
                  let latin = UIFont(name: "DMSans-9ptRegular", size: size) {
            if weight == .regular {
                base = latin
            } else if let bold = latin.fontDescriptor.withSymbolicTraits(.traitBold) {
                base = UIFont(descriptor: bold, size: size)
            } else {
                base = latin
            }
        } else {
            base = UIFont.systemFont(ofSize: size, weight: weight)
        }
        return UIFontMetrics.default.scaledFont(for: base)
    }
}
