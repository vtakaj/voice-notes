// 画面に出ているウィンドウの一覧を 1 行 1 枚で出す（bin/win-list のソース）。
import Cocoa
import CoreGraphics

func tsv(_ v: Any) -> String {
    String(describing: v).replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
}

if CommandLine.arguments.contains("--screens") {
    let mainID = NSScreen.main.flatMap { $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID }
    let primaryH = NSScreen.screens.first?.frame.height ?? 0
    for (i, s) in NSScreen.screens.enumerated() {
        let f = s.frame
        let menubar = f.maxY - s.visibleFrame.maxY
        let id = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        let y = primaryH - f.maxY
        print([i, Int(f.minX), Int(y), Int(f.width), Int(f.height), Int(menubar), (id == mainID) ? 1 : 0]
              .map { tsv($0) }.joined(separator: "\t"))
    }
    exit(0)
}

let opts: CGWindowListOption = [.optionAll, .excludeDesktopElements]
guard let list = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] else { exit(1) }
for w in list {
    let id = w[kCGWindowNumber as String] as? Int ?? 0
    let pid = w[kCGWindowOwnerPID as String] as? Int ?? 0
    let owner = w[kCGWindowOwnerName as String] as? String ?? ""
    let layer = w[kCGWindowLayer as String] as? Int ?? 0
    let title = w[kCGWindowName as String] as? String ?? ""
    var x = 0, y = 0, wd = 0, ht = 0
    if let b = w[kCGWindowBounds as String] as? [String: Any] {
        x = Int(b["X"] as? Double ?? 0); y = Int(b["Y"] as? Double ?? 0)
        wd = Int(b["Width"] as? Double ?? 0); ht = Int(b["Height"] as? Double ?? 0)
    }
    let onscreen = (w[kCGWindowIsOnscreen as String] as? Bool ?? false) ? 1 : 0
    print([id, pid, owner, layer, x, y, wd, ht, title, onscreen].map { tsv($0) }.joined(separator: "\t"))
}
