// A small window that prints its own NSWindow.occlusionState (what Rune reads) whenever it changes and once a second.
// Used by test.sh to check what AppKit reports against what covered_log.swift computes. Lines: "<epoch> visible|occluded".
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
guard let screen = NSScreen.main else { print("no main screen"); exit(1) }
let sh = screen.frame.height
// top-left coordinates, like the window server and covered_log.swift
let w = NSWindow(contentRect: NSRect(x: 150, y: sh - 150 - 200, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
w.isReleasedWhenClosed = false
w.backgroundColor = .white
w.orderFrontRegardless()

func report() {
    let visible = w.occlusionState.contains(.visible)
    print(String(format: "%.3f", Date().timeIntervalSince1970), visible ? "visible" : "occluded")
    fflush(stdout)
}
NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { _ in report() }
Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in report() }
print("ready pid=\(getpid())")
fflush(stdout)
app.run()
