import Cocoa
import CoreGraphics

func tsv(_ v: Any) -> String {
    String(describing: v).replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
}

if let i = CommandLine.arguments.firstIndex(of: "--request-access") {
    var which = Array(CommandLine.arguments[(i + 1)...])
    if which.isEmpty { which = ["screen", "accessibility"] }
    for w in which {
        switch w {
        case "screen":
            let ok = CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess()
            print("screen\t\(ok ? 1 : 0)")
        case "accessibility":
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            print("accessibility\t\(AXIsProcessTrustedWithOptions(opts) ? 1 : 0)")
        default:
            FileHandle.standardError.write("使い方: win-list --request-access [screen] [accessibility]\n".data(using: .utf8)!)
            exit(64)
        }
    }
    exit(0)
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
