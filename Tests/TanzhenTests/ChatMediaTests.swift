import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import 探真

final class ChatMediaTests: XCTestCase {
    func testLegacyTextMessageDefaultsToTextKind() throws {
        let message = try decode(
            """
            {
              "id": 1,
              "sender_id": 10,
              "recipient_id": 20,
              "content": "你好",
              "created_at": 1700000000000
            }
            """
        )

        XCTAssertEqual(message.kind, .text)
        XCTAssertEqual(message.previewText, "你好")
        XCTAssertTrue(message.chatImages.isEmpty)
        XCTAssertNil(message.voice)
    }

    func testSharedMomentPreviewUsesFriendlyLabel() throws {
        let reference = try XCTUnwrap(SharedMomentReference(messageText: "tanzhen-share:v1:moment:42:image:17"))
        let message = ChatMessage(
            id: "share-1", senderId: 10, recipientId: 20,
            content: reference.messageText, createdAt: 1700000000000,
            kindRaw: "text", images: nil, voice: nil
        )

        XCTAssertEqual(message.previewText, reference.previewText)
        XCTAssertNotEqual(message.previewText, message.content)
    }

    func testImageMessageAcceptsIntegerAndStringAttachmentIDs() throws {
        let message = try decode(
            """
            {
              "id": 2,
              "sender_id": 10,
              "recipient_id": 20,
              "content": "[图片]",
              "created_at": 1700000001000,
              "kind": "image",
              "images": [{"id": 31}, {"id": "32"}]
            }
            """
        )

        XCTAssertEqual(message.kind, .image)
        XCTAssertEqual(message.chatImages.map(\.id), ["31", "32"])
        XCTAssertEqual(message.previewText, L10n.format("[图片] %lld 张", Int64(2)))
    }

    func testPendingImagesWithCaptionKeepOrderInOneMessage() {
        let message = ChatMessage.pendingImageMessage(
            id: "client-1", senderId: 10, recipientId: 20,
            imageIDs: ["img-1", "img-2"], caption: "  看这张  ",
            createdAt: 1700000001000
        )

        XCTAssertEqual(message.kind, .letter)
        XCTAssertEqual(message.chatImages.map(\.id), ["img-1", "img-2"])
        XCTAssertEqual(message.letterSegments.map(\.type), ["image", "image", "text"])
        XCTAssertEqual(message.letterSegments.compactMap(\.id), ["img-1", "img-2"])
        XCTAssertEqual(message.letterText, "看这张")
        XCTAssertEqual(message.previewText, "看这张")
        XCTAssertEqual(message.deliveryState, .sending)
    }

    func testPendingImagesWithoutCaptionStayImageMessage() {
        let message = ChatMessage.pendingImageMessage(
            id: "client-2", senderId: 10, recipientId: 20,
            imageIDs: ["img-1"], caption: "   ",
            createdAt: 1700000001000
        )

        XCTAssertEqual(message.kind, .image)
        XCTAssertTrue(message.letterSegments.isEmpty)
        XCTAssertEqual(message.content, "[图片]")
    }

    func testVoiceMessageDecodesDurationAndPreview() throws {
        let message = try decode(
            """
            {
              "id": 3,
              "sender_id": 20,
              "recipient_id": 10,
              "content": "[语音]",
              "created_at": 1700000002000,
              "kind": "voice",
              "voice": {"id": 41, "duration_ms": 12500}
            }
            """
        )

        XCTAssertEqual(message.kind, .voice)
        XCTAssertEqual(message.voice?.id, "41")
        XCTAssertEqual(message.voice?.durationMs, 12_500)
        XCTAssertEqual(message.previewText, L10n.format("[语音] %@", "0:13"))
    }

    func testDurationFormattingRoundsToNearestSecond() {
        XCTAssertEqual(ChatMessage.durationText(milliseconds: 0), "0:00")
        XCTAssertEqual(ChatMessage.durationText(milliseconds: 1_499), "0:01")
        XCTAssertEqual(ChatMessage.durationText(milliseconds: 1_500), "0:02")
        XCTAssertEqual(ChatMessage.durationText(milliseconds: 60_000), "1:00")
    }

    func testMediaDraftIdentityStaysStableUntilExplicitReset() {
        let fixed = UUID(uuidString: "8C2DF559-55F1-41F8-9D83-C479CB17A550")!
        var identity = MediaDraftIdentity(value: fixed)

        XCTAssertEqual(identity.string, fixed.uuidString)
        XCTAssertEqual(identity.string, fixed.uuidString)

        identity.reset()
        XCTAssertNotEqual(identity.value, fixed)
        XCTAssertNotNil(UUID(uuidString: identity.string))
    }

    func testOnlyExplicitExpiredMediaErrorInvalidatesDraft() {
        XCTAssertTrue(APIError.server("有媒体已经失效，请重新选择").invalidatesMessageMediaDraft)
        XCTAssertFalse(APIError.server("请求太频繁，请稍后再试").invalidatesMessageMediaDraft)
        XCTAssertFalse(APIError.network.invalidatesMessageMediaDraft)
    }

    func testPreparedImageHasOneScaleAndPixelCap() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let source = UIGraphicsImageRenderer(
            size: CGSize(width: 1_600, height: 1_000),
            format: format
        ).image { renderer in
            UIColor.systemPurple.setFill()
            renderer.fill(CGRect(x: 0, y: 0, width: 1_600, height: 1_000))
        }

        let result = await ChatImagePreparer.prepare(source)
        let prepared = try XCTUnwrap(result)
        let decoded = try XCTUnwrap(UIImage(data: prepared.data))
        let cgImage = try XCTUnwrap(decoded.cgImage)

        XCTAssertEqual(decoded.scale, 1)
        XCTAssertLessThanOrEqual(max(cgImage.width, cgImage.height), 1_600)
        XCTAssertLessThanOrEqual(prepared.data.count, 600 * 1_024)
    }

    func testAvatarPreparerAcceptsPortraitAndLandscapePhotos() throws {
        for size in [CGSize(width: 900, height: 1_600), CGSize(width: 1_600, height: 900)] {
            let source = UIGraphicsImageRenderer(size: size).image { renderer in
                UIColor.systemOrange.setFill()
                renderer.fill(CGRect(origin: .zero, size: size))
            }
            let input = try XCTUnwrap(source.pngData())
            let output = try XCTUnwrap(AvatarImagePreparer.jpeg(from: input))
            let decoded = try XCTUnwrap(UIImage(data: output)?.cgImage)

            XCTAssertEqual(decoded.width, 720)
            XCTAssertEqual(decoded.height, 720)
            XCTAssertTrue(output.starts(with: [0xff, 0xd8]))
            XCTAssertLessThan(output.count, 2 * 1_024 * 1_024)
        }
    }

    func testAvatarPreparerAcceptsTransparentPortraitPNG() throws {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        let source = UIGraphicsImageRenderer(
            size: CGSize(width: 900, height: 1_600),
            format: format
        ).image { renderer in
            UIColor.systemBlue.withAlphaComponent(0.45).setFill()
            renderer.fill(CGRect(x: 100, y: 100, width: 700, height: 1_400))
        }

        let output = try XCTUnwrap(AvatarImagePreparer.jpeg(from: XCTUnwrap(source.pngData())))
        let decoded = try XCTUnwrap(UIImage(data: output)?.cgImage)
        XCTAssertEqual(decoded.width, 720)
        XCTAssertEqual(decoded.height, 720)
        XCTAssertLessThan(output.count, 2 * 1_024 * 1_024)
    }

    func testAvatarPreparerAcceptsOrientedHEIC() throws {
        let source = UIGraphicsImageRenderer(size: CGSize(width: 480, height: 960)).image { renderer in
            UIColor.systemTeal.setFill()
            renderer.fill(CGRect(x: 0, y: 0, width: 240, height: 960))
            UIColor.systemPink.setFill()
            renderer.fill(CGRect(x: 240, y: 0, width: 240, height: 960))
        }
        let cgImage = try XCTUnwrap(source.cgImage)
        let encoded = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            encoded,
            UTType.heic.identifier as CFString,
            1,
            nil
        ) else {
            throw XCTSkip("当前模拟器不提供 HEIC 编码器")
        }
        CGImageDestinationAddImage(destination, cgImage, [
            kCGImagePropertyOrientation: 6,
        ] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw XCTSkip("当前模拟器无法生成 HEIC 测试图")
        }

        let output = try XCTUnwrap(AvatarImagePreparer.jpeg(from: encoded as Data))
        let decoded = try XCTUnwrap(UIImage(data: output)?.cgImage)
        XCTAssertEqual(decoded.width, 720)
        XCTAssertEqual(decoded.height, 720)
        XCTAssertLessThan(output.count, 2 * 1_024 * 1_024)
    }

    func testPostImageDiskCacheReadsAndMigratesLegacyJPEG() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let key = "19-2"
        let source = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 24)).image { renderer in
            UIColor.systemIndigo.setFill()
            renderer.fill(CGRect(x: 0, y: 0, width: 32, height: 24))
        }
        let data = try XCTUnwrap(source.jpegData(compressionQuality: 0.9))
        let legacyURL = PostImageDiskCache.legacyURL(forKey: key, in: directory)
        let currentURL = PostImageDiskCache.currentURL(forKey: key, in: directory)
        try data.write(to: legacyURL)

        XCTAssertNotNil(PostImageDiskCache.image(forKey: key, in: directory))
        XCTAssertTrue(FileManager.default.fileExists(atPath: legacyURL.path))
        XCTAssertEqual(try Data(contentsOf: currentURL), data)
    }

    func testFailedVoiceMessageStaysLocalUntilItIsSent() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = ChatLocalStore(rootURL: root)
        let localVoiceID = "d86f8bd4-019f-47b3-8e4e-64f89560f9f8"
        let queued = ChatMessage(
            id: "08cf7b80-4eaa-4c93-8a18-74157497f568",
            senderId: 1,
            recipientId: 2,
            content: "[语音]",
            createdAt: 1_700_000_000_000,
            kindRaw: "voice",
            images: [],
            voice: ChatVoiceAttachment(id: localVoiceID, durationMs: 2_100),
            deliveryStateRaw: ChatDeliveryState.sending.rawValue
        )
        let localData = Data("voice-on-device".utf8)
        try await store.save(queued, ownerID: 1, peerID: 2, media: [localVoiceID: localData])

        let recovered = try await store.markInterruptedMessagesFailed(ownerID: 1, peerID: 2)
        XCTAssertEqual(recovered.first?.deliveryState, .failed)
        let storedLocalData = try await store.mediaData(ownerID: 1, peerID: 2, attachmentID: localVoiceID)
        XCTAssertEqual(storedLocalData, localData)

        let remoteVoiceID = "9e2b85cb8e4590263957aa0a2edc2835786e"
        let sent = ChatMessage(
            id: queued.id,
            senderId: 1,
            recipientId: 2,
            content: "[语音]",
            createdAt: queued.createdAt,
            kindRaw: "voice",
            images: [],
            voice: ChatVoiceAttachment(id: remoteVoiceID, durationMs: 2_100)
        )
        let remoteData = Data("voice-sent".utf8)
        try await store.save(sent, ownerID: 1, peerID: 2, media: [remoteVoiceID: remoteData])

        let stored = try await store.messages(ownerID: 1, peerID: 2)
        XCTAssertEqual(stored, [sent])
        let storedRemoteData = try await store.mediaData(ownerID: 1, peerID: 2, attachmentID: remoteVoiceID)
        XCTAssertEqual(storedRemoteData, remoteData)
    }

    func testBurnAfterReadLetterDecodesAndPreviewHidesBody() throws {
        let message = try decode(
            """
            {
              "id": "burn-1",
              "sender_id": 20,
              "recipient_id": 10,
              "content": "秘密正文",
              "created_at": 1700000003000,
              "kind": "letter",
              "burnAfterRead": true,
              "segments": [{"type": "text", "text": "秘密正文"}]
            }
            """
        )

        XCTAssertTrue(message.isBurnAfterRead)
        XCTAssertFalse(message.isBurnPlaceholder)
        XCTAssertEqual(message.previewText, L10n.string("一封阅后即焚的信"))
        XCTAssertFalse(message.previewText.contains("秘密"))
    }

    func testLegacyMessageHasNoBurnFlag() throws {
        let message = try decode(
            """
            {
              "id": 9,
              "sender_id": 10,
              "recipient_id": 20,
              "content": "普通信",
              "created_at": 1700000000000,
              "kind": "letter",
              "segments": [{"type": "text", "text": "普通信"}]
            }
            """
        )

        XCTAssertFalse(message.isBurnAfterRead)
        XCTAssertEqual(message.previewText, "普通信")
    }

    func testBurnPlaceholderStripsBodyAndSegments() throws {
        let message = try decode(
            """
            {
              "id": "burn-2",
              "sender_id": 20,
              "recipient_id": 10,
              "content": "秘密正文",
              "created_at": 1700000003000,
              "kind": "letter",
              "burnAfterRead": true,
              "segments": [
                {"type": "text", "text": "秘密正文"},
                {"type": "image", "id": "img-1"},
                {"type": "voice", "id": "voice-1", "duration_ms": 3000}
              ]
            }
            """
        )

        let burned = message.burnPlaceholderMessage(.burned, burnedAt: 1_700_000_100_000)
        XCTAssertEqual(burned.content, "")
        XCTAssertTrue(burned.letterSegments.isEmpty)
        XCTAssertTrue(burned.chatImages.isEmpty)
        XCTAssertNil(burned.voice)
        XCTAssertTrue(burned.isBurnPlaceholder)
        XCTAssertEqual(burned.previewText, L10n.string("一封信已经化作灰烬"))

        let sealed = message.burnPlaceholderMessage(.sealed)
        XCTAssertTrue(sealed.isSealedBurnLetter)
        XCTAssertFalse(sealed.isBurnPlaceholder)
        XCTAssertEqual(sealed.content, "")
        XCTAssertTrue(sealed.letterSegments.isEmpty)

        // 占位落盘再读回，正文不能复活。
        let roundTripped = try JSONDecoder().decode(
            ChatMessage.self,
            from: JSONEncoder().encode(burned)
        )
        XCTAssertEqual(roundTripped, burned)
        XCTAssertEqual(roundTripped.content, "")
    }

    func testReplaceWithBurnPlaceholderDeletesSegmentMediaFiles() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = ChatLocalStore(rootURL: root)
        let message = ChatMessage(
            id: "burn-3",
            senderId: 2,
            recipientId: 1,
            content: "秘密正文",
            createdAt: 1_700_000_000_000,
            kindRaw: "letter",
            images: [ChatImageAttachment(id: "img-1")],
            voice: ChatVoiceAttachment(id: "voice-1", durationMs: 2_000),
            segments: [
                ChatLetterSegment(type: "text", text: "秘密正文"),
                ChatLetterSegment(type: "image", id: "img-1"),
                ChatLetterSegment(type: "voice", id: "voice-1", durationMs: 2_000),
            ],
            burnAfterRead: true
        )
        try await store.save(
            message,
            ownerID: 1,
            peerID: 2,
            media: ["img-1": Data("image".utf8), "voice-1": Data("voice".utf8)]
        )

        let result = try await store.replaceWithBurnPlaceholder(
            message,
            placeholder: .burned,
            burnedAt: 1_700_000_100_000,
            ownerID: 1,
            peerID: 2
        )
        XCTAssertEqual(Set(result.removedAttachmentIDs), ["img-1", "voice-1"])

        let stored = try await store.messages(ownerID: 1, peerID: 2)
        XCTAssertEqual(stored.count, 1)
        XCTAssertEqual(stored.first?.burnPlaceholder, .burned)
        XCTAssertEqual(stored.first?.content, "")
        XCTAssertTrue(stored.first?.letterSegments.isEmpty ?? false)

        for attachmentID in ["img-1", "voice-1"] {
            do {
                _ = try await store.mediaData(ownerID: 1, peerID: 2, attachmentID: attachmentID)
                XCTFail("焚毁后媒体文件应已删除：\(attachmentID)")
            } catch {
                // 期望抛错：文件已删。
            }
        }
    }

    // MARK: - 投递账号守卫 / 查看器禁令 / 已读可见门 / 删除同步

    func testDeliveryBindingRejectsTokenChangeAndOtherOwnersMessage() {
        let binding = ChatDeliveryBinding.make(ownerID: 10, token: "token-a")
        XCTAssertNotNil(binding)
        XCTAssertTrue(binding?.isStillCurrent(currentToken: "token-a") ?? false)
        // 上传慢时换账号：令牌变了，投递下一步必须取消。
        XCTAssertFalse(binding?.isStillCurrent(currentToken: "token-b") ?? true)
        XCTAssertFalse(binding?.isStillCurrent(currentToken: nil) ?? true)
        XCTAssertNil(ChatDeliveryBinding.make(ownerID: nil, token: "token-a"))
        XCTAssertNil(ChatDeliveryBinding.make(ownerID: 10, token: nil))
        XCTAssertNil(ChatDeliveryBinding.make(ownerID: 0, token: "token-a"))

        let mine = ChatMessage(
            id: "m1", senderId: 10, recipientId: 20, content: "信",
            createdAt: 1_700_000_000_000, kindRaw: "letter", images: nil, voice: nil,
            deliveryStateRaw: ChatDeliveryState.failed.rawValue
        )
        let theirs = ChatMessage(
            id: "m2", senderId: 99, recipientId: 20, content: "信",
            createdAt: 1_700_000_000_000, kindRaw: "letter", images: nil, voice: nil,
            deliveryStateRaw: ChatDeliveryState.failed.rawValue
        )
        XCTAssertTrue(binding?.owns(mine) ?? false)
        XCTAssertFalse(binding?.owns(theirs) ?? true)
    }

    func testSendingAndBurnImagesHaveNoViewerActions() {
        func imageMessage(state: ChatDeliveryState?, burn: Bool = false) -> ChatMessage {
            ChatMessage(
                id: "img-msg", senderId: 10, recipientId: 20, content: "[图片]",
                createdAt: 1_700_000_000_000, kindRaw: "image",
                images: [ChatImageAttachment(id: "att-1")], voice: nil,
                deliveryStateRaw: state?.rawValue, burnAfterRead: burn ? true : nil
            )
        }
        // 发送中：查看器与长按菜单同一禁令，不可转发不可删。
        let sending = imageMessage(state: .sending)
        XCTAssertFalse(sending.canForward)
        XCTAssertFalse(sending.canDeleteLocally)
        XCTAssertFalse(sending.imageViewerActionsAllowed(attachmentID: "att-1"))
        // 发送失败/已送达：恢复动作；附件 id 对不上（投递换 id 后旧查看器）仍禁用。
        XCTAssertTrue(imageMessage(state: .failed).imageViewerActionsAllowed(attachmentID: "att-1"))
        XCTAssertTrue(imageMessage(state: nil).imageViewerActionsAllowed(attachmentID: "att-1"))
        XCTAssertFalse(imageMessage(state: nil).imageViewerActionsAllowed(attachmentID: "old-local-id"))
        // 阅后即焚对称禁令不回退：不可转发，查看器无动作。
        let burn = imageMessage(state: nil, burn: true)
        XCTAssertFalse(burn.canForward)
        XCTAssertFalse(burn.imageViewerActionsAllowed(attachmentID: "att-1"))
    }

    func testChatReadVisibilityRequiresAppearedActiveAndUncovered() {
        XCTAssertTrue(ChatReadVisibility.shouldMarkRead(appeared: true, sceneActive: true, covered: false))
        // 切页签/被推入页面盖住：不标已读。
        XCTAssertFalse(ChatReadVisibility.shouldMarkRead(appeared: false, sceneActive: true, covered: false))
        // sheet/信纸/全屏图盖住：不标已读。
        XCTAssertFalse(ChatReadVisibility.shouldMarkRead(appeared: true, sceneActive: true, covered: true))
        // App 不在前台：不标已读。
        XCTAssertFalse(ChatReadVisibility.shouldMarkRead(appeared: true, sceneActive: false, covered: false))
    }

    func testDeletionBroadcastRoundTripsAndIgnoresInvalidIDs() {
        let center = NotificationCenter()
        var received: [Notification] = []
        let tokens = [
            center.addObserver(forName: .tanzhenPostDeleted, object: nil, queue: nil) { received.append($0) },
            center.addObserver(forName: .tanzhenResponseDeleted, object: nil, queue: nil) { received.append($0) },
            center.addObserver(forName: .tanzhenChatMessageDeleted, object: nil, queue: nil) { received.append($0) },
        ]
        defer { tokens.forEach { center.removeObserver($0) } }

        TanzhenDeletionBroadcast.postDeleted(postID: 42, center: center)
        TanzhenDeletionBroadcast.responseDeleted(postID: 42, responseID: 7, center: center)
        TanzhenDeletionBroadcast.chatMessageDeleted(ownerID: 10, peerID: 20, messageID: "m1", center: center)
        TanzhenDeletionBroadcast.postDeleted(postID: 0, center: center)
        TanzhenDeletionBroadcast.responseDeleted(postID: 42, responseID: 0, center: center)

        XCTAssertEqual(received.count, 3)
        XCTAssertEqual(TanzhenDeletionBroadcast.postID(from: received[0].userInfo), 42)
        let response = TanzhenDeletionBroadcast.responseDeletion(from: received[1].userInfo)
        XCTAssertEqual(response?.postID, 42)
        XCTAssertEqual(response?.responseID, 7)
        let chat = TanzhenDeletionBroadcast.chatMessageDeletion(from: received[2].userInfo)
        XCTAssertEqual(chat?.ownerID, 10)
        XCTAssertEqual(chat?.peerID, 20)
        XCTAssertEqual(chat?.messageID, "m1")
        XCTAssertNil(TanzhenDeletionBroadcast.postID(from: nil))
        XCTAssertNil(TanzhenDeletionBroadcast.responseDeletion(from: ["postId": 1]))
    }

    func testRemovingResponseUpdatesPreviewAndCount() {
        let response = Response(
            id: 7, postId: 42, userId: 10, authorPublicId: nil, authorNickname: nil,
            authorAvatarId: nil, type: "message", message: "回应", createdAt: 1_700_000_000_000,
            understandingCount: 0, viewerUnderstood: false, replyToResponseId: nil,
            replyToUserId: nil, replyToAuthorNickname: nil
        )
        let post = Post(
            id: 42, userId: 20, authorPublicId: nil, authorNickname: nil, authorAvatarId: nil,
            mood: nil, content: "片刻", createdAt: 1_700_000_000_000,
            visibilityRaw: Visibility.public.rawValue, reactionCount: 0, viewerUnderstood: false,
            messageCount: 3, matchReasons: nil, images: nil, video: nil, comments: [response]
        )
        let other = Post(
            id: 43, userId: 20, authorPublicId: nil, authorNickname: nil, authorAvatarId: nil,
            mood: nil, content: "另一条", createdAt: 1_700_000_000_000,
            visibilityRaw: Visibility.public.rawValue, reactionCount: 0, viewerUnderstood: false,
            messageCount: 1, matchReasons: nil, images: nil, video: nil, comments: []
        )

        let updated = [post, other].removingResponse(postID: 42, responseID: 7)
        XCTAssertTrue(updated[0].visibleComments.isEmpty)
        XCTAssertEqual(updated[0].messageCount, 2)
        XCTAssertEqual(updated[1].messageCount, 1)
        // 计数不减到负数；删片刻只删目标。
        XCTAssertEqual(post.removingResponse(id: 999).messageCount, 2)
        XCTAssertEqual([post, other].removingPost(id: 42).map(\.id), [43])
    }

    func testConversationPreviewUpdatesAfterMessageDeletion() throws {
        func profile(id: Int) throws -> PublicProfile {
            try JSONDecoder().decode(
                PublicProfile.self,
                from: Data("{\"id\": \(id), \"publicId\": \"user\(id)\"}".utf8)
            )
        }
        func message(id: String, at createdAt: Double) -> ChatMessage {
            ChatMessage(
                id: id, senderId: 20, recipientId: 10, content: id,
                createdAt: createdAt, kindRaw: "text", images: nil, voice: nil
            )
        }
        let conversations = [
            Conversation(profile: try profile(id: 20), lastMessage: message(id: "newest", at: 3_000)),
            Conversation(profile: try profile(id: 30), lastMessage: message(id: "older", at: 2_000)),
        ]
        // 删掉最新一条后预览退回上一条并重排到后面。
        let updated = conversations.updatingLastMessage(message(id: "previous", at: 1_000), forPeerID: 20)
        XCTAssertEqual(updated.map(\.profile.id), [30, 20])
        XCTAssertEqual(updated.last?.lastMessage?.id, "previous")
        // 删光后预览为空（列表据此隐藏该行），其他会话不受影响。
        let cleared = updated.updatingLastMessage(nil, forPeerID: 20)
        XCTAssertNil(cleared.first(where: { $0.profile.id == 20 })?.lastMessage)
        XCTAssertEqual(cleared.first(where: { $0.profile.id == 30 })?.lastMessage?.id, "older")
    }

    func testRemoveConversationClearsHistoryAndOldMessagesDoNotRevive() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ChatLocalStore(rootURL: root)
        let old = ChatMessage(
            id: "old-1", senderId: 2, recipientId: 1, content: "旧消息",
            createdAt: 1_700_000_000_000, kindRaw: "text", images: [], voice: nil
        )
        try await store.save(old, ownerID: 1, peerID: 2)
        let peerIDsBefore = await store.peerIDs(ownerID: 1)
        XCTAssertEqual(peerIDsBefore, [2])

        await store.removeConversation(ownerID: 1, peerID: 2)
        let afterClear = try await store.messages(ownerID: 1, peerID: 2)
        XCTAssertTrue(afterClear.isEmpty)
        let peerIDsAfter = await store.peerIDs(ownerID: 1)
        XCTAssertTrue(peerIDsAfter.isEmpty)

        // 清除时刻之前的残留中继再同步到也不写回。
        try await store.save(old, ownerID: 1, peerID: 2)
        let afterReviveAttempt = try await store.messages(ownerID: 1, peerID: 2)
        XCTAssertTrue(afterReviveAttempt.isEmpty)

        // 重新同频后的新消息正常进来，从零开始。
        let fresh = ChatMessage(
            id: "new-1", senderId: 2, recipientId: 1, content: "新消息",
            createdAt: Date().timeIntervalSince1970 * 1_000 + 60_000,
            kindRaw: "text", images: [], voice: nil
        )
        try await store.save(fresh, ownerID: 1, peerID: 2)
        let afterFresh = try await store.messages(ownerID: 1, peerID: 2)
        XCTAssertEqual(afterFresh.map(\.id), ["new-1"])

        // 其他账号的同名会话不受墓碑影响（按账号隔离）。
        try await store.save(old, ownerID: 9, peerID: 2)
        let otherAccount = try await store.messages(ownerID: 9, peerID: 2)
        XCTAssertEqual(otherAccount.map(\.id), ["old-1"])
    }

    /// 本机时钟快几分钟也不能误杀重新同频后的新消息：
    /// 墓碑只认服务端水位。水位与新消息都在 2023 年，
    /// 远早于本机现在——旧判据（本机时间）会把新消息删掉。
    func testTombstoneUsesServerWatermarkNotLocalClock() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ChatLocalStore(rootURL: root)
        let base = 1_700_000_000_000.0
        func message(id: String, at offset: Double) -> ChatMessage {
            ChatMessage(
                id: id, senderId: 2, recipientId: 1, content: id,
                createdAt: base + offset, kindRaw: "text", images: [], voice: nil
            )
        }
        try await store.save(message(id: "old-1", at: 0), ownerID: 1, peerID: 2)
        await store.removeConversation(
            ownerID: 1, peerID: 2,
            watermark: ConversationClearWatermark(serverTimeMs: base + 300_000)
        )
        // 清除前在途的未知旧消息（水位之前）不写回。
        let inTransitOld = message(id: "old-2", at: 60_000)
        let inTransitCleared = await store.isCleared(inTransitOld, ownerID: 1, peerID: 2)
        XCTAssertTrue(inTransitCleared)
        try await store.save(inTransitOld, ownerID: 1, peerID: 2)
        // 已知 id 即使时间在水位之后也认 id，不复活。
        let knownIDCleared = await store.isCleared(
            message(id: "old-1", at: 900_000), ownerID: 1, peerID: 2
        )
        XCTAssertTrue(knownIDCleared)
        // 重新同频后的新消息（服务端时间在水位之后）正常进来，
        // 哪怕它远早于本机时钟的现在。
        let fresh = message(id: "new-1", at: 360_000)
        let freshCleared = await store.isCleared(fresh, ownerID: 1, peerID: 2)
        XCTAssertFalse(freshCleared)
        try await store.save(fresh, ownerID: 1, peerID: 2)
        let stored = try await store.messages(ownerID: 1, peerID: 2)
        XCTAssertEqual(stored.map(\.id), ["new-1"])
    }

    /// 拿不到服务端水位时退到已存消息最新服务端时间，
    /// 仍不用本机时钟：新消息只要晚于旧消息就进来。
    func testTombstoneFallbackUsesLatestStoredServerTime() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ChatLocalStore(rootURL: root)
        let base = 1_700_000_000_000.0
        func message(id: String, at offset: Double) -> ChatMessage {
            ChatMessage(
                id: id, senderId: 2, recipientId: 1, content: id,
                createdAt: base + offset, kindRaw: "text", images: [], voice: nil
            )
        }
        try await store.save(message(id: "old-1", at: 0), ownerID: 1, peerID: 2)
        await store.removeConversation(ownerID: 1, peerID: 2)
        let freshCleared = await store.isCleared(
            message(id: "new-1", at: 60_000), ownerID: 1, peerID: 2
        )
        XCTAssertFalse(freshCleared)
        let olderCleared = await store.isCleared(
            message(id: "old-0", at: -60_000), ownerID: 1, peerID: 2
        )
        XCTAssertTrue(olderCleared)
    }

    /// 旧墓碑格式（纯数字本机时间）兼容读取；下一次清除
    /// 写入新格式后不再认旧本机时间水位。
    func testLegacyTombstoneFormatIsReadAndMigrated() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let account = root.appendingPathComponent("1", isDirectory: true)
        try FileManager.default.createDirectory(
            at: account, withIntermediateDirectories: true
        )
        try Data("{\"2\": 1700000001000}".utf8).write(
            to: account.appendingPathComponent("cleared.json")
        )
        let store = ChatLocalStore(rootURL: root)
        func message(id: String, at createdAt: Double) -> ChatMessage {
            ChatMessage(
                id: id, senderId: 2, recipientId: 1, content: id,
                createdAt: createdAt, kindRaw: "text", images: [], voice: nil
            )
        }
        let legacyOld = await store.isCleared(
            message(id: "a", at: 1_700_000_000_500), ownerID: 1, peerID: 2
        )
        XCTAssertTrue(legacyOld)
        let legacyFresh = await store.isCleared(
            message(id: "b", at: 1_700_000_002_000), ownerID: 1, peerID: 2
        )
        XCTAssertFalse(legacyFresh)
        // 带服务端水位再清一次：旧本机水位被取代。
        await store.removeConversation(
            ownerID: 1, peerID: 2,
            watermark: ConversationClearWatermark(serverTimeMs: 1_700_000_000_200)
        )
        let migrated = await store.isCleared(
            message(id: "c", at: 1_700_000_000_800), ownerID: 1, peerID: 2
        )
        XCTAssertFalse(migrated)
    }

    /// 服务端明确下发的序号水位：不大于水位的数字 id 是旧消息。
    func testTombstoneNumericMessageIDWatermark() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ChatLocalStore(rootURL: root)
        await store.removeConversation(
            ownerID: 1, peerID: 2,
            watermark: ConversationClearWatermark(
                serverTimeMs: 1_700_000_000_000, maxNumericMessageID: 100
            )
        )
        func message(id: String) -> ChatMessage {
            ChatMessage(
                id: id, senderId: 2, recipientId: 1, content: id,
                createdAt: 1_700_000_060_000, kindRaw: "text", images: [], voice: nil
            )
        }
        let oldByID = await store.isCleared(message(id: "99"), ownerID: 1, peerID: 2)
        XCTAssertTrue(oldByID)
        let freshByID = await store.isCleared(message(id: "101"), ownerID: 1, peerID: 2)
        XCTAssertFalse(freshByID)
    }

    func testClearWatermarkParsingPrefersBodyThenDateHeader() {
        let body = Data("{\"serverTime\": 1700000000123, \"clearedThroughMessageId\": 42}".utf8)
        let parsed = ConversationClearWatermark.parse(
            body: body, dateHeader: "Tue, 14 Nov 2023 22:13:20 GMT"
        )
        XCTAssertEqual(parsed.serverTimeMs, 1_700_000_000_123)
        XCTAssertEqual(parsed.maxNumericMessageID, 42)
        // 秒级与 ISO8601 字符串都认。
        XCTAssertEqual(
            ConversationClearWatermark.parse(
                body: Data("{\"server_time\": 1700000000}".utf8), dateHeader: nil
            ).serverTimeMs,
            1_700_000_000_000
        )
        XCTAssertEqual(
            ConversationClearWatermark.parse(
                body: Data("{\"endedAt\": \"2023-11-14T22:13:20Z\"}".utf8),
                dateHeader: nil
            ).serverTimeMs,
            1_700_000_000_000
        )
        // 响应体没有时间字段时退到 HTTP Date 头（服务端时钟）。
        XCTAssertEqual(
            ConversationClearWatermark.parse(
                body: Data("{\"ok\": true}".utf8),
                dateHeader: "Tue, 14 Nov 2023 22:13:20 GMT"
            ).serverTimeMs,
            1_700_000_000_000
        )
        XCTAssertNil(
            ConversationClearWatermark.parse(body: Data(), dateHeader: nil).serverTimeMs
        )
    }

    /// 官方账号「慢客厅」：判据集中、墓碑永不挡反馈通道。
    func testOfficialAccountProtection() async throws {
        XCTAssertTrue(TanzhenOfficialAccount.isOfficial(33))
        XCTAssertFalse(TanzhenOfficialAccount.isOfficial(34))
        let official = try JSONDecoder().decode(
            PublicProfile.self,
            from: Data("{\"id\": 33, \"publicId\": \"official\"}".utf8)
        )
        XCTAssertTrue(official.isOfficial)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let account = root.appendingPathComponent("1", isDirectory: true)
        try FileManager.default.createDirectory(
            at: account, withIntermediateDirectories: true
        )
        // 即使旧数据里有官方账号墓碑，也不挡反馈消息。
        try Data("{\"33\": 4102444800000}".utf8).write(
            to: account.appendingPathComponent("cleared.json")
        )
        let store = ChatLocalStore(rootURL: root)
        let feedback = ChatMessage(
            id: "fb-1", senderId: 33, recipientId: 1, content: "意见",
            createdAt: 1_700_000_000_000, kindRaw: "text", images: [], voice: nil
        )
        let cleared = await store.isCleared(feedback, ownerID: 1, peerID: 33)
        XCTAssertFalse(cleared)
    }

    /// 清除广播与聊天页内存清理：收到信号后发送被拒绝。
    func testConversationClearedBroadcastAndChatVMClear() async throws {
        let center = NotificationCenter()
        var received: [(Int, Int)] = []
        let token = center.addObserver(
            forName: .tanzhenConversationCleared, object: nil, queue: nil
        ) { note in
            if let clear = TanzhenDeletionBroadcast.conversationClear(
                from: note.userInfo
            ) {
                received.append((clear.ownerID, clear.peerID))
            }
        }
        defer { center.removeObserver(token) }
        TanzhenDeletionBroadcast.conversationCleared(ownerID: 10, peerID: 20, center: center)
        TanzhenDeletionBroadcast.conversationCleared(ownerID: 0, peerID: 20, center: center)
        XCTAssertEqual(received.map(\.0), [10])
        XCTAssertEqual(received.map(\.1), [20])

        let profile = try JSONDecoder().decode(
            PublicProfile.self,
            from: Data("{\"id\": 20, \"publicId\": \"user20\"}".utf8)
        )
        let vm = await MainActor.run { ChatVM(profile: profile) }
        await MainActor.run { vm.clearInMemory() }
        let cleared = await MainActor.run { vm.conversationCleared }
        XCTAssertTrue(cleared)
        let messagesEmpty = await MainActor.run { vm.messages.isEmpty }
        XCTAssertTrue(messagesEmpty)
        let sent = await vm.send("还想发")
        XCTAssertFalse(sent)
    }

    private func decode(_ json: String) throws -> ChatMessage {
        try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
    }
}
