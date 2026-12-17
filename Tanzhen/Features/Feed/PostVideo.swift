import AVFoundation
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
/// 刻意不做：自动播放、自动连播、播放数、点赞数。
/// 只有用户轻点才播放（此时才有声音），播完停在封面，不跳下一条。
struct PostVideoView: View {
    let postID: Int
    let video: PostVideo

    @State private var player: AVPlayer?
    @State private var isPlaying = false
    @State private var hasStarted = false
    @State private var poster: UIImage?
    @State private var loadFailed = false

    private var aspectRatio: CGFloat {
        guard let width = video.width, let height = video.height, width > 0, height > 0 else {
            return 16.0 / 9.0
        }
        // 卡片里限制高宽比，竖屏视频不把整屏占满；播放层以填充方式裁切。
        return min(max(CGFloat(width) / CGFloat(height), 0.8), 16.0 / 9.0)
    }

    var body: some View {
        ZStack {
            Theme.C.surfaceMuted

            if let poster, !hasStarted {
                Image(uiImage: poster)
                    .resizable()
                    .scaledToFill()
            }

            if let player {
                PlayerLayerView(player: player)
                    .opacity(hasStarted ? 1 : 0)
            }

            if loadFailed {
                VStack(spacing: Theme.S.sm) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 20))
                    Text("视频暂时打不开，轻点重试")
                        .font(Theme.F.caption)
                }
                .foregroundStyle(Theme.C.textMuted)
            } else if !isPlaying {
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(.white.opacity(0.92), Color.black.opacity(0.25))
                    .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
            }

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
                if !isPlaying, let durationMs = video.durationMs, durationMs > 0 {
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
        .aspectRatio(aspectRatio, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: Theme.R.button, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { togglePlayback() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.string(isPlaying ? "暂停视频" : "播放视频"))
        .accessibilityAddTraits(.isButton)
        .task(id: video.id) { await loadPoster() }
        .onReceive(
            player?.publisher(for: \.timeControlStatus).eraseToAnyPublisher()
                ?? Just(AVPlayer.TimeControlStatus.paused).eraseToAnyPublisher()
        ) { status in
            if status == .playing { hasStarted = true }
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: .AVPlayerItemDidPlayToEndTime,
                object: player?.currentItem
            )
        ) { _ in
            // 播完就停下，回到封面；不连播下一条。
            isPlaying = false
            hasStarted = false
            player?.seek(to: .zero)
        }
        .onDisappear {
            player?.pause()
            isPlaying = false
        }
    }

    private func loadPoster() async {
        guard poster == nil, video.hasPoster != false else { return }
        guard let data = try? await API.shared.postVideoPosterData(postID: postID, videoID: video.id),
              !Task.isCancelled else { return }
        poster = UIImage(data: data)
    }

    private func togglePlayback() {
        if isPlaying {
            player?.pause()
            isPlaying = false
            return
        }
        Task { await play() }
    }

    private func play() async {
        loadFailed = false
        if player == nil {
            guard let media = await API.shared.postVideoPlayback(postID: postID, videoID: video.id) else {
                loadFailed = true
                return
            }
            var options: [String: Any] = [:]
            if let authorization = media.authorization {
                options[AVURLAssetHTTPHeaderFieldsKey] = ["Authorization": authorization]
            }
            let asset = AVURLAsset(url: media.url, options: options)
            let item = AVPlayerItem(asset: asset)
            let newPlayer = AVPlayer(playerItem: item)
            newPlayer.actionAtItemEnd = .pause
            player = newPlayer
        }
        // 声音只在用户主动轻点后开启。
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        player?.play()
        isPlaying = true
    }
}

private struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerLayerUIView {
        let view = PlayerLayerUIView()
        view.player = player
        return view
    }

    func updateUIView(_ uiView: PlayerLayerUIView, context: Context) {
        uiView.player = player
    }
}

private final class PlayerLayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var player: AVPlayer? {
        get { (layer as? AVPlayerLayer)?.player }
        set {
            (layer as? AVPlayerLayer)?.player = newValue
            (layer as? AVPlayerLayer)?.videoGravity = .resizeAspectFill
        }
    }
}
