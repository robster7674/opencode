// Prints the 12 frontmost onscreen windows: order, owner, layer, alpha, x y w h. No titles, no permissions.
import CoreGraphics
let l = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
for (i, d) in l.prefix(12).enumerated() {
  let b = d["kCGWindowBounds"] as? [String: Any] ?? [:]
  print(i, d["kCGWindowOwnerName"] ?? "?", "layer", d["kCGWindowLayer"] ?? "?", "alpha", d["kCGWindowAlpha"] ?? "?",
        b["X"] ?? "?", b["Y"] ?? "?", b["Width"] ?? "?", b["Height"] ?? "?")
}
