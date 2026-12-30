import CoreMedia
import XCTest
@testable import VHSKern

final class LogicTests: XCTestCase {
    func testFileNames() {
        let date = Date(timeIntervalSince1970: 0)
        let utc = TimeZone(identifier: "UTC")!
        XCTAssertEqual(FileNaming.baseName(title: " Urlaub 1994 ", date: date), "Urlaub 1994")
        XCTAssertEqual(FileNaming.baseName(title: "Oma/Opa: 80.", date: date), "Oma-Opa- 80.")
        XCTAssertEqual(FileNaming.baseName(title: "..", date: date, timeZone: utc), "VHS 1970-01-01 00.00")
        XCTAssertLessThanOrEqual(FileNaming.baseName(title: String(repeating: "ä", count: 400), date: date).utf8.count, 200)
    }

    func testNeverReusesExistingFile() {
        let taken: Set = ["Film.mp4", "Film (2).mp4"]
        let url = FileNaming.freeURL(in: URL(fileURLWithPath: "/tmp"), baseName: "Film") { taken.contains($0.lastPathComponent) }
        XCTAssertEqual(url.lastPathComponent, "Film (3).mp4")
    }

    func testPixelAspect() {
        let pal = PictureAspect.standard.pixelAspect(width: 720, height: 576)
        XCTAssertEqual([pal.horizontal, pal.vertical], [16, 15])
        let square = PictureAspect.standard.pixelAspect(width: 640, height: 480)
        XCTAssertEqual([square.horizontal, square.vertical], [1, 1])
    }

    func testPrefersPALFormat() {
        let formats = [
            CaptureFormat(index: 0, width: 1920, height: 1080, frameRates: [30...30]),
            CaptureFormat(index: 1, width: 720, height: 576, frameRates: [30...30]),
            CaptureFormat(index: 2, width: 640, height: 480, frameRates: [25...25]),
            CaptureFormat(index: 3, width: 720, height: 480, frameRates: [25.00001...25.00001, 30...30]),
        ]
        XCTAssertEqual(CaptureFormat.preferred(from: formats, for: .pal)?.index, 3)
        XCTAssertNil(CaptureFormat.preferred(from: [formats[0]], for: .pal))
        let twins = [CaptureFormat.Fidelity.compressed, .unknown, .uncompressed].enumerated().map {
            CaptureFormat(index: $0.offset, width: 720, height: 576, frameRates: [25...25], fidelity: $0.element)
        }
        XCTAssertEqual(CaptureFormat.preferred(from: twins, for: .pal)?.index, 2)
    }

    func testPrefersNTSCFormat() {
        let formats = [
            CaptureFormat(index: 0, width: 720, height: 576, frameRates: [25...25, 30...30]),
            CaptureFormat(index: 1, width: 640, height: 480, frameRates: [30...30]),
            CaptureFormat(index: 2, width: 720, height: 480, frameRates: [25...25]),
            CaptureFormat(index: 3, width: 720, height: 480, frameRates: [25...25, 29.97...29.97]),
        ]
        XCTAssertEqual(CaptureFormat.preferred(from: formats, for: .ntsc)?.index, 3)
        XCTAssertEqual(CaptureFormat.preferred(from: Array(formats[0...2]), for: .ntsc)?.index, 1)
        XCTAssertNil(CaptureFormat.preferred(from: [formats[0], formats[2]], for: .ntsc))
        XCTAssertEqual(CaptureFormat.preferred(from: formats, for: .pal)?.index, 0)
    }

    /// The device raises an exception for a duration it does not offer.
    func testFrameDurationStaysWithinWhatTheDeviceOffers() {
        func range(_ slowest: CMTime, _ fastest: CMTime) -> TapeStandard.RateRange {
            TapeStandard.RateRange(rates: (1 / slowest.seconds)...(1 / fastest.seconds), shortest: fastest, longest: slowest)
        }
        // USB grabbers count in units of 100 nanoseconds.
        let usb25 = CMTime(value: 400_000, timescale: 10_000_000)
        let usb30 = CMTime(value: 333_333, timescale: 10_000_000)
        let usb2997 = CMTime(value: 333_667, timescale: 10_000_000)
        let slow = CMTime(value: 1, timescale: 5)
        let fixed = [range(usb25, usb25), range(usb30, usb30)]
        XCTAssertEqual(TapeStandard.pal.frameDuration(in: fixed), usb25)
        XCTAssertEqual(TapeStandard.ntsc.frameDuration(in: fixed), usb30)
        XCTAssertEqual(TapeStandard.ntsc.frameDuration(in: fixed + [range(usb2997, usb2997)]), usb2997)
        XCTAssertEqual(TapeStandard.ntsc.frameDuration(in: [range(slow, usb2997)]), usb2997)
        XCTAssertEqual(TapeStandard.ntsc.frameDuration(in: [range(slow, usb30)]), CMTime(value: 1001, timescale: 30_000))
        XCTAssertEqual(TapeStandard.pal.frameDuration(in: [range(slow, usb30)]), CMTime(value: 1, timescale: 25))
        XCTAssertNil(TapeStandard.ntsc.frameDuration(in: [range(usb25, usb25)]))
        XCTAssertNil(TapeStandard.pal.frameDuration(in: [range(usb30, usb30)]))
    }

    func testAudioMatching() {
        let video = DeviceInfo(id: "v", name: "AV to USB2.0", isUSB: true)
        let builtIn = DeviceInfo(id: "m", name: "MacBook Pro-Mikrofon", isUSB: false)
        let grabber = DeviceInfo(id: "a", name: "AV to USB2.0 Mic", isUSB: true)
        let headset = DeviceInfo(id: "h", name: "Headset", isUSB: true)
        XCTAssertEqual(DeviceMatching.audioDevice(for: video, among: [builtIn, headset, grabber]), grabber)
        XCTAssertNil(DeviceMatching.audioDevice(for: video, among: [builtIn]))
    }

    func testIdleTimeRestartsWithSignal() {
        var monitor = SignalMonitor()
        XCTAssertEqual(monitor.update(pictureIsPlain: true, audioLevel: -80, time: 10), 0)
        XCTAssertEqual(monitor.update(pictureIsPlain: true, audioLevel: nil, time: 70), 60)
        XCTAssertEqual(monitor.update(pictureIsPlain: true, audioLevel: -20, time: 80), 0)
        XCTAssertEqual(monitor.update(pictureIsPlain: true, audioLevel: -80, time: 90), 0)
        XCTAssertEqual(monitor.update(pictureIsPlain: false, audioLevel: -80, time: 95), 0)
    }

    func testStereoRepairSplitsChannelsAcrossBuffersAndRemovesOffset() throws {
        let repair = try XCTUnwrap(StereoRepair())
        // Links ein Ton auf einem Versatz von 1000, rechts nur Versatz.
        var mono: [Int16] = []
        for i in 0..<48_000 {
            let phase = Double(i) / 48_000 * 2 * Double.pi * 440
            mono.append(Int16(1000 + 8000 * sin(phase)))
            mono.append(1000)
        }
        // Ungerade Puffergrößen dürfen die Kanäle nicht vertauschen.
        var stereo = repair.process(Array(mono[0..<1001]))
        stereo += repair.process(Array(mono[1001...]))
        XCTAssertEqual(stereo.count, mono.count)
        let tail = stereo.suffix(20_000)
        let left = stride(from: tail.startIndex, to: tail.endIndex, by: 2).map { Int(tail[$0]) }
        let right = stride(from: tail.startIndex + 1, to: tail.endIndex, by: 2).map { Int(tail[$0]) }
        XCTAssertGreaterThan(left.max()!, 7500)
        XCTAssertLessThan(abs(left.reduce(0, +) / left.count), 100)
        XCTAssertLessThan(right.map(abs).max()!, 20)
    }
}
