// Logs, once per interval, every window of one app as the window server sees it, and how much of
// each is covered by other onscreen windows. Needs no permissions (no window titles are read).
//   swift covered_log.swift [--bundle ai.opencode.desktop] [--seconds 600] [--interval 1]
// Output is CSV on stdout. It cannot read NSWindow.occlusionState: that is only readable inside the
// app's own process (see README.md).
import Cocoa
import CoreGraphics

let args = CommandLine.arguments
func opt(_ name: String, _ fallback: String) -> String {
    if let i = args.firstIndex(of: name), i + 1 < args.count { return args[i + 1] }
    return fallback
}
let bundle = opt("--bundle", "ai.opencode.desktop")
let seconds = Double(opt("--seconds", "600")) ?? 600
let interval = Double(opt("--interval", "1")) ?? 1
let onlyPid = Int(opt("--pid", ""))   // watch one process (a bare binary has no bundle id); overrides --bundle
setvbuf(stdout, nil, _IOLBF, 0)
print("epoch,pid,app_hidden,app_active,window,onscreen,alpha,layer,x,y,w,h,order,covered_opaque_pct,covered_any_pct")

struct Win {
    let number: Int, pid: Int, layer: Int
    let alpha: Double, onscreen: Bool, rect: CGRect
}

func num(_ d: [String: Any], _ k: String) -> Double { (d[k] as? NSNumber)?.doubleValue ?? 0 }

func windows(_ opts: CGWindowListOption) -> [Win] {
    guard let list = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] else { return [] }
    return list.map { d in
        var r = CGRect.zero
        if let b = d["kCGWindowBounds"] as? [String: Any] {
            r = CGRect(x: num(b, "X"), y: num(b, "Y"), width: num(b, "Width"), height: num(b, "Height"))
        }
        return Win(number: Int(num(d, "kCGWindowNumber")), pid: Int(num(d, "kCGWindowOwnerPID")),
                   layer: Int(num(d, "kCGWindowLayer")), alpha: num(d, "kCGWindowAlpha"),
                   onscreen: (d["kCGWindowIsOnscreen"] as? NSNumber)?.boolValue ?? false, rect: r)
    }
}

func covered(_ w: Win, by above: ArraySlice<Win>, minAlpha: Double) -> Double {
    let nx = 24, ny = 16
    var hit = 0
    for i in 0..<nx {
        for j in 0..<ny {
            let p = CGPoint(x: w.rect.minX + (Double(i) + 0.5) / Double(nx) * w.rect.width,
                            y: w.rect.minY + (Double(j) + 0.5) / Double(ny) * w.rect.height)
            if above.contains(where: { $0.onscreen && $0.layer >= 0 && $0.layer < 20 && $0.alpha >= minAlpha && $0.rect.contains(p) }) { hit += 1 }
        }
    }
    return 100.0 * Double(hit) / Double(nx * ny)
}

let end = Date().addingTimeInterval(seconds)
while Date() < end {
    let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundle)
    let pids = onlyPid.map { Set([$0]) } ?? Set(apps.map { Int($0.processIdentifier) })
    let hidden = apps.contains { $0.isHidden }
    let active = apps.contains { $0.isActive }
    // .optionAll lists every window but its order is not the stacking order (CI showed an opaque cover window
    // in front of the app, yet listed behind it), so the stacking comes from .optionOnScreenOnly, front to back.
    let all = windows([.optionAll])
    let front = windows([.optionOnScreenOnly])
    let epoch = String(format: "%.3f", Date().timeIntervalSince1970)
    for w in all where pids.contains(w.pid) && w.layer == 0 && w.rect.width > 100 && w.rect.height > 100 {
        let k = front.firstIndex(where: { $0.number == w.number }) ?? -1   // order: position among onscreen windows, -1 if not onscreen
        let above = k > 0 ? front[0..<k] : front[0..<0]
        let opaque = w.onscreen ? covered(w, by: above, minAlpha: 0.99) : -1
        let any = w.onscreen ? covered(w, by: above, minAlpha: 0.01) : -1
        print("\(epoch),\(w.pid),\(hidden),\(active),\(w.number),\(w.onscreen),\(w.alpha),\(w.layer),\(Int(w.rect.minX)),\(Int(w.rect.minY)),\(Int(w.rect.width)),\(Int(w.rect.height)),\(k),\(String(format: "%.0f", opaque)),\(String(format: "%.0f", any))")
    }
    if apps.isEmpty && onlyPid == nil { print("\(epoch),0,no-app-running,,,,,,,,,,,,") }
    Thread.sleep(forTimeInterval: interval)
}
