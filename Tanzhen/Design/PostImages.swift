import SwiftUI
import UIKit

/// 图片通过带 Bearer 凭证的接口读取，不能做成任何人都能访问的公开 URL。
struct PostImagesView: View {
    let postID: Int
    let images: [PostImage]
    /// 详情页设计稿 .expanded .moment-media 高 219，列表里 193；宽按 350 稿面换算比例。
    var expanded = false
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
            FullScreenPostImage(image: selectedImage.image)
        }
    }
}

private struct FullScreenImage: Identifiable {
    let id = UUID()
    let image: UIImage
}

private struct FullScreenPostImage: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            // 苹果原生相册式显示：原规格完整呈现，可双指缩放、双击还原。
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .scaleEffect(scale)
                .gesture(
                    MagnificationGesture()
                        .onChanged { value in
                            scale = min(max(lastScale * value, 1), 5)
                        }
                        .onEnded { _ in lastScale = scale }
                )
                .onTapGesture(count: 2) {
                    withAnimation(.easeOut(duration: 0.2)) {
                        scale = scale > 1 ? 1 : 2
                        lastScale = scale
                    }
                }
        }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .padding(24)
        }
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
