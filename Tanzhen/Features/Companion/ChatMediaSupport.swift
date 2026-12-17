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
    let onImageTap: (UIImage) -> Void

    private var gridCellWidth: CGFloat {
        (width - Theme.S.sm) / 2
    }

    var body: some View {
        Group {
            if images.count == 1, let image = images.first {
                ProtectedChatImage(ownerID: ownerID, peerID: peerID, attachmentID: image.id) { loadedImage in
                    onImageTap(loadedImage)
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
                            onImageTap(loadedImage)
                        }
                        .frame(width: gridCellWidth, height: gridCellWidth)
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous))
    }
}

struct FullScreenChatImageView: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .padding(24)
            .accessibilityLabel("关闭图片")
        }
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
private final class ChatImageLoader: ObservableObject {
    private static let cache = NSCache<NSString, UIImage>()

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
        let directory = conversationURL(ownerID: ownerID, peerID: peerID)
        try createProtectedDirectory(directory)
        let mediaDirectory = directory.appendingPathComponent("media", isDirectory: true)
        try createProtectedDirectory(mediaDirectory)

        for (attachmentID, data) in media {
            guard !data.isEmpty, safeIdentifier(attachmentID) else { throw APIError.decoding }
            let ext = message.voice?.id == attachmentID ? "m4a" : "jpg"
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
        for attachmentID in message.chatImages.map(\.id) + [message.voice?.id].compactMap({ $0 }) {
            try? FileManager.default.removeItem(at: mediaURL(
                ownerID: ownerID,
                peerID: peerID,
                attachmentID: attachmentID,
                isVoice: message.voice?.id == attachmentID
            ))
        }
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

    func removeConversation(ownerID: Int, peerID: Int) {
        try? FileManager.default.removeItem(at: conversationURL(ownerID: ownerID, peerID: peerID))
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
            try? FileManager.default.removeItem(at: mediaURL(
                ownerID: ownerID,
                peerID: peerID,
                attachmentID: attachment.id,
                isVoice: attachment.isVoice
            ))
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

            let alreadyStored = try await ChatLocalStore.shared.contains(
                messageID: message.id,
                ownerID: ownerID,
                peerID: messagePeerID
            )
            try requireCurrentToken(expectedToken)
            if !alreadyStored {
                var media: [String: Data] = [:]
                for image in message.chatImages {
                    media[image.id] = try await API.shared.messageMediaData(
                        with: messagePeerID,
                        attachmentID: image.id
                    )
                    try requireCurrentToken(expectedToken)
                }
                if let voice = message.voice, media[voice.id] == nil {
                    media[voice.id] = try await API.shared.messageMediaData(
                        with: messagePeerID,
                        attachmentID: voice.id
                    )
                    try requireCurrentToken(expectedToken)
                }
                // 慢信段落里的图片/语音全部落盘后才回执，服务器副本随之清除。
                for segment in message.letterSegments where segment.isImage || segment.isVoice {
                    guard let attachmentID = segment.id, media[attachmentID] == nil else { continue }
                    media[attachmentID] = try await API.shared.messageMediaData(
                        with: messagePeerID,
                        attachmentID: attachmentID
                    )
                    try requireCurrentToken(expectedToken)
                }
                try requireCurrentToken(expectedToken)
                try await ChatLocalStore.shared.save(
                    message,
                    ownerID: ownerID,
                    peerID: messagePeerID,
                    media: media
                )
                try requireCurrentToken(expectedToken)
            }
            try requireCurrentToken(expectedToken)
            try await API.shared.acknowledgeMessages(from: messagePeerID, ids: [message.id])
            try requireCurrentToken(expectedToken)
        }
    }

    private func requireCurrentToken(_ expectedToken: String) throws {
        guard !Task.isCancelled, TokenStore.token == expectedToken else {
            throw CancellationError()
        }
    }
}
