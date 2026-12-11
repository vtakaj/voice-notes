import AppKit
import Darwin

struct MenuLine {
    var level = 0
    var separator = false
    var title = ""
    var params: [String: String] = [:]

    var argv: [String] {
        guard let bash = params["bash"], !bash.isEmpty else { return [] }
        var out = [bash]
        var i = 1
        while let p = params["param\(i)"] {
            out.append(p)
            i += 1
        }
        return out
    }
    var refresh: Bool { params["refresh"] == "true" }
    var checked: Bool { params["checked"] == "true" }
    var href: String? { params["href"] }
    var actionable: Bool { !argv.isEmpty || refresh || href != nil }
    var style: String {
        let parts = ["color", "font", "size"].compactMap { k in params[k].map { "\(k)=\($0)" } }
        return parts.isEmpty ? "-" : parts.joined(separator: ";")
    }
}

func parseParams(_ s: String) -> [String: String] {
    var out: [String: String] = [:]
    let chars = Array(s)
    var i = 0
    while i < chars.count {
        while i < chars.count, chars[i] == " " || chars[i] == "\t" { i += 1 }
        var key = ""
        while i < chars.count, chars[i] != "=", chars[i] != " " {
            key.append(chars[i])
            i += 1
        }
        guard i < chars.count, chars[i] == "=" else { continue }
        i += 1
        var value = ""
        if i < chars.count, chars[i] == "\"" || chars[i] == "'" {
            let quote = chars[i]
            i += 1
            while i < chars.count, chars[i] != quote {
                value.append(chars[i])
                i += 1
            }
            i += 1
        } else {
            while i < chars.count, chars[i] != " ", chars[i] != "\t" {
                value.append(chars[i])
                i += 1
            }
        }
        if !key.isEmpty { out[key] = value }
    }
    return out
}

func parseLine(_ raw: String, body: Bool) -> MenuLine? {
    var line = raw
    if line.hasSuffix("\r") { line.removeLast() }
    if line.trimmingCharacters(in: .whitespaces).isEmpty { return nil }
    var item = MenuLine()
    if body {
        if line.count >= 3, line.count % 2 == 1, line.allSatisfy({ $0 == "-" }) {
            item.separator = true
            item.level = (line.count - 3) / 2
            return item
        }
        while line.hasPrefix("--") {
            line.removeFirst(2)
            item.level += 1
        }
    }
    if let bar = line.firstIndex(of: "|") {
        item.title = line[..<bar].trimmingCharacters(in: .whitespaces)
        item.params = parseParams(String(line[line.index(after: bar)...]))
    } else {
        item.title = line.trimmingCharacters(in: .whitespaces)
    }
    return item
}

func parseMenu(_ text: String) -> (header: [MenuLine], body: [MenuLine]) {
    var header: [MenuLine] = []
    var body: [MenuLine] = []
    var inBody = false
    for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
        let line = String(raw)
        if !inBody, line == "---" || line == "---\r" {
            inBody = true
            continue
        }
        guard let item = parseLine(line, body: inBody) else { continue }
        if inBody { body.append(item) } else { header.append(item) }
    }
    return (header, body)
}

func dump(_ text: String) {
    let parsed = parseMenu(text)
    var out = ""
    for h in parsed.header {
        out += "title\t\(h.title)\t\(h.style)\n"
    }
    for b in parsed.body {
        if b.separator {
            out += "sep\t\(b.level)\n"
            continue
        }
        var fields = [
            "item", String(b.level), b.title,
            b.actionable ? "on" : "off",
            b.checked ? "checked" : "-",
            b.refresh ? "refresh" : "-",
            b.style,
        ]
        if let href = b.href { fields.append("href=\(href)") }
        fields.append(contentsOf: b.argv)
        out += fields.joined(separator: "\t") + "\n"
    }
    FileHandle.standardOutput.write(out.data(using: .utf8)!)
}

func color(_ name: String?) -> NSColor? {
    guard let name = name?.lowercased(), !name.isEmpty else { return nil }
    switch name {
    case "red": return .systemRed
    case "orange": return .systemOrange
    case "yellow": return .systemYellow
    case "green": return .systemGreen
    case "blue": return .systemBlue
    case "purple": return .systemPurple
    case "gray", "grey": return .secondaryLabelColor
    case "white": return .white
    case "black": return .black
    default: break
    }
    guard name.hasPrefix("#"), name.count == 7, let v = UInt32(name.dropFirst(), radix: 16) else { return nil }
    return NSColor(
        srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
        blue: CGFloat(v & 0xff) / 255, alpha: 1)
}

func styled(_ line: MenuLine, base: NSFont) -> NSAttributedString {
    var size = base.pointSize
    if let s = line.params["size"], let v = Double(s), v > 0 { size = CGFloat(v) }
    var font = NSFont(descriptor: base.fontDescriptor, size: size) ?? base
    if let name = line.params["font"], let f = NSFont(name: name, size: size) { font = f }
    var attrs: [NSAttributedString.Key: Any] = [.font: font]
    if let c = color(line.params["color"]) { attrs[.foregroundColor] = c }
    return NSAttributedString(string: line.title, attributes: attrs)
}

final class Controller: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let plugin: String
    let interval: TimeInterval
    let timeout: TimeInterval
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let menu = NSMenu()
    var running = false
    var menuOpen = false
    var lastText: String?
    var pending: [MenuLine]?
    var timer: Timer?

    init(plugin: String, interval: TimeInterval, timeout: TimeInterval) {
        self.plugin = plugin
        self.interval = interval
        self.timeout = timeout
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        menu.autoenablesItems = false
        menu.delegate = self
        statusItem.menu = menu
        statusItem.button?.title = "🎙️"
        build([])
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        refresh()
    }

    func menuWillOpen(_ menu: NSMenu) { menuOpen = true }

    func menuDidClose(_ menu: NSMenu) {
        menuOpen = false
        if let p = pending {
            pending = nil
            build(p)
        }
    }

    func refresh() {
        if running { return }
        running = true
        let path = plugin
        let limit = timeout
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = [path]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            p.standardInput = FileHandle.nullDevice
            var text = ""
            var code: Int32 = 127
            do {
                try p.run()
                let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: killer)
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                killer.cancel()
                text = String(decoding: data, as: UTF8.self)
                code = p.terminationStatus
            } catch {
                text = ""
            }
            DispatchQueue.main.async {
                self.running = false
                self.show(text, code: code)
            }
        }
    }

    func show(_ text: String, code: Int32) {
        if text == lastText { return }
        lastText = text
        let parsed = parseMenu(text)
        guard let head = parsed.header.first else {
            statusItem.button?.attributedTitle = NSAttributedString(string: "⚠️ voice-notes")
            var a = MenuLine()
            a.title = "メニューを作れませんでした（終了コード \(code)）"
            var b = MenuLine()
            b.title = "Terminal で確かめる: bash \(plugin)"
            b.params = ["size": "11", "color": "gray"]
            apply([a, b])
            return
        }
        statusItem.button?.attributedTitle = styled(head, base: NSFont.menuBarFont(ofSize: 0))
        apply(parsed.body)
    }

    func apply(_ lines: [MenuLine]) {
        if menuOpen {
            pending = lines
        } else {
            build(lines)
        }
    }

    func build(_ lines: [MenuLine]) {
        menu.removeAllItems()
        var stack: [NSMenu] = [menu]
        var last: [NSMenuItem?] = [nil]
        for line in lines {
            let level = min(line.level, stack.count)
            if level == stack.count {
                guard let parent = last[level - 1] else { continue }
                let sub = NSMenu()
                sub.autoenablesItems = false
                parent.submenu = sub
                parent.isEnabled = true
                stack.append(sub)
                last.append(nil)
            } else if level < stack.count - 1 {
                stack.removeSubrange((level + 1)...)
                last.removeSubrange((level + 1)...)
            }
            if line.separator {
                stack[level].addItem(.separator())
                last[level] = nil
                continue
            }
            let item = NSMenuItem(title: line.title, action: nil, keyEquivalent: "")
            item.attributedTitle = styled(line, base: NSFont.menuFont(ofSize: 0))
            item.state = line.checked ? .on : .off
            if line.actionable {
                item.target = self
                item.action = #selector(clicked(_:))
                item.representedObject = line
                item.isEnabled = true
            } else {
                item.isEnabled = false
            }
            stack[level].addItem(item)
            last[level] = item
        }
        if !lines.isEmpty { menu.addItem(.separator()) }
        let quit = NSMenuItem(title: "メニューバーの voice-notes を終了", action: #selector(quit(_:)), keyEquivalent: "")
        quit.target = self
        menu.addItem(quit)
    }

    @objc func quit(_ sender: Any?) {
        NSApp.terminate(nil)
    }

    @objc func clicked(_ sender: NSMenuItem) {
        guard let line = sender.representedObject as? MenuLine else { return }
        if let href = line.href, let url = URL(string: href) {
            NSWorkspace.shared.open(url)
        }
        let argv = line.argv
        guard !argv.isEmpty else {
            if line.refresh { forceRefresh() }
            return
        }
        let p = Process()
        if FileManager.default.isExecutableFile(atPath: argv[0]) {
            p.executableURL = URL(fileURLWithPath: argv[0])
            p.arguments = Array(argv.dropFirst())
        } else {
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = argv
        }
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        let again = line.refresh
        p.terminationHandler = { _ in
            if again { DispatchQueue.main.async { self.forceRefresh() } }
        }
        do {
            try p.run()
        } catch {
            NSSound.beep()
        }
    }

    func forceRefresh() {
        lastText = nil
        refresh()
    }
}

func usage() -> Never {
    let s = "使い方: voice-notes-menu [--plugin FILE] [--interval 秒] [--timeout 秒]\n"
        + "        voice-notes-menu --dump < メニューの出力\n"
    FileHandle.standardError.write(s.data(using: .utf8)!)
    exit(64)
}

var pluginPath: String?
var interval: TimeInterval = 2
var timeout: TimeInterval = 60
var dumpMode = false
var rest = Array(CommandLine.arguments.dropFirst())
while !rest.isEmpty {
    let a = rest.removeFirst()
    switch a {
    case "--dump":
        dumpMode = true
    case "--plugin":
        guard !rest.isEmpty else { usage() }
        pluginPath = rest.removeFirst()
    case "--interval":
        guard !rest.isEmpty, let v = Double(rest.removeFirst()), v >= 0.5 else { usage() }
        interval = v
    case "--timeout":
        guard !rest.isEmpty, let v = Double(rest.removeFirst()), v >= 1 else { usage() }
        timeout = v
    default:
        if a.hasPrefix("-psn") { continue }
        usage()
    }
}

if dumpMode {
    let data = FileHandle.standardInput.readDataToEndOfFile()
    dump(String(decoding: data, as: UTF8.self))
    exit(0)
}

let plugin: String = {
    if let p = pluginPath { return p }
    let root = URL(fileURLWithPath: Bundle.main.bundlePath).deletingLastPathComponent().deletingLastPathComponent()
    return root.appendingPathComponent("swiftbar/recording.2s.sh").path
}()
guard FileManager.default.isReadableFile(atPath: plugin) else {
    FileHandle.standardError.write("エラー: メニューのスクリプトがありません: \(plugin)\n".data(using: .utf8)!)
    exit(66)
}

var hash: UInt64 = 5381
for b in plugin.utf8 { hash = (hash &* 33) &+ UInt64(b) }
let lockPath = NSTemporaryDirectory() + "voice-notes-menu-\(String(hash, radix: 16)).lock"
let lockFD = open(lockPath, O_CREAT | O_RDWR, 0o644)
if lockFD < 0 || flock(lockFD, LOCK_EX | LOCK_NB) != 0 {
    FileHandle.standardError.write("すでに起動しています（\(lockPath)）\n".data(using: .utf8)!)
    exit(0)
}

let app = NSApplication.shared
let controller = Controller(plugin: plugin, interval: interval, timeout: timeout)
app.delegate = controller
app.setActivationPolicy(.accessory)
app.run()
