import SwiftUI
import UIKit

/// 图片通过带 Bearer 凭证的接口读取，不能做成任何人都能访问的公开 URL。
struct PostImagesView: View {
    let postID: Int
    let images: [PostImage]
    /// 详情页设计稿 .expanded .moment-media 高 219，列表里 193；宽按 350 稿面换算比例。
    var expanded = false
    @EnvironmentObject private var session: Session
    @AppStorage(SavedMomentsStore.storageKey) private var savedMoments = Data()
    @State private var selectedImage: FullScreenImage?

    var body: some View {
        Group {
            if images.count == 1, let image = images.first {
                ProtectedPostImage(postID: postID, imageID: image.id, layout: .single, expanded: expanded) { image in
                    selectedImage = FullScreenImage(image: image)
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
                        ProtectedPostImage(postID: postID, imageID: image.id, layout: .grid) { image in
                            selectedImage = FullScreenImage(image: image)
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
            FullScreenPostImage(
                image: selectedImage.image,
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
}

/// 苹果相册式全屏看图：双指捏合/双击缩放（UIScrollView 原生逻辑）、
/// 放大后拖动平移、下滑跟手缩小关闭（背景渐隐、松手关闭或回弹）、
/// 左上返回箭头、底部工具栏分享/收藏/删除（按场景传入，nil 则不显示）。
/// 阅后即焚图片调用方不传分享/收藏/删除，保持原禁令。
struct FullScreenPostImage: View {
    let image: UIImage
    /// 阅后即焚图片必须传 false：分享按钮是导出通道，
    /// 与焚毁承诺冲突；广场/普通慢信/收藏照片保持 true。
    var allowsShare: Bool = true
    var isFavorite: Bool? = nil
    var onToggleFavorite: (() -> Void)? = nil
    var onDelete: (() -> Void)? = nil
    var deleteMessage: String? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var zoomScale: CGFloat = 1
    @State private var dragOffset: CGSize = .zero
    @State private var isDismissing = false
    @State private var showShare = false
    @State private var showDeleteConfirm = false

    private var dragProgress: CGFloat {
        min(abs(dragOffset.height) / 320, 1)
    }

    var body: some View {
        ZStack {
            // 苹果相册式：盖子底色透明（presentationBackground），
            // 下滑时黑底渐隐透出的是原来的页面，不是盖子底色。
            Color.black.opacity(isDismissing ? 0 : 1 - dragProgress * 0.85).ignoresSafeArea()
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
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.16), in: Circle())
                    .contentShape(Circle())
            }
            .padding(.leading, 16)
            .padding(.top, 8)
            .opacity(isDismissing ? 0 : 1 - dragProgress)
            .accessibilityLabel("返回")
        }
        .overlay(alignment: .bottom) {
            if allowsShare || isFavorite != nil || onDelete != nil {
                bottomBar.opacity(isDismissing ? 0 : 1 - dragProgress)
            }
        }
        .sheet(isPresented: $showShare) {
            ActivityShareSheet(items: [image])
                .presentationDetents([.medium, .large])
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
            if allowsShare {
                barButton("square.and.arrow.up", label: "分享") { showShare = true }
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
        .background(.black.opacity(0.45), in: Capsule())
        .padding(.bottom, 18)
    }

    private func barButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 21, weight: .regular))
                .foregroundStyle(.white)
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

private struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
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
