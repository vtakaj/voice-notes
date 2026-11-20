// macOS 26 以降の音声認識（Speech フレームワークの SpeechAnalyzer）で文字起こしし、
// whisper-cli の -oj と同じ形の JSON（.transcription[].offsets.from/to, .text）に書く。
// process-audio.sh が ASR_ENGINE=apple のときに whisper-cli の代わりに呼ぶ。
//
//   使い方: speech-ja <wav> <出力.json>
//   言語は環境変数 ASR_LANG（config.sh、既定 ja）。ja→ja-JP、en→en-US のように補い、
//   en-GB のような完全な形はそのまま使う。1 つの言語しか指定できない。
//
// すべて Mac の中で処理する（音声は外に出ない）。初回だけ日本語モデル（数百 MB）を
// macOS がダウンロードする。認識結果は文の切れ目（。！？）と 1 秒以上の間で区切り、
// whisper と同じくらいの粒度のセグメントにする。これは mic と sys を時刻順に統合する
// 後段が、長いセグメントだと話者の並び順を崩すため。
import AVFoundation
import Foundation
import Speech

func warn(_ s: String) { FileHandle.standardError.write((s + "\n").data(using: .utf8)!) }

struct Segment { var from: Double; var to: Double; var text: String }

@available(macOS 26, *)
@main
struct Main {
    static func main() async {
        do {
            try await run()
        } catch {
            warn("エラー: \(error)")
            exit(1)
        }
    }

    static func run() async throws {
        let args = CommandLine.arguments
        guard args.count >= 3 else {
            warn("使い方: speech-ja <wav> <出力.json>")
            exit(2)
        }
        let url = URL(fileURLWithPath: args[1])
        let outPath = args[2]
        // 言語: ASR_LANG（ja / en / en-GB …）。2 文字の言語コードだけなら地域を補う
        let lang = ProcessInfo.processInfo.environment["ASR_LANG"].flatMap { $0.isEmpty ? nil : $0 } ?? "ja"
        let regionDefaults = ["ja": "ja-JP", "en": "en-US", "zh": "zh-CN", "ko": "ko-KR", "de": "de-DE", "fr": "fr-FR", "es": "es-ES"]
        let localeId = lang.contains("-") ? lang : (regionDefaults[lang] ?? lang)
        let langPrefix = localeId.split(separator: "-").first.map(String.init) ?? localeId
        let locale = Locale(identifier: localeId)

        // サンドボックスなどで音声サービスに届かないと、対応一覧が空で返る
        let supported = await SpeechTranscriber.supportedLocales
        guard supported.contains(where: { $0.identifier(.bcp47).hasPrefix(langPrefix) }) else {
            throw NSError(domain: "speech-ja", code: 3, userInfo: [
                NSLocalizedDescriptionKey: supported.isEmpty
                    ? "音声認識サービスに届きません（対応ロケールが空）"
                    : "\(localeId) が未対応: \(supported.map { $0.identifier(.bcp47) })"])
        }

        let transcriber = SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: [],
            attributeOptions: [.audioTimeRange])

        // その言語のモデルが入っていなければ macOS にダウンロードさせる（言語ごとに初回だけ。数百 MB）
        let installed = await SpeechTranscriber.installedLocales
        if !installed.contains(where: { $0.identifier(.bcp47).hasPrefix(langPrefix) }) {
            warn("\(localeId) の音声認識モデルをダウンロード中…（初回だけ）")
        }
        if let req = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await req.downloadAndInstall()
        }

        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let file = try AVAudioFile(forReading: url)
        let duration = Double(file.length) / file.processingFormat.sampleRate

        // 結果は解析と並行して流れてくるので、先に受け口を立てる
        let collector = Task { () -> [Segment] in
            var segs: [Segment] = []
            for try await result in transcriber.results where result.isFinal {
                segs.append(contentsOf: split(result))
            }
            return segs
        }

        let t0 = Date()
        if let last = try await analyzer.analyzeSequence(from: file) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        let segs = try await collector.value
        let elapsed = Date().timeIntervalSince(t0)

        let rows: [[String: Any]] = segs.map {
            ["offsets": ["from": Int($0.from * 1000), "to": Int($0.to * 1000)], "text": $0.text]
        }
        let json = try JSONSerialization.data(
            withJSONObject: ["transcription": rows],
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try json.write(to: URL(fileURLWithPath: outPath))
        warn(String(format: "speech-ja: 音声 %.0f 秒 / 処理 %.1f 秒 / セグメント %d", duration, elapsed, segs.count))
    }

    // 1 つの認識結果（10〜15 秒ぶんになることが多い）を、文の切れ目と間で分ける。
    // 語ごとの時刻（audioTimeRange）が取れないときは結果全体を 1 セグメントにする。
    static func split(_ result: SpeechTranscriber.Result) -> [Segment] {
        let text = result.text
        var segs: [Segment] = []
        var cur: Segment? = nil
        var lastEnd: Double? = nil

        func close() {
            if let c = cur {
                let t = c.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { segs.append(Segment(from: c.from, to: c.to, text: t)) }
            }
            cur = nil
        }

        for run in text.runs {
            let piece = String(text[run.range].characters)
            guard let range = run.audioTimeRange else {
                // 時刻のない断片は直前の文に足す
                cur?.text += piece
                continue
            }
            let s = range.start.seconds, e = range.end.seconds
            if let le = lastEnd, s - le >= 1.0 { close() }   // 1 秒以上の間で区切る
            if cur == nil { cur = Segment(from: s, to: e, text: "") }
            cur!.text += piece
            cur!.to = max(cur!.to, e)
            lastEnd = e
            if piece.last.map({ "。！？!?".contains($0) }) == true { close() }
        }
        close()
        if segs.isEmpty {
            let t = String(text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { segs.append(Segment(from: result.range.start.seconds, to: result.range.end.seconds, text: t)) }
        }
        return segs
    }
}
