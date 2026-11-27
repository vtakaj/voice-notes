// 画面に出ているウィンドウの一覧を 1 行 1 枚で出す（bin/win-list のソース）。
//
//   bin/win-list            id<TAB>pid<TAB>アプリ名<TAB>layer<TAB>x<TAB>y<TAB>w<TAB>h<TAB>タイトル<TAB>表示中(1/0)
//                           手前にあるものから順。別の Space にあるウィンドウも出る（表示中=0）。
//   bin/win-list --screens  ディスプレイの一覧: index<TAB>x<TAB>y<TAB>w<TAB>h<TAB>メニューバーの高さ<TAB>main(1/0)
//
// 【なぜ】screencapture -l <id> でウィンドウ 1 枚だけを撮るには CGWindowID が要る。
//   System Events（AX）はウィンドウの名前は返すが CGWindowID を返さない。
//   Python の標準ライブラリには Quartz が無いので Swift で書く（他の補助プログラムと同じ流儀）。
// 【権限】ウィンドウのタイトル（kCGWindowName）は、呼び出し元に「画面収録」の権限が無いと空になる。
//   screencapture も同じ権限を使うので、録音開始を動かす Terminal に付ける。
// 【座標】CGWindowList の座標系（左上原点、メニューバー込み）。screencapture -R と同じ。
import Cocoa
import CoreGraphics

func tsv(_ v: Any) -> String {
    String(describing: v).replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
}

if CommandLine.arguments.contains("--screens") {
    let mainID = NSScreen.main.flatMap { $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID }
    // NSScreen は左下原点。CGWindowList と揃えるため、メインディスプレイの高さを基準に上下を反転する
    let primaryH = NSScreen.screens.first?.frame.height ?? 0
    for (i, s) in NSScreen.screens.enumerated() {
        let f = s.frame
        let menubar = f.maxY - s.visibleFrame.maxY       // 上端の、メニューバー（ノッチ込み）の高さ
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
