// BlackHole 入りの「複数出力装置」を作る（SYS_CAPTURE=blackhole を選んだ人向け。初期設定ウィザードが呼ぶ）。
// Audio MIDI 設定の「複数出力装置を作成」と同じもの（スタックした集約デバイス）を CoreAudio で作る。
//
//   make-multi-output [--blackhole "BlackHole 2ch"] [--output "出力の名前"] [--name "装置の名前"] [--dry-run]
//     --blackhole  束ねる BlackHole の名前（部分一致。既定 BlackHole 2ch）
//     --output     束ねる出力（部分一致。既定は今の既定の出力）
//     --name       作る装置の名前。既定は、出力が内蔵スピーカーなら「Mac と BlackHole」、
//                  それ以外なら「<出力の名前>とBlackHole」（bin/rec-start.sh が録音中に切り替える先の名前に合わせる）
//     --dry-run    作らずに、何を束ねるかだけを表示する
//   終了コード: 0 作った（か、同じ名前の装置が既にある）/ 1 作れなかった / 3 BlackHole か出力が見つからない
//
// 作り方: AudioHardwareCreateAggregateDevice に、サブデバイス = [出力, BlackHole]、
//   マスター（時計の基準）= BlackHole、出力側だけドリフト補正、IsStacked = 1（全サブデバイスに同じ音を流す）、
//   IsPrivate = 0（作ったプロセスが終わっても残り、Audio MIDI 設定とサウンド設定に出る）を渡す。
// ビルド: swiftc -O -o "$TMPDIR/vn-make-multi-output" lib/make-multi-output.swift
import CoreAudio
import Foundation

func log(_ s: String) { FileHandle.standardError.write((s + "\n").data(using: .utf8)!) }
func die(_ s: String, _ code: Int32) -> Never { log("❌ " + s); exit(code) }

func address(_ selector: AudioObjectPropertySelector,
             _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

func allDevices() -> [AudioDeviceID] {
    var addr = address(kAudioHardwarePropertyDevices)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return [] }
    var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
    return ids
}

func stringProperty(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
    var addr = address(selector)
    var value: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr, let v = value else { return nil }
    return v.takeRetainedValue() as String
}

func name(_ id: AudioDeviceID) -> String { stringProperty(id, kAudioObjectPropertyName) ?? "" }
func uid(_ id: AudioDeviceID) -> String { stringProperty(id, kAudioDevicePropertyDeviceUID) ?? "" }

func outputChannels(_ id: AudioDeviceID) -> Int {
    var addr = address(kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeOutput)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
    let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
    defer { raw.deallocate() }
    guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return 0 }
    let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
    return list.reduce(0) { $0 + Int($1.mNumberChannels) }
}

func transportType(_ id: AudioDeviceID) -> UInt32 {
    var addr = address(kAudioDevicePropertyTransportType)
    var value: UInt32 = 0
    var size = UInt32(MemoryLayout<UInt32>.size)
    AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value)
    return value
}

func defaultOutput() -> AudioDeviceID? {
    var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
    var id = AudioDeviceID(0)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr,
          id != kAudioObjectUnknown else { return nil }
    return id
}

// --- 引数 ---
var bhName = "BlackHole 2ch", outName: String? = nil, devName: String? = nil, dryRun = false
var args = Array(CommandLine.arguments.dropFirst())
while !args.isEmpty {
    let a = args.removeFirst()
    switch a {
    case "--blackhole": bhName = args.isEmpty ? bhName : args.removeFirst()
    case "--output": outName = args.isEmpty ? nil : args.removeFirst()
    case "--name": devName = args.isEmpty ? nil : args.removeFirst()
    case "--dry-run": dryRun = true
    default:
        log("使い方: make-multi-output [--blackhole 名前] [--output 名前] [--name 装置の名前] [--dry-run]")
        exit(64)
    }
}

let devices = allDevices().filter { outputChannels($0) > 0 }
guard let bh = devices.first(where: { name($0).contains(bhName) }) else {
    die("出力デバイスに「\(bhName)」がありません（BlackHole を入れた後、再起動が要ることがあります）", 3)
}
let out: AudioDeviceID
if let want = outName {
    guard let d = devices.first(where: { name($0).contains(want) && $0 != bh }) else { die("出力デバイスに「\(want)」がありません", 3) }
    out = d
} else {
    guard let d = defaultOutput(), d != bh else { die("今の既定の出力が BlackHole です。--output で束ねる出力を指定してください", 3) }
    if transportType(d) == kAudioDeviceTransportTypeAggregate {
        die("今の既定の出力（\(name(d))）は集約デバイスです。--output で実際の出力を指定してください", 3)
    }
    out = d
}
let outLabel = name(out)
let finalName = devName ?? (outLabel.contains("スピーカー") || outLabel.contains("Speakers")
                            ? "Mac と BlackHole" : "\(outLabel)とBlackHole")

if allDevices().contains(where: { name($0) == finalName }) {
    log("✅ 「\(finalName)」は既にあります（作りません）")
    exit(0)
}

log("束ねるもの: \(outLabel)（\(uid(out))、ドリフト補正あり）＋ \(name(bh))（\(uid(bh))、マスター）")
log("作る装置の名前: \(finalName)")
if dryRun { exit(0) }

let desc: [String: Any] = [
    kAudioAggregateDeviceNameKey: finalName,
    kAudioAggregateDeviceUIDKey: "voice-notes.multi-output.\(UUID().uuidString)",
    kAudioAggregateDeviceIsPrivateKey: 0,
    kAudioAggregateDeviceIsStackedKey: 1,
    kAudioAggregateDeviceMainSubDeviceKey: uid(bh),
    kAudioAggregateDeviceSubDeviceListKey: [
        [kAudioSubDeviceUIDKey: uid(out), kAudioSubDeviceDriftCompensationKey: 1],
        [kAudioSubDeviceUIDKey: uid(bh), kAudioSubDeviceDriftCompensationKey: 0],
    ],
]
var newID = AudioDeviceID(0)
let st = AudioHardwareCreateAggregateDevice(desc as CFDictionary, &newID)
guard st == noErr else { die("複数出力装置を作れませんでした（OSStatus \(st)）", 1) }
log("✅ 作りました: \(finalName)（Audio MIDI 設定で確かめられます）")
exit(0)
