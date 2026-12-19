import SwiftUI
import UIKit

/// 图片通过带 Bearer 凭证的接口读取，不能做成任何人都能访问的公开 URL。
struct PostImagesView: View {
    let postID: Int
    let images: [PostImage]
    /// 详情页设计稿 .expanded .moment-media 高 219，列表里 193；宽按 350 稿面换算比例。
    var expanded = false
    var allowsShare = false
    @EnvironmentObject private var session: Session
    @AppStorage(SavedMomentsStore.storageKey) private var savedMoments = Data()
    @State private var selectedImage: FullScreenImage?

    var body: some View {
        Group {
            if images.count == 1, let image = images.first {
                ProtectedPostImage(postID: postID, imageID: image.id, layout: .single, expanded: expanded) { decoded in
                    selectedImage = FullScreenImage(image: decoded, mediaID: image.id)
                }
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.R.button))
            } else if !images.isEmpty {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(minimum: 0), spacing: Theme.S.sm),
                        GridItem(.flexible(minimum: 0), spacing: Theme.S.sm),
                    ],
                    spacing: Theme.S.sm
                ) {
                    ForEach(images) { image in
                        ProtectedPostImage(postID: postID, imageID: image.id, layout: .grid) { decoded in
                            selectedImage = FullScreenImage(image: decoded, mediaID: image.id)
                        }
                            .frame(maxWidth: .infinity)
                            .aspectRatio(350.0 / 260.0, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.R.button))
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .fullScreenCover(item: $selectedImage) { selectedImage in
            // 广场/详情：分享 + 收藏这条片刻；删除走片刻 … 菜单（仅自己的），查看器不删图。
            MomentImageViewer(
                image: selectedImage.image,
                reference: allowsShare && session.me != nil
                    ? selectedImage.mediaID.flatMap { SharedMomentReference(postID: postID, attachment: .image($0)) }
                    : nil,
                isFavorite: session.me.map {
                    SavedMomentsStore.ids(for: $0.id, in: savedMoments).contains(postID)
                },
                onToggleFavorite: session.me.map { me in
                    { savedMoments = SavedMomentsStore.toggling(postID, for: me.id, in: savedMoments) }
                }
            )
        }
    }
}

struct FullScreenImage: Identifiable {
    let id = UUID()
    let image: UIImage
    var mediaID: Int? = nil
}

/// A chat message carries only the original post and attachment identifiers.
struct SharedMomentReference: Equatable, Identifiable {
    enum Attachment: Equatable {
        case post
        case image(Int)
        case video(Int)
    }

    let postID: Int
    let attachment: Attachment

    init?(postID: Int, attachment: Attachment = .post) {
        guard postID > 0 else { return nil }
        switch attachment {
        case .image(let id), .video(let id): guard id > 0 else { return nil }
        case .post: break
        }
        self.postID = postID
        self.attachment = attachment
    }

    init?(messageText: String) {
        let parts = messageText.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 4 || parts.count == 6,
              parts[0] == "tanzhen-share", parts[1] == "v1", parts[2] == "moment",
              let postID = Self.canonicalID(parts[3]) else { return nil }
        let attachment: Attachment
        if parts.count == 4 {
            attachment = .post
        } else {
            guard let mediaID = Self.canonicalID(parts[5]) else { return nil }
            switch parts[4] {
            case "image": attachment = .image(mediaID)
            case "video": attachment = .video(mediaID)
            default: return nil
            }
        }
        self.init(postID: postID, attachment: attachment)
    }

    private static func canonicalID(_ text: Substring) -> Int? {
        guard let id = Int(text), id > 0, String(id) == String(text) else { return nil }
        return id
    }

    var id: String { messageText }

    var messageText: String {
        let prefix = "tanzhen-share:v1:moment:\(postID)"
        switch attachment {
        case .post: return prefix
        case .image(let id): return "\(prefix):image:\(id)"
        case .video(let id): return "\(prefix):video:\(id)"
        }
    }

    var previewText: String {
        switch attachment {
        case .post: return L10n.string("分享的片刻")
        case .image: return L10n.string("分享的图片")
        case .video: return L10n.string("分享的视频")
        }
    }

    var icon: String {
        switch attachment {
        case .post: return "text.alignleft"
        case .image: return "photo"
        case .video: return "play.rectangle"
        }
    }

    func matches(_ post: Post) -> Bool {
        guard post.id == postID else { return false }
        switch attachment {
        case .post: return true
        case .image(let id): return post.postImages.contains { $0.id == id }
        case .video(let id): return post.video?.id == id
        }
    }

    func canBeShared(from post: Post) -> Bool {
        post.visibility == .public && matches(post)
    }
}

struct MomentImageViewer: View {
    let image: UIImage
    let reference: SharedMomentReference?
    var isFavorite: Bool? = nil
    var onToggleFavorite: (() -> Void)? = nil
    @State private var showingShare = false

    var body: some View {
        FullScreenPostImage(
            image: image,
            onShare: reference == nil ? nil : { showingShare = true },
            isFavorite: isFavorite,
            onToggleFavorite: onToggleFavorite
        )
        .sheet(isPresented: $showingShare) {
            if let reference { MomentShareSheet(reference: reference) }
        }
    }
}

struct MomentShareSheet: View {
    let reference: SharedMomentReference
    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @State private var profiles: [PublicProfile] = []
    @State private var selected: PublicProfile?
    @State private var loading = true
    @State private var sending = false
    @State private var sent = false
    @State private var deliveredMessage: ChatMessage?
    @State private var error: String?
    @State private var ownerID: Int?
    @State private var token: String?
    @State private var clientID = UUID().uuidString

    var body: some View {
        NavigationStack {
            VStack(spacing: Theme.S.md) {
                if sent {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 42))
                        .foregroundStyle(Theme.C.accent)
                    Text("已分享").font(Theme.F.heading)
                    Button("关闭") { dismiss() }.buttonStyle(OutlineButtonStyle())
                } else if loading {
                    ProgressView()
                } else {
                    Text(reference.previewText)
                        .font(Theme.F.heading)
                    Text("对方将按原片刻的可见范围查看。")
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.textMuted)
                    if profiles.isEmpty {
                        if error != nil {
                            Button("重试") { Task { await load() } }
                        } else {
                            Text("暂时没有同频好友").foregroundStyle(Theme.C.textMuted)
                        }
                    } else {
                        ScrollView {
                            VStack(spacing: Theme.S.sm) {
                                ForEach(profiles) { profile in
                                    Button {
                                        if selected?.id != profile.id { clientID = UUID().uuidString }
                                        selected = profile
                                        error = nil
                                    } label: {
                                        HStack(spacing: Theme.S.md) {
                                            ProfileAvatar(userID: profile.id, avatarID: profile.avatarId, size: 40)
                                            Text(profile.displayName)
                                                .font(Theme.F.name)
                                                .foregroundStyle(Theme.C.text)
                                            Spacer()
                                            Image(systemName: selected?.id == profile.id ? "checkmark.circle.fill" : "circle")
                                                .foregroundStyle(Theme.C.accent)
                                        }
                                        .frame(minHeight: 54)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(sending || deliveredMessage != nil || session.locallyBlockedUserIDs.contains(profile.id))
                                }
                            }
                        }
                        if let selected {
                            Button(L10n.format("发送给 %@", selected.displayName)) {
                                Task { await send(to: selected) }
                            }
                            .buttonStyle(OutlineButtonStyle())
                            .disabled(sending || (deliveredMessage == nil && session.locallyBlockedUserIDs.contains(selected.id)))
                        }
                        if sending { ProgressView() }
                    }
                    if let error {
                        Text(error).font(Theme.F.caption).foregroundStyle(Theme.C.danger)
                    }
                }
            }
            .padding(Theme.S.xl)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.C.bg)
            .navigationTitle("选择同频好友")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }.disabled(sending)
                }
            }
        }
        .interactiveDismissDisabled(sending)
        .task { await load() }
        .onChange(of: session.me?.id) { _, newOwnerID in
            if newOwnerID != ownerID { dismiss() }
        }
    }

    private func load() async {
        profiles = []
        selected = nil
        error = nil
        loading = true
        defer { loading = false }
        guard let owner = session.me?.id, let currentToken = TokenStore.token else {
            dismiss()
            return
        }
        ownerID = owner
        token = currentToken
        do {
            let companions = try await API.shared.companions().companions
            guard isCurrent(ownerID: owner, token: currentToken) else { return }
            profiles = companions.filter { $0.id != owner && !session.locallyBlockedUserIDs.contains($0.id) }
        } catch {
            guard isCurrent(ownerID: owner, token: currentToken) else { return }
            self.error = error.localizedDescription
        }
    }

    private func isCurrent(ownerID: Int, token: String) -> Bool {
        session.me?.id == ownerID && TokenStore.token == token && !Task.isCancelled
    }

    private func send(to profile: PublicProfile) async {
        guard !sending, !sent, let ownerID, let token,
              isCurrent(ownerID: ownerID, token: token),
              deliveredMessage != nil || !session.locallyBlockedUserIDs.contains(profile.id) else { return }
        sending = true
        error = nil
        defer { sending = false }
        do {
            let message: ChatMessage
            if let deliveredMessage {
                // The server already accepted it; retry only local persistence.
                message = deliveredMessage
            } else {
                let detail = try await API.shared.post(id: reference.postID)
                guard isCurrent(ownerID: ownerID, token: token) else { return }
                guard reference.canBeShared(from: detail.post),
                      !session.locallyBlockedUserIDs.contains(detail.post.userId) else {
                    throw APIError.server(L10n.string("这条片刻或附件已无法查看"))
                }
                try await ChatLocalStore.shared.saveProfile(profile, ownerID: ownerID)
                guard isCurrent(ownerID: ownerID, token: token),
                      !session.locallyBlockedUserIDs.contains(profile.id) else { return }
                message = try await API.shared.sendMessage(to: profile.id, content: reference.messageText, clientID: clientID)
                guard isCurrent(ownerID: ownerID, token: token) else { return }
                deliveredMessage = message
            }
            try await ChatLocalStore.shared.save(message, ownerID: ownerID, peerID: profile.id)
            guard isCurrent(ownerID: ownerID, token: token) else { return }
            sent = true
        } catch {
            guard isCurrent(ownerID: ownerID, token: token) else { return }
            self.error = error.localizedDescription
        }
    }
}

struct SharedMomentCard: View {
    let reference: SharedMomentReference
    @State private var showingOriginal = false

    var body: some View {
        Button { showingOriginal = true } label: {
            HStack(spacing: 12) {
                Image(systemName: reference.icon)
                    .font(.system(size: 24))
                    .foregroundStyle(Theme.C.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text(reference.previewText).font(Theme.F.name)
                    Text("查看原片刻")
                        .font(Theme.F.tiny)
                        .foregroundStyle(Theme.C.textMuted)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12))
            }
            .foregroundStyle(Theme.C.text)
            .padding(Theme.S.md)
            .background(Theme.C.surfaceMuted, in: RoundedRectangle(cornerRadius: Theme.R.button))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fullScreenCover(isPresented: $showingOriginal) {
            switch reference.attachment {
            case .post:
                NavigationStack {
                    PostDetailView(postId: reference.postID, source: .encounter, allowCachedContent: false)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("关闭") { showingOriginal = false }
                            }
                        }
                }
            case .image, .video:
                SharedMomentMediaScreen(reference: reference)
            }
        }
    }
}

private struct SharedMomentMediaScreen: View {
    let reference: SharedMomentReference
    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var video: PostVideo?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                FullScreenPostImage(image: image, allowsShare: false)
            } else if let video {
                PostVideoPlayerScreen(postID: reference.postID, video: video, allowsShare: false)
            } else {
                ZStack {
                    Theme.C.bg.ignoresSafeArea()
                    if failed {
                        Text("这条片刻或附件已无法查看")
                            .foregroundStyle(Theme.C.textMuted)
                    } else {
                        ProgressView()
                    }
                }
                .overlay(alignment: .topTrailing) {
                    Button("关闭") { dismiss() }.padding(Theme.S.xl)
                }
            }
        }
        .task(id: session.me?.id) { await load() }
    }

    private func load() async {
        image = nil
        video = nil
        failed = false
        guard let owner = session.me?.id, let token = TokenStore.token else {
            failed = true
            return
        }
        do {
            let detail = try await API.shared.post(id: reference.postID)
            guard session.me?.id == owner, TokenStore.token == token, !Task.isCancelled else { return }
            guard reference.matches(detail.post), !session.locallyBlockedUserIDs.contains(detail.post.userId) else {
                failed = true
                return
            }
            switch reference.attachment {
            case .post: failed = true
            case .image(let id):
                let data = try await API.shared.postImageData(postID: reference.postID, imageID: id)
                guard session.me?.id == owner, TokenStore.token == token, !Task.isCancelled else { return }
                image = TanzhenImageDecoder.decode(data, maximumPixelSize: 2_560)
                failed = image == nil
            case .video:
                video = detail.post.video
                failed = video == nil
            }
        } catch {
            guard session.me?.id == owner, TokenStore.token == token, !Task.isCancelled else { return }
            failed = true
        }
    }
}

/// 苹果相册式全屏看图：双指捏合/双击缩放（UIScrollView 原生逻辑）、
/// 放大后拖动平移、下滑跟手缩小关闭（背景渐隐、松手关闭或回弹）、
/// 左上返回箭头、底部工具栏分享/收藏/删除（按场景传入，nil 则不显示）。
/// 阅后即焚图片调用方不传分享/收藏/删除，保持原禁令。
struct FullScreenPostImage: View {
    let image: UIImage
    /// 阅后即焚图片必须传 false。普通图片仅在调用方提供站内分享操作时显示按钮。
    var allowsShare: Bool = true
    var onShare: (() -> Void)? = nil
    var isFavorite: Bool? = nil
    var onToggleFavorite: (() -> Void)? = nil
    var onDelete: (() -> Void)? = nil
    var deleteMessage: String? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var zoomScale: CGFloat = 1
    @State private var dragOffset: CGSize = .zero
    @State private var isDismissing = false
    @State private var showDeleteConfirm = false

    private var dragProgress: CGFloat {
        min(abs(dragOffset.height) / 320, 1)
    }

    var body: some View {
        ZStack {
            // 苹果相册式：盖子底色透明（presentationBackground），
            // 下滑时暖白底渐隐透出的是原来的页面，不是盖子底色。
            Theme.C.bg.opacity(isDismissing ? 0 : 1 - dragProgress * 0.85).ignoresSafeArea()
            ZoomableImageView(image: image, zoomScale: $zoomScale)
                .scaleEffect(1 - dragProgress * 0.18)
                .offset(dragOffset)
                .opacity(isDismissing ? 0 : 1)
                .simultaneousGesture(dismissDrag)
        }
        .presentationBackground(.clear)
        .overlay(alignment: .topLeading) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.C.text)
                    .frame(width: 44, height: 44)
                    .background(Theme.C.surface.opacity(0.88), in: Circle())
                    .overlay {
                        Circle().stroke(Theme.C.border, lineWidth: 1)
                    }
                    .shadow(color: Theme.C.text.opacity(0.08), radius: 6, y: 2)
                    .contentShape(Circle())
            }
            .padding(.leading, 16)
            .padding(.top, 8)
            .opacity(isDismissing ? 0 : 1 - dragProgress)
            .accessibilityLabel("返回")
        }
        .overlay(alignment: .bottom) {
            if (allowsShare && onShare != nil) || isFavorite != nil || onDelete != nil {
                bottomBar.opacity(isDismissing ? 0 : 1 - dragProgress)
            }
        }
        .confirmationDialog("删除这张图片？", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                onDelete?()
                dismiss()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(deleteMessage ?? L10n.string("只会从你的记录中删除这张图片。"))
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 0) {
            if allowsShare, let onShare {
                barButton("square.and.arrow.up", label: "分享", action: onShare)
            }
            if let isFavorite, let onToggleFavorite {
                barButton(isFavorite ? "star.fill" : "star", label: isFavorite ? "取消收藏" : "收藏") {
                    onToggleFavorite()
                }
            }
            if onDelete != nil {
                barButton("trash", label: "删除") { showDeleteConfirm = true }
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 10)
        .background(Theme.C.surface.opacity(0.92), in: Capsule())
        .overlay {
            Capsule().stroke(Theme.C.border, lineWidth: 1)
        }
        .shadow(color: Theme.C.text.opacity(0.08), radius: 8, y: 2)
        .padding(.bottom, 18)
    }

    private func barButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 21, weight: .regular))
                .foregroundStyle(Theme.C.text)
                .frame(width: 64, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// 未放大时下滑（或上滑）跟手关闭；放大状态下拖动归 UIScrollView 平移，不抢。
    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard zoomScale <= 1.01,
                      abs(value.translation.height) > abs(value.translation.width)
                else { return }
                dragOffset = value.translation
            }
            .onEnded { value in
                guard zoomScale <= 1.01, !isDismissing else { return }
                let predicted = value.predictedEndTranslation.height
                if abs(value.translation.height) > 110 || abs(predicted) > 260 {
                    // 顺手指方向继续滑走淡出，再无动画关闭：
                    // 不让系统把整个盖子再滑第二次。
                    let direction: CGFloat = (abs(predicted) > abs(value.translation.height)
                        ? predicted : value.translation.height) >= 0 ? 1 : -1
                    withAnimation(.easeOut(duration: 0.24)) {
                        dragOffset = CGSize(
                            width: value.translation.width,
                            height: direction * (abs(value.translation.height) + 260)
                        )
                        isDismissing = true
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) {
                        var transaction = Transaction()
                        transaction.disablesAnimations = true
                        withTransaction(transaction) { dismiss() }
                    }
                } else {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        dragOffset = .zero
                    }
                }
            }
    }
}

/// UIScrollView 原生缩放：双指捏合、双击放大/还原、放大后拖动平移、居中。
private struct ZoomableImageView: UIViewRepresentable {
    let image: UIImage
    @Binding var zoomScale: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(zoomScale: $zoomScale) }

    func makeUIView(context: Context) -> ZoomScrollView {
        let scrollView = ZoomScrollView()
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 5
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.backgroundColor = .clear
        scrollView.contentInsetAdjustmentBehavior = .never

        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        scrollView.addSubview(imageView)
        context.coordinator.imageView = imageView

        scrollView.onLayout = { [weak scrollView] in
            guard let scrollView, let imageView = context.coordinator.imageView else { return }
            let bounds = scrollView.bounds.size
            guard bounds.width > 0, bounds.height > 0,
                  context.coordinator.lastBoundsSize != bounds else { return }
            context.coordinator.lastBoundsSize = bounds
            imageView.frame = CGRect(origin: .zero, size: bounds)
            scrollView.contentSize = bounds
            context.coordinator.centerImage(in: scrollView)
        }
        let doubleTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleDoubleTap(_:))
        )
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)
        return scrollView
    }

    func updateUIView(_ scrollView: ZoomScrollView, context: Context) {
        guard let imageView = context.coordinator.imageView else { return }
        if imageView.image !== image {
            imageView.image = image
            scrollView.zoomScale = 1
        }
        let bounds = scrollView.bounds.size
        guard bounds.width > 0, bounds.height > 0 else { return }
        if context.coordinator.lastBoundsSize != bounds {
            context.coordinator.lastBoundsSize = bounds
            imageView.frame = CGRect(origin: .zero, size: bounds)
            scrollView.contentSize = bounds
            context.coordinator.centerImage(in: scrollView)
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        @Binding var zoomScale: CGFloat
        weak var imageView: UIImageView?
        var lastBoundsSize: CGSize = .zero

        init(zoomScale: Binding<CGFloat>) { _zoomScale = zoomScale }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            zoomScale = scrollView.zoomScale
            centerImage(in: scrollView)
        }

        func centerImage(in scrollView: UIScrollView) {
            guard let imageView else { return }
            let bounds = scrollView.bounds.size
            let content = scrollView.contentSize
            imageView.center = CGPoint(
                x: max(content.width, bounds.width) / 2,
                y: max(content.height, bounds.height) / 2
            )
        }

        @objc func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
            guard let scrollView = recognizer.view as? UIScrollView else { return }
            if scrollView.zoomScale > scrollView.minimumZoomScale + 0.01 {
                scrollView.setZoomScale(scrollView.minimumZoomScale, animated: true)
            } else {
                let point = recognizer.location(in: imageView)
                let target: CGFloat = 2.5
                let size = CGSize(
                    width: scrollView.bounds.width / target,
                    height: scrollView.bounds.height / target
                )
                scrollView.zoom(
                    to: CGRect(
                        x: point.x - size.width / 2,
                        y: point.y - size.height / 2,
                        width: size.width,
                        height: size.height
                    ),
                    animated: true
                )
            }
        }
    }
}

private final class ZoomScrollView: UIScrollView {
    var onLayout: (() -> Void)?
    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}

private struct ProtectedPostImage: View {
    enum Layout: Equatable {
        case single
        case grid
    }

    @StateObject private var loader: PostImageLoader
    private let layout: Layout
    private let expanded: Bool
    private let onTap: (UIImage) -> Void

    init(postID: Int, imageID: Int, layout: Layout, expanded: Bool = false, onTap: @escaping (UIImage) -> Void) {
        _loader = StateObject(wrappedValue: PostImageLoader(postID: postID, imageID: imageID))
        self.layout = layout
        self.expanded = expanded
        self.onTap = onTap
    }

    var body: some View {
        if layout == .single {
            // 设计稿 .moment-media：统一长方形裁切（350×193，详情 350×219），
            // 不按原图比例撑高列表；点开全屏才是原规格。
            singleContent
                .aspectRatio(350.0 / (expanded ? 219.0 : 193.0), contentMode: .fit)
        } else {
            GeometryReader { proxy in
                gridContent(size: proxy.size)
            }
        }
    }


    private var singleContent: some View {
        ZStack {
            Theme.C.accentSoft
            if let image = loader.image {
                GeometryReader { proxy in
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                }
            } else if loader.failed {
                Image(systemName: "photo")
                    .foregroundStyle(Theme.C.textMuted)
            } else {
                ProgressView()
            }
        }
        .clipped()
        .task { await loader.load() }
        .contentShape(Rectangle())
        .onTapGesture {
            if let image = loader.image { onTap(image) }
        }
    }

    private func gridContent(size: CGSize) -> some View {
        ZStack {
            Theme.C.accentSoft
            if let image = loader.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
            } else if loader.failed {
                Image(systemName: "photo")
                    .foregroundStyle(Theme.C.textMuted)
            } else {
                ProgressView()
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .task { await loader.load() }
        .contentShape(Rectangle())
        .onTapGesture {
            if let image = loader.image { onTap(image) }
        }
    }
}

@MainActor
private final class PostImageLoader: ObservableObject {
    @Published var image: UIImage?
    @Published var failed = false

    private let postID: Int
    private let imageID: Int
    private var loading = false

    init(postID: Int, imageID: Int) {
        self.postID = postID
        self.imageID = imageID
        image = postImageMemoryCache.object(
            forKey: PostImageRepository.key(postID: postID, imageID: imageID) as NSString
        )
    }

    func load() async {
        guard image == nil, !loading else { return }
        loading = true
        failed = false
        defer { loading = false }

        do {
            let loaded = try await PostImageRepository.shared.image(postID: postID, imageID: imageID)
            guard !Task.isCancelled else { return }
            image = loaded
            failed = false
        } catch {
            // 不清空已经显示的内容；视图下次出现时允许重新请求。
            failed = image == nil
        }
    }
}

/// 内存命中需要能在 View 初始化时同步取得；NSCache 的访问是线程安全的。
private let postImageMemoryCache: NSCache<NSString, UIImage> = {
    let cache = NSCache<NSString, UIImage>()
    cache.countLimit = 40
    cache.totalCostLimit = 96 * 1_024 * 1_024
    return cache
}()

enum PostImageDiskCache {
    static func currentURL(forKey key: String, in directory: URL) -> URL {
        directory.appendingPathComponent("\(key).image")
    }

    static func legacyURL(forKey key: String, in directory: URL) -> URL {
        directory.appendingPathComponent("\(key).jpg")
    }

    static func image(forKey key: String, in directory: URL) -> UIImage? {
        let currentURL = currentURL(forKey: key, in: directory)
        if let data = try? Data(contentsOf: currentURL, options: .mappedIfSafe),
           let image = TanzhenImageDecoder.decode(data, maximumPixelSize: 2_560) {
            return image
        }

        let legacyURL = legacyURL(forKey: key, in: directory)
        guard let data = try? Data(contentsOf: legacyURL, options: .mappedIfSafe),
              let image = TanzhenImageDecoder.decode(data, maximumPixelSize: 2_560) else {
            return nil
        }

        // 旧版本使用 .jpg；保留原文件，并复制为当前缓存名，避免再次依赖网络。
        try? data.write(to: currentURL, options: [.atomic, .completeFileProtectionUnlessOpen])
        return image
    }
}

actor PostImageRepository {
    static let shared = PostImageRepository()

    private let cacheDirectory: URL
    private var loads: [String: Task<UIImage, Error>] = [:]

    init() {
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(TanzhenEnvironment.localName("PostImages"), isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        cacheDirectory = directory
    }

    /// 内存同步命中：视图初始化时直接拿到图，不闪占位/默认图。
    nonisolated static func cachedImage(postID: Int, imageID: Int) -> UIImage? {
        postImageMemoryCache.object(forKey: key(postID: postID, imageID: imageID) as NSString)
    }

    func image(postID: Int, imageID: Int, guestVisible: Bool = false) async throws -> UIImage {
        let key = Self.key(postID: postID, imageID: imageID)
        if let cached = postImageMemoryCache.object(forKey: key as NSString) {
            return cached
        }
        if let load = loads[key] {
            return try await load.value
        }

        let fileURL = PostImageDiskCache.currentURL(forKey: key, in: cacheDirectory)
        let load = Task {
            if let image = PostImageDiskCache.image(forKey: key, in: cacheDirectory) {
                return image
            }

            let data = guestVisible
                ? try await API.shared.guestPostImage(postID: postID, imageID: imageID)
                : try await API.shared.postImageData(postID: postID, imageID: imageID)
            guard let image = TanzhenImageDecoder.decode(data, maximumPixelSize: 2_560) else {
                throw APIError.decoding
            }
            try? data.write(to: fileURL, options: [.atomic, .completeFileProtectionUnlessOpen])
            return image
        }
        loads[key] = load

        do {
            let image = try await load.value
            postImageMemoryCache.setObject(
                image,
                forKey: key as NSString,
                cost: TanzhenImageDecoder.memoryCost(of: image)
            )
            loads[key] = nil
            return image
        } catch {
            loads[key] = nil
            throw error
        }
    }

    func videoPoster(postID: Int, videoID: Int) async throws -> UIImage {
        let key = "poster-\(postID)-\(videoID)"
        if let cached = postImageMemoryCache.object(forKey: key as NSString) { return cached }
        if let load = loads[key] { return try await load.value }
        let fileURL = PostImageDiskCache.currentURL(forKey: key, in: cacheDirectory)
        let load = Task {
            if let image = PostImageDiskCache.image(forKey: key, in: cacheDirectory) { return image }
            let data = try await API.shared.postVideoPosterData(postID: postID, videoID: videoID)
            guard let image = TanzhenImageDecoder.decode(data, maximumPixelSize: 1_280) else {
                throw APIError.decoding
            }
            try? data.write(to: fileURL, options: [.atomic, .completeFileProtectionUnlessOpen])
            return image
        }
        loads[key] = load
        do {
            let image = try await load.value
            postImageMemoryCache.setObject(image, forKey: key as NSString,
                                           cost: TanzhenImageDecoder.memoryCost(of: image))
            loads[key] = nil
            return image
        } catch { loads[key] = nil; throw error }
    }

    nonisolated static func cachedVideoPoster(postID: Int, videoID: Int) -> UIImage? {
        postImageMemoryCache.object(forKey: "poster-\(postID)-\(videoID)" as NSString)
    }

    nonisolated static func key(postID: Int, imageID: Int) -> String {
        "\(postID)-\(imageID)"
    }
}
