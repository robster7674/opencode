// An opaque, borderless window the size of the main screen, kept in front of every normal window.
// It stands in for "a maximized browser on top of OpenCode", so the test needs no Accessibility
// permission and no manual window arranging. Quit it with Ctrl-C / SIGTERM (auto.sh does).
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)   // no Dock icon, never takes the menu bar
guard let screen = NSScreen.main else { print("no main screen"); exit(1) }

let w = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
w.backgroundColor = NSColor(calibratedWhite: 0.12, alpha: 1)
w.isOpaque = true
w.alphaValue = 1
w.hasShadow = false
w.level = .normal
w.isReleasedWhenClosed = false
let label = NSTextField(labelWithString: "Covered-window test is running. Cmd-Tab to Terminal to read the log; do not click OpenCode.")
label.textColor = NSColor(calibratedWhite: 0.6, alpha: 1)
label.frame = NSRect(x: 40, y: screen.frame.height / 2, width: screen.frame.width - 80, height: 30)
w.contentView?.addSubview(label)
w.orderFrontRegardless()

Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in w.orderFrontRegardless() }
print("cover ready \(Int(screen.frame.width))x\(Int(screen.frame.height))")
fflush(stdout)
app.run()
