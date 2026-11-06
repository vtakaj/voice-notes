// 入力デバイス 1 つを WAV（16kHz mono 16bit）に録る。
//
//   使い方: rec-audio <デバイス名> <出力.wav>
//           rec-audio --list            入力デバイスの名前を並べる
//   停止:   SIGINT / SIGTERM（WAV のヘッダを書き直してから終わる）
//   ビルド: bin/rec-start.sh が、無いか古いときに swiftc で bin/rec-audio を作る
//
// ffmpeg の avfoundation 入力の代わり。ffmpeg は届いた音声バッファを 1 つしか持てず、
// 読み出し側が 10ms 強の間隔でポーリングするので、10.67ms ごとに届くバッファの
// 約 1 割を黙って捨てる。実測で録音の 10〜12% が欠落し、mic と sys のずれも
// 1 本の録音の中で数秒揺れた（docs/architecture.md の「録音」を参照）。
// ここでは届いたバッファをコールバックで全部書く。
//
// それでも抜けたとき（システムが詰まった等）は、バッファの時刻から欠落を見つけて
// 同じ長さの無音で埋める。mic と sys を時刻順に統合するので、音が抜けるより
// 「時刻がずれる」ほうが害が大きいため。埋めた回数と長さは終了時に標準エラーへ出す。

import AVFoundation
import Foundation

let RATE = 16000.0
// これ以上ずれたら欠落とみなして無音で埋める（秒）。バッファ 1 個は約 10ms。
// デバイスとホストの時計のずれ（数十 ppm）もここに溜まるので、小さくしすぎない。
let GAP_MIN = 0.03
// 1 回に埋める上限（秒）。録音中にスリープした場合などに、何十分もの無音を書かないため。
let GAP_MAX = 5.0

func log(_ msg: String) {
    FileHandle.standardError.write((msg + "\n").data(using: .utf8)!)
}

func die(_ msg: String, _ code: Int32 = 1) -> Never {
    log("エラー: " + msg)
    exit(code)
}

func inputDevices() -> [AVCaptureDevice] {
    // BlackHole のような仮想デバイスは external 側に出る。
    let types: [AVCaptureDevice.DeviceType]
    if #available(macOS 14.0, *) {
        types = [.microphone, .external]
    } else {
        types = [.builtInMicrophone, .externalUnknown]
    }
    return AVCaptureDevice.DiscoverySession(
        deviceTypes: types, mediaType: .audio, position: .unspecified
    ).devices
}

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

    func write(_ samples: [Int16]) {
        samples.withUnsafeBufferPointer { fh.write(Data(buffer: $0)) }
        frames += samples.count
    }

    func writeSilence(_ n: Int) {
        fh.write(Data(count: n * 2))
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

final class Recorder: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    let wav: WavWriter
    private var t0: Double?          // 最初のバッファの時刻（秒）
    private(set) var gapCount = 0
    private(set) var gapFrames = 0

    init(wav: WavWriter) { self.wav = wav }

    func captureOutput(_ output: AVCaptureOutput, didOutput sb: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let asbd = sb.formatDescription?.audioStreamBasicDescription else { return }
        let n = sb.numSamples
        guard n > 0 else { return }

        if t0 == nil {
            // 頼んだ形式（16kHz の float32）で届いているかは最初の 1 回だけ確かめる。
            // 違っていたら黙って壊れた WAV を書くより、落ちて ffmpeg に代わってもらう。
            let isFloat32 = asbd.mFormatID == kAudioFormatLinearPCM
                && asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
                && asbd.mBitsPerChannel == 32
            guard isFloat32, asbd.mSampleRate == RATE else {
                die("想定外の音声形式です: \(asbd.mSampleRate)Hz \(asbd.mBitsPerChannel)bit flags=\(asbd.mFormatFlags)", 3)
            }
            t0 = sb.presentationTimeStamp.seconds
            log("録音中: \(asbd.mChannelsPerFrame)ch → 16kHz mono")
        }

        // 欠落の検出。バッファの時刻から「いま何フレーム目のはずか」を出し、
        // 書いた数がそれに届いていなければ、その分を無音で埋める。
        let expected = Int(((sb.presentationTimeStamp.seconds - t0!) * RATE).rounded())
        let gap = expected - wav.frames
        if gap > Int(GAP_MIN * RATE) {
            let pad = min(gap, Int(GAP_MAX * RATE))
            wav.writeSilence(pad)
            gapCount += 1
            gapFrames += pad
            // 上限で切った分は時刻の基準をずらし、以後の判定に持ち越さない。
            t0! += Double(gap - pad) / RATE
        }

        // 全チャンネルの平均を取って mono にする。
        let ch = Int(asbd.mChannelsPerFrame)
        let interleaved = asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        var mono = [Float](repeating: 0, count: n)
        do {
            try sb.withAudioBufferList { abl, _ in
                if interleaved {
                    guard let p = abl[0].mData?.assumingMemoryBound(to: Float.self) else { return }
                    for i in 0..<n {
                        var s: Float = 0
                        for c in 0..<ch { s += p[i * ch + c] }
                        mono[i] = s
                    }
                } else {
                    for b in abl {
                        guard let p = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
                        for i in 0..<n { mono[i] += p[i] }
                    }
                }
            }
        } catch {
            // 読めなかったバッファは無音として書く（長さを保つため）。
            log("⚠ バッファを読めませんでした: \(error.localizedDescription)")
        }
        let scale = 32767.0 / Float(max(ch, 1))
        wav.write(mono.map { Int16(max(-32768, min(32767, ($0 * scale).rounded()))) })
    }
}

// --- ここから本体 ---

let args = CommandLine.arguments
if args.count == 2 && args[1] == "--list" {
    for d in inputDevices() { print(d.localizedName) }
    exit(0)
}
guard args.count == 3 else {
    log("使い方: rec-audio <デバイス名> <出力.wav>\n        rec-audio --list")
    exit(64)
}
let deviceName = args[1], outPath = args[2]

// マイク権限。Terminal から起動されていれば、責任プロセスである Terminal の許可が使われる。
switch AVCaptureDevice.authorizationStatus(for: .audio) {
case .authorized:
    break
case .notDetermined:
    let sem = DispatchSemaphore(value: 0)
    var granted = false
    AVCaptureDevice.requestAccess(for: .audio) { granted = $0; sem.signal() }
    sem.wait()
    if !granted { die("マイクの使用が許可されませんでした", 2) }
default:
    die("マイクの使用が許可されていません（システム設定 > プライバシーとセキュリティ > マイク）", 2)
}

// 名前は完全一致を優先し、無ければ部分一致（複数出力装置などで前後に空白が入る個体があるため）。
let devices = inputDevices()
guard let device = devices.first(where: { $0.localizedName == deviceName })
        ?? devices.first(where: { $0.localizedName.contains(deviceName) })
else {
    die("入力デバイスが見つかりません: \(deviceName)\n現在の入力: "
        + devices.map { $0.localizedName }.joined(separator: " / "))
}

let session = AVCaptureSession()
let input: AVCaptureDeviceInput
do { input = try AVCaptureDeviceInput(device: device) } catch {
    die("デバイスを開けません: \(error.localizedDescription)")
}
guard session.canAddInput(input) else { die("デバイスを録音に使えません: \(device.localizedName)") }
session.addInput(input)

// 16kHz への変換は AVFoundation に任せる。チャンネル数は指定せず（デバイスのまま）、
// mono への畳み込みは自前でやる。任せると先頭チャンネルだけを取ることがあるため。
let output = AVCaptureAudioDataOutput()
output.audioSettings = [
    AVFormatIDKey: kAudioFormatLinearPCM,
    AVSampleRateKey: RATE,
    AVLinearPCMBitDepthKey: 32,
    AVLinearPCMIsFloatKey: true,
    AVLinearPCMIsBigEndianKey: false,
    AVLinearPCMIsNonInterleaved: false,
]
guard session.canAddOutput(output) else { die("録音の出力を用意できません") }
session.addOutput(output)

let recorder = Recorder(wav: WavWriter(path: outPath))
let writeQueue = DispatchQueue(label: "rec-audio.write")
output.setSampleBufferDelegate(recorder, queue: writeQueue)

func finish(_ code: Int32) -> Never {
    session.stopRunning()
    writeQueue.sync {
        recorder.wav.close()
        let sec = Double(recorder.wav.frames) / RATE
        let gapMs = Int(Double(recorder.gapFrames) / RATE * 1000)
        log(String(format: "録音終了: %.1f秒 / 無音で埋めた欠落: %d回 %dms", sec, recorder.gapCount, gapMs))
    }
    exit(code)
}

// デバイスが抜かれた等。書けた分までを WAV として閉じる。
NotificationCenter.default.addObserver(
    forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main
) { note in
    let err = note.userInfo?[AVCaptureSessionErrorKey] as? NSError
    log("エラー: 録音が中断されました: \(err?.localizedDescription ?? "原因不明")")
    finish(1)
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

session.startRunning()
log("録音開始: \(device.localizedName) → \(outPath)")
dispatchMain()
