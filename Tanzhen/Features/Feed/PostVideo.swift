import AVFoundation
import AVKit
import Combine
import CoreTransferable
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 片刻视频的前端硬限制，与服务端约定一致：60 秒 / 50MB。
/// 校验在选片时就做，超限直接提示，不等上传到一半才失败。
enum PostVideoLimits {
    static let maxDurationSeconds: Double = 60
    static let maxBytes: Int64 = 50 * 1_024 * 1_024

    static func validationMessage(durationSeconds: Double, fileSize: Int64) -> String? {
        if !durationSeconds.isFinite || durationSeconds <= 0 {
            return L10n.string("这段视频读不出来，请换一段")
        }
        if durationSeconds > maxDurationSeconds {
            return L10n.string("视频请控制在 60 秒以内")
        }
        if fileSize <= 0 {
            return L10n.string("这段视频读不出来，请换一段")
        }
        if fileSize > maxBytes {
            return L10n.string("视频请控制在 50MB 以内")
        }
        return nil
    }

    static func durationText(seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// PhotosPicker 选中的视频文件。系统给的是临时文件，必须先拷到自己的临时目录，
/// 否则选择器关闭后文件就可能被回收。
struct PickedVideoFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("tanzhen-picked-\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: destination)
            return PickedVideoFile(url: destination)
        }
    }
}

/// 已选好、校验通过、待发布的视频。
struct PreparedPostVideo: Identifiable {
    let id = UUID()
    let sourceURL: URL
    let durationSeconds: Double
    let fileSize: Int64
    let width: Int?
    let height: Int?
    let poster: UIImage?

    var posterJPEG: Data? {
        poster?.jpegData(compressionQuality: 0.8)
    }
}

enum PostVideoPreparer {
    /// 读取时长、大小、尺寸和封面帧，并做 60 秒 / 50MB 校验。
    /// 校验不通过时抛出的错误信息可以直接展示给用户。
    static func prepare(url: URL) async throws -> PreparedPostVideo {
        let probe = try await probe(url: url)
        if let message = PostVideoLimits.validationMessage(
            durationSeconds: probe.durationSeconds,
            fileSize: probe.fileSize
        ) {
            throw APIError.server(message)
        }
        let poster = await posterImage(url: url)
        return PreparedPostVideo(
            sourceURL: url,
            durationSeconds: probe.durationSeconds,
            fileSize: probe.fileSize,
            width: probe.width,
            height: probe.height,
            poster: poster
        )
    }

    struct Probe {
        let durationSeconds: Double
        let fileSize: Int64
        let width: Int?
        let height: Int?
    }

    static func probe(url: URL) async throws -> Probe {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        let seconds = CMTimeGetSeconds(duration)
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let fileSize = (attributes?[.size] as? NSNumber)?.int64Value ?? 0

        var width: Int?
        var height: Int?
        if let track = try? await asset.loadTracks(withMediaType: .video).first {
            let naturalSize = try? await track.load(.naturalSize)
            let transform = try? await track.load(.preferredTransform)
            if let naturalSize {
                let displaySize = naturalSize.applying(transform ?? .identity)
                let w = Int(abs(displaySize.width).rounded())
                let h = Int(abs(displaySize.height).rounded())
                if w > 0, h > 0 {
                    width = w
                    height = h
                }
            }
        }
        return Probe(durationSeconds: seconds, fileSize: fileSize, width: width, height: height)
    }

    static func posterImage(url: URL) async -> UIImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 800, height: 800)
        let time = CMTime(seconds: 0.1, preferredTimescale: 600)
        guard let result = try? await generator.image(at: time) else { return nil }
        return UIImage(cgImage: result.image)
    }

    /// 中等质量压缩为 MP4（moov 前置，方便服务端流式播放）。
    /// onProgress 回调 0...1；失败抛错，调用方保留草稿让用户重试。
    static func compress(
        sourceURL: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let asset = AVURLAsset(url: sourceURL)
        guard let session = AVAssetExportSession(
            asset: asset,
            presetName: AVAssetExportPresetMediumQuality
        ) else {
            throw APIError.server(L10n.string("这段视频没能压缩，请换一段"))
        }
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("tanzhen-video-\(UUID().uuidString).mp4")
        session.outputURL = outputURL
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true

        let progressTask = Task {
            while !Task.isCancelled {
                onProgress(Double(session.progress))
                if session.status == .completed || session.status == .failed || session.status == .cancelled {
                    break
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        defer { progressTask.cancel() }

        await withCheckedContinuation { continuation in
            session.exportAsynchronously {
                continuation.resume()
            }
        }

        guard session.status == .completed else {
            try? FileManager.default.removeItem(at: outputURL)
            throw APIError.server(L10n.string("这段视频没能压缩，请换一段"))
        }
        onProgress(1)
        return outputURL
    }
}

/// 遇见卡片 / 详情里的视频。
/// 设计稿 .moment-media：列表里统一长方形裁切（350×193，详情 350×219），
/// 点开后用苹果原生播放器全屏按原规格播放。
/// 刻意不做：自动播放、自动连播、播放数、点赞数。
struct PostVideoView: View {
    let postID: Int
    let video: PostVideo
    var expanded = false
    var allowsShare = false

    @EnvironmentObject private var session: Session
    @State private var poster: UIImage?
    @State private var showingPlayer = false
    @State private var showingShare = false

    private var shareReference: SharedMomentReference? {
        guard allowsShare, session.me != nil else { return nil }
        return SharedMomentReference(postID: postID, attachment: .video(video.id))
    }

    var body: some View {
        ZStack {
            Theme.C.surfaceMuted

            if let poster {
                GeometryReader { proxy in
                    Image(uiImage: poster)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                }
            }

            Image(systemName: "play.circle.fill")
                .font(.system(size: 52))
                .foregroundStyle(.white.opacity(0.92), Color.black.opacity(0.25))
                .shadow(color: .black.opacity(0.2), radius: 6, y: 2)

            VStack {
                HStack {
                    Text(L10n.string(video.category.label))
                        .font(Theme.F.tiny)
                        .foregroundStyle(.white)
                        .padding(.vertical, 3)
                        .padding(.horizontal, 8)
                        .background(Color.black.opacity(0.45))
                        .clipShape(Capsule())
                    Spacer()
                }
                Spacer()
                if let durationMs = video.durationMs, durationMs > 0 {
                    HStack {
                        Spacer()
                        Text(PostVideoLimits.durationText(seconds: Double(durationMs) / 1_000))
                            .font(Theme.F.tiny)
                            .foregroundStyle(.white)
                            .padding(.vertical, 3)
                            .padding(.horizontal, 8)
                            .background(Color.black.opacity(0.45))
                            .clipShape(Capsule())
                    }
                }
            }
            .padding(Theme.S.sm)
        }
        .aspectRatio(350.0 / (expanded ? 219.0 : 193.0), contentMode: .fit)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: Theme.R.button, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { showingPlayer = true }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("播放视频")
        .accessibilityAddTraits(.isButton)
        .overlay(alignment: .topTrailing) {
            if shareReference != nil {
                Button { showingShare = true } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.45), in: Circle())
                }
                .padding(Theme.S.sm)
                .buttonStyle(.plain)
                .accessibilityLabel("分享视频")
            }
        }
        .task(id: video.id) { await loadPoster() }
        .fullScreenCover(isPresented: $showingPlayer) {
            PostVideoPlayerScreen(postID: postID, video: video, allowsShare: allowsShare)
        }
        .sheet(isPresented: $showingShare) {
            if let shareReference { MomentShareSheet(reference: shareReference) }
        }
    }

    private func loadPoster() async {
        guard poster == nil, video.hasPoster != false else { return }
        if let cached = PostImageRepository.cachedVideoPoster(postID: postID, videoID: video.id) {
            poster = cached
            return
        }
        guard let loaded = try? await PostImageRepository.shared.videoPoster(postID: postID, videoID: video.id),
              !Task.isCancelled else { return }
        poster = loaded
    }
}

/// 苹果原生播放器全屏页：原规格、系统控制条，播完停住不连播。
struct PostVideoPlayerScreen: View {
    let postID: Int
    let video: PostVideo
    var allowsShare = false
    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var failed = false
    @State private var resourceLoader: PostVideoResourceLoader?
    @State private var showingShare = false

    private var shareReference: SharedMomentReference? {
        guard allowsShare, session.me != nil else { return nil }
        return SharedMomentReference(postID: postID, attachment: .video(video.id))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let player {
                VideoPlayer(player: player)
                    .ignoresSafeArea()
            } else if failed {
                VStack(spacing: Theme.S.md) {
                    Text("视频暂时打不开")
                        .font(Theme.F.body)
                        .foregroundStyle(.white)
                    Button("重试") { Task { await prepare() } }
                        .buttonStyle(OutlineButtonStyle())
                }
            } else {
                ProgressView().tint(.white)
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .padding(24)
            .accessibilityLabel("关闭")
        }
        .overlay(alignment: .topLeading) {
            if shareReference != nil {
                Button {
                    player?.pause()
                    showingShare = true
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.white.opacity(0.16), in: Circle())
                }
                .buttonStyle(.plain)
                .padding(24)
                .accessibilityLabel("分享视频")
            }
        }
        .sheet(isPresented: $showingShare) {
            if let shareReference { MomentShareSheet(reference: shareReference) }
        }
        .task { await prepare() }
        .onReceive(
            player?.currentItem?.publisher(for: \.status).eraseToAnyPublisher()
                ?? Just(AVPlayerItem.Status.unknown).eraseToAnyPublisher()
        ) { status in
            if status == .failed {
                closePlayback()
                failed = true
            }
        }
        .onDisappear { closePlayback() }
    }

    private func prepare() async {
        failed = false
        guard let media = await API.shared.postVideoPlayback(postID: postID, videoID: video.id) else {
            failed = true
            return
        }
        guard !Task.isCancelled else { return }
        let loader = PostVideoResourceLoader(media: media)
        guard let asset = loader.makeAsset() else {
            failed = true
            return
        }
        resourceLoader = loader
        let item = AVPlayerItem(asset: asset)
        let newPlayer = AVPlayer(playerItem: item)
        newPlayer.actionAtItemEnd = .pause
        player = newPlayer
        // 声音只在用户主动点开后开启。
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        newPlayer.play()
    }

    private func closePlayback() {
        player?.pause()
        player = nil
        resourceLoader?.cancel()
        resourceLoader = nil
    }
}

struct PostVideoContentRange: Equatable {
    let start: Int64
    let end: Int64
    let total: Int64

    init?(_ header: String?) {
        guard let header, header.hasPrefix("bytes ") else { return nil }
        let bounds = header.dropFirst(6).split(separator: "/")
        guard bounds.count == 2, let total = Int64(bounds[1]) else { return nil }
        let offsets = bounds[0].split(separator: "-")
        guard offsets.count == 2, let start = Int64(offsets[0]), let end = Int64(offsets[1]),
              start >= 0, start <= end, end < total else { return nil }
        self.start = start
        self.end = end
        self.total = total
    }
}

private final class PostVideoResourceLoader: NSObject, AVAssetResourceLoaderDelegate {
    private static let session = URLSession(configuration: .ephemeral)
    private let media: AuthorizedMedia
    // AVFoundation calls the delegate on the main queue configured in makeAsset().
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]

    init(media: AuthorizedMedia) {
        self.media = media
    }

    func makeAsset() -> AVURLAsset? {
        guard var components = URLComponents(url: media.url, resolvingAgainstBaseURL: false) else { return nil }
        // The custom scheme hands the requests to the delegate. Only the original HTTPS URL is fetched.
        components.scheme = "tanzhen-video"
        guard let url = components.url else { return nil }
        let asset = AVURLAsset(url: url.appendingPathExtension("mp4"))
        asset.resourceLoader.setDelegate(self, queue: .main)
        return asset
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        let id = ObjectIdentifier(loadingRequest)
        let media = media
        tasks[id] = Task { @MainActor [weak self] in
            defer { self?.tasks.removeValue(forKey: id) }
            do {
                try await Self.load(loadingRequest, media: media)
                if !Task.isCancelled && !loadingRequest.isCancelled { loadingRequest.finishLoading() }
            } catch {
                if !Task.isCancelled && !loadingRequest.isCancelled { loadingRequest.finishLoading(with: error) }
            }
        }
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        tasks.removeValue(forKey: ObjectIdentifier(loadingRequest))?.cancel()
    }

    func cancel() {
        for task in tasks.values { task.cancel() }
        tasks.removeAll()
    }

    private static func load(_ loadingRequest: AVAssetResourceLoadingRequest, media: AuthorizedMedia) async throws {
        guard media.url.scheme == "https", let authorization = media.authorization else {
            throw URLError(.userAuthenticationRequired)
        }
        let dataRequest = loadingRequest.dataRequest
        let start = max(dataRequest?.currentOffset ?? 0, dataRequest?.requestedOffset ?? 0)
        let end: Int64?
        if let dataRequest {
            if dataRequest.requestsAllDataToEndOfResource {
                end = nil
            } else {
                let (limit, overflow) = dataRequest.requestedOffset.addingReportingOverflow(Int64(dataRequest.requestedLength))
                guard !overflow, limit > start else { throw URLError(.badServerResponse) }
                end = limit - 1
            }
        } else {
            end = 0 // Request one byte to discover the full size for a metadata-only load.
        }

        var request = URLRequest(url: media.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        request.setValue("bytes=\(start)-\(end.map(String.init) ?? "")", forHTTPHeaderField: "Range")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let (bytes, response) = try await session.bytes(for: request, delegate: RejectRedirects())
        guard let response = response as? HTTPURLResponse, response.statusCode == 206,
              let range = PostVideoContentRange(response.value(forHTTPHeaderField: "Content-Range")),
              range.start == start, range.end == min(end ?? range.total - 1, range.total - 1) else {
            throw URLError(.badServerResponse)
        }

        if let information = loadingRequest.contentInformationRequest {
            information.contentType = response.mimeType.flatMap { UTType(mimeType: $0)?.identifier }
                ?? UTType.mpeg4Movie.identifier
            information.contentLength = range.total
            information.isByteRangeAccessSupported = true
        }

        let expected = range.end - range.start + 1
        var received: Int64 = 0
        var chunk = Data()
        chunk.reserveCapacity(32 * 1024)
        for try await byte in bytes {
            guard received < expected else { throw URLError(.badServerResponse) }
            received += 1
            if let dataRequest {
                chunk.append(byte)
                if chunk.count == 32 * 1024 {
                    try Task.checkCancellation()
                    dataRequest.respond(with: chunk)
                    chunk.removeAll(keepingCapacity: true)
                }
            }
        }
        try Task.checkCancellation()
        guard received == expected else { throw URLError(.networkConnectionLost) }
        if !chunk.isEmpty { dataRequest?.respond(with: chunk) }
    }

    private final class RejectRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }
}
