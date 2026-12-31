import XCTest
@testable import VHSKern

final class FeatureLogicTests: XCTestCase {
    // MARK: Preview

    func testPreviewCoversTheWholeRecording() {
        let minutes = [1.0, 9, 10, 60, 61, 120, 180, 240]
        XCTAssertEqual(minutes.map { PreviewScenes.count(for: $0 * 60) }, [3, 3, 6, 6, 12, 12, 18, 24])
        for duration in [15.1, 40, 300, 3_600, 14_400] {
            let count = PreviewScenes.count(for: duration)
            let places = PreviewScenes.candidates(duration: duration)
            XCTAssertGreaterThanOrEqual(places[0].lowerBound, 0)
            XCTAssertLessThanOrEqual(places[places.count - 1].upperBound, duration + 0.001)
            for (one, next) in zip(places, places.dropFirst()) {
                XCTAssertLessThanOrEqual(one.upperBound, next.lowerBound + 0.001)
            }
            let scenes = PreviewScenes.pick(count, of: places)
            XCTAssertEqual(scenes.count, count)
            // One scene in the middle of each part of the same length.
            for (index, scene) in scenes.enumerated() {
                let middle = (scene.lowerBound + scene.upperBound) / 2
                XCTAssertEqual(Int(middle / duration * Double(count)), index)
            }
        }
        XCTAssertEqual(PreviewScenes.candidates(duration: 9), [0...9])
        XCTAssertEqual(PreviewScenes.pick(3, of: [1, 2]), [1, 2])
    }

    // MARK: Dates

    private func dates(_ lines: String...) -> [String] {
        let found = lines.enumerated().flatMap { index, line in
            DateReader.readings(in: line).map { (reading: $0, time: Double(index)) }
        }
        return DateReader.summary(found).map { "\($0.year)-\($0.month)-\($0.day)" }
    }

    func testReadsTheWaysCamcordersWriteDates() {
        XCTAssertEqual(dates("3. 7.1994"), ["1994-7-3"])
        XCTAssertEqual(dates("PM 4:15 03.07.94"), ["1994-7-3"])
        XCTAssertEqual(dates("JUL. 3. 1994"), ["1994-7-3"])
        XCTAssertEqual(dates("JUL 3 '94 10:23"), ["1994-7-3"])
        XCTAssertEqual(dates("24 DEZ 1999"), ["1999-12-24"])
        XCTAssertEqual(dates("OCT 12 2001"), ["2001-10-12"])
        XCTAssertEqual(dates("1994 7 23"), ["1994-7-23"])
        XCTAssertEqual(dates("1994. 7. 3"), ["1994-7-3"])
        XCTAssertEqual(dates("7/14/94"), ["1994-7-14"])
        XCTAssertEqual(dates("24 12 1999"), ["1999-12-24"])
        XCTAssertEqual(dates("1.1O.2OO1"), ["2001-10-1"])
        XCTAssertEqual(dates("I2.I0.I99I"), ["1991-10-12"])
    }

    func testIgnoresWhatIsNoDate() {
        for text in ["0:12:03", "10.30.45", "SP 0:03.12.94", "31.2.1994", "3.7.1950", "1.2.30", "PLAY", "OIL 94", "Tel. 030 12 1994 55", "192.168.1.94", ""] {
            XCTAssertEqual(dates(text), [], text)
        }
    }

    func testOffersBothReadingsOnlyWhenUnclear() {
        XCTAssertEqual(dates("7/3/94"), ["1994-3-7", "1994-7-3"])
        XCTAssertEqual(dates("7/7/94"), ["1994-7-7"])
        // The second date shows that this camcorder puts the month first.
        XCTAssertEqual(dates("7/3/94", "7/14/94"), ["1994-7-3", "1994-7-14"])
    }

    func testPrefersDatesSeenOften() {
        XCTAssertEqual(dates("3.7.94", "3.1.94", "3.7.94", "24.12.94", "24.12.94"), ["1994-7-3", "1994-12-24"])
    }

    // MARK: Chapters

    private func samples(_ scenes: [(seconds: Double, level: UInt8)], noise: Int = 0) -> [SceneFinder.Sample] {
        var time = 0.0
        var result: [SceneFinder.Sample] = []
        for scene in scenes {
            for _ in 0..<Int(scene.seconds / 2) {
                // A picture in different shades, a little brighter or darker from frame to frame.
                let shift = noise == 0 ? 0 : Int(time * 7) % (2 * noise) - noise
                let pixels = (0..<400).flatMap { index -> [UInt8] in
                    let value = UInt8(max(0, min(255, Int(scene.level) + index % 60 + shift)))
                    return [value, value, UInt8(255 - Int(value)), 255]
                }
                result.append(SceneFinder.Sample(time: time, colors: SceneFinder.profile(rgba: pixels)))
                time += 2
            }
        }
        return result
    }

    func testFindsNewScenes() {
        let found = SceneFinder.cuts(samples: samples([(60, 20), (60, 150), (60, 60)], noise: 10), fixed: [0], duration: 180)
        XCTAssertEqual(found.map(\.after), [60, 120])
        XCTAssertEqual(found.map(\.before), [58, 118])
    }

    func testOneSceneHasNoCuts() {
        XCTAssertEqual(SceneFinder.cuts(samples: samples([(300, 90)], noise: 20), fixed: [0], duration: 300), [])
        XCTAssertEqual(SceneFinder.cuts(samples: [], fixed: [0], duration: 300), [])
    }

    func testChaptersKeepTheirDistance() {
        // A change every ten seconds for an hour, as in a commercial break.
        let flicker = samples((0..<360).map { (10, $0 % 2 == 0 ? 20 : 180) })
        let found = SceneFinder.cuts(samples: flicker, fixed: [0], duration: 3600)
        XCTAssertGreaterThan(found.count, 10)
        XCTAssertLessThanOrEqual(found.count, 40)
        for (a, b) in zip(found, found.dropFirst()) { XCTAssertGreaterThanOrEqual(b.after - a.after, 90) }
    }

    func testChaptersMoveIntoCopies() {
        let all = [Chapter(time: 5, title: "Beach"), Chapter(time: 60), Chapter(time: 120, title: "Party")]
        XCTAssertEqual(Chapter.moved(all, into: 0...200), all)
        XCTAssertEqual(Chapter.moved(all, into: 30...100), [Chapter(time: 0, title: "Beach"), Chapter(time: 30)])
        XCTAssertEqual(Chapter.moved(all, into: 120...200), [Chapter(time: 0, title: "Party")])
    }
}
