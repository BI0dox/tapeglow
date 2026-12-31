@testable import VHSKern

extension RecordingWriter {
    /// Test machines are sometimes too slow for frames that arrive faster than in real time.
    func waitUntilReady() async throws {
        for _ in 0..<1_000 where !isReady { try await Task.sleep(for: .milliseconds(5)) }
    }
}
