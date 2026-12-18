import PhotosUI
import SwiftUI
import UIKit
import ImageIO
import UniformTypeIdentifiers

private enum AvatarImageImportError: LocalizedError {
    case unreadable

    var errorDescription: String? {
        L10n.string("这张图片暂时无法读取，请重新选择")
    }
}

/// 直接在 PhotosPicker 交付的临时文件生命周期内完成缩图，
/// 避免先把 iCloud、48MP 或 RAW 原图整包读入内存。
private struct AvatarUploadImage: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            let fileURL = received.file
            return try await Task.detached(priority: .userInitiated) {
                try autoreleasepool {
                    guard let data = AvatarImagePreparer.jpeg(from: fileURL) else {
                        throw AvatarImageImportError.unreadable
                    }
                    return AvatarUploadImage(data: data)
                }
            }.value
        }
        DataRepresentation(importedContentType: .image) { data in
            try await Task.detached(priority: .userInitiated) {
                try autoreleasepool {
                    guard let jpeg = AvatarImagePreparer.jpeg(from: data) else {
                        throw AvatarImageImportError.unreadable
                    }
                    return AvatarUploadImage(data: jpeg)
                }
            }.value
        }
    }
}

enum AvatarImagePreparer {
    private static let targetSize = CGSize(width: 720, height: 720)

    static func jpeg(from fileURL: URL) -> Data? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        if let source = CGImageSourceCreateWithURL(fileURL as CFURL, options),
           let jpeg = jpeg(from: source) {
            return jpeg
        }
        guard let image = UIImage(contentsOfFile: fileURL.path) else { return nil }
        return jpeg(from: image)
    }

    static func jpeg(from data: Data) -> Data? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        if let source = CGImageSourceCreateWithData(data as CFData, options),
           let jpeg = jpeg(from: source) {
            return jpeg
        }
        guard let image = UIImage(data: data) else { return nil }
        return jpeg(from: image)
    }

    private static func jpeg(from source: CGImageSource) -> Data? {
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }
        let primaryIndex = CGImageSourceGetPrimaryImageIndex(source)
        guard primaryIndex >= 0, primaryIndex < count,
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, primaryIndex, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1440,
                kCGImageSourceShouldCacheImmediately: true,
              ] as CFDictionary) else { return nil }
        return jpeg(from: UIImage(cgImage: thumbnail))
    }

    private static func jpeg(from image: UIImage) -> Data? {
        let sourceSize = image.size
        guard sourceSize.width > 0, sourceSize.height > 0 else { return nil }

        let scale = max(targetSize.width / sourceSize.width, targetSize.height / sourceSize.height)
        let drawSize = CGSize(width: sourceSize.width * scale, height: sourceSize.height * scale)
        let drawRect = CGRect(
            x: (targetSize.width - drawSize.width) / 2,
            y: (targetSize.height - drawSize.height) / 2,
            width: drawSize.width,
            height: drawSize.height
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let cropped = renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: targetSize))
            image.draw(in: drawRect)
        }
        return cropped.jpegData(compressionQuality: 0.82)
    }
}

struct ProfileView: View {
    @EnvironmentObject var session: Session
    @Binding var showingRecognitionCard: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(TodayEncounterPause.storageKey) private var encounterPauseDays = Data()
    @AppStorage("tanzhen.moodWeatherByUser") private var moodWeatherDays = Data()
    @State private var today = Date()
    @State private var showQR = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    cornerTitleBar
                    if let me = session.me {
                        headerCard(me)
                        moodWeatherCard(userID: me.id)
                        encounterPauseCard(userID: me.id)
                        cornerLinks
                    } else {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.top, Theme.S.xxl)
                    }

                    if let error {
                        Text(L10n.string(error))
                            .font(Theme.F.caption)
                            .foregroundStyle(Theme.C.danger)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .card(padding: Theme.S.md)
                    }

                    brandFooter
                }
                .padding(.horizontal, Theme.S.screenH)
                .padding(.top, 4)
                .background {
                    CornerScrollBounce()
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                }
            }
            .tabScrollMargins()
            .tabBackdrop()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $showingRecognitionCard) {
                MyRecognitionCardView()
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in today = Date() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { today = Date() }
            }
            .sheet(isPresented: $showQR) {
                if let me = session.me { MyCodeView(me: me) }
            }
        }
    }

    // 设计稿红圈：左对齐 32pt 衬线标题 + 橙色小叶 sprig，右上角两条杠进设置。
    private var cornerTitleBar: some View {
        HStack(alignment: .center) {
            SlowPageTitle(title: "我的角落")
            Spacer(minLength: Theme.S.sm)
            NavigationLink {
                CornerSettingsView(
                    encounterPauseDays: $encounterPauseDays,
                    moodWeatherDays: $moodWeatherDays
                )
            } label: {
                // 样子不变（无底色方框图标），只放大图标与慢信/同频
                // 右上角圆钮的视觉大小协调；点按区仍是 44。
                Image(systemName: "slider.horizontal.2.square")
                    .font(.system(size: 28, weight: .regular))
                    .foregroundStyle(Theme.C.text)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("设置")
        }
        .frame(minHeight: 59)
        .padding(.bottom, 6)
    }

    // MARK: - 卡片

    private func headerCard(_ me: Me) -> some View {
        // 设计稿 Personal：75pt 头像 + 衬线 24 名字 + 探真 ID，整行可点进个人主页。
        NavigationLink {
            PersonalProfileView()
        } label: {
            HStack(spacing: Theme.S.lg) {
                ProfileAvatar(userID: me.id, avatarID: me.avatarId, size: 75)
                VStack(alignment: .leading, spacing: Theme.S.xs) {
                    Text(me.displayName)
                        .font(Theme.F.title)
                        .foregroundStyle(Theme.C.text)
                        .lineLimit(1)
                    Text(L10n.format("探真 ID %@", me.publicId))
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.textMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: Theme.S.sm)
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.C.textDecorative)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
            .padding(.bottom, 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(L10n.string("个人主页与头像"))
    }

    private func moodWeatherCard(userID: Int) -> some View {
        let selected = DailyDeviceValue.value(for: userID, in: moodWeatherDays, now: today)

        // 设计稿 .weather：#f9f2e8、圆角 21、内边距 18/14/14、居中衬线 19 提问。
        return VStack(spacing: 0) {
            Text("如果今天的心情是一种天气，会是什么？")
                .font(.system(.title3, design: .serif, weight: Theme.F.usesLatinFonts ? .semibold : .regular))
                .foregroundStyle(Theme.C.text)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104))], spacing: Theme.S.sm) {
                        weatherChoices(userID: userID, selected: selected)
                    }
                } else {
                    HStack(spacing: Theme.S.xs) {
                        weatherChoices(userID: userID, selected: selected)
                    }
                }
            }
            .padding(.top, Theme.S.lg)
            Text("心情只留在这台设备上。")
                .font(Theme.F.tiny)
                .foregroundStyle(Theme.C.textMuted)
                .padding(.top, Theme.S.sm)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 18)
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
        .background(Theme.C.weatherSurface, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
    }

    private func weatherChoices(userID: Int, selected: String?) -> some View {
        ForEach(CornerWeather.allCases) { weather in
            let active = selected == weather.rawValue
            Button {
                let now = Date()
                let current = DailyDeviceValue.value(for: userID, in: moodWeatherDays, now: now)
                moodWeatherDays = DailyDeviceValue.setting(
                    current == weather.rawValue ? nil : weather.rawValue,
                    for: userID, in: moodWeatherDays, now: now
                )
                today = now
            } label: {
                VStack(spacing: Theme.S.xs) {
                    Image(systemName: weather.symbol)
                        .symbolRenderingMode(.hierarchical)
                        .font(.title3)
                        .foregroundStyle(weather.tint)
                        .accessibilityHidden(true)
                    Text(weather.title)
                        .font(Theme.F.tiny.weight(active ? .semibold : .medium))
                        .foregroundStyle(active ? Theme.C.accent : Theme.C.textSoft)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 7)
                .padding(.horizontal, Theme.S.xs)
                .frame(minWidth: 44, maxWidth: .infinity, minHeight: 60)
                .background(active ? Theme.C.bg : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    if active {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Color(hex: 0xDD956E), lineWidth: 1.5)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(active ? .isSelected : [])
        }
    }

    private func encounterPauseCard(userID: Int) -> some View {
        let active = TodayEncounterPause.isActive(for: userID, in: encounterPauseDays, now: today)
        let isOn = Binding {
            active
        } set: { enabled in
            let now = Date()
            encounterPauseDays = TodayEncounterPause.setting(enabled, for: userID, in: encounterPauseDays, now: now)
            today = now
        }

        // 设计稿 .switch-row 形制，底色按本轮要求用浅橙 --tint，不用整块绿。
        return Toggle(isOn: isOn) {
            HStack(spacing: 12) {
                Image(systemName: "moon.stars")
                    .font(.system(size: 24))
                    .foregroundStyle(Theme.C.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("今日已满")
                        .font(Theme.F.name)
                        .foregroundStyle(Theme.C.text)
                    Text(L10n.string(active ? "本机遇见已暂停，明天自动恢复。" : "在这台设备上暂停遇见，明天自动恢复。"))
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.textSoft)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .tint(Theme.C.terra)
        .padding(15)
        .background(Theme.C.tint, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
        .padding(.top, 15)
        .padding(.bottom, 10)
    }

    private var brandFooter: some View {
        VStack(spacing: Theme.S.xs) {
            Text("探真")
                .font(Theme.F.brand)
                .foregroundStyle(Theme.C.accent)
            Text("在这里，慢慢做真实的自己。")
                .font(Theme.F.caption)
                .foregroundStyle(Theme.C.textMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Theme.S.xxl)
        .padding(.bottom, Theme.S.sm)
    }

    private var cornerLinks: some View {
        // 今日已满下四选项（设计稿 .list-item：高 56、图标 21、分隔线 --rule）。
        VStack(spacing: 0) {
            Button {
                showingRecognitionCard = true
            } label: {
                cornerRow("我的认识卡", icon: "person.text.rectangle")
            }
            Divider().overlay(Theme.C.border)
            NavigationLink {
                RecordsView(embedded: true)
            } label: {
                cornerRow("我的记录", icon: "book.closed")
            }
            Divider().overlay(Theme.C.border)
            NavigationLink {
                SavedMomentsView()
            } label: {
                cornerRow("收藏的片刻", icon: "bookmark")
            }
            Divider().overlay(Theme.C.border)
            Button {
                showQR = true
            } label: {
                cornerRow("我的探真 ID", icon: "qrcode")
            }
        }
        .buttonStyle(.plain)
    }

    private func cornerRow(_ title: LocalizedStringKey, icon: String) -> some View {
        HStack(spacing: 13) {
            Image(systemName: icon)
                .font(.system(size: 19))
                .frame(width: 21)
                .foregroundStyle(Color(hex: 0x8A6A50))
                .accessibilityHidden(true)
            Text(title)
                .font(Theme.F.body)
                .foregroundStyle(Theme.C.text)
            Spacer(minLength: Theme.S.xs)
            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.C.textDecorative)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .contentShape(Rectangle())
    }

}


/// 设计稿 Settings：两条杠进入，收纳原 Me 页底部设置类行，功能不变。
private struct CornerSettingsView: View {
    @EnvironmentObject private var session: Session
    @Binding var encounterPauseDays: Data
    @Binding var moodWeatherDays: Data
    @State private var showDeleteConfirm = false
    @State private var showFinalDeleteConfirm = false
    @State private var doc: DocKind?
    @State private var error: String?
    @State private var officialProfile: PublicProfile?
    @State private var loadingOfficial = false
    @ObservedObject private var pushManager = PushManager.shared
    @AppStorage(MutedAuthorsStore.storageKey) private var mutedAuthors = Data()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let error {
                    Text(L10n.string(error))
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.danger)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .card(padding: Theme.S.md)
                        .padding(.bottom, Theme.S.md)
                }
                pushCard
                    .padding(.bottom, Theme.S.md)
                docsCard
                shareFeedbackCard
                    .padding(.top, Theme.S.md)
                dangerCard
                    .padding(.top, Theme.S.md)
            }
            .padding(.horizontal, Theme.S.screenH)
            .padding(.top, Theme.S.sm)
        }
        .tabBackdrop()
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $doc) { DocView(kind: $0) }
        .navigationDestination(item: $officialProfile) { profile in
            ChatView(profile: profile, directComposer: true, initialDraft: L10n.string("新版用着顺手吗？哪里别扭，告诉我："))
        }
    }

    /// 温和提醒与遇见静音名单同一栏：推送开关 + 静音名单二级入口。
    /// 名单不在设置页直接铺开，静音再多人也只占一行，点进去看。
    private var pushCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Theme.S.md) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("温和提醒")
                        .font(Theme.F.name)
                        .foregroundStyle(Theme.C.text)
                    Text("有人想认识你、有人给你写信时，轻轻提醒你一次。不带正文；邀请和未读信息会在页签与图标上显示数量。")
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.textMuted)
                }
                Spacer(minLength: 0)
                Toggle("", isOn: Binding(
                    get: { pushManager.isEnabled },
                    set: { PushManager.shared.setEnabled($0) }
                ))
                .labelsHidden()
                .tint(Theme.C.accent)
            }
            .padding(Theme.S.lg)

            settingsDivider

            let mutedCount = session.me.map {
                MutedAuthorsStore.authors(for: $0.id, in: mutedAuthors).count
            } ?? 0
            NavigationLink {
                MutedAuthorsView()
            } label: {
                HStack(spacing: Theme.S.md) {
                    Text("遇见中静音的人")
                        .font(Theme.F.body)
                        .foregroundStyle(Theme.C.text)
                    Spacer(minLength: 0)
                    if mutedCount > 0 {
                        Text("\(mutedCount)")
                            .font(Theme.F.caption)
                            .foregroundStyle(Theme.C.textMuted)
                    }
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.C.textMuted)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, Theme.S.lg)
                .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .card(padding: 0)
    }

    private var docsCard: some View {
        VStack(spacing: 0) {
            ForEach(DocKind.allCases) { kind in
                Button { doc = kind } label: {
                    settingsRow(Text(kind.title), showsDisclosure: true)
                }
                .buttonStyle(.plain)
                if kind != DocKind.allCases.last {
                    settingsDivider
                }
            }
        }
        .card(padding: 0)
    }

    /// 分享探真与给探真提意见同一栏：系统分享面板 + 直达慢客厅发信息。
    private var shareFeedbackCard: some View {
        VStack(spacing: 0) {
            ShareLink(item: TanzhenShare.downloadURL) {
                shareRow(icon: "square.and.arrow.up", title: L10n.string("分享探真"))
            }
            .buttonStyle(.plain)

            settingsDivider

            Button {
                Task { await openFeedback() }
            } label: {
                shareRow(icon: "envelope.open", title: L10n.string(loadingOfficial ? "正在打开…" : "给探真提意见"))
            }
            .buttonStyle(.plain)
            .disabled(loadingOfficial)
        }
        .card(padding: 0)
    }

    private func shareRow(icon: String, title: String) -> some View {
        HStack(spacing: Theme.S.md) {
            Image(systemName: icon)
                .font(.system(size: 17))
                .frame(width: 21)
                .foregroundStyle(Theme.C.text)
                .accessibilityHidden(true)
            Text(title)
                .font(Theme.F.body)
                .foregroundStyle(Theme.C.text)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.S.lg)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// 给探真提意见：直达给慢客厅发信息（官方账号特殊通道，无需同频）。
    private func openFeedback() async {
        loadingOfficial = true
        defer { loadingOfficial = false }
        do {
            let lookup = try await API.shared.lookup(publicId: "9U3VFS3L")
            officialProfile = lookup.profile
        } catch {
            showError(error.localizedDescription)
        }
    }

    private var dangerCard: some View {
        VStack(spacing: 0) {
            Button {
                Task { await session.signOut() }
            } label: {
                settingsRow(Text("退出登录"), color: Theme.C.textSoft)
            }
            .buttonStyle(.plain)

            settingsDivider

            // App Store 5.1.1(v) 要求 App 内必须能自助注销
            Button(role: .destructive) {
                showDeleteConfirm = true
            } label: {
                settingsRow(Text("注销账号"), color: Theme.C.danger)
            }
            .buttonStyle(.plain)
        }
        .card(padding: 0)
        .confirmationDialog("注销账号？", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("我要注销", role: .destructive) { showFinalDeleteConfirm = true }
            Button("取消", role: .cancel) {}
        } message: {
            Text("你写过的所有内容和回应都会被永久删除，无法恢复。")
        }
        .alert("真的确定吗？", isPresented: $showFinalDeleteConfirm) {
            Button("确认永久删除", role: .destructive) { Task { await deleteAccount() } }
            Button("再想想", role: .cancel) {}
        } message: {
            Text("这一步之后就找不回来了。")
        }
    }

    private func settingsRow(_ title: Text, color: Color = Theme.C.text, showsDisclosure: Bool = false) -> some View {
        HStack(spacing: Theme.S.md) {
            title
                .font(Theme.F.body)
                .foregroundStyle(color)
            Spacer(minLength: 0)
            if showsDisclosure {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.C.textMuted)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, Theme.S.lg)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var settingsDivider: some View {
        Divider()
            .overlay(Theme.C.borderSoft)
            .padding(.horizontal, Theme.S.lg)
    }

    private func deleteAccount() async {
        error = nil
        let ownerID = session.me?.id
        do {
            // 顺序不能反：先注销这台设备的推送登记（凭证还在、
            // 账号还在时才注销得掉，失败会持久化待补发），
            // 再删账号、清凭证。此前先删账号再注销，凭证已失效，
            // 注销必然失败且被吞，登记一直留在服务器上。
            await PushManager.shared.handleSignOut()
            try await API.shared.deleteAccount()
            if let ownerID {
                let now = Date()
                encounterPauseDays = TodayEncounterPause.setting(false, for: ownerID, in: encounterPauseDays, now: now)
                moodWeatherDays = DailyDeviceValue.setting(nil, for: ownerID, in: moodWeatherDays, now: now)
                await ChatLocalStore.shared.removeAccount(ownerID: ownerID)
                await ContentSnapshotStore.shared.removeAccount(ownerID: ownerID)
                await API.shared.removeLocalAvatarData(userID: ownerID)
                session.forgetBlockedUsers(ownerID: ownerID)
            }
            await session.signOut()
        } catch {
            // 删账号失败：人还在，恢复推送登记与角标，不留半注销状态。
            if let ownerID, session.me?.id == ownerID {
                PushManager.shared.registerIfEnabled(ownerID: ownerID)
                await AppBadgeCenter.shared.activate(
                    ownerID: ownerID,
                    blockedIDs: session.locallyBlockedUserIDs
                )
            }
            showError(error.localizedDescription)
        }
    }

    private func showError(_ message: String) {
        error = message
        Task {
            try? await Task.sleep(for: .seconds(4))
            if error == message { error = nil }
        }
    }
}

/// 遇见静音名单二级页：静音的人片刻不在遇见出现，可在这里取消。
/// 名单只存本机、对方不会知道；静音多人也只在这页往下排，
/// 不撑长设置页。
private struct MutedAuthorsView: View {
    @EnvironmentObject private var session: Session
    @AppStorage(MutedAuthorsStore.storageKey) private var mutedAuthors = Data()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                let authors = session.me.map {
                    MutedAuthorsStore.authors(for: $0.id, in: mutedAuthors)
                } ?? []
                if authors.isEmpty {
                    Text("还没有静音任何人。在遇见的片刻右上角点 … 可以静音。")
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.textMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Theme.S.lg)
                } else {
                    ForEach(authors) { author in
                        HStack(spacing: Theme.S.md) {
                            Text(author.name)
                                .font(Theme.F.body)
                                .foregroundStyle(Theme.C.text)
                            Spacer(minLength: 0)
                            Button("取消静音") {
                                guard let ownerID = session.me?.id else { return }
                                mutedAuthors = MutedAuthorsStore.unmuting(
                                    author.id, for: ownerID, in: mutedAuthors
                                )
                            }
                            .font(Theme.F.caption)
                            .foregroundStyle(Theme.C.accent)
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, Theme.S.lg)
                        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                        if author.id != authors.last?.id {
                            Divider()
                                .overlay(Theme.C.borderSoft)
                                .padding(.horizontal, Theme.S.lg)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(padding: 0)
            .padding(.horizontal, Theme.S.screenH)
            .padding(.top, Theme.S.sm)
        }
        .tabBackdrop()
        .navigationTitle("遇见中静音的人")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Keep native scrolling in the corner while stopping pull-down past the content.
private struct CornerScrollBounce: UIViewRepresentable {
    func makeUIView(context: Context) -> ScrollViewAttachment {
        ScrollViewAttachment()
    }

    func updateUIView(_ view: ScrollViewAttachment, context: Context) {
        view.disableBounce()
    }

    final class ScrollViewAttachment: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { disableBounce() }
        }

        func disableBounce() {
            var ancestor = superview
            while let view = ancestor {
                if let scrollView = view as? UIScrollView {
                    scrollView.bounces = false
                    return
                }
                ancestor = view.superview
            }
        }
    }
}

private struct MyRecognitionCardView: View {
    @EnvironmentObject private var session: Session
    @State private var editingRegistrationCard = false
    @State private var editingTags = false
    @State private var editingBoundaries = false
    @State private var error: String?

    var body: some View {
        ScrollView {
            if let me = session.me {
                VStack(alignment: .leading, spacing: Theme.S.lg) {
                    if let error {
                        Text(L10n.string(error))
                            .font(Theme.F.caption)
                            .foregroundStyle(Theme.C.danger)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    registrationCard(me)
                    supplementaryCard(me)
                    NavigationLink {
                        CommunityFitAssessmentView()
                    } label: {
                        HStack(spacing: 13) {
                            Image(systemName: "checklist")
                                .font(.system(size: 19))
                                .frame(width: 21)
                                .foregroundStyle(Color(hex: 0x8A6A50))
                                .accessibilityHidden(true)
                            Text("社区契合自测")
                                .font(Theme.F.body)
                                .foregroundStyle(Theme.C.text)
                            Spacer(minLength: Theme.S.xs)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.C.textDecorative)
                                .accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, Theme.S.screenH)
                .padding(.top, Theme.S.sm)
            }
        }
        .tabScrollMargins()
        .tabBackdrop()
        .navigationTitle("我的认识卡")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if session.me != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        editingRegistrationCard = true
                    } label: {
                        Image(systemName: "pencil")
                    }
                    .orangeToolbarButton(circle: true)
                    .accessibilityLabel("编辑认识卡")
                }
            }
        }
        .sheet(isPresented: $editingRegistrationCard) {
            if let me = session.me {
                RegistrationCardEditor(me: me) { profile in
                    Task { await save(registrationProfile: profile) }
                }
            }
        }
        .sheet(isPresented: $editingTags) {
            TagEditor(initial: session.me?.tags ?? []) { newTags in
                Task { await save(tags: newTags) }
            }
        }
        .sheet(isPresented: $editingBoundaries) {
            BoundaryEditor(initial: session.me?.boundaries ?? []) { newBoundaries in
                Task { await save(boundaries: newBoundaries) }
            }
        }
    }

    private func showError(_ message: String) {
        error = message
        Task {
            try? await Task.sleep(for: .seconds(4))
            if error == message { error = nil }
        }
    }

    private func registrationCard(_ me: Me) -> some View {
        VStack(alignment: .leading, spacing: Theme.S.md) {
            Text("只用于让遇见更有方向；不按热度推荐。")
                .font(Theme.F.caption)
                .foregroundStyle(Theme.C.textMuted)

            if me.hasCompletedCommunityAdaptation {
                HStack(spacing: Theme.S.sm) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.C.accent)
                    Text("已完成社区适配")
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.accent)
                    Spacer()
                    Text("确认内容仅自己可见")
                        .font(Theme.F.tiny)
                        .foregroundStyle(Theme.C.textMuted)
                }
                .accessibilityLabel("已完成社区适配，确认内容仅自己可见")
            }

            if me.needsRegistrationCard {
                Text("补全相处节奏、回应方式和 1–3 个在意的话题，遇见才会参考这些内容。")
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.textMuted)
                    .lineSpacing(4)
                Button("补全认识卡") { editingRegistrationCard = true }
                    .buttonStyle(OutlineButtonStyle())
            } else {
                registrationLine("期待", me.connectionIntent ?? "")
                registrationLine("节奏", me.pace ?? "")
                registrationLine("回应", me.responseStyle ?? "")

                if let tags = me.interestTags, !tags.isEmpty {
                    FlowRow(spacing: Theme.S.sm) {
                        ForEach(tags, id: \.self) { tag in
                            Text(L10n.string(tag))
                                .font(Theme.F.caption)
                                .foregroundStyle(Color(hex: 0x865630))
                                .padding(.vertical, 7)
                                .padding(.horizontal, 13)
                                .background(Color(hex: 0xF8EAD9))
                                .clipShape(Capsule())
                        }
                    }
                }

                if let boundaryNote = me.boundaryNote, !boundaryNote.isEmpty {
                    Text(boundaryNote)
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.textSoft)
                        .lineSpacing(4)
                        .padding(.top, Theme.S.xs)
                }

                Text(L10n.string(me.matchingEnabled == false ? "已暂停用于遇见匹配" : "用于少量可解释的遇见推荐"))
                    .font(Theme.F.tiny)
                    .foregroundStyle(Theme.C.accent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func registrationLine(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.S.md) {
            Text(L10n.string(title))
                .font(Theme.F.caption)
                .foregroundStyle(Theme.C.textMuted)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 30, alignment: .leading)
            Text(L10n.string(value))
                .font(Theme.F.caption)
                .foregroundStyle(Theme.C.textSoft)
        }
    }

    /// 补充介绍与相处边界合并为一张认识卡附卡，两个编辑入口都保留、整行可点。
    private func supplementaryCard(_ me: Me) -> some View {
        VStack(alignment: .leading, spacing: Theme.S.lg) {
            VStack(alignment: .leading, spacing: Theme.S.md) {
                cardHeader("补充介绍 · 我是怎样的人") { editingTags = true }
                if me.tags.isEmpty {
                    Text("选几个让别人更容易读懂你的词，不是给自己贴标签。")
                        .font(Theme.F.caption).foregroundStyle(Theme.C.textMuted)
                } else {
                    FlowRow(spacing: 9) {
                        ForEach(me.tags, id: \.self) { t in
                            Text(L10n.string(t))
                                .font(Theme.F.caption)
                                .foregroundStyle(Color(hex: 0x865630))
                                .padding(.vertical, 7).padding(.horizontal, 13)
                                .background(Color(hex: 0xF8EAD9))
                                .clipShape(Capsule())
                        }
                    }
                }
            }

            Divider().overlay(Theme.C.border)

            VStack(alignment: .leading, spacing: Theme.S.md) {
                cardHeader("补充介绍 · 相处方式与边界") { editingBoundaries = true }
                if me.boundaries.isEmpty {
                    Text("写下希望被怎样回应、相处节奏和不喜欢什么。\n说清楚边界，别人才知道怎么对你温柔。")
                        .font(Theme.F.caption).foregroundStyle(Theme.C.textMuted)
                        .lineSpacing(4)
                } else {
                    VStack(spacing: 0) {
                        ForEach(me.boundaries) { b in
                            HStack {
                                Text(L10n.string(b.k)).font(Theme.F.body).foregroundStyle(Theme.C.textSoft)
                                Spacer()
                                Text(L10n.string(b.v)).font(Theme.F.body).foregroundStyle(Theme.C.text)
                            }
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            if b.id != me.boundaries.last?.id {
                                Divider().overlay(Theme.C.border)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func cardHeader(_ title: String, edit: @escaping () -> Void) -> some View {
        HStack {
            Text(L10n.string(title)).font(Theme.F.name).foregroundStyle(Theme.C.text)
            Spacer()
            Button("编辑", action: edit)
                .font(Theme.F.caption)
                .foregroundStyle(Theme.C.accent)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
    }

    // MARK: - 动作

    private func save(tags: [String]? = nil, boundaries: [Boundary]? = nil) async {
        error = nil
        do {
            let updated = try await API.shared.updateProfile(bio: nil, tags: tags, boundaries: boundaries)
            session.me = updated
            error = nil
        } catch {
            showError(error.localizedDescription)
        }
    }

    private func save(registrationProfile: RegistrationProfile) async {
        error = nil
        do {
            let updated = try await API.shared.updateRegistrationProfile(registrationProfile)
            session.me = updated
            error = nil
        } catch {
            showError(error.localizedDescription)
        }
    }
}

private enum CornerWeather: String, CaseIterable, Identifiable {
    case sunny, partlyCloudy, cloudy, rainy, foggy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sunny: L10n.string("晴朗")
        case .partlyCloudy: L10n.string("晴间多云")
        case .cloudy: L10n.string("多云")
        case .rainy: L10n.string("小雨")
        case .foggy: L10n.string("薄雾")
        }
    }

    var symbol: String {
        switch self {
        case .sunny: "sun.max.fill"
        case .partlyCloudy: "cloud.sun.fill"
        case .cloudy: "cloud.fill"
        case .rainy: "cloud.rain.fill"
        case .foggy: "cloud.fog.fill"
        }
    }

    var tint: Color {
        switch self {
        case .sunny, .partlyCloudy: Color(hex: 0x9E641E)
        case .cloudy, .rainy: Color(hex: 0x526E89)
        case .foggy: Theme.C.textMuted
        }
    }
}

private struct SavedPhotoViewerItem: Identifiable {
    let id = UUID()
    let photo: SavedPhoto
    let image: UIImage
    let imageData: Data
    let ownerID: Int
}

private struct SavedMomentsView: View {
    private struct Entry: Identifiable {
        let id: Int
        let post: Post?
    }

    private struct LoadKey: Equatable {
        let ownerID: Int?
        let ids: [Int]
        let active: Bool
    }

    @EnvironmentObject private var session: Session
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(SavedMomentsStore.storageKey) private var savedMoments = Data()
    @State private var entries: [Entry] = []
    @State private var savedPhotos: [SavedPhoto] = []
    @State private var viewingPhoto: SavedPhotoViewerItem?
    @State private var pendingForwardPhoto: SavedPhotoViewerItem?
    @State private var forwardingPhoto: SavedPhotoViewerItem?
    @State private var loading = false
    @State private var failed = false
    @State private var activeRequest = UUID()

    private var savedIDs: [Int] {
        guard let userID = session.me?.id else { return [] }
        return SavedMomentsStore.ids(for: userID, in: savedMoments)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.S.md) {
                if !savedPhotos.isEmpty {
                    Text("收藏的图片")
                        .font(Theme.F.name)
                        .foregroundStyle(Theme.C.text)
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(minimum: 0), spacing: Theme.S.sm),
                            GridItem(.flexible(minimum: 0), spacing: Theme.S.sm),
                            GridItem(.flexible(minimum: 0), spacing: Theme.S.sm),
                        ],
                        spacing: Theme.S.sm
                    ) {
                        ForEach(savedPhotos) { photo in
                            if let ownerID = session.me?.id,
                               let data = SavedPhotosStore.imageData(photo, ownerID: ownerID),
                               let image = UIImage(data: data) {
                                Button {
                                    viewingPhoto = SavedPhotoViewerItem(photo: photo, image: image, imageData: data, ownerID: ownerID)
                                } label: {
                                    Image(uiImage: image)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(maxWidth: .infinity)
                                        .aspectRatio(1, contentMode: .fit)
                                        .clipped()
                                        .clipShape(RoundedRectangle(cornerRadius: Theme.R.button, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                if loading {
                    ProgressView().frame(maxWidth: .infinity)
                } else if savedIDs.isEmpty && savedPhotos.isEmpty {
                    Text("在遇见里收藏的片刻会出现在这里。")
                        .font(Theme.F.body)
                        .foregroundStyle(Theme.C.textMuted)
                }

                ForEach(entries) { entry in
                    if let post = entry.post, !session.locallyBlockedUserIDs.contains(post.userId) {
                        NavigationLink {
                            PostDetailView(
                                postId: post.id,
                                authorPublicId: post.authorPublicId,
                                source: .encounter,
                                allowCachedContent: false
                            )
                        } label: {
                            VStack(alignment: .leading, spacing: Theme.S.sm) {
                                Text(post.authorDisplayName)
                                    .font(Theme.F.name)
                                    .foregroundStyle(Theme.C.text)
                                Text(post.content)
                                    .font(Theme.F.body)
                                    .foregroundStyle(Theme.C.textSoft)
                                    .lineLimit(3)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .card()
                        }
                        .buttonStyle(.plain)
                    } else {
                        HStack {
                            Text("这条收藏已不可见")
                                .font(Theme.F.caption)
                                .foregroundStyle(Theme.C.textMuted)
                            Spacer()
                            Button("取消收藏") {
                                guard let userID = session.me?.id, savedIDs.contains(entry.id) else { return }
                                savedMoments = SavedMomentsStore.toggling(entry.id, for: userID, in: savedMoments)
                            }
                            .font(Theme.F.caption)
                            .foregroundStyle(Theme.C.accent)
                        }
                        .card()
                    }
                }

                if failed {
                    Text("部分收藏暂时无法读取，下拉可以重试。")
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.textMuted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.S.screenH)
        }
        .background(Theme.C.bg.ignoresSafeArea())
        .navigationTitle("收藏的片刻")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $viewingPhoto, onDismiss: {
            if let pendingForwardPhoto {
                self.pendingForwardPhoto = nil
                if session.me?.id == pendingForwardPhoto.ownerID { forwardingPhoto = pendingForwardPhoto }
            }
        }) { item in
            FullScreenPostImage(
                image: item.image,
                onShare: session.me?.id == item.ownerID ? {
                    pendingForwardPhoto = item
                    viewingPhoto = nil
                } : nil,
                isFavorite: true,
                onToggleFavorite: {
                    guard session.me?.id == item.ownerID else { return }
                    let ownerID = item.ownerID
                    SavedPhotosStore.remove(item.photo, ownerID: ownerID)
                    savedPhotos = SavedPhotosStore.photos(ownerID: ownerID)
                    viewingPhoto = nil
                },
                onDelete: {
                    guard session.me?.id == item.ownerID else { return }
                    let ownerID = item.ownerID
                    SavedPhotosStore.remove(item.photo, ownerID: ownerID)
                    savedPhotos = SavedPhotosStore.photos(ownerID: ownerID)
                }
            )
        }
        .sheet(item: $forwardingPhoto) { item in
            ForwardMessageSheet(savedImageData: item.imageData, ownerID: item.ownerID)
        }
        .onAppear {
            if let ownerID = session.me?.id {
                savedPhotos = SavedPhotosStore.photos(ownerID: ownerID)
            }
        }
        .task(id: LoadKey(ownerID: session.me?.id, ids: savedIDs, active: scenePhase == .active)) {
            guard scenePhase == .active else { return }
            await load()
        }
        .refreshable { await load() }
        .onDisappear {
            activeRequest = UUID()
            entries = []
        }
    }

    @MainActor
    private func load() async {
        guard !Task.isCancelled, let userID = session.me?.id else { return }
        let ids = savedIDs
        let request = UUID()
        activeRequest = request
        entries = []
        failed = false
        loading = !ids.isEmpty
        defer {
            if activeRequest == request { loading = false }
        }

        for id in ids {
            guard !Task.isCancelled, activeRequest == request, session.me?.id == userID else { return }
            do {
                let post = try await API.shared.post(id: id).post
                guard !Task.isCancelled, activeRequest == request, session.me?.id == userID else { return }
                entries.append(Entry(id: id, post: post.visibility == .public ? post : nil))
            } catch APIError.notFound(_) {
                guard !Task.isCancelled, activeRequest == request, session.me?.id == userID else { return }
                entries.append(Entry(id: id, post: nil))
            } catch {
                guard !Task.isCancelled, activeRequest == request, session.me?.id == userID else { return }
                failed = true
            }
        }
    }
}

// MARK: - 个人主页

/// 自己的公开身份入口。头像和称呼在这里修改，并由同一份个人资料应用到聊天和遇见。
struct PersonalProfileView: View {
    @EnvironmentObject private var session: Session
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var uploadingAvatar = false
    @State private var showingAvatarLibrary = false
    @State private var editingRegistrationCard = false
    @State private var editingBio = false
    @State private var error: String?

    var body: some View {
        ZStack {
            Theme.C.bg.ignoresSafeArea()

            ScrollView {
                if let me = session.me {
                    VStack(spacing: Theme.S.lg) {
                        identityCard(me)

                        if let error {
                            Text(L10n.string(error))
                                .font(Theme.F.caption)
                                .foregroundStyle(Theme.C.danger)
                                .frame(maxWidth: .infinity)
                        }

                        VStack(alignment: .leading, spacing: Theme.S.md) {
                            profileRow("探真称呼", value: me.displayName) {
                                editingRegistrationCard = true
                            }
                            Divider().background(Theme.C.borderSoft)
                            profileRow("个人介绍", value: me.bio.isEmpty ? L10n.string("还没有填写") : me.bio) {
                                editingBio = true
                            }
                        }
                        .card()

                        HStack(spacing: 0) {
                            profileStat(value: me.postsCount, label: "片刻")
                            Divider().frame(height: 30).overlay(Theme.C.border)
                            profileStat(value: me.responsesCount, label: "回应")
                            Divider().frame(height: 30).overlay(Theme.C.border)
                            profileStat(value: me.joinedDays, label: "加入天数")
                        }
                        .padding(.vertical, Theme.S.md)
                        .card()
                    }
                    .padding(.horizontal, Theme.S.screenH)
                    .padding(.vertical, Theme.S.lg)
                } else {
                    ProgressView().padding(.top, Theme.S.huge)
                }
            }
        }
        .navigationTitle("个人主页")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: selectedPhoto) { _, item in
            guard let item else { return }
            Task { await uploadAvatar(item) }
        }
        .sheet(isPresented: $showingAvatarLibrary) {
            if let me = session.me {
                AvatarLibraryView(current: IllustratedAvatar(avatarID: me.avatarId)) { selected in
                    let updated = try await API.shared.updateIllustratedAvatar(selected.rawValue)
                    guard session.me?.id == me.id, updated.id == me.id else { throw CancellationError() }
                    session.me = updated
                }
            }
        }
        .sheet(isPresented: $editingRegistrationCard) {
            if let me = session.me {
                RegistrationCardEditor(me: me) { profile in
                    Task { await save(registrationProfile: profile) }
                }
            }
        }
        .sheet(isPresented: $editingBio) {
            BioEditor(initial: session.me?.bio ?? "") { bio in
                Task { await save(bio: bio) }
            }
        }
    }

    private func identityCard(_ me: Me) -> some View {
        ZStack(alignment: .top) {
            GeometryReader { proxy in
                Image("WatercolorRecognition")
                    .resizable()
                    .scaledToFill()
                    .frame(width: proxy.size.width, height: 124)
                    .clipped()
                    .accessibilityHidden(true)
            }
            .frame(height: 124)

            VStack(spacing: Theme.S.md) {
                ProfileAvatar(userID: me.id, avatarID: me.avatarId, size: 92)
                Text(me.displayName)
                    .font(Theme.F.title)
                    .foregroundStyle(Theme.C.text)
                Text(me.publicId)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(Theme.C.textMuted)

                VStack(spacing: Theme.S.sm) {
                    Button {
                        error = nil
                        showingAvatarLibrary = true
                    } label: {
                        Label("选择插画头像", systemImage: "leaf")
                    }
                    .buttonStyle(PrimaryButtonStyle(fullWidth: true))

                    PhotosPicker(selection: $selectedPhoto, matching: .images, preferredItemEncoding: .automatic) {
                        Label(L10n.string(uploadingAvatar ? "正在更换…" : "从照片选择"), systemImage: "photo")
                    }
                    .buttonStyle(OutlineButtonStyle(fullWidth: true))
                }
                .disabled(uploadingAvatar)
            }
            .padding(.top, 72)
            .padding([.horizontal, .bottom], Theme.S.xl)
            .frame(maxWidth: .infinity)
        }
        .card(padding: 0)
    }

    private func profileRow(_ title: String, value: String, edit: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.S.md) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.string(title))
                    .font(Theme.F.tiny)
                    .foregroundStyle(Theme.C.textMuted)
                Text(value)
                    .font(Theme.F.body)
                    .foregroundStyle(Theme.C.text)
                    .lineLimit(2)
            }
            Spacer()
            Button("编辑", action: edit)
                .font(Theme.F.caption)
                .foregroundStyle(Theme.C.accent)
        }
    }

    private func profileStat(value: Int, label: String) -> some View {
        VStack(spacing: 2) {
            Text("\(value)").font(Theme.F.name).foregroundStyle(Theme.C.text)
            Text(L10n.string(label)).font(Theme.F.tiny).foregroundStyle(Theme.C.textMuted)
        }
        .frame(maxWidth: .infinity)
    }

    private func uploadAvatar(_ item: PhotosPickerItem) async {
        guard !uploadingAvatar, let ownerID = session.me?.id else { return }
        uploadingAvatar = true
        error = nil
        defer {
            uploadingAvatar = false
            selectedPhoto = nil
        }
        do {
            guard let jpeg = try await item.loadTransferable(type: AvatarUploadImage.self)?.data else {
                throw APIError.server("这张图片暂时无法使用，请换一张")
            }
            guard session.me?.id == ownerID, !Task.isCancelled else { return }
            let updated = try await API.shared.updateAvatar(jpeg)
            guard session.me?.id == ownerID, updated.id == ownerID, !Task.isCancelled else { return }
            session.me = updated
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func save(registrationProfile: RegistrationProfile) async {
        error = nil
        do {
            session.me = try await API.shared.updateRegistrationProfile(registrationProfile)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func save(bio: String) async {
        error = nil
        do {
            session.me = try await API.shared.updateProfile(bio: bio, tags: nil, boundaries: nil)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct AvatarLibraryView: View {
    let onSave: (IllustratedAvatar) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selection: IllustratedAvatar?
    @State private var saving = false
    @State private var error: String?

    init(current: IllustratedAvatar?, onSave: @escaping (IllustratedAvatar) async throws -> Void) {
        _selection = State(initialValue: current)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: Theme.S.md)], spacing: Theme.S.md) {
                    ForEach(IllustratedAvatar.allCases) { avatar in
                        avatarOption(avatar)
                    }
                }
                .padding(Theme.S.screenH)
                .disabled(saving)
            }
            .background(Theme.C.bg.ignoresSafeArea())
            .navigationTitle("插画头像")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(saving)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: Theme.S.sm) {
                    if let error {
                        Text(L10n.string(error))
                            .font(Theme.F.caption)
                            .foregroundStyle(Theme.C.danger)
                    }
                    Button {
                        guard let selection else { return }
                        saving = true
                        error = nil
                        Task {
                            defer { saving = false }
                            do {
                                try await onSave(selection)
                                dismiss()
                            } catch {
                                self.error = error.localizedDescription
                            }
                        }
                    } label: {
                        Text(L10n.string(saving ? "正在更换…" : "使用这个头像"))
                    }
                    .buttonStyle(PrimaryButtonStyle(fullWidth: true))
                    .disabled(selection == nil || saving)
                }
                .padding(Theme.S.lg)
                .background(Theme.C.bg)
            }
        }
        .interactiveDismissDisabled(saving)
    }

    private func avatarOption(_ avatar: IllustratedAvatar) -> some View {
        let selected = selection == avatar
        return Button {
            selection = avatar
            error = nil
        } label: {
            VStack(spacing: Theme.S.sm) {
                IllustratedAvatarPortrait(avatar: avatar, size: 62)
                    .overlay(alignment: .bottomTrailing) {
                        if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(Theme.C.onAccent, Theme.C.accent)
                                .accessibilityHidden(true)
                        }
                    }
                Text(avatar.title)
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.text)
                    .multilineTextAlignment(.center)
            }
            .padding(.vertical, Theme.S.sm)
            .frame(maxWidth: .infinity, minHeight: 98)
            .background(selected ? Theme.C.accentSoft : Theme.C.surface, in: RoundedRectangle(cornerRadius: Theme.R.button))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.R.button)
                    .strokeBorder(selected ? Theme.C.clay : Theme.C.border, lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - 个人简介编辑

struct BioEditor: View {
    let initial: String
    var onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var bio = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.C.bg.ignoresSafeArea()
                VStack(alignment: .leading, spacing: Theme.S.md) {
                    TextEditor(text: $bio)
                        .font(Theme.F.body)
                        .foregroundStyle(Theme.C.text)
                        .scrollContentBackground(.hidden)
                        .padding(Theme.S.sm)
                        .background(Theme.C.surface)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.R.button, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.R.button, style: .continuous)
                                .stroke(Theme.C.border, lineWidth: 1)
                        )
                        .frame(minHeight: 140)
                        .focused($focused)
                        .onChange(of: bio) { _, value in
                            if value.count > 60 { bio = String(value.prefix(60)) }
                        }

                    HStack {
                        Text("写下你最近在意什么，不必写得完整。")
                        Spacer()
                        Text("\(bio.count)/60")
                    }
                    .font(Theme.F.tiny)
                    .foregroundStyle(Theme.C.textMuted)
                    Spacer()
                }
                .padding(Theme.S.xl)
            }
            .navigationTitle("最近在意什么")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(Theme.C.textMuted)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSave(bio.trimmingCharacters(in: .whitespacesAndNewlines))
                        dismiss()
                    }
                    .orangeToolbarButton()
                }
            }
        }
        .onAppear {
            bio = initial
            focused = true
        }
    }
}

// MARK: - 标签编辑

struct TagEditor: View {
    let initial: [String]
    var onSave: ([String]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String> = []

    private let options = [
        "喜欢安静", "深度思考", "感受细腻", "容易共情", "慢热",
        "夜猫子", "喜欢文字", "散步", "音乐", "电影", "读书", "需要独处",
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.C.bg.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.S.lg) {
                        Text("最多选 8 个")
                            .font(Theme.F.caption).foregroundStyle(Theme.C.textMuted)
                        FlowRow(spacing: Theme.S.sm) {
                            ForEach(options, id: \.self) { t in
                                Button {
                                    if selected.contains(t) { selected.remove(t) }
                                    else if selected.count < 8 { selected.insert(t) }
                                } label: {
                                    Text(L10n.string(t))
                                        .font(Theme.F.caption)
                                        .foregroundStyle(selected.contains(t) ? Theme.C.accent : Theme.C.textMuted)
                                        .padding(.vertical, 8).padding(.horizontal, 14)
                                        .background(selected.contains(t) ? Theme.C.tint : Color.clear)
                                        .clipShape(Capsule())
                                        .contentShape(Capsule())
                                        .overlay(
                                            Capsule().stroke(
                                                selected.contains(t) ? Color.clear : Theme.C.border,
                                                lineWidth: 1
                                            )
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(Theme.S.xl)
                }
            }
            .navigationTitle("我是怎样的人")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.foregroundStyle(Theme.C.textMuted)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { onSave(Array(selected)); dismiss() }
                        .orangeToolbarButton()
                }
            }
        }
        .onAppear { selected = Set(initial) }
    }
}

// MARK: - 边界编辑

struct BoundaryEditor: View {
    let initial: [Boundary]
    var onSave: ([Boundary]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var values: [String: String] = [:]

    private let items: [(k: String, options: [String])] = [
        ("相处节奏", ["随时都行", "慢慢来就好", "可能隔很久"]),
        ("愿意聊天的时间", ["早上", "白天", "晚上", "深夜"]),
        ("希望被怎样回应", ["认真听我说", "只需要陪着", "给我建议", "什么都不用说"]),
        ("不喜欢", ["语音通话", "被追问", "被催回复", "开玩笑式安慰"]),
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.C.bg.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.S.xl) {
                        Text("说清楚边界，别人才知道怎么对你温柔。留空表示不设限。")
                            .font(Theme.F.caption)
                            .foregroundStyle(Theme.C.textMuted)
                            .lineSpacing(4)

                        ForEach(items, id: \.k) { item in
                            VStack(alignment: .leading, spacing: Theme.S.sm) {
                                Text(L10n.string(item.k)).font(Theme.F.name).foregroundStyle(Theme.C.text)
                                FlowRow(spacing: Theme.S.sm) {
                                    ForEach(item.options, id: \.self) { o in
                                        Button {
                                            values[item.k] = (values[item.k] == o) ? nil : o
                                        } label: {
                                            Text(L10n.string(o))
                                                .font(Theme.F.caption)
                                                .foregroundStyle(values[item.k] == o ? Theme.C.accent : Theme.C.textMuted)
                                                .padding(.vertical, 7).padding(.horizontal, 13)
                                                .background(values[item.k] == o ? Theme.C.tint : Color.clear)
                                                .clipShape(Capsule())
                                                .overlay(
                                                    Capsule().stroke(
                                                        values[item.k] == o ? Color.clear : Theme.C.border,
                                                        lineWidth: 1
                                                    )
                                                )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                    .padding(Theme.S.xl)
                }
            }
            .navigationTitle("相处方式与边界")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.foregroundStyle(Theme.C.textMuted)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let out = items.compactMap { item -> Boundary? in
                            guard let v = values[item.k], !v.isEmpty else { return nil }
                            return Boundary(k: item.k, v: v)
                        }
                        onSave(out)
                        dismiss()
                    }
                    .orangeToolbarButton()
                }
            }
        }
        .onAppear {
            let legacyKeys = [
                "希望聊天时间": "愿意聊天的时间",
                "回复节奏": "相处节奏",
                "希望被这样对待": "希望被怎样回应",
            ]
            for b in initial {
                values[legacyKeys[b.k] ?? b.k] = b.v
            }
        }
    }
}

// MARK: - 注册认识卡编辑

/// 注册后仍可随时调整自己主动填写的匹配线索。
/// 不提供热度、浏览历史等隐藏画像，只有这些看得见的字段会用于「遇见」。
struct RegistrationCardEditor: View {
    let onSave: (RegistrationProfile) -> Void
    let requiresAdultConfirmation: Bool
    let isCompletingProfile: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var profile: RegistrationProfile

    init(
        me: Me,
        requiresAdultConfirmation: Bool = false,
        isCompletingProfile: Bool = false,
        onSave: @escaping (RegistrationProfile) -> Void
    ) {
        self.onSave = onSave
        self.requiresAdultConfirmation = requiresAdultConfirmation
        self.isCompletingProfile = isCompletingProfile
        _profile = State(initialValue: RegistrationProfile(me: me, adultConfirmed: !requiresAdultConfirmation))
    }

    private var isReady: Bool {
        profile.normalizedNickname.count >= 2
            && (!requiresAdultConfirmation || profile.adultConfirmed)
            && !profile.connectionIntent.isEmpty
            && !profile.pace.isEmpty
            && !profile.responseStyle.isEmpty
            && !profile.interestTags.isEmpty
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.C.bg.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.S.xl) {
                        Text(L10n.string(isCompletingProfile
                             ? "欢迎回来。补全这张认识卡后，遇见才会参考你主动选择的内容；你也可以稍后再填。"
                             : "这些内容只用于给遇见一点方向。你随时可以修改，或关闭匹配。"))
                            .font(Theme.F.caption)
                            .foregroundStyle(Theme.C.textMuted)
                            .lineSpacing(4)

                        VStack(alignment: .leading, spacing: Theme.S.sm) {
                            Text("探真称呼")
                                .font(Theme.F.name)
                                .foregroundStyle(Theme.C.text)
                            TextField("2–16 个字", text: $profile.nickname)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(.vertical, 13)
                                .padding(.horizontal, 14)
                                .background(Theme.C.surface)
                                .clipShape(RoundedRectangle(cornerRadius: Theme.R.button))
                                .overlay(
                                    RoundedRectangle(cornerRadius: Theme.R.button)
                                        .stroke(Theme.C.border, lineWidth: 1)
                                )
                                .onChange(of: profile.nickname) { _, value in
                                    if value.count > 16 { profile.nickname = String(value.prefix(16)) }
                                }
                        }

                        if requiresAdultConfirmation {
                            Toggle(isOn: $profile.adultConfirmed) {
                                Text("我已满 18 岁")
                                    .font(Theme.F.body)
                                    .foregroundStyle(Theme.C.text)
                            }
                            .tint(Theme.C.accent)
                        }

                        choices(title: "来到这里，你更想…", options: RegistrationOptions.connectionIntents, selection: $profile.connectionIntent)
                        choices(title: "你喜欢的相处节奏", options: RegistrationOptions.paces, selection: $profile.pace)
                        choices(title: "希望别人怎样回应", options: RegistrationOptions.responseStyles, selection: $profile.responseStyle)

                        VStack(alignment: .leading, spacing: Theme.S.sm) {
                            HStack {
                                Text("最近在意的词")
                                    .font(Theme.F.name)
                                    .foregroundStyle(Theme.C.text)
                                Spacer()
                                Text("1–3 个")
                                    .font(Theme.F.tiny)
                                    .foregroundStyle(Theme.C.textMuted)
                            }
                            FlowRow(spacing: Theme.S.sm) {
                                ForEach(RegistrationOptions.interestTags, id: \.self) { tag in
                                    pill(tag, selected: profile.interestTags.contains(tag)) {
                                        toggleTag(tag)
                                    }
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: Theme.S.sm) {
                            Text("边界或提醒（可选）")
                                .font(Theme.F.name)
                                .foregroundStyle(Theme.C.text)
                            TextEditor(text: $profile.boundaryNote)
                                .font(Theme.F.body)
                                .foregroundStyle(Theme.C.text)
                                .scrollContentBackground(.hidden)
                                .padding(Theme.S.sm)
                                .frame(minHeight: 92)
                                .background(Theme.C.surface)
                                .clipShape(RoundedRectangle(cornerRadius: Theme.R.button))
                                .overlay(
                                    RoundedRectangle(cornerRadius: Theme.R.button)
                                        .stroke(Theme.C.border, lineWidth: 1)
                                )
                                .onChange(of: profile.boundaryNote) { _, value in
                                    if value.count > 80 { profile.boundaryNote = String(value.prefix(80)) }
                                }
                        }

                        VStack(alignment: .leading, spacing: Theme.S.sm) {
                            Text("年龄段（可选，不默认展示）")
                                .font(Theme.F.name)
                                .foregroundStyle(Theme.C.text)
                            FlowRow(spacing: Theme.S.sm) {
                                ForEach(RegistrationOptions.ageRanges, id: \.self) { ageRange in
                                    pill(ageRange, selected: profile.ageRange == ageRange) {
                                        profile.ageRange = profile.ageRange == ageRange ? nil : ageRange
                                    }
                                }
                            }
                        }

                        Toggle(isOn: $profile.matchingEnabled) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("用于遇见匹配")
                                    .font(Theme.F.body)
                                    .foregroundStyle(Theme.C.text)
                                Text("只参考这张认识卡，给出少量可解释的推荐。")
                                    .font(Theme.F.tiny)
                                    .foregroundStyle(Theme.C.textMuted)
                            }
                        }
                        .tint(Theme.C.accent)
                    }
                    .padding(Theme.S.xl)
                }
            }
            .navigationTitle(L10n.string(isCompletingProfile ? "补全认识卡" : "调整认识卡"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.string(isCompletingProfile ? "稍后再说" : "取消")) { dismiss() }
                        .foregroundStyle(Theme.C.textMuted)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSave(profile)
                        dismiss()
                    }
                    .orangeToolbarButton()
                    .disabled(!isReady)
                }
            }
        }
    }

    private func choices(title: String, options: [String], selection: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: Theme.S.sm) {
            Text(L10n.string(title))
                .font(Theme.F.name)
                .foregroundStyle(Theme.C.text)
            FlowRow(spacing: Theme.S.sm) {
                ForEach(options, id: \.self) { option in
                    pill(option, selected: selection.wrappedValue == option) {
                        selection.wrappedValue = option
                    }
                }
            }
        }
    }

    private func pill(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(L10n.string(title))
                .font(Theme.F.caption)
                .foregroundStyle(selected ? Theme.C.accent : Theme.C.textMuted)
                .padding(.vertical, 8)
                .padding(.horizontal, 13)
                .background(selected ? Theme.C.tint : Color.clear)
                .clipShape(Capsule())
                .contentShape(Capsule())
                .overlay(Capsule().stroke(selected ? Color.clear : Theme.C.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func toggleTag(_ tag: String) {
        if let index = profile.interestTags.firstIndex(of: tag) {
            profile.interestTags.remove(at: index)
        } else if profile.interestTags.count < 3 {
            profile.interestTags.append(tag)
        }
    }
}

// MARK: - 会自动换行的横向排列

struct FlowRow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > maxW, x > 0 {
                x = 0; y += rowH + spacing; rowH = 0
            }
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
        return CGSize(width: maxW, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX; y += rowH + spacing; rowH = 0
            }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}
