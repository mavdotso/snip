import Foundation
import NotchKit
import SnipCore
import Testing

private struct TestCaptureError: Error, Equatable {}

private final class FakeSnipCaptureAdapter: SnipCaptureAdapter {
    var calls: [[String]] = []
    var pendingCompletions: [(Bool) -> Void] = []
    var presentedPaths: [String] = []
    var removedPaths: [String] = []
    var ocrPaths: [String] = []
    var presentedErrors: [Error] = []
    var annotateCount = 0
    var toggleDesktopCount = 0
    var autoComplete: Bool? = true
    var tempCapturePathError: Error?

    func runScreencapture(args: [String], completion: @escaping (Bool) -> Void) {
        calls.append(args)
        if let autoComplete {
            completion(autoComplete)
        } else {
            pendingCompletions.append(completion)
        }
    }

    func makeTempCapturePath() throws -> String {
        if let tempCapturePathError {
            throw tempCapturePathError
        }
        return "/tmp/snip-test-capture.png"
    }

    func makeDesktopPath(ext: String) -> String { "/tmp/Desktop/Screenshot.\(ext)" }
    func removeItem(atPath path: String) { removedPaths.append(path) }
    func presentScreenshot(atPath path: String) { presentedPaths.append(path) }
    func runOCR(atPath path: String) { ocrPaths.append(path) }
    func annotateLastPreview() { annotateCount += 1 }
    func toggleDesktopIcons() { toggleDesktopCount += 1 }
    func presentError(_ error: Error) { presentedErrors.append(error) }
}

@Suite("SnipCore controller and Notch runtime")
@MainActor
struct SnipTests {
    @Test func recordingUpdatesAmbientActivityDisablesDoubleRecordAndUsesAudioFlags() {
        let adapter = FakeSnipCaptureAdapter()
        adapter.autoComplete = nil
        let bridge = InMemoryNotchBridge()
        let controller = SnipController(
            icon: .symbol(.crop),
            adapter: adapter,
            transport: bridge,
            coalescePublishes: false,
            supportsSystemAudio: true,
            scheduleDelayed: { $0() }
        )
        controller.start()

        #expect(bridge.latestSnapshot?.ambientActivity == nil)
        #expect(bridge.latestSnapshot?.indicator == nil)

        bridge.send(.action(id: SnipCommand.record.rawValue), toPlugin: "snip")
        #expect(controller.isRecording)
        #expect(adapter.calls.count == 1)
        #expect(adapter.calls[0] == ["-i", "-v", "-J", "video", "-U", "-g", "-A", "-d", "/tmp/Desktop/Screenshot.mov"])
        #expect(bridge.latestSnapshot?.ambientActivity == NotchActivity(symbol: .record, tone: .danger, pulse: true))
        #expect(bridge.latestSnapshot?.indicator == NotchIndicator(tone: .danger))

        // Second record trigger while already recording is ignored.
        bridge.send(.action(id: SnipCommand.record.rawValue), toPlugin: "snip")
        #expect(adapter.calls.count == 1)

        // Finishing recording clears ambient activity and re-enables record.
        adapter.pendingCompletions.removeFirst()(true)
        #expect(!controller.isRecording)
        #expect(bridge.latestSnapshot?.ambientActivity == nil)
        #expect(bridge.latestSnapshot?.indicator == nil)

        // Older macOS versions omit -A so screencapture does not fail flag parsing.
        let olderAdapter = FakeSnipCaptureAdapter()
        let olderBridge = InMemoryNotchBridge()
        let olderController = SnipController(
            icon: .symbol(.crop),
            adapter: olderAdapter,
            transport: olderBridge,
            coalescePublishes: false,
            supportsSystemAudio: false,
            scheduleDelayed: { $0() }
        )
        olderController.start()
        olderBridge.send(.action(id: SnipCommand.record.rawValue), toPlugin: "snip")
        #expect(olderAdapter.calls == [["-i", "-v", "-J", "video", "-U", "-g", "-d", "/tmp/Desktop/Screenshot.mov"]])
    }

    @Test func commandsDispatchThroughNotchRuntimeAndCleanUpFailedCaptures() {
        let adapter = FakeSnipCaptureAdapter()
        let bridge = InMemoryNotchBridge()
        let controller = SnipController(
            icon: .symbol(.crop),
            adapter: adapter,
            transport: bridge,
            coalescePublishes: false,
            scheduleDelayed: { $0() }
        )
        controller.start()

        bridge.send(.action(id: "area"), toPlugin: "snip")
        #expect(adapter.calls.last == ["-i", "/tmp/snip-test-capture.png"])
        #expect(adapter.presentedPaths == ["/tmp/snip-test-capture.png"])

        bridge.send(.action(id: "timed"), toPlugin: "snip")
        #expect(adapter.calls.last == ["-T", "5", "/tmp/snip-test-capture.png"])
        #expect(adapter.presentedPaths.count == 2)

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

    @Test func collapseDelayAppliesOnlyToNotchCaptureCommands() {
        let adapter = FakeSnipCaptureAdapter()
        let bridge = InMemoryNotchBridge()
        var delayedBlocks: [@MainActor () -> Void] = []
        let controller = SnipController(
            icon: .symbol(.crop),
            adapter: adapter,
            transport: bridge,
            coalescePublishes: false,
            scheduleDelayed: { block in
                delayedBlocks.append(block)
            }
        )
        controller.start()

        // Capture command from Notch waits for collapse delay.
        controller.execute(.fullscreen, fromNotch: true)
        #expect(adapter.calls.isEmpty)
        #expect(delayedBlocks.count == 1)
        delayedBlocks.removeFirst()()
        #expect(adapter.calls == [["/tmp/snip-test-capture.png"]])

        // Same command from hotkey executes immediately.
        controller.execute(.area, fromNotch: false)
        #expect(delayedBlocks.isEmpty)
        #expect(adapter.calls.count == 2)
        #expect(adapter.calls.last == ["-i", "/tmp/snip-test-capture.png"])

        // Non-capture commands from Notch execute immediately without delay.
        controller.execute(.annotate, fromNotch: true)
        controller.execute(.toggleDesktop, fromNotch: true)
        #expect(delayedBlocks.isEmpty)
        #expect(adapter.annotateCount == 1)
        #expect(adapter.toggleDesktopCount == 1)
    }

    @Test func tempPathErrorReportsErrorWithoutRunningScreencaptureAndFailedOCRSkipsOCR() {
        let adapter = FakeSnipCaptureAdapter()
        let bridge = InMemoryNotchBridge()
        let controller = SnipController(
            icon: .symbol(.crop),
            adapter: adapter,
            transport: bridge,
            coalescePublishes: false,
            scheduleDelayed: { $0() }
        )
        controller.start()

        // Throwing makeTempCapturePath presents error for both capture and OCR without launching screencapture.
        adapter.tempCapturePathError = TestCaptureError()
        controller.execute(.area, fromNotch: false)
        controller.execute(.ocr, fromNotch: false)
        #expect(adapter.calls.isEmpty)
        #expect(adapter.presentedErrors.count == 2)

        // Failed OCR removes temporary file and skips runOCR.
        adapter.tempCapturePathError = nil
        adapter.autoComplete = false
        controller.execute(.ocr, fromNotch: false)
        #expect(adapter.calls == [["-i", "-x", "/tmp/snip-test-capture.png"]])
        #expect(adapter.ocrPaths.isEmpty)
        #expect(adapter.removedPaths == ["/tmp/snip-test-capture.png"])
    }
}
