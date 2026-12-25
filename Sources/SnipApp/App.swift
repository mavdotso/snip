import Carbon
import Cocoa
import NotchKit
import SnipCore
import Vision

private let saveDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
private let captureDir = FileManager.default.temporaryDirectory.appendingPathComponent("snip-\(UUID().uuidString)", isDirectory: true)

private func copyToClipboard(_ items: [NSPasteboardWriting]) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.writeObjects(items)
}

private func presentErrorAlert(_ error: Error) {
    NSApp.activate(ignoringOtherApps: true)
    NSApp.presentError(error)
}

private func newDesktopPath(_ ext: String) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss.SSS"
    let name = "Screenshot \(f.string(from: Date()))"
    var url = saveDir.appendingPathComponent("\(name).\(ext)")
    var suffix = 2
    while FileManager.default.fileExists(atPath: url.path) {
        url = saveDir.appendingPathComponent("\(name) (\(suffix)).\(ext)")
        suffix += 1
    }
    return url.path
}

final class DragView: NSImageView, NSDraggingSource {
    let fileURL: URL

    init(frame frameRect: NSRect, fileURL: URL) {
        self.fileURL = fileURL
        super.init(frame: frameRect)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let image, image.size.width > 0, image.size.height > 0 else { return }
        let scale = max(bounds.width / image.size.width, bounds.height / image.size.height)
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        let destination = NSRect(
            x: bounds.midX - size.width / 2,
            y: bounds.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: bounds).addClip()
        image.draw(in: destination, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
    }

    override func mouseDragged(with e: NSEvent) {
        guard let preview = window as? Preview, !preview.isDismissing else { return }
        let item = NSDraggingItem(pasteboardWriter: fileURL as NSURL)
        item.setDraggingFrame(bounds, contents: image)
        beginDraggingSession(with: [item], event: e, source: self)
    }

    override func mouseUp(with e: NSEvent) {
        if e.clickCount == 2 {
            (window as? Preview)?.annotate()
        }
    }

    func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { .copy }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        guard !operation.isEmpty, let preview = window as? Preview else { return }
        preview.retainTemporaryFile = true
        preview.dismiss()
    }
}

final class Preview: NSPanel {
    private static let overlaySpace = NotchOverlaySpace(tier: .floatingPreview)
    static var all: [Preview] = []
    let file: String
    let img: NSImage
    let row: NSStackView
    var retainTemporaryFile = false
    private(set) var isDismissing = false
    private var isAnnotating = false

    static func layout() {
        guard let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        let maxVisible = max(1, Int((screen.height - 32) / 188))
        while all.count > maxVisible {
            all.first?.dismiss()
        }
        var y = screen.minY + 16
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.35
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            for p in all.reversed() {
                p.animator().setFrame(NSRect(x: screen.minX + 16, y: y, width: p.frame.width, height: p.frame.height), display: true)
                y += p.frame.height + 8
            }
        }
    }

    init(file: String, image: NSImage) {
        self.file = file
        self.img = image
        let w: CGFloat = 240
        let h = w * 3 / 4
        row = NSStackView(frame: NSRect(x: 8, y: 8, width: w - 16, height: 36))
        let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        super.init(
            contentRect: NSRect(x: screen.minX - w, y: screen.minY + 16, width: w, height: h),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        level = .floating
        collectionBehavior = NotchOverlaySpace.fallbackCollectionBehavior
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        backgroundColor = .clear
        isOpaque = false

        let thumb = DragView(
            frame: NSRect(origin: .zero, size: NSSize(width: w, height: h)),
            fileURL: URL(fileURLWithPath: file)
        )
        thumb.image = image
        thumb.wantsLayer = true
        thumb.layer?.cornerRadius = 8
        thumb.layer?.masksToBounds = true
        thumb.layer?.borderWidth = 1
        thumb.layer?.borderColor = NSColor.white.withAlphaComponent(0.6).cgColor
        contentView = thumb

        row.distribution = .fillEqually
        row.wantsLayer = true
        row.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.85).cgColor
        row.layer?.cornerRadius = 6
        row.alphaValue = 0
        for (icon, label, sel): (String, String, Selector) in [
            ("Copy01Icon", "Copy image", #selector(copyImage)),
            ("Download04Icon", "Save to Desktop", #selector(save)),
            ("Edit02Icon", "Annotate in Preview", #selector(annotate)),
            ("Cancel01Icon", "Delete screenshot", #selector(dismiss)),
        ] {
            if let url = Bundle.main.url(forResource: icon, withExtension: "svg", subdirectory: "hugeicons"),
               let image = NSImage(contentsOf: url) {
                image.size = NSSize(width: 20, height: 20)
                image.isTemplate = true
                let b = NSButton(image: image, target: self, action: sel)
                b.bezelStyle = .accessoryBarAction
                b.isBordered = false
                b.contentTintColor = .white
                b.toolTip = label
                b.setAccessibilityLabel(label)
                b.heightAnchor.constraint(equalToConstant: 36).isActive = true
                row.addArrangedSubview(b)
            }
        }
        thumb.addSubview(row)
        thumb.addTrackingArea(NSTrackingArea(rect: thumb.bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil))
        Self.overlaySpace?.pin(self)
        orderFrontRegardless()
        Preview.all.append(self)
        Preview.layout()
    }

    override func mouseEntered(with e: NSEvent) { row.animator().alphaValue = 1 }
    override func mouseExited(with e: NSEvent) { row.animator().alphaValue = 0 }

    @objc func dismiss() {
        guard !isDismissing else { return }
        isDismissing = true
        ignoresMouseEvents = true
        if !retainTemporaryFile {
            try? FileManager.default.removeItem(atPath: file)
        }
        Preview.all.removeAll { $0 === self }
        Preview.layout()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.25
            animator().alphaValue = 0
            animator().setFrame(frame.offsetBy(dx: -frame.width - 16, dy: 0), display: true)
        }) {
            self.close()
        }
    }

    @objc func copyImage() {
        guard !isDismissing else { return }
        copyToClipboard([img])
        dismiss()
    }

    @objc func save() {
        guard !isDismissing else { return }
        do {
            try FileManager.default.copyItem(atPath: file, toPath: newDesktopPath("png"))
            dismiss()
        } catch {
            presentErrorAlert(error)
        }
    }

    @objc func annotate() {
        guard !isDismissing, !isAnnotating else { return }
        isAnnotating = true
        let editingURL = FileManager.default.temporaryDirectory.appendingPathComponent("snip-edit-\(UUID().uuidString).png")
        do {
            try FileManager.default.copyItem(at: URL(fileURLWithPath: file), to: editingURL)
            NSWorkspace.shared.open(
                [editingURL],
                withApplicationAt: URL(fileURLWithPath: "/System/Applications/Preview.app"),
                configuration: NSWorkspace.OpenConfiguration()
            ) { _, error in
                DispatchQueue.main.async {
                    if let error {
                        self.isAnnotating = false
                        try? FileManager.default.removeItem(at: editingURL)
                        presentErrorAlert(error)
                    } else {
                        self.dismiss()
                    }
                }
            }
        } catch {
            isAnnotating = false
            presentErrorAlert(error)
        }
    }
}

private final class MacSnipCaptureAdapter: SnipCaptureAdapter {
    func runScreencapture(args: [String], completion: @escaping (Bool) -> Void) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = args
        p.terminationHandler = { process in
            let succeeded = process.terminationStatus == 0
            DispatchQueue.main.async { completion(succeeded) }
        }
        do {
            try p.run()
        } catch {
            completion(false)
        }
    }

    func makeTempCapturePath() throws -> String {
        try FileManager.default.createDirectory(at: captureDir, withIntermediateDirectories: true)
        return captureDir.appendingPathComponent("Screenshot-\(UUID().uuidString).png").path
    }

    func makeDesktopPath(ext: String) -> String {
        newDesktopPath(ext)
    }

    func removeItem(atPath path: String) {
        try? FileManager.default.removeItem(atPath: path)
    }

    func presentScreenshot(atPath path: String) {
        guard let img = NSImage(contentsOfFile: path) else {
            try? FileManager.default.removeItem(atPath: path)
            return
        }
        copyToClipboard([img])
        _ = Preview(file: path, image: img)
    }

    func runOCR(atPath path: String) {
        guard let img = NSImage(contentsOfFile: path),
              let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate
            try? VNImageRequestHandler(cgImage: cg).perform([req])
            let lines = (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            let text = lines.joined(separator: "\n")
            guard !text.isEmpty else { return }
            DispatchQueue.main.async {
                copyToClipboard([text as NSString])
                NSSound(named: "Tink")?.play()
            }
        }
    }

    func annotateLastPreview() {
        Preview.all.last?.annotate()
    }

    func toggleDesktopIcons() {
        guard let defaults = UserDefaults(suiteName: "com.apple.finder") else { return }
        let currentlyVisible = defaults.object(forKey: "CreateDesktop") == nil
            ? true
            : defaults.bool(forKey: "CreateDesktop")
        defaults.set(!currentlyVisible, forKey: "CreateDesktop")
        let killall = Process()
        killall.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        killall.arguments = ["Finder"]
        try? killall.run()
    }

    func presentError(_ error: Error) {
        presentErrorAlert(error)
    }
}

@MainActor
private final class SnipAppLifecycle: NotchPluginLifecycle {
    private static let hotKeySignature: OSType = 0x534E4950
    private let controller: SnipController
    private var hotKeyRefs: [EventHotKeyRef] = []
    private var eventHandlerRef: EventHandlerRef?

    init() {
        let iconData = Bundle.main.url(forResource: "icon", withExtension: "svg").flatMap { try? Data(contentsOf: $0) }
        let icon: NotchIcon = iconData.map(NotchIcon.svg) ?? .symbol(.crop)
        self.controller = SnipController(icon: icon, adapter: MacSnipCaptureAdapter())
    }

    func start() {
        registerHotKeys()
        controller.start()
    }

    func stop() {
        controller.stop()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        try? FileManager.default.removeItem(at: captureDir)
    }

    private func registerHotKeys() {
        for (index, command) in SnipCommand.allCases.enumerated() {
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                UInt32(command.keyCode),
                UInt32(cmdKey | shiftKey),
                EventHotKeyID(signature: Self.hotKeySignature, id: UInt32(index)),
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                hotKeyRefs.append(ref)
            }
        }

        let userData = Unmanaged.passUnretained(self).toOpaque()
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let userData else { return noErr }
                var hk = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hk
                )
                guard status == noErr, hk.signature == SnipAppLifecycle.hotKeySignature else { return noErr }
                let idx = Int(hk.id)
                guard SnipCommand.allCases.indices.contains(idx) else { return noErr }
                let cmd = SnipCommand.allCases[idx]
                let lifecycle = Unmanaged<SnipAppLifecycle>.fromOpaque(userData).takeUnretainedValue()
                MainActor.assumeIsolated {
                    lifecycle.controller.execute(cmd, fromNotch: false)
                }
                return noErr
            },
            1,
            &eventType,
            userData,
            &eventHandlerRef
        )
    }
}

@main
enum SnipMain {
    @MainActor
    static func main() {
        NotchPluginApp.run { SnipAppLifecycle() }
    }
}
