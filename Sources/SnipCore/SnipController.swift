import Carbon
import Foundation
import NotchKit

public enum SnipCommand: String, CaseIterable, Sendable {
    case area
    case fullscreen
    case timed
    case record
    case ocr
    case annotate
    case toggleDesktop

    public var title: String {
        switch self {
        case .area: return "Capture Area / Window"
        case .fullscreen: return "Capture Fullscreen"
        case .timed: return "Capture After 5s"
        case .record: return "Record Screen"
        case .ocr: return "Capture Text (OCR)"
        case .annotate: return "Annotate Last Screenshot"
        case .toggleDesktop: return "Toggle Desktop Icons"
        }
    }

    public var shortcut: String {
        switch self {
        case .area: return "⇧⌘4"
        case .fullscreen: return "⇧⌘3"
        case .timed: return "⇧⌘6"
        case .record: return "⇧⌘5"
        case .ocr: return "⇧⌘2"
        case .annotate: return "⇧⌘A"
        case .toggleDesktop: return "⇧⌘D"
        }
    }

    public var symbol: String {
        switch self {
        case .area: return "crop"
        case .fullscreen: return "fullscreen"
        case .timed: return "timer"
        case .record: return "record"
        case .ocr: return "scan-text"
        case .annotate: return "pen"
        case .toggleDesktop: return "monitor"
        }
    }

    public var keyCode: Int {
        switch self {
        case .area: return kVK_ANSI_4
        case .fullscreen: return kVK_ANSI_3
        case .timed: return kVK_ANSI_6
        case .record: return kVK_ANSI_5
        case .ocr: return kVK_ANSI_2
        case .annotate: return kVK_ANSI_A
        case .toggleDesktop: return kVK_ANSI_D
        }
    }

    public var needsCollapseDelay: Bool {
        switch self {
        case .area, .fullscreen, .timed, .record, .ocr:
            return true
        case .annotate, .toggleDesktop:
            return false
        }
    }
}

public protocol SnipCaptureAdapter {
    func runScreencapture(args: [String], completion: @escaping (Bool) -> Void)
    func makeTempCapturePath() throws -> String
    func makeDesktopPath(ext: String) -> String
    func removeItem(atPath path: String)
    func presentScreenshot(atPath path: String)
    func runOCR(atPath path: String)
    func annotateLastPreview()
    func toggleDesktopIcons()
    func presentError(_ error: Error)
}

@MainActor
public final class SnipController {
    public enum Page: Hashable, Sendable {
        case root
    }

    public private(set) var isRecording = false
    public private(set) var runtime: NotchPluginRuntime<Page>!

    private let adapter: any SnipCaptureAdapter
    private let scheduleDelayed: (@MainActor @escaping () -> Void) -> Void

    public init(
        icon: NotchIcon,
        adapter: any SnipCaptureAdapter,
        transport: any NotchClientTransport = NotchClient(),
        coalescePublishes: Bool = true,
        scheduleDelayed: @escaping (@MainActor @escaping () -> Void) -> Void = { block in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                block()
            }
        }
    ) {
        self.adapter = adapter
        self.scheduleDelayed = scheduleDelayed

        let descriptor = NotchPluginDescriptor(id: "snip", name: "snip", order: 10, icon: icon)
        self.runtime = NotchPluginRuntime<Page>(
            descriptor: descriptor,
            rootPage: .root,
            transport: transport,
            coalescePublishes: coalescePublishes
        ) { [weak self] _, builder in
            self?.buildRoot(into: &builder)
        }
    }

    public func start() {
        runtime.start()
    }

    public func stop() {
        runtime.stop()
    }

    public func execute(_ command: SnipCommand, fromNotch: Bool = false) {
        let run: () -> Void = { [weak self] in
            self?.perform(command)
        }
        if fromNotch && command.needsCollapseDelay {
            scheduleDelayed(run)
        } else {
            run()
        }
    }

    public func perform(_ command: SnipCommand) {
        switch command {
        case .area:
            capture(flags: ["-i"])
        case .fullscreen:
            capture(flags: [])
        case .timed:
            capture(flags: ["-T", "5"])
        case .record:
            record()
        case .ocr:
            ocr()
        case .annotate:
            adapter.annotateLastPreview()
        case .toggleDesktop:
            adapter.toggleDesktopIcons()
        }
    }

    private func capture(flags: [String]) {
        let path: String
        do {
            path = try adapter.makeTempCapturePath()
        } catch {
            adapter.presentError(error)
            return
        }
        adapter.runScreencapture(args: flags + [path]) { [weak self] succeeded in
            guard let self else { return }
            guard succeeded else {
                self.adapter.removeItem(atPath: path)
                return
            }
            self.adapter.presentScreenshot(atPath: path)
        }
    }

    private func record() {
        guard !isRecording else { return }
        isRecording = true
        runtime.invalidate()
        // -J selects the initial UI; -v requests video; -g/-A capture mic + system audio.
        let output = adapter.makeDesktopPath(ext: "mov")
        adapter.runScreencapture(args: ["-i", "-v", "-J", "video", "-U", "-g", "-A", "-d", output]) { [weak self] _ in
            guard let self else { return }
            self.isRecording = false
            self.runtime.invalidate()
        }
    }

    private func ocr() {
        let path: String
        do {
            path = try adapter.makeTempCapturePath()
        } catch {
            adapter.presentError(error)
            return
        }
        adapter.runScreencapture(args: ["-i", "-x", path]) { [weak self] succeeded in
            guard let self else { return }
            defer { self.adapter.removeItem(atPath: path) }
            if succeeded {
                self.adapter.runOCR(atPath: path)
            }
        }
    }

    private func buildRoot(into builder: inout NotchPageBuilder) {
        builder.pageID = "root"
        builder.indicator = isRecording ? NotchIndicator(tone: .danger) : nil
        builder.ambientActivity = isRecording
            ? NotchActivity(symbol: "record", tone: .danger, pulse: true)
            : nil

        for command in SnipCommand.allCases {
            let enabled = command == .record ? !isRecording : true
            builder.action(
                command.rawValue,
                title: command.title,
                shortcut: command.shortcut,
                symbol: command.symbol,
                enabled: enabled
            ) { [weak self] in
                self?.execute(command, fromNotch: true)
            }
        }
    }
}
