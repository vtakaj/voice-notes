// Mac が鳴らす音（相手の声）を WAV（16kHz mono 16bit）に録る。BlackHole も複数出力装置も使わない。

import AVFoundation
import CoreAudio
import CoreMedia
import Foundation
import ScreenCaptureKit

let RATE = 16000.0
let GAP_MIN = 0.03
let GAP_MAX = 5.0
let PROBE_SEC = 2.0

func log(_ msg: String) {
    FileHandle.standardError.write((msg + "\n").data(using: .utf8)!)
}

func die(_ msg: String, _ code: Int32 = 1) -> Never {
    log("エラー: " + msg)
    exit(code)
}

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

func processObject(pid: pid_t) -> AudioObjectID {
    var a = addr(kAudioHardwarePropertyTranslatePIDToProcessObject)
    var p = pid
    var obj = AudioObjectID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioObjectID>.size)
    AudioObjectGetPropertyData(SYSTEM, &a, UInt32(MemoryLayout<pid_t>.size), &p, &size, &obj)
    return obj
}

func status(_ st: OSStatus) -> String {
    let b = withUnsafeBytes(of: UInt32(bitPattern: st).bigEndian) { Array($0) }
    if b.allSatisfy({ $0 >= 0x20 && $0 < 0x7f }) {
        return "\(st) '\(String(decoding: b, as: UTF8.self))'"
    }
    return "\(st)"
}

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

final class Tap {
    private(set) var tapID = AudioObjectID(kAudioObjectUnknown)
    private(set) var aggID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    let format: AudioStreamBasicDescription
    let label: String

    init(description: CATapDescription, label: String, mute: Bool = false) throws {
        self.label = label
        description.name = "voice-notes rec-tap"
        description.isPrivate = true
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
    let ok = f.mFormatID == kAudioFormatLinearPCM
        && f.mFormatFlags & kAudioFormatFlagIsFloat != 0 && f.mBitsPerChannel == 32
    guard ok else {
        die("想定外の音声形式です: \(f.mSampleRate)Hz \(f.mBitsPerChannel)bit flags=\(f.mFormatFlags)", 3)
    }
}

func probe() -> Never {
    let engine = AVAudioEngine()
    let outFmt = engine.outputNode.inputFormat(forBus: 0)
    let sr = outFmt.sampleRate > 0 ? outFmt.sampleRate : 48000
    var phase = 0.0
    let toneOn = NSLock(); var on = false
    let tone = AVAudioSourceNode { _, _, frames, abl -> OSStatus in
        let bufs = UnsafeMutableAudioBufferListPointer(abl)
        toneOn.lock(); let amp = on ? 0.0001 : 0; toneOn.unlock()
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

final class WavWriter {
    private let fh: FileHandle
    private(set) var frames = 0

    init(path: String) {
        guard FileManager.default.createFile(atPath: path, contents: nil),
              let fh = FileHandle(forWritingAtPath: path)
        else { die("出力ファイルを作れません: \(path)") }
        self.fh = fh
        fh.write(header(dataBytes: UInt32.max))
    }

    private func header(dataBytes: UInt32) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8))
        u32(dataBytes == UInt32.max ? UInt32.max : dataBytes + 36)
        d.append(contentsOf: Array("WAVEfmt ".utf8))
        u32(16); u16(1); u16(1)
        u32(UInt32(RATE)); u32(UInt32(RATE) * 2)
        u16(2); u16(16)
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
        let bytes = frames * 2
        if bytes < Int(UInt32.max) - 36 {
            fh.seek(toFileOffset: 0)
            fh.write(header(dataBytes: UInt32(bytes)))
        }
        try? fh.close()
    }
}

final class Recorder {
    let wav: WavWriter
    private var srcRate: Double
    private var conv: AVAudioConverter
    private let dstFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: RATE, channels: 1, interleaved: false)!
    private var nextTime: Double?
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
        if let t = nextTime {
            let gap = sampleTime - t
            if gap > GAP_MIN * srcRate {
                let pad = min(gap, GAP_MAX * srcRate)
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
        let me = processObject(pid: getpid())
        let ex = me == kAudioObjectUnknown ? [] : [me]
        return (CATapDescription(stereoGlobalTapButExcludeProcesses: ex), "システムの音（全部）")
    }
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

func bundleIDsFromEnv() -> [String] {
    (ProcessInfo.processInfo.environment["REC_TAP_APPS"] ?? "")
        .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).map(String.init)
}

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
        cfg.channelCount = 2
        cfg.width = 2; cfg.height = 2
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

func sckProbe() -> Never {
    if !CGPreflightScreenCaptureAccess() {
        _ = CGRequestScreenCaptureAccess()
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
    cap = SCKCapture(queue: writeQueue, onAudio: { sb in
        guard let mono = monoFrom(sb) else { return }
        let ch = sb.formatDescription?.audioStreamBasicDescription?.mChannelsPerFrame ?? 0
        if firstBuffer {
            firstBuffer = false
            log("録音中: \(ch)ch \(SCKCapture.SRC_RATE)Hz → 16kHz mono")
        }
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

var rateAddr = addr(kAudioDevicePropertyNominalSampleRate)
AudioObjectAddPropertyListenerBlock(tap.aggID, &rateAddr, writeQueue) { _, _ in
    recorder.setRate(tap.sampleRate)
}

do {
    try tap.start { abl, time in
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
