import XCTest

final class CommentsTests: JetpackUITestCase {
    override class var backend: Backend { .fixtures }
    override class var extraLaunchArguments: [String] { ["-ff-override-Comments v2", "YES"] }
    override class var resetsAppBeforeEachTest: Bool { false }

    private func openComments() throws -> CommentsV2Screen {
        try MySiteScreen(app: app).goToSiteMenu().goToCommentsV2()
    }

    func testFirstRowShowsAuthorAndPostTitle() throws {
        let comments = try openComments()
        let row = comments.firstRow
        try comments.wait(until: "the author and resolved post title in the first row") {
            row.exists && row.label.contains("Sam Rivera on Open House")
        }
        try assertFixturesAnswered()
    }

    func testEachTabShowsItsComments() throws {
        let comments = try openComments()
        // Pending and Approved seed their rows from All before fetching their own comments.
        XCTAssertFalse(comments.row(id: 204).exists)
        XCTAssertFalse(comments.row(id: 205).exists)

        try comments.select(.pending)
        try comments.waitFor(comments.row(id: 204))
        XCTAssertFalse(comments.row(id: 201).exists)
        XCTAssertFalse(comments.errorState.exists)

        try comments.select(.approved)
        try comments.waitFor(comments.row(id: 205))
        XCTAssertFalse(comments.row(id: 202).exists)
        XCTAssertFalse(comments.errorState.exists)

        try comments.select(.spam)
        try comments.waitFor(comments.row(id: 203))
        XCTAssertFalse(comments.errorState.exists)

        try comments.select(.trash)
        try comments.waitFor(comments.emptyState)
        XCTAssertFalse(comments.errorState.exists)

        try comments.select(.all)
        try comments.waitFor(comments.row(id: 201))
        try comments.waitFor(comments.row(id: 202))
        XCTAssertFalse(comments.errorState.exists)
        try assertFixturesAnswered()
    }

    func testFirstCommentShowsAuthorAndReply() throws {
        let detail = try openComments().goToFirstComment()
        try detail.waitFor(detail.authorHeader(named: "Sam Rivera"))
        try detail.wait(until: "the enabled Reply button") {
            detail.replyButton.exists && detail.replyButton.isEnabled
        }
        try assertFixturesAnswered()
    }

    private func assertFixturesAnswered(file: StaticString = #filePath, line: UInt = #line) throws {
        let missing = try unansweredRequests()
            .filter {
                let path = $0.url.path()
                return path.hasPrefix("/wp/v2/sites/106707880/")
                    || path == "/rest/v1.1/sites/106707880/comments/201/likes/mine"
            }
        XCTAssertTrue(missing.isEmpty, missing.map(\.description).joined(separator: "\n"), file: file, line: line)
    }
}
