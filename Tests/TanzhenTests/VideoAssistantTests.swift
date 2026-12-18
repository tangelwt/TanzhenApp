import Foundation
import XCTest
@testable import 探真

final class VideoAssistantTests: XCTestCase {
    func testVideoLimitsAcceptBoundaryValues() {
        XCTAssertNil(PostVideoLimits.validationMessage(
            durationSeconds: 60,
            fileSize: 50 * 1_024 * 1_024
        ))
        XCTAssertNil(PostVideoLimits.validationMessage(durationSeconds: 12.5, fileSize: 1_024))
    }

    func testVideoLimitsRejectTooLongAndTooLarge() {
        XCTAssertNotNil(PostVideoLimits.validationMessage(durationSeconds: 60.1, fileSize: 1_024))
        XCTAssertNotNil(PostVideoLimits.validationMessage(
            durationSeconds: 30,
            fileSize: 50 * 1_024 * 1_024 + 1
        ))
        XCTAssertNotNil(PostVideoLimits.validationMessage(durationSeconds: 0, fileSize: 1_024))
        XCTAssertNotNil(PostVideoLimits.validationMessage(durationSeconds: .nan, fileSize: 1_024))
    }

    func testVideoDurationText() {
        XCTAssertEqual(PostVideoLimits.durationText(seconds: 9), "0:09")
        XCTAssertEqual(PostVideoLimits.durationText(seconds: 60), "1:00")
        XCTAssertEqual(PostVideoLimits.durationText(seconds: 0), "0:00")
    }

    func testVideoContentRangeUsesTotalFileLength() throws {
        let range = try XCTUnwrap(PostVideoContentRange("bytes 2048-4095/65536"))
        XCTAssertEqual(range.start, 2048)
        XCTAssertEqual(range.end, 4095)
        XCTAssertEqual(range.total, 65536)
        XCTAssertNil(PostVideoContentRange("bytes 2048-4096/4096"))
        XCTAssertNil(PostVideoContentRange("bytes */65536"))
    }

    func testPostDecodesWithAndWithoutVideo() throws {
        let withVideo = try decodePost(
            """
            {
              "id": 7, "user_id": 3, "content": "今天的海", "created_at": 1700000000000,
              "visibility": "public",
              "video": {
                "id": 11, "category": "knowledge", "duration_ms": 42000,
                "width": 720, "height": 1280, "has_poster": true
              }
            }
            """
        )
        XCTAssertEqual(withVideo.video?.id, 11)
        XCTAssertEqual(withVideo.video?.category, .knowledge)
        XCTAssertEqual(withVideo.video?.durationMs, 42_000)
        XCTAssertEqual(withVideo.video?.hasPoster, true)

        let withoutVideo = try decodePost(
            """
            {
              "id": 8, "user_id": 3, "content": "只有文字", "created_at": 1700000000000,
              "visibility": "private"
            }
            """
        )
        XCTAssertNil(withoutVideo.video)
    }

    func testUnknownVideoCategoryFallsBackToDaily() throws {
        let post = try decodePost(
            """
            {
              "id": 9, "user_id": 3, "content": "", "created_at": 1700000000000,
              "video": { "id": 12, "category": "something-else" }
            }
            """
        )
        XCTAssertEqual(post.video?.category, .daily)
    }

    func testAssistantResultDisabled() throws {
        let result = try JSONDecoder().decode(
            AssistantPolishResult.self,
            from: Data(#"{ "enabled": false }"#.utf8)
        )
        XCTAssertFalse(result.isEnabled)
        XCTAssertTrue(result.usableSuggestions.isEmpty)
    }

    func testAssistantSuggestionsAreTrimmedAndCappedAtThree() throws {
        let result = try JSONDecoder().decode(
            AssistantPolishResult.self,
            from: Data(#"{ "suggestions": [" 一 ", "", "二", "三", "四"] }"#.utf8)
        )
        XCTAssertTrue(result.isEnabled)
        XCTAssertEqual(result.usableSuggestions, ["一", "二", "三"])
    }

    private func decodePost(_ json: String) throws -> Post {
        try JSONDecoder().decode(Post.self, from: Data(json.utf8))
    }
}
