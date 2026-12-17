import Foundation
import XCTest
@testable import 探真

final class DailyQuestionTests: XCTestCase {
    /// GET /api/daily-questions 契约：posts 数组，images 带 id+url，image_url 可空。
    func testHistoryPayloadDecodesContract() throws {
        let json = """
        {
          "posts": [
            {
              "id": 42, "question": "今天在哪里找到了一点安静？",
              "content": "#每日一问 今天在哪里找到了一点安静？",
              "created_at": 1766000000000, "guest_visible": true,
              "response_count": 3,
              "images": [{ "id": 9, "url": "/api/guest/posts/42/images/9" }],
              "image_url": "/api/guest/posts/42/images/9"
            },
            {
              "id": 41, "question": "", "content": "昨天的问题\\n第二行",
              "created_at": 1765913600000, "guest_visible": false,
              "response_count": 0, "images": [], "image_url": null
            }
          ]
        }
        """
        let list = try JSONDecoder().decode(DailyQuestionList.self, from: Data(json.utf8))
        XCTAssertEqual(list.posts.map(\.id), [42, 41])
        XCTAssertEqual(list.posts[0].bannerImageID, 9)
        XCTAssertEqual(list.posts[0].responseCount, 3)
        XCTAssertTrue(list.posts[0].guestVisible)
        XCTAssertEqual(list.posts[0].date.timeIntervalSince1970, 1_766_000_000, accuracy: 0.001)
        // question 为空时退回正文第一行。
        XCTAssertEqual(list.posts[1].displayQuestion, "昨天的问题")
        XCTAssertNil(list.posts[1].bannerImageID)
    }

    func testHistoryToleratesMissingOptionalFields() throws {
        let json = #"{"posts":[{"id":7}]}"#
        let list = try JSONDecoder().decode(DailyQuestionList.self, from: Data(json.utf8))
        XCTAssertEqual(list.posts.first?.id, 7)
        XCTAssertEqual(list.posts.first?.responseCount, 0)
        XCTAssertEqual(list.posts.first?.guestVisible, false)
    }

    func testNewestFirstSortsByTimeThenID() throws {
        let json = """
        {"posts":[
          {"id":1,"created_at":1000},
          {"id":3,"created_at":3000},
          {"id":2,"created_at":3000}
        ]}
        """
        let list = try JSONDecoder().decode(DailyQuestionList.self, from: Data(json.utf8))
        XCTAssertEqual(DailyQuestion.newestFirst(list.posts).map(\.id), [3, 2, 1])
    }
}
