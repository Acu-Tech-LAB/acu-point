import XCTest
@testable import AcuPointKit

final class RecallSessionTests: XCTestCase {
    private func items(_ codes: String...) -> [RecallSession.Item] {
        codes.map { .init(id: "\($0):right", code: $0) }
    }

    func testReviewSkipsRememberedPoints() {
        let session = RecallSession(items: items("LI4", "LI5", "LI6"), keepsOrder: false, alreadyRemembered: ["LI5"])
        XCTAssertEqual(session.pending.map(\.code), ["LI4", "LI6"])
        XCTAssertEqual(session.total, 2)
    }

    func testReviewOfFullyRememberedRangeStartsOver() {
        let session = RecallSession(items: items("LI4", "LI5"), keepsOrder: false, alreadyRemembered: ["LI4", "LI5"])
        XCTAssertEqual(session.total, 2)
    }

    func testMissedPointReturnsAfterAGapAndEndsOnlyWhenRemembered() {
        var session = RecallSession(items: items("A", "B", "C", "D", "E"), keepsOrder: false)
        session.answer(remembered: false)
        XCTAssertEqual(session.pending.map(\.code), ["B", "C", "D", "A", "E"])
        XCTAssertEqual(session.completedCount, 0)
        for _ in 0..<5 { session.answer(remembered: true) }
        XCTAssertTrue(session.isFinished)
        XCTAssertEqual(session.remembered.count, 5)
        XCTAssertEqual(session.missed.map(\.code), ["A"])
    }

    func testMissingTheOnlyPointKeepsAsking() {
        var session = RecallSession(items: items("A"), keepsOrder: false)
        session.answer(remembered: false)
        XCTAssertEqual(session.current?.code, "A")
        XCTAssertFalse(session.isFinished)
    }

    func testRepeatedMissIsListedOnce() {
        var session = RecallSession(items: items("A"), keepsOrder: false)
        session.answer(remembered: false)
        session.answer(remembered: false)
        XCTAssertEqual(session.missed.count, 1)
    }

    func testTraceWalksInOrderIncludingRememberedAndNeverRepeats() {
        var session = RecallSession(items: items("LU1", "LU2", "LU3"), keepsOrder: true, alreadyRemembered: ["LU1"])
        XCTAssertEqual(session.current?.code, "LU1")
        session.answer(remembered: false)
        XCTAssertEqual(session.current?.code, "LU2")
        session.answer(remembered: true)
        session.answer(remembered: true)
        XCTAssertTrue(session.isFinished)
        XCTAssertEqual(session.completedCount, 3)
    }

    func testRetryContainsOnlyMissedPoints() {
        var session = RecallSession(items: items("LU1", "LU2"), keepsOrder: true)
        session.answer(remembered: false)
        session.answer(remembered: true)
        let retry = session.retryingMissed()
        XCTAssertEqual(retry.pending.map(\.code), ["LU1"])
        XCTAssertFalse(retry.keepsOrder)
    }

    func testAnsweringAFinishedSessionDoesNothing() {
        var session = RecallSession(items: [], keepsOrder: false)
        session.answer(remembered: true)
        XCTAssertTrue(session.isFinished)
        XCTAssertEqual(session.total, 0)
    }

    func testStoreListsAllRecords() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("recall.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = try StudyProgressStore(fileURL: url)
        try await store.record(pointCode: "LI4", side: "right", lessonVersion: "v", rating: .explained)
        try await store.record(pointCode: "LI5", side: "left", lessonVersion: "v", rating: .again)
        let records = await store.allRecords()
        XCTAssertEqual(records.map(\.pointCode), ["LI4", "LI5"])
    }
}
