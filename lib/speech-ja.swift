// macOS 26 以降の音声認識（Speech フレームワークの SpeechAnalyzer）で文字起こしし、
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
        let lang = ProcessInfo.processInfo.environment["ASR_LANG"].flatMap { $0.isEmpty ? nil : $0 } ?? "ja"
        let regionDefaults = ["ja": "ja-JP", "en": "en-US", "zh": "zh-CN", "ko": "ko-KR", "de": "de-DE", "fr": "fr-FR", "es": "es-ES"]
        let localeId = lang.contains("-") ? lang : (regionDefaults[lang] ?? lang)
        let langPrefix = localeId.split(separator: "-").first.map(String.init) ?? localeId
        let locale = Locale(identifier: localeId)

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
                cur?.text += piece
                continue
            }
            let s = range.start.seconds, e = range.end.seconds
            if let le = lastEnd, s - le >= 1.0 { close() }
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
