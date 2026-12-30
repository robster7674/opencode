// An opaque (or, for tests, translucent or partial) borderless window kept in front of every normal window.
// It stands in for "a maximized browser on top of OpenCode", so the test needs no Accessibility permission.
//   cover [--alpha 1.0] [--rect x,y,w,h]     rect in top-left screen coordinates; default: the whole main screen
import AppKit

let args = CommandLine.arguments
func opt(_ name: String) -> String? {
    if let i = args.firstIndex(of: name), i + 1 < args.count { return args[i + 1] }
    return nil
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)   // no Dock icon, never takes the menu bar
guard let screen = NSScreen.main else { print("no main screen"); exit(1) }
let alpha = Double(opt("--alpha") ?? "1") ?? 1
var rect = screen.frame
if let r = opt("--rect") {
    let v = r.split(separator: ",").compactMap { Double($0) }
    if v.count == 4 { rect = NSRect(x: v[0], y: screen.frame.height - v[1] - v[3], width: v[2], height: v[3]) }
}

let w = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
w.backgroundColor = NSColor(calibratedWhite: 0.12, alpha: 1)
w.isOpaque = alpha >= 1
w.alphaValue = alpha
w.hasShadow = false
w.level = .normal
w.isReleasedWhenClosed = false
let label = NSTextField(labelWithString: "Covered-window test is running. Cmd-Tab to Terminal to read the log; do not click OpenCode.")
label.textColor = NSColor(calibratedWhite: 0.6, alpha: 1)
label.frame = NSRect(x: 40, y: rect.height / 2, width: max(rect.width - 80, 100), height: 30)
w.contentView?.addSubview(label)
w.orderFrontRegardless()

Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in w.orderFrontRegardless() }
print("cover ready \(Int(rect.width))x\(Int(rect.height)) alpha \(alpha)")
fflush(stdout)
app.run()
