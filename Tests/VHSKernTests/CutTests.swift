import XCTest
@testable import VHSKern

final class CutTests: XCTestCase {
    func testMergesAndLimitsCuts() {
        let cuts = [Cut(start: 50, end: 70), Cut(start: -5, end: 10), Cut(start: 60, end: 80), Cut(start: 95, end: 200)]
        XCTAssertEqual(
            Cut.tidied(cuts, duration: 100), [Cut(start: 0, end: 10), Cut(start: 50, end: 80), Cut(start: 95, end: 100)])
        XCTAssertEqual(Cut.kept(cuts, duration: 100), [10...50, 80...95])
        XCTAssertEqual(Cut.kept([], duration: 100), [0...100])
        XCTAssertEqual(Cut.kept([Cut(start: 0, end: 100)], duration: 100), [])
    }

    func testLeavesNoFlashesBetweenCuts() {
        let cuts = Cut.adding(20.05...30, to: [Cut(start: 10, end: 20)], duration: 100)
        XCTAssertEqual(cuts, [Cut(start: 10, end: 30)])
        XCTAssertEqual(Cut.tidied([Cut(start: 0.04, end: 5), Cut(start: 90, end: 99.95)], duration: 100),
                       [Cut(start: 0, end: 5), Cut(start: 90, end: 100)])
    }

    func testRestoresPartOfACut() {
        let cuts = [Cut(start: 10, end: 50), Cut(start: 80, end: 100)]
        XCTAssertEqual(
            Cut.restoring(20...30, in: cuts, duration: 100),
            [Cut(start: 10, end: 20), Cut(start: 30, end: 50), Cut(start: 80, end: 100)])
        XCTAssertEqual(Cut.restoring(0...60, in: cuts, duration: 100), [Cut(start: 80, end: 100)])
        XCTAssertEqual(Cut.kept(cuts, in: 40...90, duration: 100), [50...80])
    }

    func testChaptersFollowTheJoinedParts() {
        let all = [Chapter(time: 5, title: "Beach"), Chapter(time: 60, title: "Boat"), Chapter(time: 120, title: "Party")]
        // The beach goes on after the first cut and stays one chapter; the boat is gone.
        XCTAssertEqual(
            Chapter.moved(all, into: [0...20, 30...50, 130...150]),
            [Chapter(time: 5, title: "Beach"), Chapter(time: 40, title: "Party")])
        XCTAssertEqual(Chapter.moved(all, into: []), [])
    }

    func testCopyDoesNotInheritCutsAndCorrections() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ArchiveStore(folder: folder)
        let video = folder.appendingPathComponent("Beach.mp4")
        var info = RecordingInfo(title: "Beach", chapters: [Chapter(time: 0), Chapter(time: 40)])
        info.cuts = [Cut(start: 0, end: 30)]
        info.adjustments = PictureAdjustments(warmth: 0.5)
        try store.save(info, for: video)
        XCTAssertEqual(store.info(for: video), info)
        let copy = folder.appendingPathComponent("Beach – cut.mp4")
        try store.copy(from: video, to: copy, titleSuffix: "cut", parts: [30...60])
        XCTAssertEqual(
            store.info(for: copy), RecordingInfo(title: "Beach – cut", chapters: [Chapter(time: 0), Chapter(time: 10)]))
    }
}
