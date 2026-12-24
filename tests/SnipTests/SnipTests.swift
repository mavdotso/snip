import Foundation
import NotchKit
import SnipCore
import Testing

private final class FakeSnipCaptureAdapter: SnipCaptureAdapter {
    var calls: [[String]] = []
    var pendingCompletions: [(Bool) -> Void] = []
    var presentedPaths: [String] = []
    var removedPaths: [String] = []
    var ocrPaths: [String] = []
    var annotateCount = 0
    var toggleDesktopCount = 0
    var autoComplete: Bool? = true

    func runScreencapture(args: [String], completion: @escaping (Bool) -> Void) {
        calls.append(args)
        if let autoComplete {
            completion(autoComplete)
        } else {
            pendingCompletions.append(completion)
        }
    }

    func makeTempCapturePath() throws -> String { "/tmp/snip-test-capture.png" }
    func makeDesktopPath(ext: String) -> String { "/tmp/Desktop/Screenshot.\(ext)" }
    func removeItem(atPath path: String) { removedPaths.append(path) }
    func presentScreenshot(atPath path: String) { presentedPaths.append(path) }
    func runOCR(atPath path: String) { ocrPaths.append(path) }
    func annotateLastPreview() { annotateCount += 1 }
    func toggleDesktopIcons() { toggleDesktopCount += 1 }
    func presentError(_ error: Error) {}
}

@Suite("SnipCore controller and Notch runtime")
@MainActor
struct SnipTests {
    @Test func recordingUpdatesAmbientActivityDisablesDoubleRecordAndUsesAudioFlags() {
        let adapter = FakeSnipCaptureAdapter()
        adapter.autoComplete = nil
        let bridge = InMemoryNotchBridge()
        let controller = SnipController(
            icon: .symbol("crop"),
            adapter: adapter,
            transport: bridge,
            coalescePublishes: false,
            scheduleDelayed: { $0() }
        )
        controller.start()

        #expect(bridge.latestSnapshot?.ambientActivity == nil)
        #expect(bridge.latestSnapshot?.indicator == nil)

        bridge.send(.action(id: SnipCommand.record.rawValue), toPlugin: "snip")
        #expect(controller.isRecording)
        #expect(adapter.calls.count == 1)
        #expect(adapter.calls[0] == ["-i", "-v", "-J", "video", "-U", "-g", "-A", "-d", "/tmp/Desktop/Screenshot.mov"])
        #expect(bridge.latestSnapshot?.ambientActivity == NotchActivity(symbol: "record", tone: .danger, pulse: true))
        #expect(bridge.latestSnapshot?.indicator == NotchIndicator(tone: .danger))

        // Second record trigger while already recording is ignored.
        bridge.send(.action(id: SnipCommand.record.rawValue), toPlugin: "snip")
        #expect(adapter.calls.count == 1)

        // Finishing recording clears ambient activity and re-enables record.
        adapter.pendingCompletions.removeFirst()(true)
        #expect(!controller.isRecording)
        #expect(bridge.latestSnapshot?.ambientActivity == nil)
        #expect(bridge.latestSnapshot?.indicator == nil)
    }

    @Test func commandsDispatchThroughNotchRuntimeAndCleanUpFailedCaptures() {
        let adapter = FakeSnipCaptureAdapter()
        let bridge = InMemoryNotchBridge()
        let controller = SnipController(
            icon: .symbol("crop"),
            adapter: adapter,
            transport: bridge,
            coalescePublishes: false,
            scheduleDelayed: { $0() }
        )
        controller.start()

        bridge.send(.action(id: "area"), toPlugin: "snip")
        #expect(adapter.calls.last == ["-i", "/tmp/snip-test-capture.png"])
        #expect(adapter.presentedPaths == ["/tmp/snip-test-capture.png"])

        bridge.send(.action(id: "ocr"), toPlugin: "snip")
        #expect(adapter.ocrPaths == ["/tmp/snip-test-capture.png"])
        #expect(adapter.removedPaths.contains("/tmp/snip-test-capture.png"))

        bridge.send(.action(id: "annotate"), toPlugin: "snip")
        bridge.send(.action(id: "toggleDesktop"), toPlugin: "snip")
        #expect(adapter.annotateCount == 1)
        #expect(adapter.toggleDesktopCount == 1)

        // Failed capture removes temporary file and does not present preview.
        adapter.autoComplete = false
        adapter.presentedPaths.removeAll()
        adapter.removedPaths.removeAll()
        bridge.send(.action(id: "fullscreen"), toPlugin: "snip")
        #expect(adapter.presentedPaths.isEmpty)
        #expect(adapter.removedPaths == ["/tmp/snip-test-capture.png"])
    }
}
