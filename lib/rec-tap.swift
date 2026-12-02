// Mac が鳴らす音（相手の声）を WAV（16kHz mono 16bit）に録る。BlackHole も複数出力装置も使わない。
//
//   使い方: rec-tap <出力.wav>     録音する。停止は SIGINT / SIGTERM（WAV のヘッダを書き直してから終わる）
//           rec-tap --probe        「システムオーディオの録音」の権限を確かめる（初回はここで許可のダイアログが出る）
//                                  終了コード 0: 録れた / 2: 権限なし / 3: タップを作れない
//           rec-tap --list         出力デバイスと、音を出しているプロセスを並べる（調べもの用）
//   環境変数: REC_TAP_APPS         空白区切りの bundle id。指定があればそのアプリの音だけを録る
//                                  （com.microsoft.teams2 なら com.microsoft.teams2.helper なども含める）
//             REC_TAP_ENGINE       tap（既定。Core Audio のプロセスタップ）/ sck（ScreenCaptureKit の音声キャプチャ）
//   ビルド: bin/rec-start.sh が、無いか古いときに swiftc で bin/rec-tap を作る
//
// REC_TAP_ENGINE=sck は、タップの権限が取れないときの第 2 候補。権限は「画面収録」（同じ設定画面）で、
// 映像は 2x2 ピクセル・1 秒 1 枚に絞って捨てる。--probe の 2 は「画面収録の権限なし」の意味になる。
//
// Core Audio のプロセスタップ（macOS 14.2 以降）を使う。
//   CATapDescription → AudioHardwareCreateProcessTap → タップだけを持つ非公開の集約デバイス
//   → IOProc で入力バッファを受け取り、mono に畳んで 16kHz に変換して書く。
// 出力デバイスの手前で音を取るので、出力デバイスを切り替えなくてよい（音量スライダーも効いたまま）。
// 権限はマイクとは別の「システムオーディオの録音」（システム設定 > プライバシーとセキュリティ >
// 画面収録とシステムオーディオ録音）。Terminal から起動されていれば、責任プロセスの Terminal に付く。
//
// rec-audio.swift と同じく、抜けたとき（システムが詰まった等）はバッファの時刻から欠落を見つけて
// 同じ長さの無音で埋める。mic と sys を時刻順に統合するので、音が抜けるより
// 「時刻がずれる」ほうが害が大きいため。埋めた回数と長さは終了時に標準エラーへ出す。

import AVFoundation
import CoreAudio
import CoreMedia
import Foundation
import ScreenCaptureKit

let RATE = 16000.0
// これ以上ずれたら欠落とみなして無音で埋める（秒）。rec-audio と同じ値。
let GAP_MIN = 0.03
// 1 回に埋める上限（秒）。録音中にスリープした場合などに、何十分もの無音を書かないため。
let GAP_MAX = 5.0
// --probe で録る長さ（秒）
let PROBE_SEC = 2.0

func log(_ msg: String) {
    FileHandle.standardError.write((msg + "\n").data(using: .utf8)!)
}

func die(_ msg: String, _ code: Int32 = 1) -> Never {
    log("エラー: " + msg)
    exit(code)
}

// --- Core Audio のプロパティを読む小道具 ---

let SYSTEM = AudioObjectID(kAudioObjectSystemObject)

func addr(_ sel: AudioObjectPropertySelector,
          _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

func readValue<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ initial: T,
                  _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> T? {
    var a = addr(sel, scope)
    var v = initial
    var size = UInt32(MemoryLayout<T>.size)
    let st = withUnsafeMutablePointer(to: &v) { AudioObjectGetPropertyData(obj, &a, 0, nil, &size, $0) }
    return st == noErr ? v : nil
}

func readString(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
    var a = addr(sel)
    var s: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &s) == noErr, let s else { return nil }
    return s.takeRetainedValue() as String
}

func readIDs(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector,
             _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
    var a = addr(sel, scope)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(obj, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &ids) == noErr else { return [] }
    return ids
}

// PID → Core Audio のプロセスオブジェクト。音を扱ったことの無いプロセスは kAudioObjectUnknown になる。
func processObject(pid: pid_t) -> AudioObjectID {
    var a = addr(kAudioHardwarePropertyTranslatePIDToProcessObject)
    var p = pid
    var obj = AudioObjectID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioObjectID>.size)
    AudioObjectGetPropertyData(SYSTEM, &a, UInt32(MemoryLayout<pid_t>.size), &p, &size, &obj)
    return obj
}

func status(_ st: OSStatus) -> String {
    // OSStatus は 4 文字コードのことが多い（'!dev' など）。読めればそれも出す。
    let b = withUnsafeBytes(of: UInt32(bitPattern: st).bigEndian) { Array($0) }
    if b.allSatisfy({ $0 >= 0x20 && $0 < 0x7f }) {
        return "\(st) '\(String(decoding: b, as: UTF8.self))'"
    }
    return "\(st)"
}

// --- --list ---

func listAll() {
    let defOut = readValue(SYSTEM, kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0)) ?? 0
    print("出力デバイス（* が現在の出力）:")
    for d in readIDs(SYSTEM, kAudioHardwarePropertyDevices)
    where !readIDs(d, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput).isEmpty {
        let name = readString(d, kAudioObjectPropertyName) ?? "?"
        let uid = readString(d, kAudioDevicePropertyDeviceUID) ?? "?"
        let rate = readValue(d, kAudioDevicePropertyNominalSampleRate, Float64(0)) ?? 0
        print("  \(d == defOut ? "*" : " ") \(name)  [\(uid)] \(Int(rate))Hz")
    }
    print("音を扱っているプロセス（▶ が音を出している最中）:")
    for p in readIDs(SYSTEM, kAudioHardwarePropertyProcessObjectList) {
        let pid = readValue(p, kAudioProcessPropertyPID, pid_t(0)) ?? 0
        let bid = readString(p, kAudioProcessPropertyBundleID) ?? ""
        let out = (readValue(p, kAudioProcessPropertyIsRunningOutput, UInt32(0)) ?? 0) != 0
        print("  \(out ? "▶" : " ") pid \(pid)  \(bid.isEmpty ? "(bundle id なし)" : bid)")
    }
}

// --- タップと集約デバイス ---

final class Tap {
    private(set) var tapID = AudioObjectID(kAudioObjectUnknown)
    private(set) var aggID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    let format: AudioStreamBasicDescription
    let label: String

    // 失敗したら理由を返す（呼び出し側が終了コード 3 で落ちる）。
    // mute: タップした音をスピーカーやイヤホンに鳴らさない（--probe の確認音だけに使う）。
    init(description: CATapDescription, label: String, mute: Bool = false) throws {
        self.label = label
        description.name = "voice-notes rec-tap"
        description.isPrivate = true          // 自分のプロセスにだけ見えるタップ
        // 録音では、録りながらスピーカーやイヤホンにもそのまま鳴らす（.unmuted）
        description.muteBehavior = mute ? .muted : .unmuted
        var tid = AudioObjectID(kAudioObjectUnknown)
        let st = AudioHardwareCreateProcessTap(description, &tid)
        guard st == noErr, tid != kAudioObjectUnknown else {
            throw NSError(domain: "rec-tap", code: Int(st),
                          userInfo: [NSLocalizedDescriptionKey: "プロセスタップを作れません（\(status(st))）"])
        }
        tapID = tid
        guard let uid = readString(tid, kAudioTapPropertyUID),
              let fmt = readValue(tid, kAudioTapPropertyFormat, AudioStreamBasicDescription())
        else {
            AudioHardwareDestroyProcessTap(tid)
            throw NSError(domain: "rec-tap", code: 0,
                          userInfo: [NSLocalizedDescriptionKey: "タップの UID か形式を読めません"])
        }
        format = fmt

        // タップだけを持つ集約デバイス。実デバイスを入れないので、出力デバイスが途中で
        // 替わっても（イヤホンをつないだ等）組み直さなくてよい。
        // TapAutoStart は使わない。使うと「最初に音が届くまで」録音が始まらず、
        // mic の録音と頭がずれる（mic と sys はファイルの先頭をそろえて統合する）。
        let agg: [String: Any] = [
            kAudioAggregateDeviceNameKey: "voice-notes rec-tap",
            kAudioAggregateDeviceUIDKey: "voice-notes-rec-tap-" + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: 1,
            kAudioAggregateDeviceIsStackedKey: 0,
            kAudioAggregateDeviceTapAutoStartKey: 0,
            kAudioAggregateDeviceSubDeviceListKey: [] as [Any],
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: uid, kAudioSubTapDriftCompensationKey: 1],
            ],
        ]
        var aid = AudioObjectID(kAudioObjectUnknown)
        let st2 = AudioHardwareCreateAggregateDevice(agg as CFDictionary, &aid)
        guard st2 == noErr, aid != kAudioObjectUnknown else {
            AudioHardwareDestroyProcessTap(tid)
            throw NSError(domain: "rec-tap", code: Int(st2),
                          userInfo: [NSLocalizedDescriptionKey: "集約デバイスを作れません（\(status(st2))）"])
        }
        aggID = aid
    }

    var sampleRate: Double {
        readValue(aggID, kAudioDevicePropertyNominalSampleRate, Float64(0)) ?? format.mSampleRate
    }

    // IOProc は Core Audio の IO スレッドで呼ばれる。ここでは軽い処理だけをする。
    func start(_ handler: @escaping (UnsafePointer<AudioBufferList>, UnsafePointer<AudioTimeStamp>) -> Void) throws {
        var pid: AudioDeviceIOProcID?
        var st = AudioDeviceCreateIOProcIDWithBlock(&pid, aggID, nil) { _, inData, inTime, _, _ in
            handler(inData, inTime)
        }
        guard st == noErr, let pid else {
            throw NSError(domain: "rec-tap", code: Int(st),
                          userInfo: [NSLocalizedDescriptionKey: "IOProc を作れません（\(status(st))）"])
        }
        procID = pid
        st = AudioDeviceStart(aggID, pid)
        guard st == noErr else {
            throw NSError(domain: "rec-tap", code: Int(st),
                          userInfo: [NSLocalizedDescriptionKey: "録音を始められません（\(status(st))）"])
        }
    }

    func destroy() {
        if aggID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(aggID, procID)
                AudioDeviceDestroyIOProcID(aggID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggID)
            aggID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }
}

// 入力バッファを mono の float に畳む（全チャンネルの平均）。
// AudioBuffer ごとにチャンネル数を持っているので、インターリーブでも非インターリーブでも読める。
func mixToMono(_ abl: UnsafePointer<AudioBufferList>) -> [Float] {
    let bufs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: abl))
    var mono: [Float] = []
    var chTotal = 0
    for b in bufs {
        let ch = Int(b.mNumberChannels)
        guard ch > 0, let p = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
        let n = Int(b.mDataByteSize) / (4 * ch)
        if mono.isEmpty { mono = [Float](repeating: 0, count: n) }
        for i in 0..<min(n, mono.count) {
            var s: Float = 0
            for c in 0..<ch { s += p[i * ch + c] }
            mono[i] += s
        }
        chTotal += ch
    }
    if chTotal > 1 {
        let k = 1 / Float(chTotal)
        for i in 0..<mono.count { mono[i] *= k }
    }
    return mono
}

func checkFloat32(_ f: AudioStreamBasicDescription) {
    // タップの形式は float32 のはず。違っていたら壊れた WAV を書くより落ちる。
    let ok = f.mFormatID == kAudioFormatLinearPCM
        && f.mFormatFlags & kAudioFormatFlagIsFloat != 0 && f.mBitsPerChannel == 32
    guard ok else {
        die("想定外の音声形式です: \(f.mSampleRate)Hz \(f.mBitsPerChannel)bit flags=\(f.mFormatFlags)", 3)
    }
}

// --- --probe ---
//   無音（何も鳴っていない）と「権限が無くて無音が届く」を見分けるため、自分で -80dBFS の
//   ごく小さな音を鳴らし、自分のプロセスだけのタップで録れるかを見る。タップは mute にするので、
//   この音はスピーカーにも、録音中の BlackHole にも流れない（タップを作るまでは無音を流しておく。
//   音を出し始めないと、自分のプロセスオブジェクトができないため）。
//   権限が無いと、タップは止まらずに無音（すべて 0）を返す。
//   音が届いたらすぐ 0 で終わる（録音開始を待たせない）。PROBE_SEC 待っても無音なら 2 で終わる。

func probe() -> Never {
    let engine = AVAudioEngine()
    let outFmt = engine.outputNode.inputFormat(forBus: 0)
    let sr = outFmt.sampleRate > 0 ? outFmt.sampleRate : 48000
    var phase = 0.0
    let toneOn = NSLock(); var on = false       // タップを作ってから音を出す
    let tone = AVAudioSourceNode { _, _, frames, abl -> OSStatus in
        let bufs = UnsafeMutableAudioBufferListPointer(abl)
        toneOn.lock(); let amp = on ? 0.0001 : 0; toneOn.unlock()   // -80dBFS
        for i in 0..<Int(frames) {
            let v = Float(sin(phase) * amp)
            phase += 2 * .pi * 440 / sr
            for b in bufs {
                let p = b.mData!.assumingMemoryBound(to: Float.self)
                let ch = Int(b.mNumberChannels)
                for c in 0..<ch { p[i * ch + c] = v }
            }
        }
        return noErr
    }
    engine.attach(tone)
    engine.connect(tone, to: engine.mainMixerNode,
                   format: AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1))
    do { try engine.start() } catch {
        die("確認用の音を鳴らせません: \(error.localizedDescription)", 3)
    }
    // 音を出し始めてから、自分のプロセスオブジェクトができるまで少し待つ。
    var me = AudioObjectID(kAudioObjectUnknown)
    for _ in 0..<20 {
        me = processObject(pid: getpid())
        if me != kAudioObjectUnknown { break }
        usleep(50_000)
    }
    guard me != kAudioObjectUnknown else { die("自分のプロセスを Core Audio で見つけられません", 3) }

    let tap: Tap
    do {
        tap = try Tap(description: CATapDescription(stereoMixdownOfProcesses: [me]), label: "probe", mute: true)
    } catch { die(error.localizedDescription, 3) }
    checkFloat32(tap.format)

    let lock = NSLock()
    var buffers = 0, nonzero = 0
    do {
        try tap.start { abl, _ in
            let mono = mixToMono(abl)
            let nz = mono.contains { $0 != 0 }
            lock.lock(); buffers += 1; if nz { nonzero += 1 }; lock.unlock()
        }
    } catch {
        tap.destroy()
        die(error.localizedDescription, 3)
    }
    toneOn.lock(); on = true; toneOn.unlock()
    let deadline = Date().addingTimeInterval(PROBE_SEC)
    while Date() < deadline {
        Thread.sleep(forTimeInterval: 0.05)
        lock.lock(); let found = nonzero >= 3; lock.unlock()
        if found { break }
    }
    tap.destroy()
    engine.stop()
    lock.lock(); let (b, nz) = (buffers, nonzero); lock.unlock()
    if b == 0 { die("タップから音声が届きません", 3) }
    if nz == 0 {
        log("権限なし: システムオーディオの録音が許可されていません"
            + "（システム設定 > プライバシーとセキュリティ > 画面収録とシステムオーディオ録音）")
        exit(2)
    }
    log("確認できました: システムの音を録れます（\(b) バッファ中 \(nz) に音）")
    exit(0)
}

// --- 録音 ---

final class WavWriter {
    private let fh: FileHandle
    private(set) var frames = 0

    init(path: String) {
        guard FileManager.default.createFile(atPath: path, contents: nil),
              let fh = FileHandle(forWritingAtPath: path)
        else { die("出力ファイルを作れません: \(path)") }
        self.fh = fh
        // 長さは終了時に書き直す。それまでは「不明」(0xFFFFFFFF) にしておく。
        // 途中で kill されても、ffmpeg はこの印を見てファイル末尾まで読んでくれる。
        fh.write(header(dataBytes: UInt32.max))
    }

    private func header(dataBytes: UInt32) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8))
        u32(dataBytes == UInt32.max ? UInt32.max : dataBytes + 36)
        d.append(contentsOf: Array("WAVEfmt ".utf8))
        u32(16); u16(1); u16(1)                    // PCM, mono
        u32(UInt32(RATE)); u32(UInt32(RATE) * 2)   // サンプルレート, バイトレート
        u16(2); u16(16)                            // ブロック長, 16bit
        d.append(contentsOf: Array("data".utf8))
        u32(dataBytes)
        return d
    }

    func write(_ p: UnsafePointer<Float>, _ n: Int) {
        var s = [Int16](repeating: 0, count: n)
        for i in 0..<n { s[i] = Int16(max(-32768, min(32767, (p[i] * 32767).rounded()))) }
        s.withUnsafeBufferPointer { fh.write(Data(buffer: $0)) }
        frames += n
    }

    func close() {
        // 4GB（16kHz mono なら約 37 時間）を超えたら長さは「不明」のまま残す。
        let bytes = frames * 2
        if bytes < Int(UInt32.max) - 36 {
            fh.seek(toFileOffset: 0)
            fh.write(header(dataBytes: UInt32(bytes)))
        }
        try? fh.close()
    }
}

// タップの音（mono の float、タップのサンプルレート）を 16kHz に変換して書く。書き込み用のキューで使う。
final class Recorder {
    let wav: WavWriter
    private var srcRate: Double
    private var conv: AVAudioConverter
    private let dstFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: RATE, channels: 1, interleaved: false)!
    private var nextTime: Double?    // 次のバッファが来るはずの時刻（タップ側のサンプル番号）
    private(set) var gapCount = 0
    private(set) var gapSec = 0.0

    init(wav: WavWriter, rate: Double) {
        self.wav = wav
        srcRate = rate
        conv = Recorder.makeConverter(rate, dstFmt)
    }

    static func makeConverter(_ rate: Double, _ dst: AVAudioFormat) -> AVAudioConverter {
        let src = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
        guard let c = AVAudioConverter(from: src, to: dst) else { die("変換器を作れません: \(rate)Hz → 16kHz", 3) }
        return c
    }

    // 出力デバイスが替わってタップのサンプルレートが変わったとき。
    func setRate(_ rate: Double) {
        guard rate > 0, rate != srcRate else { return }
        flush()
        log("⚠ サンプルレートが変わりました: \(Int(srcRate))Hz → \(Int(rate))Hz")
        srcRate = rate
        conv = Recorder.makeConverter(rate, dstFmt)
        nextTime = nil
    }

    func push(_ mono: [Float], sampleTime: Double) {
        guard !mono.isEmpty else { return }
        // 欠落の検出。前のバッファの終わりと、このバッファの時刻（サンプル番号）が離れていたら、
        // その分を無音で埋める。サンプル番号はデバイスの時計で数えるので、ホストの時計とのずれは溜まらない。
        if let t = nextTime {
            let gap = sampleTime - t
            if gap > GAP_MIN * srcRate {
                let pad = min(gap, GAP_MAX * srcRate)   // 上限で切った分は持ち越さない
                feedSilence(Int(pad.rounded()))
                gapCount += 1
                gapSec += pad / srcRate
            }
        }
        nextTime = sampleTime + Double(mono.count)
        feed(mono)
    }

    private func feedSilence(_ n: Int) {
        var left = n
        let chunk = Int(srcRate / 10)
        while left > 0 {
            let k = min(left, chunk)
            feed([Float](repeating: 0, count: k))
            left -= k
        }
    }

    private func feed(_ mono: [Float]) {
        let inBuf = AVAudioPCMBuffer(pcmFormat: conv.inputFormat, frameCapacity: AVAudioFrameCount(mono.count))!
        inBuf.frameLength = AVAudioFrameCount(mono.count)
        mono.withUnsafeBufferPointer { inBuf.floatChannelData![0].update(from: $0.baseAddress!, count: mono.count) }
        var given = false
        run { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true
            status.pointee = .haveData
            return inBuf
        }
    }

    // 変換器の中に残っている分を出し切る（終了時とレート変更時）。
    func flush() {
        run { _, status in status.pointee = .endOfStream; return nil }
        conv.reset()
    }

    private func run(_ input: @escaping AVAudioConverterInputBlock) {
        let cap = AVAudioFrameCount(4096)
        while true {
            let out = AVAudioPCMBuffer(pcmFormat: dstFmt, frameCapacity: cap)!
            var err: NSError?
            let st = conv.convert(to: out, error: &err, withInputFrom: input)
            if out.frameLength > 0 { wav.write(out.floatChannelData![0], Int(out.frameLength)) }
            if st == .error {
                log("⚠ 変換に失敗しました: \(err?.localizedDescription ?? "原因不明")")
                return
            }
            if st != .haveData { return }
        }
    }
}

func tapDescription() -> (CATapDescription, String) {
    let apps = (ProcessInfo.processInfo.environment["REC_TAP_APPS"] ?? "")
        .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).map(String.init)
    if apps.isEmpty {
        // 全部の音。自分（音は出さないが念のため）を除く。
        let me = processObject(pid: getpid())
        let ex = me == kAudioObjectUnknown ? [] : [me]
        return (CATapDescription(stereoGlobalTapButExcludeProcesses: ex), "システムの音（全部）")
    }
    // 指定のアプリだけ。いま音を扱っているプロセスのうち、bundle id が一致するか
    // 「指定.」で始まるもの（Teams の音は helper プロセスから出る）を含める。
    // bundleIDs も指定し、processRestoreEnabled で、録音中に起動・再起動したアプリも拾わせる。
    var ids: [AudioObjectID] = []
    var bids = Set(apps)
    for p in readIDs(SYSTEM, kAudioHardwarePropertyProcessObjectList) {
        guard let bid = readString(p, kAudioProcessPropertyBundleID) else { continue }
        if apps.contains(where: { bid == $0 || bid.hasPrefix($0 + ".") }) {
            ids.append(p)
            bids.insert(bid)
        }
    }
    let d = CATapDescription(stereoMixdownOfProcesses: ids)
    d.bundleIDs = Array(bids).sorted()
    d.isProcessRestoreEnabled = true
    return (d, "アプリの音（\(d.bundleIDs.joined(separator: " "))）")
}

// --- ScreenCaptureKit の音声キャプチャ（REC_TAP_ENGINE=sck）---

func bundleIDsFromEnv() -> [String] {
    (ProcessInfo.processInfo.environment["REC_TAP_APPS"] ?? "")
        .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).map(String.init)
}

// CMSampleBuffer（float32）を mono の float に畳む（全チャンネルの平均）。
func monoFrom(_ sb: CMSampleBuffer) -> [Float]? {
    guard let asbd = sb.formatDescription?.audioStreamBasicDescription else { return nil }
    let ok = asbd.mFormatID == kAudioFormatLinearPCM
        && asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0 && asbd.mBitsPerChannel == 32
    guard ok else {
        die("想定外の音声形式です: \(asbd.mSampleRate)Hz \(asbd.mBitsPerChannel)bit flags=\(asbd.mFormatFlags)", 3)
    }
    var mono: [Float]?
    try? sb.withAudioBufferList { abl, _ in mono = mixToMono(abl.unsafePointer) }
    return mono
}

final class SCKCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?
    private let videoQueue = DispatchQueue(label: "rec-tap.video")
    private let audioQueue: DispatchQueue
    private let onAudio: (CMSampleBuffer) -> Void
    private let onStop: (Error) -> Void
    static let SRC_RATE = 48000

    init(queue: DispatchQueue, onAudio: @escaping (CMSampleBuffer) -> Void, onStop: @escaping (Error) -> Void) {
        audioQueue = queue
        self.onAudio = onAudio
        self.onStop = onStop
    }

    // 録り始める。録る対象の説明を返す。権限が無いときは SCStreamError.userDeclined などが投げられる。
    func start() throws -> String {
        let sem = DispatchSemaphore(value: 0)
        var content: SCShareableContent?
        var err: Error?
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { c, e in
            content = c; err = e; sem.signal()
        }
        if sem.wait(timeout: .now() + 10) == .timedOut { throw sckError("画面の情報を取れません（時間切れ）") }
        if let err { throw err }
        guard let content, let display = content.displays.first else { throw sckError("ディスプレイが見つかりません") }

        let apps = bundleIDsFromEnv()
        let filter: SCContentFilter
        let label: String
        if apps.isEmpty {
            filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
            label = "システムの音（全部、ScreenCaptureKit）"
        } else {
            let hit = content.applications.filter { a in
                apps.contains { a.bundleIdentifier == $0 || a.bundleIdentifier.hasPrefix($0 + ".") }
            }
            guard !hit.isEmpty else { throw sckError("指定のアプリが起動していません: \(apps.joined(separator: " "))") }
            filter = SCContentFilter(display: display, including: hit, exceptingWindows: [])
            label = "アプリの音（\(hit.map { $0.bundleIdentifier }.joined(separator: " "))、ScreenCaptureKit）"
        }

        let cfg = SCStreamConfiguration()
        cfg.capturesAudio = true
        cfg.excludesCurrentProcessAudio = true
        cfg.sampleRate = SCKCapture.SRC_RATE
        cfg.channelCount = 2                  // mono への畳み込みは自前でやる（rec-audio と同じ）
        cfg.width = 2; cfg.height = 2         // 映像は使わない。最小にして捨てる
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        let s = SCStream(filter: filter, configuration: cfg, delegate: self)
        try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoQueue)
        var startErr: Error?
        s.startCapture { e in startErr = e; sem.signal() }
        if sem.wait(timeout: .now() + 10) == .timedOut { throw sckError("録音を始められません（時間切れ）") }
        if let startErr { throw startErr }
        stream = s
        return label
    }

    func stop() {
        guard let s = stream else { return }
        stream = nil
        let sem = DispatchSemaphore(value: 0)
        s.stopCapture { _ in sem.signal() }
        _ = sem.wait(timeout: .now() + 3)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sb.isValid, sb.numSamples > 0 else { return }
        onAudio(sb)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) { onStop(error) }

    private func sckError(_ msg: String) -> NSError {
        NSError(domain: "rec-tap", code: 0, userInfo: [NSLocalizedDescriptionKey: msg])
    }
}

func isDeclined(_ e: Error) -> Bool {
    let ns = e as NSError
    return ns.domain == SCStreamErrorDomain && ns.code == SCStreamError.userDeclined.rawValue
}

// 画面収録の権限を確かめ、0.5 秒だけ録ってみる。
func sckProbe() -> Never {
    if !CGPreflightScreenCaptureAccess() {
        _ = CGRequestScreenCaptureAccess()   // 初回はここで許可のダイアログが出る
        log("権限なし: 画面収録が許可されていません"
            + "（システム設定 > プライバシーとセキュリティ > 画面収録とシステムオーディオ録音）")
        exit(2)
    }
    let q = DispatchQueue(label: "rec-tap.probe")
    let cap = SCKCapture(queue: q, onAudio: { _ in }, onStop: { _ in })
    do { _ = try cap.start() } catch {
        if isDeclined(error) { log("権限なし: 画面収録が許可されていません"); exit(2) }
        die("ScreenCaptureKit で録れません: \(error.localizedDescription)", 3)
    }
    Thread.sleep(forTimeInterval: 0.5)
    cap.stop()
    log("確認できました: ScreenCaptureKit でシステムの音を録れます")
    exit(0)
}

// --- ここから本体 ---

let args = CommandLine.arguments
let engine = ProcessInfo.processInfo.environment["REC_TAP_ENGINE"].flatMap { $0.isEmpty ? nil : $0 } ?? "tap"
guard engine == "tap" || engine == "sck" else {
    log("エラー: REC_TAP_ENGINE は tap か sck です（指定: \(engine)）")
    exit(64)
}
if args.count == 2 && args[1] == "--list" { listAll(); exit(0) }
if args.count == 2 && args[1] == "--probe" { if engine == "sck" { sckProbe() } else { probe() } }
guard args.count == 2, !args[1].hasPrefix("-") else {
    log("使い方: rec-tap <出力.wav>\n        rec-tap --probe\n        rec-tap --list")
    exit(64)
}
let outPath = args[1]
let writeQueue = DispatchQueue(label: "rec-tap.write")
var firstBuffer = true

if engine == "sck" { runSCK() }

func runSCK() -> Never {
    let recorder = Recorder(wav: WavWriter(path: outPath), rate: Double(SCKCapture.SRC_RATE))
    var cap: SCKCapture!
    func finish(_ code: Int32) -> Never {
        cap.stop()
        writeQueue.sync {
            recorder.flush()
            recorder.wav.close()
            let sec = Double(recorder.wav.frames) / RATE
            log(String(format: "録音終了: %.1f秒 / 無音で埋めた欠落: %d回 %dms",
                       sec, recorder.gapCount, Int(recorder.gapSec * 1000)))
        }
        exit(code)
    }
    // 音声のコールバックは書き込み用のキューで呼ばれる。
    cap = SCKCapture(queue: writeQueue, onAudio: { sb in
        guard let mono = monoFrom(sb) else { return }
        let ch = sb.formatDescription?.audioStreamBasicDescription?.mChannelsPerFrame ?? 0
        if firstBuffer {
            firstBuffer = false
            log("録音中: \(ch)ch \(SCKCapture.SRC_RATE)Hz → 16kHz mono")
        }
        // 時刻はホストの時計（秒）。サンプル番号に直して、タップと同じ欠落の判定に通す。
        recorder.push(mono, sampleTime: sb.presentationTimeStamp.seconds * Double(SCKCapture.SRC_RATE))
    }, onStop: { err in
        DispatchQueue.main.async {
            log("エラー: 録音が中断されました: \(err.localizedDescription)")
            finish(1)
        }
    })
    let label: String
    do { label = try cap.start() } catch {
        if isDeclined(error) { die("画面収録が許可されていません", 2) }
        die("ScreenCaptureKit で録れません: \(error.localizedDescription)", 3)
    }
    var sources: [DispatchSourceSignal] = []
    for sig in [SIGINT, SIGTERM, SIGHUP] {
        signal(sig, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
        src.setEventHandler { finish(0) }
        src.resume()
        sources.append(src)
    }
    log("録音開始: \(label) → \(outPath)")
    withExtendedLifetime(sources) { dispatchMain() }
}

let (desc, label) = tapDescription()
let tap: Tap
do { tap = try Tap(description: desc, label: label) } catch { die(error.localizedDescription, 3) }
checkFloat32(tap.format)

let recorder = Recorder(wav: WavWriter(path: outPath), rate: tap.sampleRate)

func finish(_ code: Int32) -> Never {
    tap.destroy()
    writeQueue.sync {
        recorder.flush()
        recorder.wav.close()
        let sec = Double(recorder.wav.frames) / RATE
        let gapMs = Int(recorder.gapSec * 1000)
        log(String(format: "録音終了: %.1f秒 / 無音で埋めた欠落: %d回 %dms", sec, recorder.gapCount, gapMs))
    }
    exit(code)
}

// 出力デバイスが替わるとタップのサンプルレートが変わることがある。変換器を作り直す。
var rateAddr = addr(kAudioDevicePropertyNominalSampleRate)
AudioObjectAddPropertyListenerBlock(tap.aggID, &rateAddr, writeQueue) { _, _ in
    recorder.setRate(tap.sampleRate)
}

do {
    try tap.start { abl, time in
        // IO スレッドでは mono に畳むだけにして、変換と書き込みは書き込み用のキューで行う。
        let mono = mixToMono(abl)
        let t = time.pointee.mSampleTime
        writeQueue.async {
            if firstBuffer {
                firstBuffer = false
                log("録音中: \(tap.format.mChannelsPerFrame)ch \(Int(tap.sampleRate))Hz → 16kHz mono")
            }
            recorder.push(mono, sampleTime: t)
        }
    }
} catch {
    tap.destroy()
    die(error.localizedDescription, 3)
}

// バックグラウンドで起動されると SIGINT が無視の設定で渡されるので、
// シグナルハンドラではなく DispatchSource で受ける（こちらは無視の設定でも届く）。
var signalSources: [DispatchSourceSignal] = []
for sig in [SIGINT, SIGTERM, SIGHUP] {
    signal(sig, SIG_IGN)
    let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    src.setEventHandler { finish(0) }
    src.resume()
    signalSources.append(src)
}

log("録音開始: \(label) → \(outPath)")
dispatchMain()
