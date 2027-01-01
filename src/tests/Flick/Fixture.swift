import AppKit
import Darwin

// Isolated target for the cross-process AX round trip. No interaction with other apps.
@main
@MainActor
private final class WindowFixture: NSObject, NSApplicationDelegate {
    private struct Placement: Encodable {
        let label: String
        let id: Int
        let x, y, width, height: CGFloat
    }

    private var samples: [(String, NSWindow)] = []

    static func main() {
        // Bound the lifetime even if the app's main run loop stalls.
        alarm(25)
        let app = NSApplication.shared
        NSWindow.allowsAutomaticWindowTabbing = false
        app.setActivationPolicy(.accessory)
        let fixture = WindowFixture()
        app.delegate = fixture
        withExtendedLifetime(fixture) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let screens = NSScreen.screens
        guard let primary = screens.first,
              let pad = screens.dropFirst().first(where: {
                  guard let id = ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else { return false }
                  return CGDisplayVendorNumber(id) == 0x4D45 && CGDisplayModelNumber(id) == 0x0606 && CGDisplaySerialNumber(id) == 0x06060307
              }) else {
            FileHandle.standardError.write(Data("Fixture requires a separate PadSide display.\n".utf8))
            NSApp.terminate(nil)
            return
        }
        add("A", on: primary, size: NSSize(width: 360, height: 210), anchor: CGPoint(x: 0.16, y: 0.22))
        add("B", on: primary, size: NSSize(width: 430, height: 265), anchor: CGPoint(x: 0.74, y: 0.66))
        add("Pad", on: pad, size: NSSize(width: 300, height: 180), anchor: CGPoint(x: 0.49, y: 0.48))

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            self.printPlacements(top: primary.frame.maxY)
        }
        DispatchQueue.global(qos: .utility).async {
            while let line = readLine() {
                if line.trimmingCharacters(in: .whitespacesAndNewlines) == "quit" { break }
                if line == "focus" || line == "focusPad" {
                    DispatchQueue.main.async {
                        let chosen = line == "focusPad" ? self.samples.last : self.samples.first
                        chosen?.1.makeKeyAndOrderFront(nil)
                        NSApp.activate(ignoringOtherApps:true)
                    }
                }
            }
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 24) { NSApp.terminate(nil) }
    }

    private func add(_ label: String, on screen: NSScreen, size: NSSize, anchor: CGPoint) {
        let area = screen.visibleFrame
        let width = min(size.width, area.width)
        let height = min(size.height, area.height)
        let frame = NSRect(
            x: (area.minX + (area.width - width) * anchor.x).rounded(),
            y: (area.maxY - height - (area.height - height) * anchor.y).rounded(),
            width: width, height: height
        )
        let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
        let window = NSWindow(
            contentRect: NSWindow.contentRect(forFrameRect: frame, styleMask: style),
            styleMask: style, backing: .buffered, defer: false
        )
        window.title = "padside · 测试 \(label)"
        window.identifier = NSUserInterfaceItemIdentifier("PadSide.fixture.\(label)")
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.hidesOnDeactivate = false
        window.isMovable = true
        let caption = NSTextField(labelWithString: label == "Pad" ? "副屏原有窗口 · 双向移窗" : "跨屏往返测试 · \(label)")
        if let content = window.contentView {
            caption.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(caption)
            NSLayoutConstraint.activate([
                caption.centerXAnchor.constraint(equalTo: content.centerXAnchor),
                caption.centerYAnchor.constraint(equalTo: content.centerYAnchor)
            ])
        }
        window.setFrame(frame, display: false)
        samples.append((label, window))
        window.orderFront(nil)
    }

    private func printPlacements(top: CGFloat) {
        let entries = samples.map { label, window in
            let rect = window.frame
            return Placement(label: label, id: window.windowNumber,
                             x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let output = try? encoder.encode(entries) else { NSApp.terminate(nil); return }
        FileHandle.standardOutput.write(Data("READY ".utf8) + output + Data([10]))
    }
}
