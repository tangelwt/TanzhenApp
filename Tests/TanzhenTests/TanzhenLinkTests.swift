import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import XCTest
@testable import 探真

final class TanzhenLinkTests: XCTestCase {
    func testBetaAPIRequestsKeepStagingPathAndQuery() throws {
        let base = API.serviceBase(configuredOrigin: "https://example.invalid/tanzhen-beta")
        let url = try XCTUnwrap(API.requestURL("/api/companions/42?pendingOnly=true", base: base))
        XCTAssertEqual(url.absoluteString, "https://example.invalid/tanzhen-beta/api/companions/42?pendingOnly=true")
        XCTAssertEqual(API.serviceBase(configuredOrigin: "http://example.invalid").host, "aipeini.cn")
    }

    func testBetaStorageUsesSeparateNamesWithoutRenamingProductionStorage() {
        let production = API.serviceBase(configuredOrigin: nil)
        let explicitProduction = API.serviceBase(configuredOrigin: "https://aipeini.cn")
        let beta = API.serviceBase(configuredOrigin: "https://aipeini.cn/tanzhen-beta")
        XCTAssertEqual(explicitProduction, production)
        for name in ["com.aipeini.tanzhen", "TanzhenProfile", "TanzhenSnapshots", "TanzhenChat"] {
            XCTAssertEqual(TanzhenEnvironment.localName(name, serviceBase: explicitProduction), name)
        }
        XCTAssertEqual(TanzhenEnvironment.localName("TanzhenChat", serviceBase: beta), "TanzhenChat.beta")
    }

    func testCommunityFitCountsAllNineteenAnswersWithoutAdmissionThreshold() {
        var answers = CommunityFitAnswers()
        XCTAssertEqual(CommunityFitAnswers.questions.count, 19)
        XCTAssertNil(answers.matchedCount)
        for index in answers.responses.indices { answers.responses[index] = index < 11 }
        XCTAssertEqual(answers.matchedCount, 11)
        answers.responses[18] = true
        XCTAssertEqual(answers.matchedCount, 12)
    }

    func testIllustratedAvatarsHavePackagedImages() {
        let avatars = IllustratedAvatar.allCases
        XCTAssertEqual(avatars.count, 36)
        for avatar in avatars {
            XCTAssertNotNil(UIImage(named: avatar.assetName), "Missing avatar asset: \(avatar.assetName)")
        }
    }

    func testSavedMomentsAreLocalToEachAccountAndCanBeRemoved() {
        var data = SavedMomentsStore.toggling(27, for: 10, in: Data())
        XCTAssertEqual(SavedMomentsStore.ids(for: 10, in: data), [27])
        XCTAssertTrue(SavedMomentsStore.ids(for: 11, in: data).isEmpty)
        data = SavedMomentsStore.toggling(27, for: 10, in: data)
        XCTAssertTrue(SavedMomentsStore.ids(for: 10, in: data).isEmpty)
    }

    func testAdmissionRequiresEveryQuestionToBeAnswered() {
        var answers = AdmissionAnswers()
        for index in 0..<(AdmissionAnswers.questionCount - 1) {
            answers.responses[index] = .often
        }

        XCTAssertFalse(answers.isComplete)
        XCTAssertFalse(answers.passes)
        XCTAssertFalse(answers.allAffirmed)
    }

    func testAdmissionPassesAtMinimumScore() {
        var answers = AdmissionAnswers()
        answers.responses = [
            .often, .often, .often, .often, .often, .rarely, .often, .often,
        ]

        XCTAssertEqual(answers.score, AdmissionAnswers.minimumPassingScore)
        XCTAssertTrue(answers.passes)
    }

    func testAdmissionRejectsBelowMinimumScore() {
        var answers = AdmissionAnswers()
        answers.responses = [
            .sometimes, .sometimes, .sometimes, .sometimes,
            .sometimes, .sometimes, .sometimes, .sometimes,
        ]

        XCTAssertEqual(answers.score, 8)
        XCTAssertFalse(answers.passes)
    }

    func testAdmissionReverseScoresTheLastTwoQuestions() {
        var lowSensitivityAnswers = AdmissionAnswers()
        lowSensitivityAnswers.responses = [
            .rarely, .rarely, .rarely, .rarely, .rarely, .rarely, .often, .often,
        ]
        var highSensitivityAnswers = AdmissionAnswers()
        highSensitivityAnswers.responses = [
            .often, .often, .often, .often, .often, .often, .rarely, .rarely,
        ]

        XCTAssertEqual(lowSensitivityAnswers.score, 0)
        XCTAssertEqual(highSensitivityAnswers.score, 16)
        XCTAssertFalse(lowSensitivityAnswers.passes)
        XCTAssertTrue(highSensitivityAnswers.passes)
    }

    func testAdmissionOnlyAffirmsLegacyServerGateAfterPassing() {
        var answers = AdmissionAnswers()
        XCTAssertTrue(answers.requestBody.values.allSatisfy { !$0 })

        answers.responses = [
            .often, .often, .often, .often, .often, .often, .rarely, .rarely,
        ]

        XCTAssertTrue(answers.requestBody.values.allSatisfy { $0 })
    }

    func testConnectionStepDoesNotRequireThirdStepInterestTags() {
        var profile = RegistrationProfile()
        profile.connectionIntent = RegistrationOptions.connectionIntents[0]
        profile.pace = RegistrationOptions.paces[0]
        profile.responseStyle = RegistrationOptions.responseStyles[0]

        XCTAssertTrue(profile.isReadyForConnectionStep)
        XCTAssertTrue(profile.interestTags.isEmpty)
    }

    func testParsesCurrentPublicProfileLink() {
        XCTAssertEqual(
            TanzhenLink.publicID(from: URL(string: "tanzhen://u/mori2026")!),
            "mori2026"
        )
    }

    func testRejectsUnexpectedOrRetiredLinks() {
        XCTAssertNil(TanzhenLink.publicID(from: URL(string: "https://aipeini.cn/u/MORI2026")!))
        XCTAssertNil(TanzhenLink.publicID(from: URL(string: "tanzhen://u/TZ-2ABCD3")!))
        XCTAssertNil(TanzhenLink.publicID(from: URL(string: "tanzhen://u/a-1")!))
    }

    func testAllowsShortOrSingleTypePublicIDs() {
        XCTAssertEqual(TanzhenLink.publicID(from: URL(string: "tanzhen://u/A")!), "A")
        XCTAssertEqual(TanzhenLink.publicID(from: URL(string: "tanzhen://u/onlyletters")!), "onlyletters")
        XCTAssertEqual(TanzhenLink.publicID(from: URL(string: "tanzhen://u/12345678")!), "12345678")
    }

    func testQRCodePayloadAcceptsProfileLinkAndPlainID() {
        XCTAssertEqual(TanzhenQRCode.publicID(from: "tanzhen://u/mori2026"), "mori2026")
        XCTAssertEqual(TanzhenQRCode.publicID(from: "  MORI2026\n"), "MORI2026")
        XCTAssertNil(TanzhenQRCode.publicID(from: "https://example.com/mori2026"))
    }

    func testDecodesQRCodeFromPhotoData() throws {
        let payload = "tanzhen://u/mori2026"
        let generator = CIFilter.qrCodeGenerator()
        generator.message = Data(payload.utf8)
        generator.correctionLevel = "M"

        let scaledCode = try XCTUnwrap(generator.outputImage).transformed(
            by: CGAffineTransform(scaleX: 12, y: 12)
        )
        let context = CIContext()
        let cgImage = try XCTUnwrap(context.createCGImage(scaledCode, from: scaledCode.extent))
        let codeImage = UIImage(cgImage: cgImage)
        let quietZone: CGFloat = 48
        let canvasSize = CGSize(
            width: codeImage.size.width + quietZone * 2,
            height: codeImage.size.height + quietZone * 2
        )
        let photo = UIGraphicsImageRenderer(size: canvasSize).image { renderer in
            UIColor.white.setFill()
            renderer.fill(CGRect(origin: .zero, size: canvasSize))
            codeImage.draw(at: CGPoint(x: quietZone, y: quietZone))
        }
        let data = try XCTUnwrap(photo.pngData())

        XCTAssertTrue(try QRCodeImageDecoder.payloads(from: data).contains(payload))
    }

    func testReturnsNoPayloadForPhotoWithoutQRCode() throws {
        let size = CGSize(width: 240, height: 240)
        let photo = UIGraphicsImageRenderer(size: size).image { renderer in
            UIColor.white.setFill()
            renderer.fill(CGRect(origin: .zero, size: size))
        }
        let data = try XCTUnwrap(photo.pngData())

        XCTAssertTrue(try QRCodeImageDecoder.payloads(from: data).isEmpty)
    }

    func testLegacyGentleStatusMessagesRemainHidden() {
        let status = GentleStatusMessage.templates[0]
        let encoded = GentleStatusMessage.marker + status

        XCTAssertTrue(GentleStatusMessage.isStatusMessage(encoded))
        XCTAssertTrue(GentleStatusMessage.isStatusMessage(GentleStatusMessage.marker))
        XCTAssertTrue(GentleStatusMessage.isStatusMessage(status))
        XCTAssertFalse(GentleStatusMessage.isStatusMessage("普通消息"))
    }

    func testLegacyGentleStatusMessagesDoNotChangeScrollTarget() {
        func message(id: String, content: String, createdAt: Double) -> ChatMessage {
            ChatMessage(
                id: id,
                senderId: 1,
                recipientId: 2,
                content: content,
                createdAt: createdAt,
                kindRaw: ChatMessageKind.text.rawValue,
                images: [],
                voice: nil
            )
        }

        let status = GentleStatusMessage.templates[1]
        let messages = [
            message(id: "status", content: GentleStatusMessage.marker + status, createdAt: 1),
            message(id: "ordinary", content: "普通消息", createdAt: 2),
            message(id: "clear", content: GentleStatusMessage.marker, createdAt: 3),
        ]
        XCTAssertEqual(
            GentleStatusMessage.latestVisibleMessageID(in: messages),
            "ordinary",
            "轻轻说明和清空说明都不应改变聊天消息的滚动目标"
        )
    }

    func testChatScrollTargetIsAlwaysLatestVisibleMessage() {
        // 进来、发完、新消息到、从信纸返回都滚到最新可见消息：
        // 滚动目标恒为最后一条非轻轻说明消息，空会话无目标。
        func message(id: String, createdAt: Double) -> ChatMessage {
            ChatMessage(
                id: id, senderId: 1, recipientId: 2, content: "消息",
                createdAt: createdAt, kindRaw: ChatMessageKind.text.rawValue,
                images: [], voice: nil
            )
        }
        XCTAssertNil(GentleStatusMessage.latestVisibleMessageID(in: []))
        XCTAssertEqual(
            GentleStatusMessage.latestVisibleMessageID(in: [
                message(id: "old", createdAt: 1),
                message(id: "latest", createdAt: 2),
            ]),
            "latest"
        )
    }

    func testUnreadCountRespectsBaselineWatermarkAndKinds() {
        func message(
            id: String, senderId: Int, createdAt: Double,
            content: String = "你好", burnPlaceholderRaw: String? = nil,
            burnAfterRead: Bool? = nil
        ) -> ChatMessage {
            ChatMessage(
                id: id, senderId: senderId, recipientId: 1, content: content,
                createdAt: createdAt, kindRaw: ChatMessageKind.text.rawValue,
                images: [], voice: nil, burnAfterRead: burnAfterRead,
                burnPlaceholderRaw: burnPlaceholderRaw
            )
        }
        let status = GentleStatusMessage.marker + GentleStatusMessage.templates[0]
        let messages = [
            message(id: "before-baseline", senderId: 2, createdAt: 50),
            message(id: "mine", senderId: 1, createdAt: 200),
            message(id: "status", senderId: 2, createdAt: 210, content: status),
            message(id: "burned", senderId: 2, createdAt: 220,
                    content: "", burnPlaceholderRaw: "burned", burnAfterRead: true),
            message(id: "sealed", senderId: 2, createdAt: 230,
                    content: "", burnPlaceholderRaw: "sealed", burnAfterRead: true),
            message(id: "read", senderId: 2, createdAt: 240),
            message(id: "unread-1", senderId: 2, createdAt: 250),
            message(id: "unread-2", senderId: 2, createdAt: 250),
        ]
        // 基线 100：基线前历史不算；自己发的、轻轻说明、灰烬占位不算；
        // 密封阅后即焚算未读。水位在 read（240）时剩 sealed 之前已读？
        // sealed 在水位之前不算，只剩 250 的两条。
        XCTAssertEqual(
            UnreadCounter.unreadCount(
                messages: messages, ownerID: 1,
                watermark: UnreadWatermark(createdAt: 240, messageID: "read"),
                baseline: 100
            ),
            2
        )
        // 无水位：sealed + read + 两条 250 = 4。
        XCTAssertEqual(
            UnreadCounter.unreadCount(
                messages: messages, ownerID: 1, watermark: nil, baseline: 100
            ),
            4
        )
        // 同毫秒按 id 分界：水位 unread-1 时只剩 unread-2。
        XCTAssertEqual(
            UnreadCounter.unreadCount(
                messages: messages, ownerID: 1,
                watermark: UnreadWatermark(createdAt: 250, messageID: "unread-1"),
                baseline: 100
            ),
            1
        )
        // 读完清零：水位推进到最新对方消息后未读为 0。
        let latest = UnreadCounter.latestIncoming(messages: messages, ownerID: 1)
        XCTAssertEqual(latest, UnreadWatermark(createdAt: 250, messageID: "unread-2"))
        XCTAssertEqual(
            UnreadCounter.unreadCount(
                messages: messages, ownerID: 1, watermark: latest, baseline: 100
            ),
            0
        )
    }

    func testBadgeTotalIsInvitesPlusUnread() {
        XCTAssertEqual(UnreadCounter.badgeTotal(pendingInvites: 2, unreadByPeer: [7: 3, 8: 1]), 6)
        XCTAssertEqual(UnreadCounter.badgeTotal(pendingInvites: 0, unreadByPeer: [:]), 0)
        // 邀请接受/拒绝后 pendingInvites 归零，角标只剩未读。
        XCTAssertEqual(UnreadCounter.badgeTotal(pendingInvites: 0, unreadByPeer: [7: 3]), 3)
    }

    func testLetterDraftAlwaysRestoresAsBurn() throws {
        // 信纸只写阅后即焚：无标记旧格式、明确普通长信、焚毁草稿，
        // 恢复一律转焚毁，内容保留、绝不误发普通信。
        for json in [
            #"{"segments":[{"blockID":"x","kind":"text","text":"秘密"}],"updatedAt":1}"#,
            #"{"segments":[{"blockID":"x","kind":"text","text":"你好"}],"burnAfterRead":false,"assistantUsed":false,"updatedAt":1}"#,
            #"{"segments":[{"blockID":"x","kind":"text","text":"焚毁"}],"burnAfterRead":true,"assistantUsed":true,"updatedAt":1}"#,
        ] {
            let draft = try JSONDecoder().decode(LetterDraft.self, from: Data(json.utf8))
            XCTAssertTrue(draft.burnAfterRead)
            XCTAssertTrue(draft.hasContent)
        }
    }

    func testImageInsertDestinationCapturedAtSelection() {
        // 在信纸里选图、处理期间退出信纸：仍进信纸草稿，不进普通输入框。
        XCTAssertEqual(
            ImageInsertDestination.resolve(captured: .letter, composerVisibleNow: false),
            .letter
        )
        // 在聊天里选图、处理期间进了信纸：仍进普通输入框。
        XCTAssertEqual(
            ImageInsertDestination.resolve(captured: .chat, composerVisibleNow: true),
            .chat
        )
        // 无捕获时按当前界面。
        XCTAssertEqual(ImageInsertDestination.resolve(captured: nil, composerVisibleNow: true), .letter)
        XCTAssertEqual(ImageInsertDestination.resolve(captured: nil, composerVisibleNow: false), .chat)
    }

    func testComposerTrailingButtonStates() {
        func resolve(
            draft: String = "",
            hasPendingImages: Bool = false,
            preparingImages: Bool = false,
            isSending: Bool = false,
            hasPendingVoice: Bool = false
        ) -> ChatComposerTrailingButton {
            ChatComposerTrailingButton.resolve(
                draft: draft,
                hasPendingImages: hasPendingImages,
                preparingImages: preparingImages,
                isSending: isSending,
                hasPendingVoice: hasPendingVoice,
                maximumLength: ChatVM.maximumLength
            )
        }

        // 空输入框、无待发内容：话筒；纯空白同样是话筒。
        XCTAssertEqual(resolve(), .microphone)
        XCTAssertEqual(resolve(draft: "  \n "), .microphone)
        // 有文字（含组字中的草稿，只要已同步进 draft）或待发图片：发送可点。
        XCTAssertEqual(resolve(draft: "你"), .send(isEnabled: true, showsSpinner: false))
        XCTAssertEqual(resolve(hasPendingImages: true), .send(isEnabled: true, showsSpinner: false))

        // 必修回归：空输入框选图处理中必须是置灰发送而非话筒，
        // 防误触录音让语音抢在图片前面发出。
        XCTAssertEqual(
            resolve(preparingImages: true),
            .send(isEnabled: false, showsSpinner: false)
        )
        // 处理中已有文字/待发图片同样置灰，不可抢发。
        XCTAssertEqual(
            resolve(draft: "好", preparingImages: true),
            .send(isEnabled: false, showsSpinner: false)
        )
        XCTAssertEqual(
            resolve(hasPendingImages: true, preparingImages: true),
            .send(isEnabled: false, showsSpinner: false)
        )
        // 处理完按状态切换：图片进托盘后发送可点；图片没读出来
        // 且输入框仍空时回到话筒。
        XCTAssertEqual(resolve(hasPendingImages: true), .send(isEnabled: true, showsSpinner: false))
        XCTAssertEqual(resolve(), .microphone)

        // 超长置灰发送（提示另行显示、不截断）；正好上限可发。
        XCTAssertEqual(
            resolve(draft: String(repeating: "字", count: ChatVM.maximumLength + 1)),
            .send(isEnabled: false, showsSpinner: false)
        )
        XCTAssertEqual(
            resolve(draft: String(repeating: "字", count: ChatVM.maximumLength)),
            .send(isEnabled: true, showsSpinner: false)
        )
        // 图文超长同样置灰。
        XCTAssertEqual(
            resolve(
                draft: String(repeating: "字", count: ChatVM.maximumLength + 1),
                hasPendingImages: true
            ),
            .send(isEnabled: false, showsSpinner: false)
        )

        // 发送/语音入队中：发送位转圈且禁用，不闪回话筒。
        XCTAssertEqual(resolve(isSending: true), .send(isEnabled: false, showsSpinner: true))
        XCTAssertEqual(
            resolve(isSending: true, hasPendingVoice: true),
            .send(isEnabled: false, showsSpinner: true)
        )
        // 语音入队失败后待发语音还在、已不在发送中：发送键恢复
        // 可点重试，不假转圈。
        XCTAssertEqual(
            resolve(hasPendingVoice: true),
            .send(isEnabled: true, showsSpinner: false)
        )
    }

    func testPushRegistrationDecision() {
        // 已开启、已登录、未登记过：登记。
        XCTAssertTrue(PushRegistrationDecision.shouldRegister(
            isEnabled: true, ownerID: 7, hasAuthToken: true, token: "abc",
            lastRegisteredToken: nil, lastRegisteredOwnerID: nil
        ))
        // 同账号同 token 已登记：不重复。
        XCTAssertFalse(PushRegistrationDecision.shouldRegister(
            isEnabled: true, ownerID: 7, hasAuthToken: true, token: "abc",
            lastRegisteredToken: "abc", lastRegisteredOwnerID: 7
        ))
        // 换账号：同一 token 必须为新账号重新登记。
        XCTAssertTrue(PushRegistrationDecision.shouldRegister(
            isEnabled: true, ownerID: 8, hasAuthToken: true, token: "abc",
            lastRegisteredToken: "abc", lastRegisteredOwnerID: 7
        ))
        // 未登录/已退出：绝不登记到旧账号。
        XCTAssertFalse(PushRegistrationDecision.shouldRegister(
            isEnabled: true, ownerID: nil, hasAuthToken: false, token: "abc",
            lastRegisteredToken: nil, lastRegisteredOwnerID: nil
        ))
        // 已关闭推送或无 token：不登记。
        XCTAssertFalse(PushRegistrationDecision.shouldRegister(
            isEnabled: false, ownerID: 7, hasAuthToken: true, token: "abc",
            lastRegisteredToken: nil, lastRegisteredOwnerID: nil
        ))
        XCTAssertFalse(PushRegistrationDecision.shouldRegister(
            isEnabled: true, ownerID: 7, hasAuthToken: true, token: nil,
            lastRegisteredToken: nil, lastRegisteredOwnerID: nil
        ))
    }

    func testPushRouteParsing() {
        XCTAssertEqual(PushRouter.route(type: "companion_invite", fromUserID: 9), .invitations)
        XCTAssertEqual(PushRouter.route(type: "slow_letter", fromUserID: 9), .conversation(peerID: 9))
        XCTAssertEqual(PushRouter.route(type: "message", fromUserID: nil), .messages)
        XCTAssertEqual(PushRouter.route(type: "slow_letter", fromUserID: 0), .messages)
        XCTAssertNil(PushRouter.route(type: "unknown", fromUserID: 9))
        XCTAssertNil(PushRouter.route(type: nil, fromUserID: nil))
    }

    func testBadgeRefreshGateRejectsStaleRefreshAfterLocalClear() {
        var gate = BadgeRefreshGate()
        // 刷新出发时捕获代次；期间接受邀请清掉红点（本地推进代次），
        // 旧刷新回来不得写回。
        let captured = gate.localMutationGeneration
        XCTAssertTrue(gate.mayWrite(capturedMutationGeneration: captured))
        gate.noteLocalMutation()
        XCTAssertFalse(gate.mayWrite(capturedMutationGeneration: captured))
        // 补跑一轮捕获新代次后可以写。
        XCTAssertTrue(gate.mayWrite(capturedMutationGeneration: gate.localMutationGeneration))
    }

    func testPendingPushRouteBoundToAccountAndToken() {
        // 推送带收件人：当前账号不一致丢弃，一致才跳。
        let targeted = PendingPushRoute(
            route: .conversation(peerID: 9), targetOwnerID: 7, expectedToken: "token-a"
        )
        XCTAssertTrue(targeted.matches(currentOwnerID: 7, currentToken: "token-a"))
        XCTAssertFalse(targeted.matches(currentOwnerID: 8, currentToken: "token-a"))
        XCTAssertFalse(targeted.matches(currentOwnerID: 7, currentToken: "token-b"))
        XCTAssertFalse(targeted.matches(currentOwnerID: nil, currentToken: "token-a"))
        XCTAssertFalse(targeted.matches(currentOwnerID: 7, currentToken: nil))
        // 推送没带收件人：绑点通知时的登录凭证，换账号换凭证即丢弃。
        let tokenBound = PendingPushRoute(
            route: .invitations, targetOwnerID: nil, expectedToken: "token-a"
        )
        XCTAssertTrue(tokenBound.matches(currentOwnerID: 7, currentToken: "token-a"))
        XCTAssertFalse(tokenBound.matches(currentOwnerID: 8, currentToken: "token-b"))
        // 两样都无从核对：不跳。
        let unbound = PendingPushRoute(route: .messages, targetOwnerID: nil, expectedToken: nil)
        XCTAssertFalse(unbound.matches(currentOwnerID: 7, currentToken: "token-a"))
    }

    func testPushUnregisterRetryDecision() {
        // 无待补发记录：什么都不做。
        XCTAssertEqual(PushUnregisterRetryDecision.action(
            pendingToken: nil, pendingOwnerID: 7, currentOwnerID: 7,
            hasAuthToken: true, isEnabled: false, currentDeviceToken: "dev"
        ), .none)
        // 已退出登录、无凭证：等下次登录再补。
        XCTAssertEqual(PushUnregisterRetryDecision.action(
            pendingToken: "dev", pendingOwnerID: 7, currentOwnerID: nil,
            hasAuthToken: false, isEnabled: true, currentDeviceToken: "dev"
        ), .wait)
        // 同一账号重新开启推送：重新登记是最新意图，旧待注销作废。
        XCTAssertEqual(PushUnregisterRetryDecision.action(
            pendingToken: "dev", pendingOwnerID: 7, currentOwnerID: 7,
            hasAuthToken: true, isEnabled: true, currentDeviceToken: "dev"
        ), .clear)
        // 同一账号但推送仍关着：补发注销。
        XCTAssertEqual(PushUnregisterRetryDecision.action(
            pendingToken: "dev", pendingOwnerID: 7, currentOwnerID: 7,
            hasAuthToken: true, isEnabled: false, currentDeviceToken: "dev"
        ), .send)
        // 换了账号登录：仍补发，把设备从旧账号登记里摘掉。
        XCTAssertEqual(PushUnregisterRetryDecision.action(
            pendingToken: "dev", pendingOwnerID: 7, currentOwnerID: 8,
            hasAuthToken: true, isEnabled: true, currentDeviceToken: "dev"
        ), .send)
        // 设备 token 已换新：旧 token 的待注销仍要补发。
        XCTAssertEqual(PushUnregisterRetryDecision.action(
            pendingToken: "dev-old", pendingOwnerID: 7, currentOwnerID: 7,
            hasAuthToken: true, isEnabled: true, currentDeviceToken: "dev-new"
        ), .send)
    }

    func testBlockedUsersPersistPerAccount() {
        var data = BlockedUsersStore.blocking(21, for: 10, in: Data())
        data = BlockedUsersStore.blocking(22, for: 10, in: data)
        data = BlockedUsersStore.blocking(21, for: 10, in: data)
        XCTAssertEqual(BlockedUsersStore.ids(for: 10, in: data), [21, 22])
        // 按账号隔离：B 的名单不受 A 影响。
        XCTAssertTrue(BlockedUsersStore.ids(for: 11, in: data).isEmpty)
        data = BlockedUsersStore.blocking(21, for: 11, in: data)
        XCTAssertEqual(BlockedUsersStore.ids(for: 11, in: data), [21])
        // 不能拉黑自己/无效 id。
        data = BlockedUsersStore.blocking(10, for: 10, in: data)
        data = BlockedUsersStore.blocking(0, for: 10, in: data)
        XCTAssertEqual(BlockedUsersStore.ids(for: 10, in: data), [21, 22])
        // 注销账号清掉该账号名单，不影响别人。
        data = BlockedUsersStore.removingAccount(10, in: data)
        XCTAssertTrue(BlockedUsersStore.ids(for: 10, in: data).isEmpty)
        XCTAssertEqual(BlockedUsersStore.ids(for: 11, in: data), [21])
    }

    func testGentleStatusStateDecodesSavedValueAndClearedValue() throws {
        let saved = try JSONDecoder().decode(
            GentleStatusState.self,
            from: Data("{\"gentleStatus\":\"我更喜欢文字沟通\"}".utf8)
        )
        let cleared = try JSONDecoder().decode(
            GentleStatusState.self,
            from: Data("{\"gentleStatus\":null}".utf8)
        )

        XCTAssertEqual(saved.gentleStatus, "我更喜欢文字沟通")
        XCTAssertNil(cleared.gentleStatus)
    }

    func testVisibilityUsesPublishedEditingLabels() {
        XCTAssertEqual(Visibility.public.label, L10n.string("公开到遇见"))
        XCTAssertEqual(Visibility.companions.label, L10n.string("仅同频的人可见"))
        XCTAssertEqual(Visibility.private.label, L10n.string("仅自己可见"))
    }

    func testEnglishLocalizationIsBundledForCoreProductLanguage() throws {
        let appBundle = Bundle(for: Session.self)
        let path = try XCTUnwrap(appBundle.path(forResource: "en", ofType: "lproj"))
        let englishBundle = try XCTUnwrap(Bundle(path: path))

        XCTAssertEqual(L10n.string("遇见", bundle: englishBundle), "Meet")
        XCTAssertEqual(L10n.string("同频", bundle: englishBundle), "Connections")
        XCTAssertEqual(L10n.string("轻轻说明", bundle: englishBundle), "Gentle Note")
        XCTAssertEqual(L10n.string("认识卡", bundle: englishBundle), "Profile Card")
        XCTAssertEqual(L10n.string("探真", bundle: englishBundle), "TalkZen")
    }

    func testEnglishCatalogContainsTheCompleteInterfaceTranslation() throws {
        let appBundle = Bundle(for: Session.self)
        let path = try XCTUnwrap(appBundle.path(forResource: "en", ofType: "lproj"))
        let englishBundle = try XCTUnwrap(Bundle(path: path))
        let stringsURL = try XCTUnwrap(englishBundle.url(forResource: "Localizable", withExtension: "strings"))
        let data = try Data(contentsOf: stringsURL)
        let values = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String]
        )

        XCTAssertGreaterThanOrEqual(values.count, 700)
    }

    func testPublicMomentsDecodesPreviewAccess() throws {
        let moments = try JSONDecoder().decode(
            PublicMoments.self,
            from: Data("{\"profile\":{\"id\":77,\"publicId\":\"Preview77\"},\"posts\":[],\"access\":\"preview\"}".utf8)
        )

        XCTAssertEqual(moments.access, .preview)
    }

    func testResponseDecodesRealIdentityForProfileNavigation() throws {
        let response = try JSONDecoder().decode(
            Response.self,
            from: Data(
                "{\"id\":9,\"post_id\":29,\"user_id\":21,\"author_public_id\":\"TANGEL\",\"author_nickname\":\"TZ\",\"author_avatar_id\":\"avatar-id\",\"type\":\"message\",\"message\":\"你好\",\"created_at\":1789409839669,\"understanding_count\":3,\"viewer_understood\":true,\"reply_to_response_id\":7,\"reply_to_author_nickname\":\"知远\"}".utf8
            )
        )

        XCTAssertEqual(response.authorDisplayName, "TZ")
        XCTAssertEqual(response.authorPublicId, "TANGEL")
        XCTAssertEqual(response.authorAvatarId, "avatar-id")
        XCTAssertEqual(response.actualUnderstandingCount, 3)
        XCTAssertTrue(response.hasViewerUnderstood)
        XCTAssertEqual(response.replyToResponseId, 7)
        XCTAssertEqual(response.replyToAuthorNickname, "知远")
    }

    func testEncounterPreviewKeepsOnlyTwoNewestWrittenResponses() throws {
        let responses = try JSONDecoder().decode(
            [Response].self,
            from: Data(
                """
                [
                  {"id":1,"post_id":29,"user_id":21,"type":"message","message":"第一条","created_at":1},
                  {"id":2,"post_id":29,"user_id":21,"type":"understand","created_at":2},
                  {"id":3,"post_id":29,"user_id":22,"type":"message","message":"第二条","created_at":3},
                  {"id":4,"post_id":29,"user_id":23,"type":"message","message":"第三条","created_at":4}
                ]
                """.utf8
            )
        )

        XCTAssertEqual(EncounterCommentPreview.items(from: responses).map(\.id), [3, 4])
    }

    func testEncounterPoolMixesAuthorsByPublishTimeAndKeepsOldPosts() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let nowMilliseconds = now.timeIntervalSince1970 * 1000
        let windowMilliseconds = Double(7 * 24 * 60 * 60 * 1000)
        let otherNew = makePost(id: 1, userId: 20, createdAt: nowMilliseconds - 1_000)
        let ownMiddle = makePost(id: 2, userId: 10, createdAt: nowMilliseconds - 2_000)
        let otherOld = makePost(id: 3, userId: 30, createdAt: nowMilliseconds - 3_000)
        let ownAtBoundary = makePost(
            id: 4,
            userId: 10,
            createdAt: nowMilliseconds - windowMilliseconds
        )
        let privateOwn = makePost(
            id: 5,
            userId: 10,
            createdAt: nowMilliseconds - 500,
            visibility: .private
        )
        let olderOwn = makePost(
            id: 6,
            userId: 10,
            createdAt: nowMilliseconds - windowMilliseconds - 1
        )
        let olderOther = makePost(
            id: 7,
            userId: 40,
            createdAt: nowMilliseconds - windowMilliseconds - 1
        )

        let result = EncounterPostPool.merged(
            encounterPosts: [olderOther, otherOld, otherNew],
            ownPosts: [olderOwn, privateOwn, ownAtBoundary, ownMiddle]
        )

        XCTAssertEqual(result.map(\.id), [1, 2, 3, 4, 7, 6])
    }

    func testEncounterPoolUsesDescendingIDForEqualPublishTime() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let timestamp = now.timeIntervalSince1970 * 1000 - 1_000
        let lowerID = makePost(id: 7, userId: 20, createdAt: timestamp)
        let higherID = makePost(id: 8, userId: 10, createdAt: timestamp)

        let result = EncounterPostPool.merged(
            encounterPosts: [lowerID],
            ownPosts: [higherID]
        )

        XCTAssertEqual(result.map(\.id), [8, 7])
    }

    func testPostSnapshotsPersistAndStaySeparatedByAccount() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ContentSnapshotStore(rootURL: root)
        let first = makePost(id: 101, userId: 10, createdAt: 1_800_000_000_000)
        let second = makePost(id: 202, userId: 20, createdAt: 1_800_000_001_000)

        try await store.savePosts([first], ownerID: 10, kind: .encounters)
        try await store.savePosts([second], ownerID: 20, kind: .encounters)

        let firstAccount = await store.posts(ownerID: 10, kind: .encounters)
        let secondAccount = await store.posts(ownerID: 20, kind: .encounters)
        XCTAssertEqual(firstAccount?.map(\.id), [101])
        XCTAssertEqual(secondAccount?.map(\.id), [202])
    }

    func testUnavailableResourceSnapshotsCanBeRemoved() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ContentSnapshotStore(rootURL: root)
        let ownerID = 10
        let publicID = "CacheUser"
        let profile = try JSONDecoder().decode(
            PublicProfile.self,
            from: Data("{\"id\":77,\"publicId\":\"\(publicID)\"}".utf8)
        )
        let post = makePost(id: 303, userId: profile.id, createdAt: 1_800_000_002_000)

        try await store.saveUserLookup(
            UserLookup(profile: profile, relation: nil, latestPost: post),
            ownerID: ownerID,
            publicID: publicID
        )
        try await store.savePublicMoments(
            PublicMoments(profile: profile, posts: [post]),
            ownerID: ownerID,
            publicID: publicID
        )
        try await store.savePostDetail(
            PostDetail(post: post, responses: []),
            ownerID: ownerID
        )

        await store.removeUserLookup(ownerID: ownerID, publicID: publicID.lowercased())
        await store.removePublicMoments(ownerID: ownerID, publicID: publicID.lowercased())
        await store.removePostDetail(ownerID: ownerID, postID: post.id)

        let lookup = await store.userLookup(ownerID: ownerID, publicID: publicID)
        let moments = await store.publicMoments(ownerID: ownerID, publicID: publicID)
        let detail = await store.postDetail(ownerID: ownerID, postID: post.id)
        XCTAssertNil(lookup)
        XCTAssertNil(moments)
        XCTAssertNil(detail)
    }

    func testPseudonymIsStable() {
        XCTAssertEqual(Pseudonym.of(1), L10n.string("风停了"))
        XCTAssertEqual(Pseudonym.of(15), L10n.string("风停了"))
    }

    func testSharedMomentReferencesRoundTripWithoutPostContent() throws {
        for text in [
            "tanzhen-share:v1:moment:42",
            "tanzhen-share:v1:moment:42:image:7",
            "tanzhen-share:v1:moment:42:video:8"
        ] {
            let reference = try XCTUnwrap(SharedMomentReference(messageText: text))
            XCTAssertEqual(reference.messageText, text)
            XCTAssertFalse(reference.previewText.contains(text))
            XCTAssertEqual(SharedMomentReference(messageText: reference.messageText), reference)
        }
    }

    func testSharedMomentReferenceRejectsMalformedOrNonCanonicalMessages() {
        for text in [
            "hello tanzhen-share:v1:moment:42", "tanzhen-share:v2:moment:42",
            "tanzhen-share:v1:moment:0", "tanzhen-share:v1:moment:-1",
            "tanzhen-share:v1:moment:042", "tanzhen-share:v1:moment:+42",
            "tanzhen-share:v1:moment:42:image:0", "tanzhen-share:v1:moment:42:audio:9",
            "tanzhen-share:v1:moment:42:image:7:extra", "tanzhen-share:v1:moment:42:",
            "tanzhen-share:v1:moment:42\n", "tanzhen-share:v1:moment:99999999999999999999999"
        ] {
            XCTAssertNil(SharedMomentReference(messageText: text), text)
        }
    }

    func testSharedMomentReferenceCanOnlySharePublicOriginalPosts() throws {
        let reference = try XCTUnwrap(SharedMomentReference(postID: 42))
        XCTAssertTrue(reference.canBeShared(from: makePost(id: 42, userId: 1, createdAt: 0, visibility: .public)))
        XCTAssertFalse(reference.canBeShared(from: makePost(id: 42, userId: 1, createdAt: 0, visibility: .companions)))
        XCTAssertFalse(reference.canBeShared(from: makePost(id: 42, userId: 1, createdAt: 0, visibility: .private)))
        XCTAssertFalse(reference.canBeShared(from: makePost(id: 43, userId: 1, createdAt: 0, visibility: .public)))
    }

    private func makePost(
        id: Int,
        userId: Int,
        createdAt: Double,
        visibility: Visibility = .public
    ) -> Post {
        Post(
            id: id,
            userId: userId,
            authorPublicId: nil,
            authorNickname: nil,
            authorAvatarId: nil,
            mood: nil,
            content: "片刻 \(id)",
            createdAt: createdAt,
            visibilityRaw: visibility.rawValue,
            reactionCount: 0,
            viewerUnderstood: false,
            messageCount: 0,
            matchReasons: nil,
            images: nil,
            video: nil,
            comments: nil
        )
    }
}
