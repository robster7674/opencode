// act hide|unhide --bundle ID   : NSRunningApplication.hide()/unhide() without activating the app. No permissions needed.
import AppKit
let a = CommandLine.arguments
guard a.count >= 4, a[2] == "--bundle" else { print("usage: act hide|unhide --bundle ID"); exit(2) }
let apps = NSRunningApplication.runningApplications(withBundleIdentifier: a[3])
if apps.isEmpty { print("no running app \(a[3])"); exit(1) }
for app in apps { if a[1] == "hide" { _ = app.hide() } else { _ = app.unhide() } }
print("\(a[1]) done")
