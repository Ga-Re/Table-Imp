// Lists the windows of a process (macOS): for tests/tv_focus_drive.gd. Build: swiftc -O tools/list_windows.swift -o <tool>
import CoreGraphics
import Foundation
let l = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as! [[String: Any]]
for w in l where (w["kCGWindowOwnerPID"] as! Int) == Int(CommandLine.arguments[1])! {
  let b = w["kCGWindowBounds"] as! [String: Any]
  if (b["Width"] as! Double) > 400 { print("WIN onscreen=\(w["kCGWindowIsOnscreen"] ?? 0) layer=\(w["kCGWindowLayer"]!) \(b["X"]!),\(b["Y"]!) \(b["Width"]!)x\(b["Height"]!)") }
}
