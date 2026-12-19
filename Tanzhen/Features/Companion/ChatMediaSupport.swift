import AVFoundation
import PhotosUI
import SwiftUI
import UIKit

struct PendingChatImage: Identifiable, @unchecked Sendable {
    let id = UUID()
    let data: Data
    let image: UIImage
}

enum ChatImagePreparer {
    static let maximumCount = 4

    static func prepare(_ image: UIImage) async -> PendingChatImage? {
        let source = SendableImage(image)
        return await Task.detached(priority: .userInitiated) { () -> PendingChatImage? in
            autoreleasepool {
                guard let data = compressedJPEG(from: source.image), let preview = UIImage(data: data) else {
                    return nil
                }
                return PendingChatImage(data: data, image: preview)
            }
        }.value
    }

    private struct SendableImage: @unchecked Sendable {
        let image: UIImage

        init(_ image: UIImage) {
            self.image = image
        }
    }

    static func prepare(_ item: PhotosPickerItem) async -> PendingChatImage? {
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data)
        else { return nil }
        return await prepare(image)
    }

    static func compressedJPEG(from image: UIImage) -> Data? {
        // 与片刻图片保持同一隐私和流量边界：转成 JPEG 会去掉原始文件中的位置等元数据。
        let maximumDimension: CGFloat = 1_600
        let pixelSize = CGSize(
            width: image.size.width * image.scale,
            height: image.size.height * image.scale
        )
        let longest = max(pixelSize.width, pixelSize.height)
        guard longest > 0 else { return nil }
        let scale = min(1, maximumDimension / longest)
        let size = CGSize(width: pixelSize.width * scale, height: pixelSize.height * scale)
        var working = render(image, at: size)
        let byteLimit = 600 * 1_024

        for _ in 0..<5 {
            for quality in [0.78, 0.68, 0.58, 0.48] {
                if let data = working.jpegData(compressionQuality: quality), data.count <= byteLimit {
                    return data
                }
            }

            let nextSize = CGSize(width: working.size.width * 0.75, height: working.size.height * 0.75)
            guard nextSize.width >= 1, nextSize.height >= 1 else { return nil }
            let source = working
            working = render(source, at: nextSize)
        }
        return nil
    }

    private static func render(_ image: UIImage, at size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        // 这里的 points 就是输出 pixels，避免在 2x/3x 屏幕上又把图片放大。
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

enum ChatCameraAccess {
    @MainActor
    static var isAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    static func request() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .video)
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }
}

struct ChatCameraPicker: UIViewControllerRepresentable {
    let onImage: (UIImage) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let controller = UIImagePickerController()
        controller.sourceType = .camera
        controller.cameraCaptureMode = .photo
        controller.allowsEditing = false
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let parent: ChatCameraPicker

        init(parent: ChatCameraPicker) {
            self.parent = parent
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            guard let image = info[.originalImage] as? UIImage else {
                parent.onCancel()
                return
            }
            parent.onImage(image)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.onCancel()
        }
    }
}

struct ChatImagesBubble: View {
    let ownerID: Int
    let peerID: Int
    let images: [ChatImageAttachment]
    let width: CGFloat
    let onImageTap: (UIImage, String) -> Void

    private var gridCellWidth: CGFloat {
        (width - Theme.S.sm) / 2
    }

    var body: some View {
        Group {
            if images.count == 1, let image = images.first {
                ProtectedChatImage(ownerID: ownerID, peerID: peerID, attachmentID: image.id) { loadedImage in
                    onImageTap(loadedImage, image.id)
                }
                .frame(width: width, height: width * 0.77)
            } else {
                LazyVGrid(
                    columns: [
                        GridItem(.fixed(gridCellWidth), spacing: Theme.S.sm),
                        GridItem(.fixed(gridCellWidth), spacing: Theme.S.sm),
                    ],
                    spacing: Theme.S.sm
                ) {
                    ForEach(images.prefix(ChatImagePreparer.maximumCount)) { image in
                        ProtectedChatImage(ownerID: ownerID, peerID: peerID, attachmentID: image.id) { loadedImage in
                            onImageTap(loadedImage, image.id)
                        }
                        .frame(width: gridCellWidth, height: gridCellWidth)
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous))
    }
}

/// 慢信全屏看图统一走相册式查看器；默认无分享/收藏/删除
/// （阅后即焚图片保持禁令），普通慢信由 ChatView 传入三项动作。
struct FullScreenChatImageView: View {
    let image: UIImage
    /// 默认没有分享入口；普通慢信提供应用内转发动作。
    var onShare: (() -> Void)? = nil
    var isFavorite: Bool? = nil
    var onToggleFavorite: (() -> Void)? = nil
    var onDelete: (() -> Void)? = nil

    var body: some View {
        FullScreenPostImage(
            image: image,
            allowsShare: onShare != nil,
            onShare: onShare,
            isFavorite: isFavorite,
            onToggleFavorite: onToggleFavorite,
            onDelete: onDelete,
            deleteMessage: L10n.string("只会从你的记录中删除这张图片，对方仍然可以看到。")
        )
    }
}

private struct ProtectedChatImage: View {
    @StateObject private var loader: ChatImageLoader
    let onTap: (UIImage) -> Void

    init(ownerID: Int, peerID: Int, attachmentID: String, onTap: @escaping (UIImage) -> Void) {
        _loader = StateObject(wrappedValue: ChatImageLoader(
            ownerID: ownerID,
            peerID: peerID,
            attachmentID: attachmentID
        ))
        self.onTap = onTap
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Theme.C.accentSoft
                if let image = loader.image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .allowsHitTesting(false)
                } else if loader.failed {
                    Button { Task { await loader.retry() } } label: {
                        VStack(spacing: Theme.S.xs) {
                            Image(systemName: "arrow.clockwise")
                            Text("重试").font(Theme.F.tiny)
                        }
                        .foregroundStyle(Theme.C.textMuted)
                    }
                    .accessibilityLabel("重新加载图片")
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 20, weight: .regular))
                        .foregroundStyle(Theme.C.textMuted)
                        .frame(width: 24, height: 24)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .contentShape(.interaction, Rectangle())
            .onTapGesture {
                if let image = loader.image { onTap(image) }
            }
        }
        .task { await loader.load() }
    }
}

@MainActor
final class ChatImageLoader: ObservableObject {
    private static let cache = NSCache<NSString, UIImage>()

    /// 阅后即焚焚毁时清掉内存里的图片缓存，文件删了缓存里也不能留。
    /// 由主线程的 ChatVM 在焚毁落盘后调用。
    static func evictCachedImages(
        ownerID: Int,
        peerID: Int,
        attachmentIDs: [String]
    ) {
        for attachmentID in attachmentIDs {
            cache.removeObject(forKey: "\(ownerID)-\(peerID)-\(attachmentID)" as NSString)
        }
    }

    @Published var image: UIImage?
    @Published var failed = false

    private let ownerID: Int
    private let peerID: Int
    private let attachmentID: String

    init(ownerID: Int, peerID: Int, attachmentID: String) {
        self.ownerID = ownerID
        self.peerID = peerID
        self.attachmentID = attachmentID
    }

    func load() async {
        guard image == nil, !failed else { return }
        let key = "\(ownerID)-\(peerID)-\(attachmentID)" as NSString
        if let cached = Self.cache.object(forKey: key) {
            image = cached
            return
        }

        do {
            let data = try await ChatLocalStore.shared.mediaData(
                ownerID: ownerID,
                peerID: peerID,
                attachmentID: attachmentID
            )
            guard let loaded = UIImage(data: data) else {
                failed = true
                return
            }
            Self.cache.setObject(loaded, forKey: key)
            image = loaded
        } catch {
            failed = true
        }
    }

    func retry() async {
        failed = false
        await load()
    }
}

/// 聊天记录只保存在当前账号的应用沙盒中。文字写入 JSON，图片和语音写入受文件保护的本地目录。
actor ChatLocalStore {
    static let shared = ChatLocalStore()

    private let rootURL: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(rootURL: URL? = nil) {
        if let rootURL {
            self.rootURL = rootURL
        } else {
            let applicationSupport = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first!
            self.rootURL = applicationSupport.appendingPathComponent(TanzhenEnvironment.localName("TanzhenChat"), isDirectory: true)
        }
        encoder.outputFormatting = [.sortedKeys]
    }

    func messages(ownerID: Int, peerID: Int) throws -> [ChatMessage] {
        let url = messagesURL(ownerID: ownerID, peerID: peerID)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try decoder.decode([ChatMessage].self, from: Data(contentsOf: url))
            .sorted { $0.createdAt < $1.createdAt }
    }

    func lastMessages(ownerID: Int) throws -> [Int: ChatMessage] {
        let accountURL = accountURL(ownerID: ownerID)
        guard let peers = try? FileManager.default.contentsOfDirectory(
            at: accountURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [:] }

        var result: [Int: ChatMessage] = [:]
        for peerURL in peers {
            guard let peerID = Int(peerURL.lastPathComponent), peerID > 0,
                  let last = try messages(ownerID: ownerID, peerID: peerID).last
            else { continue }
            result[peerID] = last
        }
        return result
    }

    /// 全部会话的本机消息（按对方 id 分组），供本机未读计数；
    /// 未读水位只存本机，绝不向对方显示已读回执。
    func messagesByPeer(ownerID: Int) throws -> [Int: [ChatMessage]] {
        let accountURL = accountURL(ownerID: ownerID)
        guard let peers = try? FileManager.default.contentsOfDirectory(
            at: accountURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [:] }
        var result: [Int: [ChatMessage]] = [:]
        for peerURL in peers {
            guard let peerID = Int(peerURL.lastPathComponent), peerID > 0 else { continue }
            // 单个会话文件损坏不拖垮全部未读计数。
            let messages = (try? messages(ownerID: ownerID, peerID: peerID)) ?? []
            if !messages.isEmpty { result[peerID] = messages }
        }
        return result
    }

    func profiles(ownerID: Int) throws -> [PublicProfile] {
        let accountURL = accountURL(ownerID: ownerID)
        guard let peers = try? FileManager.default.contentsOfDirectory(
            at: accountURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return peers.compactMap { peerURL in
            let url = peerURL.appendingPathComponent("profile.json")
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? decoder.decode(PublicProfile.self, from: data)
        }
    }

    func saveProfile(_ profile: PublicProfile, ownerID: Int) throws {
        let directory = conversationURL(ownerID: ownerID, peerID: profile.id)
        try createProtectedDirectory(directory)
        try encoder.encode(profile).write(
            to: directory.appendingPathComponent("profile.json"),
            options: [.atomic, .completeFileProtectionUnlessOpen]
        )
    }

    func contains(messageID: String, ownerID: Int, peerID: Int) throws -> Bool {
        try messages(ownerID: ownerID, peerID: peerID).contains { $0.id == messageID }
    }

    func save(
        _ message: ChatMessage,
        ownerID: Int,
        peerID: Int,
        media: [String: Data] = [:]
    ) throws {
        // 已清除会话的墓碑（服务端水位+已知 id 集，不用本机时钟）：
        // 清除前的旧消息（在途投递/中继残留）不得写回，
        // 重新同频后的新消息正常进来。
        if isCleared(message, ownerID: ownerID, peerID: peerID) { return }
        let directory = conversationURL(ownerID: ownerID, peerID: peerID)
        try createProtectedDirectory(directory)
        let mediaDirectory = directory.appendingPathComponent("media", isDirectory: true)
        try createProtectedDirectory(mediaDirectory)

        // 段语音也算语音：以前只认 message.voice，段语音会被写成 .jpg，
        // 靠 mediaData 两种扩展名都试才播得出来；焚毁删文件时必须两种都清。
        let voiceIDs = Set(
            [message.voice?.id].compactMap { $0 }
                + message.letterSegments.filter(\.isVoice).compactMap(\.id)
        )
        for (attachmentID, data) in media {
            guard !data.isEmpty, safeIdentifier(attachmentID) else { throw APIError.decoding }
            let ext = voiceIDs.contains(attachmentID) ? "m4a" : "jpg"
            try data.write(
                to: mediaDirectory.appendingPathComponent(attachmentID).appendingPathExtension(ext),
                options: [.atomic, .completeFileProtectionUnlessOpen]
            )
        }

        var stored = try messages(ownerID: ownerID, peerID: peerID)
        if let index = stored.firstIndex(where: { $0.id == message.id }) {
            let replaced = stored[index]
            stored[index] = message
            removeMedia(
                attachmentIDs(of: replaced).filter { old in
                    !attachmentIDs(of: message).contains(where: { $0.id == old.id && $0.isVoice == old.isVoice })
                },
                ownerID: ownerID,
                peerID: peerID
            )
        } else {
            stored.append(message)
        }
        stored.sort { $0.createdAt < $1.createdAt }
        try encoder.encode(stored).write(
            to: messagesURL(ownerID: ownerID, peerID: peerID),
            options: [.atomic, .completeFileProtectionUnlessOpen]
        )
    }

    func markInterruptedMessagesFailed(ownerID: Int, peerID: Int) throws -> [ChatMessage] {
        var stored = try messages(ownerID: ownerID, peerID: peerID)
        var changed = false
        for index in stored.indices where stored[index].deliveryState == .sending {
            stored[index] = stored[index].updatingDelivery(.failed, uploadIDs: stored[index].uploadIDs)
            changed = true
        }
        if changed {
            try encoder.encode(stored).write(
                to: messagesURL(ownerID: ownerID, peerID: peerID),
                options: [.atomic, .completeFileProtectionUnlessOpen]
            )
        }
        return stored.sorted { $0.createdAt < $1.createdAt }
    }

    func message(id: String, ownerID: Int, peerID: Int) throws -> ChatMessage? {
        try messages(ownerID: ownerID, peerID: peerID).first { $0.id == id }
    }

    func delete(_ message: ChatMessage, ownerID: Int, peerID: Int) throws {
        var stored = try messages(ownerID: ownerID, peerID: peerID)
        stored.removeAll { $0.id == message.id }
        let url = messagesURL(ownerID: ownerID, peerID: peerID)
        if stored.isEmpty {
            try? FileManager.default.removeItem(at: conversationURL(ownerID: ownerID, peerID: peerID))
            return
        }
        try encoder.encode(stored).write(
            to: url,
            options: [.atomic, .completeFileProtectionUnlessOpen]
        )
        // 含慢信段图片/段语音（以前漏删段媒体文件）。
        removeMedia(attachmentIDs(of: message), ownerID: ownerID, peerID: peerID)
    }

    /// 只删一封信里的一张图片（段图片或图片附件），不误删整封信：
    /// 信里还有文字/语音/其他图片时保留信、只移除该图段/附件并删媒体文件；
    /// 删完什么都不剩才删整条消息。返回更新后的消息（nil 表示整条已删）。
    @discardableResult
    func removeImage(
        messageID: String,
        attachmentID: String,
        ownerID: Int,
        peerID: Int
    ) throws -> ChatMessage? {
        var stored = try messages(ownerID: ownerID, peerID: peerID)
        guard let index = stored.firstIndex(where: { $0.id == messageID }) else { return nil }
        let message = stored[index]
        let remainingSegments = (message.segments ?? []).filter {
            !($0.isImage && $0.id == attachmentID)
        }
        let remainingImages = (message.images ?? []).filter { $0.id != attachmentID }
        let hasText = remainingSegments.contains {
            $0.isText && !($0.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } || (message.kind == .text && !message.content.isEmpty)
        let hasVoice = message.voice != nil || remainingSegments.contains(where: \.isVoice)
        let hasContent = hasText || hasVoice
            || !remainingImages.isEmpty
            || remainingSegments.contains(where: \.isImage)

        removeMedia([(id: attachmentID, isVoice: false)], ownerID: ownerID, peerID: peerID)
        guard hasContent else {
            stored.remove(at: index)
            if stored.isEmpty {
                try? FileManager.default.removeItem(at: conversationURL(ownerID: ownerID, peerID: peerID))
            } else {
                try encoder.encode(stored).write(
                    to: messagesURL(ownerID: ownerID, peerID: peerID),
                    options: [.atomic, .completeFileProtectionUnlessOpen]
                )
            }
            return nil
        }
        let updated = ChatMessage(
            id: message.id,
            senderId: message.senderId,
            recipientId: message.recipientId,
            content: message.content,
            createdAt: message.createdAt,
            kindRaw: message.kindRaw,
            images: remainingImages,
            voice: message.voice,
            deliveryStateRaw: message.deliveryStateRaw,
            uploadIDs: message.uploadIDs,
            segments: message.segments == nil ? nil : remainingSegments,
            burnAfterRead: message.burnAfterRead,
            burnPlaceholderRaw: message.burnPlaceholderRaw,
            burnedAt: message.burnedAt
        )
        stored[index] = updated
        try encoder.encode(stored).write(
            to: messagesURL(ownerID: ownerID, peerID: peerID),
            options: [.atomic, .completeFileProtectionUnlessOpen]
        )
        return updated
    }

    /// 阅后即焚焚毁落盘：把存着的这封信替换成灰烬占位（正文/段落清空），
    /// 并删除它的全部媒体文件（图片、语音、段图片、段语音，两种扩展名都清，
    /// 兼容段语音曾被写成 .jpg 的旧文件）。返回占位消息与被删的附件 id，
    /// 调用方据此清图片内存缓存。本机没有这封信时也写入占位，
    /// 保证历史里留一行、且收件同步能凭占位补发 burn 确认。
    @discardableResult
    func replaceWithBurnPlaceholder(
        _ message: ChatMessage,
        placeholder: ChatBurnPlaceholder,
        burnedAt: Double? = nil,
        ownerID: Int,
        peerID: Int
    ) throws -> (placeholder: ChatMessage, removedAttachmentIDs: [String]) {
        if isCleared(message, ownerID: ownerID, peerID: peerID) {
            return (message.burnPlaceholderMessage(placeholder, burnedAt: burnedAt), [])
        }
        var stored = try messages(ownerID: ownerID, peerID: peerID)
        let existing = stored.first { $0.id == message.id }
        // 以本机存着的版本为准收集附件：它才对应磁盘上的文件。
        let attachments = attachmentIDs(of: existing ?? message)
        let placeholderMessage = (existing ?? message)
            .burnPlaceholderMessage(placeholder, burnedAt: burnedAt)
        if let index = stored.firstIndex(where: { $0.id == message.id }) {
            stored[index] = placeholderMessage
        } else {
            stored.append(placeholderMessage)
            stored.sort { $0.createdAt < $1.createdAt }
        }
        let directory = conversationURL(ownerID: ownerID, peerID: peerID)
        try createProtectedDirectory(directory)
        try encoder.encode(stored).write(
            to: messagesURL(ownerID: ownerID, peerID: peerID),
            options: [.atomic, .completeFileProtectionUnlessOpen]
        )
        removeMedia(attachments, ownerID: ownerID, peerID: peerID)
        return (placeholderMessage, attachments.map(\.id))
    }

    func mediaData(ownerID: Int, peerID: Int, attachmentID: String) throws -> Data {
        guard safeIdentifier(attachmentID) else { throw APIError.decoding }
        let imageURL = mediaURL(
            ownerID: ownerID,
            peerID: peerID,
            attachmentID: attachmentID,
            isVoice: false
        )
        let voiceURL = mediaURL(
            ownerID: ownerID,
            peerID: peerID,
            attachmentID: attachmentID,
            isVoice: true
        )
        if FileManager.default.fileExists(atPath: imageURL.path) { return try Data(contentsOf: imageURL) }
        if FileManager.default.fileExists(atPath: voiceURL.path) { return try Data(contentsOf: voiceURL) }
        throw APIError.server("这个文件只保存在原来的手机上")
    }

    func peerIDs(ownerID: Int) -> [Int] {
        let accountURL = accountURL(ownerID: ownerID)
        guard let peers = try? FileManager.default.contentsOfDirectory(
            at: accountURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return peers.compactMap { Int($0.lastPathComponent) }.filter { $0 > 0 }
    }

    /// 清除与对方的全部本机记录（消息/媒体/资料），并记墓碑：
    /// 清除之前的旧消息之后再同步到也不写回，重新同频从零开始。
    /// 墓碑判据只用服务端水位（接口响应时间/Date 头，见
    /// ConversationClearWatermark）+ 本机已存消息 id 集，绝不用
    /// 本机时钟：本机快几分钟时旧判据会把重新同频后的新消息
    /// 误杀并删服务端副本。拿不到服务端水位时退到已存消息的
    /// 最新服务端时间（待投递的本机时间不算）——宁可一条在途
    /// 旧消息复活，也不能误杀新消息。返回被删附件 id。
    @discardableResult
    func removeConversation(
        ownerID: Int,
        peerID: Int,
        watermark: ConversationClearWatermark? = nil
    ) -> [String] {
        let stored = (try? messages(ownerID: ownerID, peerID: peerID)) ?? []
        let clearedAttachmentIDs = stored.flatMap { attachmentIDs(of: $0).map(\.id) }
        var cleared = tombstonesByPeer(ownerID: ownerID)
        let previous = cleared[String(peerID)]
        // 已存消息里只有服务端确认过的时间可信；待投递消息的
        // createdAt 是本机时钟，绝不能进水位（其 id 进 id 集）。
        let latestServerMs = stored
            .filter { $0.deliveryState == nil }
            .map { Self.createdAtMs($0.createdAt) }
            .max()
        let serverWatermarkMs = [
            previous?.serverWatermarkMs,
            watermark?.serverTimeMs,
            latestServerMs,
        ].compactMap { $0 }.max()
        var knownIDs = previous?.messageIDs ?? []
        var seen = Set(knownIDs)
        for message in stored.sorted(by: { $0.createdAt < $1.createdAt })
        where seen.insert(message.id).inserted {
            knownIDs.append(message.id)
        }
        // id 集只兜底已知旧消息，封顶保留最近的，避免墓碑无限长。
        if knownIDs.count > 2_000 {
            knownIDs = Array(knownIDs.suffix(2_000))
        }
        cleared[String(peerID)] = ClearedConversationTombstone(
            serverWatermarkMs: serverWatermarkMs,
            maxNumericMessageID: [
                previous?.maxNumericMessageID,
                watermark?.maxNumericMessageID,
            ].compactMap { $0 }.max(),
            messageIDs: knownIDs,
            // 旧墓碑的本机时间水位只在还没有服务端水位时保留
            // 兼容读取；有了服务端水位就不再认本机时钟。
            legacyClearedAtMs: serverWatermarkMs == nil
                ? previous?.legacyClearedAtMs : nil
        )
        try? createProtectedDirectory(accountURL(ownerID: ownerID))
        try? encoder.encode(cleared).write(
            to: clearedURL(ownerID: ownerID),
            options: [.atomic, .completeFileProtectionUnlessOpen]
        )
        try? FileManager.default.removeItem(at: conversationURL(ownerID: ownerID, peerID: peerID))
        return clearedAttachmentIDs
    }

    func isCleared(_ message: ChatMessage, ownerID: Int, peerID: Int) -> Bool {
        // 官方账号「慢客厅」反馈通道永不被墓碑挡（旧数据兜底）。
        guard !TanzhenOfficialAccount.isOfficial(peerID),
              let tombstone = tombstonesByPeer(ownerID: ownerID)[String(peerID)]
        else { return false }
        return tombstone.contains(message)
    }

    /// 消息时间统一成毫秒：服务端下发毫秒，兼容秒级旧数据。
    static func createdAtMs(_ createdAt: Double) -> Double {
        createdAt > 10_000_000_000 ? createdAt : createdAt * 1_000
    }

    private func clearedURL(ownerID: Int) -> URL {
        accountURL(ownerID: ownerID).appendingPathComponent("cleared.json")
    }

    private func tombstonesByPeer(
        ownerID: Int
    ) -> [String: ClearedConversationTombstone] {
        guard let data = try? Data(contentsOf: clearedURL(ownerID: ownerID))
        else { return [:] }
        return (try? decoder.decode(
            [String: ClearedConversationTombstone].self, from: data
        )) ?? [:]
    }

    func removeAccount(ownerID: Int) {
        try? FileManager.default.removeItem(at: accountURL(ownerID: ownerID))
    }

    private func accountURL(ownerID: Int) -> URL {
        rootURL.appendingPathComponent(String(ownerID), isDirectory: true)
    }

    private func conversationURL(ownerID: Int, peerID: Int) -> URL {
        accountURL(ownerID: ownerID).appendingPathComponent(String(peerID), isDirectory: true)
    }

    private func messagesURL(ownerID: Int, peerID: Int) -> URL {
        conversationURL(ownerID: ownerID, peerID: peerID).appendingPathComponent("messages.json")
    }

    private func mediaURL(ownerID: Int, peerID: Int, attachmentID: String, isVoice: Bool) -> URL {
        conversationURL(ownerID: ownerID, peerID: peerID)
            .appendingPathComponent("media", isDirectory: true)
            .appendingPathComponent(attachmentID)
            .appendingPathExtension(isVoice ? "m4a" : "jpg")
    }

    private func attachmentIDs(of message: ChatMessage) -> [(id: String, isVoice: Bool)] {
        var seen = Set<String>()
        var result: [(id: String, isVoice: Bool)] = []
        func add(_ id: String, _ isVoice: Bool) {
            guard seen.insert(id).inserted else { return }
            result.append((id, isVoice))
        }
        for image in message.chatImages { add(image.id, false) }
        if let voice = message.voice { add(voice.id, true) }
        for segment in message.letterSegments {
            guard let id = segment.id else { continue }
            if segment.isImage { add(id, false) }
            if segment.isVoice { add(id, true) }
        }
        return result
    }

    private func removeMedia(
        _ attachments: [(id: String, isVoice: Bool)],
        ownerID: Int,
        peerID: Int
    ) {
        for attachment in attachments {
            // 两种扩展名都删：段语音旧文件曾被写成 .jpg，
            // 焚毁/删除时不能因为扩展名对不上留下残文件。
            for isVoice in [true, false] {
                try? FileManager.default.removeItem(at: mediaURL(
                    ownerID: ownerID,
                    peerID: peerID,
                    attachmentID: attachment.id,
                    isVoice: isVoice
                ))
            }
        }
    }

    private func createProtectedDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
        var protectedURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? protectedURL.setResourceValues(values)
    }

    private func safeIdentifier(_ value: String) -> Bool {
        !value.isEmpty && value.allSatisfy {
            $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-")
        }
    }
}

/// 清会话墓碑（cleared.json 每对方一条）：
/// - serverWatermarkMs：服务端时钟水位，created_at 不晚于它
///   的是清除前旧消息（在途投递/中继残留），不写回；
/// - messageIDs：清除时本机已存的消息 id 集，时间再怪也认 id；
/// - maxNumericMessageID：仅服务端明确下发的序号水位；
/// - legacyClearedAtMs：旧格式（纯数字本机时间）兼容读取，
///   只在没有服务端水位时生效，下一次清除即被服务端水位取代。
/// 编码一律写新格式；解码兼容旧纯数字与新对象混排。
struct ClearedConversationTombstone: Codable, Equatable {
    var serverWatermarkMs: Double?
    var maxNumericMessageID: Int64?
    var messageIDs: [String]
    var legacyClearedAtMs: Double?

    init(
        serverWatermarkMs: Double? = nil,
        maxNumericMessageID: Int64? = nil,
        messageIDs: [String] = [],
        legacyClearedAtMs: Double? = nil
    ) {
        self.serverWatermarkMs = serverWatermarkMs
        self.maxNumericMessageID = maxNumericMessageID
        self.messageIDs = messageIDs
        self.legacyClearedAtMs = legacyClearedAtMs
    }

    private enum CodingKeys: String, CodingKey {
        case serverWatermarkMs
        case maxNumericMessageID
        case messageIDs
        case legacyClearedAtMs
    }

    init(from decoder: Decoder) throws {
        if let legacy = try? decoder.singleValueContainer().decode(Double.self) {
            self.init(legacyClearedAtMs: legacy)
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let serverWatermarkMs = try container.decodeIfPresent(
            Double.self, forKey: .serverWatermarkMs
        )
        let maxNumericMessageID = try container.decodeIfPresent(
            Int64.self, forKey: .maxNumericMessageID
        )
        let messageIDs = try container.decodeIfPresent(
            [String].self, forKey: .messageIDs
        ) ?? []
        let legacyClearedAtMs = try container.decodeIfPresent(
            Double.self, forKey: .legacyClearedAtMs
        )
        self.init(
            serverWatermarkMs: serverWatermarkMs,
            maxNumericMessageID: maxNumericMessageID,
            messageIDs: messageIDs,
            legacyClearedAtMs: legacyClearedAtMs
        )
    }

    func contains(_ message: ChatMessage) -> Bool {
        if messageIDs.contains(message.id) { return true }
        if let maxNumericMessageID,
           let numericID = Int64(message.id),
           numericID <= maxNumericMessageID {
            return true
        }
        let createdMs = ChatLocalStore.createdAtMs(message.createdAt)
        if let serverWatermarkMs {
            return createdMs <= serverWatermarkMs
        }
        if let legacyClearedAtMs {
            return createdMs <= legacyClearedAtMs
        }
        return false
    }
}

/// 主动结束同频/拉黑的统一清会话收尾（只清本机，被结束方保留记录）：
/// 草稿 + 本机记录（含墓碑）+ 图片缓存 + 列表广播 + 未读摘除。
@MainActor
enum ConversationClearer {
    /// 官方账号「慢客厅」走特殊通道（意见反馈无需同频），
    /// 不在同频名单里也不能被清掉（见 TanzhenOfficialAccount）。
    static let officialPeerID = TanzhenOfficialAccount.userID

    static func clear(
        ownerID: Int,
        peerID: Int,
        watermark: ConversationClearWatermark? = nil
    ) async {
        guard ownerID > 0, peerID > 0,
              !TanzhenOfficialAccount.isOfficial(peerID) else { return }
        LetterDraftStore.clear(ownerID: ownerID, peerID: peerID)
        let attachmentIDs = await ChatLocalStore.shared.removeConversation(
            ownerID: ownerID,
            peerID: peerID,
            watermark: watermark
        )
        ChatImageLoader.evictCachedImages(
            ownerID: ownerID,
            peerID: peerID,
            attachmentIDs: attachmentIDs
        )
        TanzhenDeletionBroadcast.chatMessageDeleted(
            ownerID: ownerID, peerID: peerID, messageID: ""
        )
        // 底层还开着的聊天页收到即清内存并禁用发送，不复活。
        TanzhenDeletionBroadcast.conversationCleared(
            ownerID: ownerID, peerID: peerID
        )
        AppBadgeCenter.shared.forgetPeer(peerID, ownerID: ownerID)
    }

}

/// 先把中转消息和媒体完整落到本机，再通知服务器立即清除对应内存。
actor ChatInbox {
    static let shared = ChatInbox()
    private struct SyncOperation {
        let id: UUID
        let peerID: Int?
        let token: String
        let task: Task<Void, Error>
    }
    private var syncingOwners: [Int: SyncOperation] = [:]

    func sync(ownerID: Int, peerID: Int? = nil, expectedToken: String? = nil) async throws {
        guard let token = expectedToken ?? TokenStore.token else { throw CancellationError() }
        try requireCurrentToken(token)

        if let existing = syncingOwners[ownerID] {
            let coversRequest = existing.token == token
                && (existing.peerID == nil || existing.peerID == peerID)
            if coversRequest {
                defer { removeSync(ownerID: ownerID, id: existing.id) }
                try await existing.task.value
                try requireCurrentToken(token)
                return
            }
            // 不同登录令牌的收件必须立即停止；同一账号的定向收件则依次落盘。
            if existing.token != token {
                existing.task.cancel()
            }
            try? await existing.task.value
            removeSync(ownerID: ownerID, id: existing.id)
            try requireCurrentToken(token)
            return try await sync(ownerID: ownerID, peerID: peerID, expectedToken: token)
        }

        let id = UUID()
        let task = Task {
            try await self.performSync(ownerID: ownerID, peerID: peerID, expectedToken: token)
        }
        syncingOwners[ownerID] = SyncOperation(id: id, peerID: peerID, token: token, task: task)
        defer { removeSync(ownerID: ownerID, id: id) }
        try await task.value
    }

    private func removeSync(ownerID: Int, id: UUID) {
        guard syncingOwners[ownerID]?.id == id else { return }
        syncingOwners[ownerID] = nil
    }

    private func performSync(ownerID: Int, peerID: Int?, expectedToken: String) async throws {
        try requireCurrentToken(expectedToken)
        let pending = if let peerID {
            try await API.shared.pendingMessages(with: peerID)
        } else {
            try await API.shared.pendingMessages()
        }
        try requireCurrentToken(expectedToken)

        for message in pending.sorted(by: { $0.createdAt < $1.createdAt }) {
            try requireCurrentToken(expectedToken)
            let messagePeerID = message.senderId == ownerID ? message.recipientId : message.senderId
            if let peerID, messagePeerID != peerID { continue }

            // 关系已结束并清过记录：墓碑判定的残留中继不落盘，
            // 直接确认让服务端删副本，重新同频也不复活旧消息。
            // 墓碑只认服务端水位，本机时钟快也不会误杀新消息。
            if await ChatLocalStore.shared.isCleared(message, ownerID: ownerID, peerID: messagePeerID) {
                if message.isBurnAfterRead, message.senderId != ownerID {
                    try? await API.shared.burnMessages(from: messagePeerID, ids: [message.id])
                } else if !message.isBurnAfterRead {
                    try? await API.shared.acknowledgeMessages(from: messagePeerID, ids: [message.id])
                }
                try requireCurrentToken(expectedToken)
                continue
            }

            // 阅后即焚与现有 ack 时序的兼容（重要）：
            // 普通信落盘后立即 ack，服务端随即删中继副本；
            // 焚毁信的契约是服务端保留中继副本与段媒体，直到收件方读完
            // 调用 POST /api/messages/:userId/burn 才删，ack 也会跳过焚毁信。
            // 所以焚毁信绝不 ack、绝不落盘正文/媒体：本机只存一个密封存根
            // （id/双方/时间），打开时才把正文与段媒体拉到内存，合上即焚毁。
            // 代价：未读的焚毁信每次同步都会再出现在 pending 列表里，
            // 下面凭存根跳过，只保留 burn 补发机会；响应里的正文直接丢弃不渲染。
            if message.isBurnAfterRead {
                let stored = try await ChatLocalStore.shared.message(
                    id: message.id,
                    ownerID: ownerID,
                    peerID: messagePeerID
                )
                try requireCurrentToken(expectedToken)
                if let stored, stored.isBurnPlaceholder {
                    // 本机已是灰烬占位但服务端还有副本，说明上次 burn 确认
                    // 没发出去（断网等），这次补发。发送方寄出占位不发 burn，
                    // 焚毁确认只属于收件方。补发失败不阻塞本次同步。
                    if stored.burnPlaceholder == .burned {
                        try? await API.shared.burnMessages(
                            from: messagePeerID,
                            ids: [message.id]
                        )
                        try requireCurrentToken(expectedToken)
                    }
                    continue
                }
                if message.senderId == ownerID {
                    // 自己寄出的焚毁信（可能是另一台设备寄的）：
                    // 发送方无服务端副本，本机只留寄出占位，不留正文。
                    if stored?.burnPlaceholder != .sent {
                        _ = try await ChatLocalStore.shared.replaceWithBurnPlaceholder(
                            message,
                            placeholder: .sent,
                            ownerID: ownerID,
                            peerID: messagePeerID
                        )
                        try requireCurrentToken(expectedToken)
                    }
                    continue
                }
                if stored?.burnPlaceholder != .sealed {
                    // 新到的焚毁信只存密封存根；若本机存着旧版本落盘的
                    // 正文（开发期数据），一并替换成存根并删掉媒体文件。
                    _ = try await ChatLocalStore.shared.replaceWithBurnPlaceholder(
                        message,
                        placeholder: .sealed,
                        ownerID: ownerID,
                        peerID: messagePeerID
                    )
                    try requireCurrentToken(expectedToken)
                }
                // 不 ack：等收件方读完离开信件页时 burn 确认。
                continue
            }

            let alreadyStored = try await ChatLocalStore.shared.contains(
                messageID: message.id,
                ownerID: ownerID,
                peerID: messagePeerID
            )
            try requireCurrentToken(expectedToken)
            if !alreadyStored {
                try await downloadAndSave(
                    message,
                    ownerID: ownerID,
                    peerID: messagePeerID,
                    expectedToken: expectedToken
                )
            }
            try requireCurrentToken(expectedToken)
            try await API.shared.acknowledgeMessages(from: messagePeerID, ids: [message.id])
            try requireCurrentToken(expectedToken)
        }
    }

    /// 把一封中转消息的全部媒体下载并与正文一起落盘。
    /// 慢信段落里的图片/语音全部落盘后调用方才回执，服务器副本随之清除。
    private func downloadAndSave(
        _ message: ChatMessage,
        ownerID: Int,
        peerID: Int,
        expectedToken: String
    ) async throws {
        var media: [String: Data] = [:]
        for image in message.chatImages {
            media[image.id] = try await API.shared.messageMediaData(
                with: peerID,
                attachmentID: image.id
            )
            try requireCurrentToken(expectedToken)
        }
        if let voice = message.voice, media[voice.id] == nil {
            media[voice.id] = try await API.shared.messageMediaData(
                with: peerID,
                attachmentID: voice.id
            )
            try requireCurrentToken(expectedToken)
        }
        for segment in message.letterSegments where segment.isImage || segment.isVoice {
            guard let attachmentID = segment.id, media[attachmentID] == nil else { continue }
            media[attachmentID] = try await API.shared.messageMediaData(
                with: peerID,
                attachmentID: attachmentID
            )
            try requireCurrentToken(expectedToken)
        }
        try requireCurrentToken(expectedToken)
        try await ChatLocalStore.shared.save(
            message,
            ownerID: ownerID,
            peerID: peerID,
            media: media
        )
        try requireCurrentToken(expectedToken)
    }

    private func requireCurrentToken(_ expectedToken: String) throws {
        guard !Task.isCancelled, TokenStore.token == expectedToken else {
            throw CancellationError()
        }
    }
}
