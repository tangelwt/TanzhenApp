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

    private func decode(_ json: String) throws -> ChatMessage {
        try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
    }
}
