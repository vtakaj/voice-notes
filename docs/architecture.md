# The design, and why it is the way it is

This system has many places where the straightforward implementation breaks. The audio routing, whisper and local LLMs all
produce quietly wrong results if left alone.
So every stage carries validation and a counter-measure. This document records why.

Because the point is to record design decisions, it is written mostly around **why the alternatives were not taken**.

## 1. The overall flow

```mermaid
flowchart TD
    MIC["🎤 MacBook Pro microphone<br/>your voice"]
    SYS["🔊 What the Mac plays<br/>the far side, video, music"]
    OUT["Multi-output device<br/>primary = BlackHole"]
    EAR["🎧 Headphones<br/>what you hear"]
    BH["🕳 BlackHole 2ch<br/>virtual audio"]

    FM["rec-audio #1<br/>records the mic alone"]
    FS["rec-audio #2<br/>records BlackHole alone"]
    WM["…_mic.wav"]
    WS["…_sys.wav"]

    SYS --> OUT
    OUT --> EAR
    OUT --> BH
    MIC --> FM --> WM
    BH --> FS --> WS

    WM --> G1{"Silence guard<br/>peak < -50dB"}
    WS --> G2{"Silence guard<br/>peak < -50dB"}
    G1 -- silent --> SK1["skip"]
    G2 -- silent --> SK2["skip"]
    G1 -- has sound --> P1["Preprocess<br/>alimiter+adeclick<br/>mono 16kHz"]
    G2 -- has sound --> P2["Preprocess"]
    P1 --> T1["speech-ja (the macOS recognizer)<br/>whisper.cpp if it fails<br/>speaker = me"]
    P2 --> T2["speech-ja<br/>speaker = them"]
    T1 --> D1["Fold duplicate lines<br/>within the track"]
    T2 --> D2["Fold duplicate lines<br/>within the track"]
    D1 --> BL["dedup-bleed.py<br/>drop the far side bleeding in<br/>(only on speakers)"]
    D2 -.-> BL
    BL --> MG["Merge in time order<br/>[mm:ss speaker] text"]
    D2 --> DZ["diarize.py<br/>split the far side by voice into A, B…<br/>(when DIARIZE=1)"]
    DZ --> MG
    BL --> DZM["diarize.py --label 話者<br/>split the mic into me, 話者A, B…<br/>(when sys is silent = in person)"]
    DZM --> MG
    MG --> FX["fix-transcript.py<br/>compress repetition, remove hallucinations"]
    SH["rec-shots.sh<br/>capture the meeting window every 30s<br/>keep only what changed"] --> DS["describe-shots.py<br/>write out the material (Ollama image input)"]
    DS -. "insert [mm:ss 画面] lines" .-> SUM
    DS -. "embed the images" .-> TR
    FX --> SUM["summarize.py<br/>Ollama + validate + regenerate"]
    FX --> TR["transcripts/….md<br/>full transcript"]
    POL --> TAG["tags.py<br/>pick tags from the dictionary"]
    TAG -. "front matter" .-> TR
    SUM --> POL["polish-summary.py<br/>claude -p /yomiyasu + validate<br/>(revert on failure)"]
    POL --> NOTE["daily_notes/YYYY-MM-DD.md<br/>append the summary"]
    TR -. "[[link]]" .-> NOTE
    NOTE --> NOTIFY["🔔 notification"]
```

## 2. Recording: no aggregate device — one process per device

**What was taken** — record the microphone and BlackHole as single devices in **separate processes** (`bin/rec-audio`),
writing `_mic.wav` and `_sys.wav`. They are combined offline after stopping, by `process-audio.sh`.

**What was not taken, and why**

| Method | Why it was dropped |
|---|---|
| Bundle them into one recording with an Aggregate Device | It produced an accident where everything went silent at startup. Binding several devices to one clock is unstable |
| Open two inputs in a single ffmpeg process and mix them | Each input has its own clock, so one drifts and the result falls apart. Recording a single device keeps each process on a single clock, which is stable |

Recording separately brings **speaker separation as a by-product**. Everything downstream depends on it.

A second by-product is **being able to turn the microphone off alone** (`bin/rec-start.sh --no-mic`, `REC_MIC=0`, and
"🔴 録音開始（マイクなし）" in the menu). Simply not starting the mic-side process leaves a recording of `_sys.wav` alone.
`process-audio.sh` already skips a track that is missing or silent, so nothing downstream changes.
Muting in Teams only stops Teams from sending; the microphone device stays open, so as long as we record it,
what you say while muted lands in `_mic.wav`. Use this start when you do not want that kept.

### Why ffmpeg is not used for recording

The first version recorded with `ffmpeg -f avfoundation`, and **10–12% of every recording was silently lost**.
Across all 15 recordings from 11/4 to 11/6 the audio was more than a tenth shorter than the real elapsed time (4,800 seconds of audio against 5,472 elapsed, for one).

The cause is how ffmpeg's avfoundation input is built. It can hold only one delivered audio buffer, and the reader polls for it, sleeping 10 ms when there is none. Buffers arrive every 512 frames (10.67 ms at 48 kHz), so when the next one arrives while it is asleep, the previous one is discarded.
Recording the packet timestamps showed a gap of exactly one buffer in 10.3% of cases.
ffmpeg has no option to tune this.

There were two harms.

- **Words drop out** — a 10 ms hole opens about ten times a second. Playing a 440 Hz sine into BlackHole and recording 20 seconds, ffmpeg produced 17.58 seconds with 192 seams, while `rec-audio` produced 19.78 seconds with none. The reason `adeclick` was needed at all was those seams
- **mic and sys drift apart in time** — two ffmpeg processes drop independently, so the gap between the tracks wandered by up to 2.7 seconds within a single recording. In a scheme that merges by timestamp, that destroys the speaker ordering

So it was replaced with `lib/rec-audio.swift` (a program of just under 300 lines that writes every buffer delivered by the AVFoundation callback). `rec-start.sh` builds it with `swiftc` when it is missing or out of date.

- **Leave the 16 kHz conversion to AVFoundation, but fold to mono ourselves** — leaving the channel handling to it sometimes takes only the first channel
- **If something is still lost, fill it with silence** — find the gap from the buffer's timestamp and write silence of the same length. A time shift does more harm than missing audio. The number and length of fills are logged on exit, and `rec-stop.sh` copies them into `/tmp/rec-stop.log`. At most 5 seconds are filled at a time (for sleep)
- **Keep ffmpeg as the fallback** — if the build fails, or it dies right after starting, `rec-start.sh` switches to ffmpeg. A recording missing a tenth of itself still beats no recording. `REC_ENGINE=ffmpeg` forces it explicitly

### Switching the output device automatically

Recording needs a multi-output device containing BlackHole, but using that all the time disables the volume slider.
So `rec-start.sh` switches to it **only while recording** and `rec-stop.sh` returns to the real device.
Where to return to is kept in `/tmp/rec-prev-output`.

Device names are matched strictly with `grep -F`, because on some machines the multi-output device's name has a leading space.

**Make BlackHole the primary device.** With a Bluetooth device as primary, its unstable clock spreads through everything and "neither your voice nor theirs" is recorded.

### Recording without BlackHole (`SYS_CAPTURE=tap`, 2026-12-02)

Record the far side (what the Mac plays) without BlackHole and without a multi-output device. `bin/rec-tap` (`lib/rec-tap.swift`) takes it with a Core Audio **process tap** and writes the same 16 kHz mono `_sys.wav` as `rec-audio`. Nothing downstream changes.

- **How it is built** — `CATapDescription(stereoGlobalTapButExcludeProcesses:)` (`isPrivate`, `muteBehavior = .unmuted`) → `AudioHardwareCreateProcessTap` → a private aggregate device holding only the tap → an IOProc. Because it takes the audio before the output device, **the output is not switched** (the volume slider keeps working, and `/tmp/rec-prev-output` is not written). `REC_TAP_APPS` (bundle ids) narrows it to particular apps (`bundleIDs` and `isProcessRestoreEnabled` are macOS 26 and later)
- **Gaps are handled as in rec-audio** — find a gap from the buffer's timestamp (the aggregate device's sample count), fill it with silence, and print "録音終了: …秒 / 無音で埋めた欠落: …回 …ms" on exit. At most 5 seconds at a time
- **`kAudioAggregateDeviceTapAutoStartKey` is not used** — the header says it waits for the first audio before starting. mic and sys are merged with their file beginnings aligned, so that skews the head. Measured, the IO did not stop while nothing was playing and silence arrived (80.0 seconds over an 80.7-second run, no gaps — though that was measured without permission)
- **Checking permission (`--probe`)** — without permission the tap does not stop; it **returns silence (all zeros)** (measured). To tell that apart from nothing playing, we play a -80 dBFS sound ourselves and see whether a tap capturing only our own process, muted, records it (being muted, it reaches neither the speakers nor BlackHole). 0: recorded / 2: no permission / 3: cannot create a tap

**Permission attaches to the "responsible process".** The official documentation says the app's Info.plist needs `NSAudioCaptureUsageDescription`, and that permission is asked for the first time an aggregate device holding a tap is started. For the rec-tap CLI, TCC's subject is not rec-tap but the app that launched it. Measured (macOS 26.6.2):

| Launched from | Result |
|---|---|
| Claude Code's shell | Denied with no dialog. tccd's log: `Refusing authorization request for service kTCCServiceAudioCapture and subject Sub:{com.anthropic.claude-code} … without NSAudioCaptureUsageDescription key`. The recording was -91 dB (all zeros) |
| The same, with an Info.plist (`NSAudioCaptureUsageDescription`, `CFBundleIdentifier`) embedded in rec-tap and ad-hoc signed | No change (the subject of the judgement is still the launcher) |
| The Claude desktop app's terminal (`TERM_PROGRAM=claude-desktop`, run by the user) | **Allowed, and it recorded** (tccd's `authValue=2`). All three of tap, the embedded Info.plist and sck returned 0 from `--probe`. Recording 21 seconds while playing Glass gave 16 kHz mono, max -16 dB, no gaps. This confirms that both the tap and sck work correctly when launched from an app that has the permission |
| Terminal.app (the SwiftBar → `rec-start-term.sh` route), macOS 26.6.2 | Recorded (every recording up to 2026-12-08 has its microphone track). Terminal was the responsible process and held the permissions |
| The same route on **macOS 27.2.1** (measured 2026-12-09) | **The responsible process is SwiftBar, not Terminal.** For the shell that Terminal ran on SwiftBar's `do script`, tccd logged `AttributionChain: responsible={com.ameba.SwiftBar}`, and the microphone request ended as `Unknown (None)` with no dialog, because SwiftBar has no `NSMicrophoneUsageDescription`. rec-audio died, rec-start.sh fell back to ffmpeg, and every recording from the first after the update (2026-12-08 11:31) until the fix had a microphone track of digital zeros (-91 dB). The far side still recorded, because SwiftBar had been granted system audio earlier. The attribute survives fork, exec and setsid, and outlives the parent |
| `bin/voice-notes.app` launched with `open` (the recording helper; see "Why it goes through the helper app" below) | **The helper itself is the responsible process** (tccd: `responsible={identifier=local.voice-notes.helper}`), whatever started the chain. macOS asks for each permission in the name of "voice-notes" |

So rec-tap carries **ScreenCaptureKit audio capture** as a second method (`REC_TAP_ENGINE=sck`: `capturesAudio`, `excludesCurrentProcessAudio`, with the video reduced to 2x2 at one frame per second and thrown away), and `rec-start.sh` tries sck's `--probe` when the tap's returns 2. sck's permission is "screen recording", which is already granted to the recording helper if the screenshot feature (`lib/rec-shots.sh`) is in use. If neither works, it uses `blackhole` when BlackHole is present, and otherwise the microphone alone (recording is never stopped).

Official documentation: [CATapDescription](https://developer.apple.com/documentation/coreaudio/catapdescription),
[AudioHardwareCreateProcessTap](https://developer.apple.com/documentation/coreaudio/audiohardwarecreateprocesstap(_:_:)),
[Capturing system audio with Core Audio taps](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps),
[NSAudioCaptureUsageDescription](https://developer.apple.com/documentation/bundleresources/information-property-list/nsaudiocaptureusagedescription),
[capturesAudio](https://developer.apple.com/documentation/screencapturekit/scstreamconfiguration/capturesaudio),
[Controlling access to screen and system audio recording (Apple Support)](https://support.apple.com/guide/mac-help/mchld6aa7d23/mac).
The meaning of keys such as `kAudioAggregateDeviceTapListKey` is not explained on the official site; it was confirmed in the SDK header (`AudioHardware.h`).

## 3. Transcription: whisper lies without saying so

whisper.cpp with `large-v3-turbo`, set to Japanese.
The problem is not accuracy but that it **confidently emits speech that is not there**.

### Hallucination

Given silence or non-speech, it produces stock phrases such as "ご視聴ありがとうございました" or "お疲れさまです", which come from subtitles in its training data. And because it takes the previous segment as context, it enters **a loop repeating the same sentence endlessly**.

Four layers prevent it.

1. **Do not record silence** — the root fix. Keep the audio routing correct
2. **A silence guard** — a track with `peak < -50dB` is not transcribed at all
3. **Thresholds** — `--no-speech-thold 0.6 --logprob-thold -1.0 --entropy-thold 2.4`
4. **Post-processing** — per-track deduplication and `fix-transcript.py`

### Why VAD is off by default

Enabling `--vad` makes a segment's start time (`offsets.from`) **much earlier than the actual speech**, because stretches separated by silence are bundled into one segment and that bundle's first timestamp is used. Measured, **speech at 178 seconds was labelled 5 seconds**.

Since mic and sys are merged in time order, a shifted timestamp **destroys the speaker ordering completely**. That breaks the premise of the summary, so it cannot be used.
Processing time barely changes with or without VAD, so there is nothing to gain either.

### Why the initial prompt (vocabulary hints) is off by default

An initial prompt listing terms improves recognition, but **whisper sometimes runs away**. Measured, a 23-minute meeting came back with **540 of 543 segments identical**, losing almost all of its content. The same audio without a prompt gave 178 segments and 2,400 characters.

The policy moved to normalizing terms on the summary side (`terms.tsv`), so there is no need to force this here.
`WPROMPT=1` enables it. Anything beyond 224 tokens (roughly 200 Japanese characters) is silently ignored, so `build-whisper-prompt.sh` truncates at the limit and warns.
For what the prompt actually affects, see the 12/2 measurement below ("One iPhone voice memo compared…"). It affects the writing style but does not fix proper nouns.

### Moving transcription to the macOS recognizer (`ASR_ENGINE=apple`, the default)

whisper's problems are not about accuracy; they concentrate in hallucination over silence and in runaway repetition. Looking at three recordings from 11/5 to 11/9, the sys track of an in-person meeting where the far side was nearly silent came back with 469 of 474 segments identical, and the mic track of a stand-up where the author listened quietly became a string of "はい", with four sentences of their own report vanishing completely.

So other locally running recognizers were compared on the same three recordings (five tracks).

| | Hallucination / runaway | Characters (vs whisper) | Readability | Processing time (a 20-minute recording) |
|---|---|---|---|---|
| whisper.cpp large-v3-turbo | Happens | 1.0 | Punctuated. The most accurate on vocabulary and numbers | About 1 minute (GPU) |
| **The macOS 26 recognizer** (SpeechAnalyzer) | Does not happen | 0.8–1.1 | Punctuated. Numbers and Latin letters are accurate too | About 5 seconds |
| Parakeet, Japanese (sherpa-onnx) | Does not happen | 0.9–1.0 | No punctuation. Numbers break up, as in "6八55" | About 15 seconds (CPU) |
| ReazonSpeech (sherpa-onnx) | Does not happen | 0.7 | No punctuation. Drops a lot | About 6 seconds |

The macOS recognizer was built in as `lib/speech-ja.swift` and made the default. `process-audio.sh` builds it and calls it instead of `whisper-cli` when `ASR_ENGINE=apple` (the default). It **writes JSON in the same shape as whisper-cli's `-oj`**, so nothing downstream of jq (per-track deduplication, bleed removal, merging) had to change.

- **Split into sentences** — results come back in chunks of 10–15 seconds, so per-word timings are used to split at full stops and pauses of a second or more, giving roughly the same granularity as whisper. The downstream merge of mic and sys by timestamp destroys the speaker ordering when chunks are long
- **It does drop utterances** — a stand-up recording came back about 20% shorter than whisper's and lost openers like "じゃあ始めましょうか". It was still made the default because whisper's runaway loses whole stretches of speech and leaves hallucinations in the note, while this recognizer's omissions stay local. `ASR_ENGINE=whisper` switches back
- **Fall back to whisper on failure** — whether it cannot be built or cannot reach the speech service (inside a sandbox, say), that one track is redone with whisper
- **The audio does not leave** — recognition happens inside the Mac. macOS downloads the Japanese model (a few hundred MB) the first time

### Why vocabulary hints cannot be passed to Apple's recognizer (investigated 2026-11-17)

Whether the words in `vocab.txt` could also be given to Apple's recognizer was investigated. The conclusion: **the current setup (`SpeechTranscriber`) has no way to pass them, and switching to `DictationTranscriber` would allow it but lowers the transcription quality, so it is not adopted.** `vocab.txt` remains whisper-only.

The Speech framework (macOS 26) has `AnalysisContext.contextualStrings`. Up to 100 short phrases can be registered and passed at `SpeechAnalyzer` initialization or via `setContext`, and the official documentation says it makes "words outside the system vocabulary easier to recognize".
But the only place this mechanism is presented as a way to improve accuracy is
[the DictationTranscriber documentation](https://developer.apple.com/documentation/speech/dictationtranscriber);
[the SpeechTranscriber documentation](https://developer.apple.com/documentation/speech/speechtranscriber) says nothing about it.
Unofficially, there are several reports that "passing it to SpeechTranscriber compiles but changes nothing"
([a dev.to article](https://dev.to/simple_memo/ios-26-didnt-kill-custom-vocabulary-youre-adding-it-to-the-wrong-module-5bdc),
[Apple Developer Forums](https://developer.apple.com/forums/thread/818005); the latter is a post by a member of the public).

This was checked by measurement: an experiment with fictional proper nouns in synthetic speech made with `say`, passing those words as hints, and a comparison on a real meeting recording (22 minutes, the sys track).

| Recognizer | Synthetic speech (without hints → with) | A 22-minute meeting recording |
|---|---|---|
| `SpeechTranscriber` (current) | **No change** in either ja or en (the same whether via `setContext` or at initialization) | 157 segments, 4,452 characters, 6 seconds. Zero difference with or without hints |
| `DictationTranscriber` | It works. "モルバニック→モルヴァニック", "Zafra→Zyphrantor" | 141 segments, **3,218 characters**, **30 seconds**. The longest segment was **102 seconds**. Zero difference with or without hints |

`DictationTranscriber` does accept vocabulary hints, but on the same recording the character count dropped by nearly 30% (the synthetic speech lost sentence endings too), processing took five times as long, and segments over 100 seconds appeared. The downstream merge of mic and sys by timestamp breaks the speaker ordering on long segments.
And the misrecognitions that actually matter ("河地さん" → "河内さん", for instance) were not fixed by hints even with the correct spelling in `vocab.txt`.
Hints only "bias"; they do not reach misrecognitions of this kind.

So proper nouns continue to be corrected on the summary side, in `terms.tsv`. If correcting them at the recognition stage ever becomes necessary, `DictationTranscriber`'s `customizedLanguage` (a custom language model via `SFSpeechLanguageModel`) remains an option, but the quality loss above is a property of the same module, so it is hard to justify.

### One iPhone voice memo compared across whisper with and without a prompt, and Apple (measured 2026-12-02)

An iPhone voice memo (m4a, 53 minutes, a three-person in-person meeting) was converted to `<recording id>_mic.wav` and processed; the Apple recognizer handled it without trouble (492 segments, 15,338 characters, 18 seconds; with no sys track the mic side got speaker separation, and one remembered voice was named).
The same audio was then run through whisper (large-v3-turbo) three ways — no prompt, the current prompt built from `vocab.txt` (A), and a prompt listing that meeting's terms and attendees (B) — and compared.

| | Apple | whisper, none | whisper A | whisper B |
|---|---|---|---|---|
| Processing time | 18 s | 154 s | 157 s | 155 s |
| Characters / segments | 15,338 / 492 | 15,092 / 2,287 | 15,312 / 1,419 | 15,723 / 1,311 |
| Punctuation (、。) | present | 0 | 254 | 711 |
| "えー" | 9 | 100 | 46 | 52 |
| Longest run of the same sentence | none | 2 | 3 | 2 |
| Bastion / J-SOX / Azure / CSV | バッチョン / ジェイソックス / アジューロ / 11 times | バッチョン / JSOX / ○ / 19 times | same as left | バッチョン / J-SOX / ○ / 19 times |

What it showed.

- **A prompt affects the style, not the vocabulary.** Because it was given as punctuated sentences, the output came out punctuated, the backchannels halved, and segments bundled up longer. Meanwhile Bastion, which was in the prompt, stayed "バッチョン" in all three, and the recognition of personal names did not change. About all that moved was J-SOX's hyphen and the count of Power BI. Like Apple's vocabulary hints on 11/17, it only "biases"; it does not fix misrecognitions
- **The effect fades in the second half of a recording.** A had 243 punctuation marks in the first 10 minutes and 11 across the remaining 43. B still had 474 in the second half. The guess is that B's words kept actually occurring in the conversation and stayed in context as recent output (speculation)
- **No runaway on a single recording with no silent track.** The reason it is off by default (the 540/543 above) is about silent stretches, and that does not appear in a recording shaped like this
- whisper's advantage is accuracy on English abbreviations (CSV, Azure), and that comes regardless of the prompt

The conclusion does not change. Apple stays the default, and proper nouns are fixed in `terms.tsv`. `WPROMPT=1` is worth adding when readability matters on a whisper recording, but even given the premise "a meeting of IT engineers", proper nouns are not fixed.

### Why deduplication comes *before* merging

A run of identical sentences is the trace of whisper spinning over silence. We fold those away — but **after mic and sys are merged it cannot be done**, because the far side's remarks come between them and they are no longer consecutive.
So it happens per track, before they are interleaved in time. Differences in punctuation and whitespace are ignored in the comparison.

If the result of folding is less than a third of the original, it warns that a runaway is likely.

## 4. Speaker separation: mic = me, sys = them

The two tracks are transcribed separately and merged in time order by `offsets.from` (milliseconds) into `[mm:ss speaker] text`. Consecutive lines from the same speaker are joined.

```
[00:03 自分] おはようございます。今日はリリース判定の件で。
[00:07 相手] はい。ステージングの確認結果から共有します。
```

**The limit** — with the microphone alone, however many people are on the far side, they are all "相手". That limit is what makes `me.txt` below necessary.
Splitting the far side by person needs speaker diarization by voice characteristics (`DIARIZE=1`, below).

### Splitting the far side by voice (`DIARIZE`, on by default)

`lib/diarize.py` runs pyannote (`speaker-diarization-community-1`) over the far side's audio to work out "who is speaking from when to when", and assigns each transcript segment to whoever overlaps it longest. The output is `[mm:ss 相手A]`.
Who A is, is decided per recording; no person is identified (that would need voice characteristics stored and matched across recordings, which is another matter).

```
[00:16 相手A] おはようございます。
[00:31 自分] はいじゃあやりましょう。えっと私の方は …
[01:35 相手B] 13そうですね。
[02:01 相手B] ではいつも通り … たくまさんで、
```

**Why pyannote** — it was compared against sherpa-onnx (pyannote's separation model plus WeSpeaker's voice characteristics) on three recordings from 11/5 to 11/9. sherpa-onnx was fast (a 20-minute meeting in 40 seconds) but gave anywhere from 1 to 16 people depending on the threshold, and split one person's long explanation across two. pyannote produced 3, 2 and 5 people with no tuning, in splits that read as conversation, and for the stand-up it brought out the structure of "one facilitator and four reporters". There is no ground truth, though; this was a human reading and comparing.

- **Run it on the GPU** — on the Mac's GPU (MPS) it takes 6% of the audio's length (46 seconds for a 12-minute meeting, 72 for a 20-minute one, plus 35 seconds of startup). On CPU it takes 45%, which is 27 minutes for an hour-long meeting, so `DIARIZE_DEVICE=auto` uses MPS when it is there
- **No network traffic** — the models are read from `~/.cache/voice-notes/hf` (`HF_HUB_OFFLINE=1`), and the usage statistics pyannote sends by default are stopped with `PYANNOTE_METRICS_ENABLED=0`. The audio does not leave. Only the first model download needs a Hugging Face account and acceptance of the terms (`bin/setup-diarize.sh`)
- **Placed after bleed removal** — removal compares times and text, so a speaker field reading "相手A" does not affect it
- **One person means no rewrite; short speakers are not counted** — if only one person is found, it stays "相手". A speaker with less than 5 seconds in total is an aggregation of backchannels and noise and is not counted. A segment that overlaps no voice region is attached to the nearest region within 2 seconds
- **Tell the summarizing prompt too** — the summary templates (`data/templates/*.md`, originally `data/summary-prompt.txt`) say that 相手A and 相手B are separate participants distinguished by voice. That lets the LLM write "相手B" in an owner column
- **Do not trust the voice judgement on short utterances** — two meetings with a single person on the far side (the 1-on-1 and the DSU on 11/10) both split into "the main speaker plus one who only makes short remarks". The surplus person had 55 lines with a median of 7 characters ("はい", "大丈夫ですか？"). Short speech yields no characteristics, so backchannels collect into a fictional speaker. Raising the clustering threshold (0.6 by default) did not fix it (at 0.9 the 1-on-1 was still two people and the stand-up collapsed from 5 to 3). So a post-processing step was added after assignment: a segment under 10 characters or 1.5 seconds takes the speaker of the nearest long segment in time. Any small speaker still left (under 15% of the characters, with a median sentence length of 12 characters or less) is folded into the nearest speaker. With this, the 1-on-1 and the DSU became one person, the five-person stand-up stayed at five, and the development meeting of 11/5 went from 3 to 2 (ground truth unknown). People who talk at length have a long median and are not folded
- **Weak points** — when a sentence boundary crosses a change of speaker, the whole segment goes to whoever spoke longer. Someone who participates only with short remarks is folded into a neighbour by the post-processing above. In-person meetings (where everyone reaches the microphone) were solved by applying the same separation to the mic side (see "In-person meetings" below)

### Remembering a voice and giving it a name (`bin/name-speakers.sh`)

相手A and 相手B are provisional names within one recording and do not correspond across recordings. So a mechanism was added: tell it once that "相手A in this recording is Kawachi", and it rewrites the note's labels to the real name while remembering that voice's characteristics under it.

```
bin/name-speakers.sh --apply 20261110-140049 A=河地 B=ソミ
```

- **Keep the voice characteristics at processing time** — pyannote also returns each speaker's voice characteristics (256 numbers). `diarize.py` averages them per speaker and writes `~/.config/voice-notes/speakers/<recording id>.json` (a few KB). The wav is deleted after 7 days, but with this you can still name them later
- **Remembered voices live in `data/voices.json`** — for each name, one set of characteristics per recording you taught it. Matching looks at "the highest similarity against any of that person's records", so each time you teach it, it covers more of that voice's range (health, microphone)
- **When in doubt, do not name** — a name is only assigned when the similarity to the closest person is at least `VOICE_MATCH_MIN` (0.7) *and* the gap to the second closest is at least `VOICE_MATCH_MARGIN` (0.1). Measured across 6 recordings and 12 speakers, the same person scores 0.67–0.91 and different people at most 0.68, so they overlap a little. 0.7 leans towards "do not put someone else's name on it"; the misses (the same person left as 相手A) shrink every time you teach it. As you come to know more people, more of them sound alike — but leaving "相手A" does less harm than naming the wrong person. If two people match the same name, only the closer one is used
- **It does not get heavy** — the characteristics are about 1 KB per person per recording, and matching is a vector dot product, instant even at 100 people. The processing time is set by the separation itself (about 70 seconds for a 20-minute recording)
- **Only that recording's section of the note is rewritten** — a daily note holds other meetings' 相手A too, so the target is from the `## 🎙️ … HH:MM〜` heading to the next `## `. Before rewriting, the original goes to `$VAULT/.notes_backup_<timestamp>/`
- **Treated as biometric data** — the voice characteristics never leave the Mac, and neither `voices.json` nor `speakers/` goes into git. You end up recording your colleagues' voices, so check your organization's rules and get their consent
- **Silently skipped when the setup is missing** — it adds PyTorch (about 1 GB) to a Python that otherwise ran on the standard library alone, so it works only where `bin/setup-diarize.sh` has been run. Without it, a warning is printed and "相手" is written. `DIARIZE=0` turns it off

### In-person meetings: split the mic side by voice too (`DIARIZE_MIC`, `auto` by default)

When four people in one room record with just one laptop's microphone, everyone's voice lands in mic and sys (BlackHole) is silent. The premise "mic = me" collapses and the whole transcript came out as "自分" (the in-person meeting of 11/19; sys averaged -73 dB).

**What was taken** — when sys has almost no far-side audio, `process-audio.sh` applies `diarize.py` to mic as well. The provisional names are 話者A, 話者B, … via `--label 話者`, distinguishing them from the sys side's 相手A. "自分" is identified by voice: once your own voice is remembered in `data/voices.json` under the name 自分, the matching speaker becomes "自分".

```
[00:00 話者A] 最近なんかセキュリティ系のインシデントが多いですね。多いですね。
[00:08 話者B] めちゃくちゃお問い合わせも増えてますね。既存のお客様からもあの来ます …
[00:40 自分] ボロに被害をくらったというか、 PHPのていのは本当に即停止して夜中対応し …
[01:09 話者C] はいじゃあ準備できましたのでよろしくお願いします。すいませんあの先週 …
```
(The in-person meeting of 11/19, reprocessed. It split into four: 自分 189 s, 話者A 263 s, 話者B 181 s, 話者C 1,096 s.)

- **When it applies** — when sys was skipped as silent, or sys's transcript is under 5% of mic's in characters (`auto`). The silence guard (peak -50 dB) alone was not enough: 11/19's sys peaked at -31 dB and passed, producing one segment of "あ". `DIARIZE_MIC=1` applies it to Teams meetings too, `0` turns it off. `DIARIZE=0` stops both
- **Not applied to Teams meetings** — there, mic is just you, and bleed from the speakers is removed by `dedup-bleed.py`. The existing behaviour is unchanged
- **How to teach it your own voice** — in a Teams meeting mic is not separated, so no speaker file is produced. So `bin/diarize-mic.sh <recording id>` applies `diarize.py` to mic alone (in the transcript-free `-` mode) and leaves each speaker's characteristics in `~/.config/voice-notes/speakers/<recording id>.mic.json`. Voices it already knows (the far side bleeding through the speakers) get names, so the longest of the unnamed speakers is you. Remember it with `bin/name-speakers.sh --apply --voice-only <recording id> 話者A=自分`. `--voice-only` does not touch the note. The name must be 自分 (that is the name `diarize.py` writes for a matching speaker on the mic side)
- **The speaker file has a different name from sys's** — `<recording id>.json` (相手A…) and `<recording id>.mic.json` (話者A…). `name-speakers.sh` reads both; the label `A=` means 相手A and `話者A=` the mic side
- **Tell the summarizing prompt too** — "話者A and 話者B are participants who were in the room on the same microphone. If there is a separate 自分 line, they are not you"

**Your own voice comes out the same through Teams and in person (measured 2026-11-19)** — the worry was that a distant voice on a room microphone would have different characteristics from one through Teams, but for your own voice it does not hold, because either way you speak into your own laptop's microphone, so the path is the same. The mic tracks of three recordings were separated and their voice characteristics compared (cosine similarity):

| Compared | Similarity |
|---|---|
| 自分 in the Teams stand-up (085936), 114 s ↔ 自分 in the Teams DSU (113152), 719 s | 0.86 |
| 自分 in the Teams DSU ↔ 話者C in the in-person meeting (140300), 188 s | **0.93** |
| 自分 in the Teams stand-up ↔ 話者C in the in-person meeting | 0.81 |
| 話者C in the in-person meeting ↔ the other three in the same meeting | 0.38–0.60 |
| 話者C in the in-person meeting ↔ the 23 people in voices.json | at most 0.34 |

Of the four in the in-person meeting (263 / 181 / 189 / 1,096 s), only 話者C matched the Teams-derived 自分, and the content (handling an outage on our own site) fitted too. Simply teaching it the Teams-derived "自分" identifies the in-person you at 0.93, comfortably past the 0.7 threshold and the 0.1 margin.
The in-person one (話者C of 140300) was added as 自分 as well. Matching takes "the highest against any of that person's records", so adding costs nothing.
The stand-up's 114 seconds was short (0.81) and was not added.

**The far side's voice, on the other hand, does change with the path.** The four people who bled from the speakers into mic matched the same people on the sys side at 0.84–0.92 (the speaker-to-microphone path preserves the characteristics), but the other three in the in-person meeting did not exceed 0.6 against anyone in voices.json.
A colleague remembered through Teams may therefore go unnamed when they are there in person. That should be fixable by teaching it separately from that recording with `話者A=name` (unverified).

**Weak points** — without having taught it your voice, you too become one of 話者A, B, …. If only one person is found in person (only you spoke), it stays "自分". Speaker separation now runs on one more track, so a 33-minute recording takes 110–163 seconds on the GPU.

### Bleed removal: listening on speakers puts the far side into "自分" too

Listening through the Mac's speakers puts the far side's voice into the microphone as well. Teams cancels the echo before sending, but we record the microphone raw, so **the same utterance is transcribed in both sys (them) and mic (me)**. Across 38 recordings from 10/26 to 11/6, 76% of the 6,769 "自分" lines were these duplicates. It wrecks who said what, which then affects how tasks are assigned.

`lib/dedup-bleed.py` walks the mic segments one by one just before the time-order merge, and drops any whose text also appears in a far-side segment from the same stretch of time.

1. Collect far-side segments whose interval (start to end) overlaps, with 2 seconds of slack on each side
2. Strip punctuation and whitespace, and count how much of the mic side's two-character sequences appear on the far side
3. At 0.6 or above, drop it as bleed. Sentences under 6 characters are left alone, untested

On a three-and-a-half-minute recording with NHK news playing through the speakers, 40 of the 41 "自分" segments were dropped and the transcript went from 2,457 characters to 952.

**Why it looks at interval overlap** — whisper splits sentences differently in each track. What was one sentence on the far side may be a separate segment covering only its second half on the mic side, and the start times can differ by more than 10 seconds.

**Why it only applies on speakers** — headphones do not bleed (the correlation between mic and sys is 0.5 on speakers and 0.02 with Shokz). Applying it to a recording with no bleed only leaves the risk of dropping something you said while repeating the other side's words back. `rec-start.sh` leaves the output device name at the start of the recording in `<recording>_out.txt`, and `process-audio.sh` matches it against the `BLEED_OUTPUTS` pattern. Recordings with no record of it are left alone. `BLEED_DEDUP=1` / `0` forces it.

**It leans towards "keep it when in doubt"** — deleting something you said does more harm than leaving a duplicate. So:

- A passage the far side's transcription skipped survives even if it is bleed (there is nothing to compare against)
- Short sentences such as "はい" are kept, because text cannot tell your own backchannel from bleed
- When bleed and your own speech are mixed in one segment, the match rate drops and the whole segment survives
- The output is judged once, at the start of the recording. Switching between speakers and headphones midway is not followed

**Why subtracting the audio was not taken** — back when recording used ffmpeg, the gap between mic and sys wandered by seconds during a recording, so the audio could not be lined up. With `rec-audio` the gap is down to milliseconds and it would now be possible, but it is heavy with Python's standard library alone. Drop by text first, see what is left, and reconsider.

**Older notes are fixed with `bin/dedup-notes.sh`** — notes from before this removal have no whisper segments left, so it compares note lines (consecutive segments from the same speaker, joined). A note where fewer than 30% of the "自分" lines are judged bleed is taken to be a meeting heard on headphones, where it is repetition, and is left alone (the real distribution is bimodal, above 50% and below 10%). Summaries are not corrected. Three notes with over 90% duplication had their summaries regenerated for comparison, and the topics and conclusions did not change.

### Why me.txt is needed

The summarizing LLM reads any personal name appearing in the far side's speech as a third party.
So "the work they asked Takahashi to do" — your own task — gets filed under "waiting on them".

Writing what people call you into `me.txt` (surname alone, nicknames, spellings that get garbled) passes it into the summarizing prompt as "this is what you are called", and those become your tasks.
If one of those names turns up under "waiting on them", the summary fails validation and is regenerated.

## 5. Term normalization: the transcript is never rewritten

**The policy** — the transcript stays as a raw record. Term normalization happens when the summary is written.

The reason is that some words can only be told apart from context. 確度 and 撮影角度 sound the same, and which is right depends on reading what surrounds them. Mechanical substitution is bound to cause an accident.

`terms.py` handles it in three stages.

```mermaid
flowchart LR
    T["terms.tsv<br/>correct spelling + examples of the misrecognition + a note"]
    T --> B["① build_prompt_block<br/>attach it to the summarizing prompt"]
    B --> L["The LLM reads the context<br/>and writes the correct spelling"]
    L --> F["② find_leftovers<br/>is a wrong spelling left?"]
    F -- left --> R["Regenerate the summary"]
    F -- clean --> A["③ apply<br/>mechanical substitution, as a last resort"]
    R --> L
```

1. **Attach it to the prompt** — let the LLM judge from context. Writing "what situation the word is used in" and "how it differs from a confusable homophone" in the note column is what pays off here
2. **Leftover check** — if a known wrong spelling survives into the summary, fail it and regenerate
3. **Mechanical substitution** — insurance against what slipped through

Prefixing an example of the misrecognition with `?` marks it "context-dependent" and excludes it from ② and ③. Use it for words that are sometimes genuinely correct (確度, for one).

### Absorbing katakana variation

Katakana breaks down inconsistently. Long vowels, small kana, geminate marks and voicing marks are stripped before comparing.

```
エニーフォーカス / エニフォーカス / エニィフォーカス → エニフカス
```

Small kana are used both as part of "フォ" and in place of a long-vowel mark, so stripping them together absorbs more variation. On top of that, an edit distance of 1 is allowed, catching one-character differences such as "フ→ホ".
Because of this, **one or two examples of a misrecognition are enough**; there is no need to be exhaustive.

**Do not treat a correct spelling as a wrong one** — this variation-absorbing is also used in validation (checking that no wrong spelling survives), but pairs that differ only in a long vowel or a geminate, such as セキュリティー and セキュリティ, become identical once absorbed. The early implementation missed this and judged a summary that correctly wrote セキュリティ as "still containing a misrecognition", regenerating three times before taking the best candidate and rejecting the polished version every time (6 of the 41 dictionary words were affected).
Now, a word that is the same as the correct spelling, or becomes the same once variation is absorbed, is not counted in validation. The polished body also goes through the same mechanical substitution before validation.

## 6. Summarizing: never leave the generation unchecked

A local LLM (`gemma4:latest` by default) sometimes

- stops dead in the middle of a sentence
- omits whole sections from the second half

So `summarize.py` **validates completeness after every generation and regenerates when it fails**.

```mermaid
flowchart TD
    I["Transcript"] --> C["Choose num_ctx from the length<br/>the tier that fits len×1.4 + 2000 + 8192"]
    C --> G["Generate<br/>temperature 0.3 + 0.1×attempt"]
    G --> S["sanitize<br/>tidy heading levels, bullet markers,<br/>checkboxes and aspect labels"]
    S --> V{"Validate"}
    V -- pass --> E["terms.apply → split off the title → output"]
    V -- fail --> RT{"attempts < 3 ?"}
    RT -- yes --> G
    RT -- no --> BEST["Emit the best one with a warning"]
```

### What is validated

| Item | Why it fails |
|---|---|
| Are all five sections present | It sometimes omits the whole second half |
| Is the last sentence complete | Detects hitting the generation limit or stopping midway |
| Are the tasks a three-column table of task / owner / due date | It sometimes drops the format instruction and writes a bullet list |
| Is the owner not a vague word such as 関係者 or 担当者 | If it cannot tell, make it write 未定 |
| Is a known wrong spelling left | The glossary's context judgement failed |
| Did it hit the generation limit | `done_reason == 'length'` |

Each retry raises the temperature a little, to avoid repeating the same failure.
If none of the three passes, it emits **the one with the fewest problems, and longer**, with a warning.
It never silently leaves an incomplete summary.

### Choosing the context length automatically

Fixing it means a long meeting's input is silently truncated. Japanese is roughly a little over one token per character, so it picks the tier (16k → 32k → 64k → 128k) that fits `len(transcript) × 1.4 + 2000 for the prompt + 8192 for the output`.

### Titles

If the meeting name could be read from Teams when recording started (`<recording>_title.txt`), it is used as the heading and the transcript's file name as it is. A name a human gave is a better handle for finding things later, so it takes priority over a title generated from the summary.
How the meeting name is read is described at the top of `lib/meeting-title.sh` (read the items of Teams' "Window" menu through System Events; the AX window list is not used, because it comes back empty when Teams is on another Space and returns names without the meeting name just after opening).
If one pass right after recording starts finds nothing, `lib/meeting-title-watch.sh` rereads every 15 seconds for as long as recording continues and writes `<recording>_title.txt` as soon as it succeeds (Teams sometimes returns a name of just "organization | account" before you enter or while the meeting window is opening, which is how two recordings on the morning of 2026-11-24 ended up with summary-generated titles).
The reread is started detached by rec-start.sh, under the same recording helper app, so it uses the same Accessibility permission as the start of the recording. Reading it at stop time was not taken: an automatic stop happens 20 seconds after leaving the meeting, when the meeting window has closed, and stop processing runs from SwiftBar, which has no permission.
The course of the attempt is kept in `MEETING_TITLE_LOG` (`/tmp/rec-meeting-title.log` by default). Recording starts inside Terminal and that window's output is not saved, so without this there is no way to know why no name was attached.

**Falling back to the window list** ([issue #21](https://github.com/vtakaj/voice-notes/issues/21)) — when System Events refuses (from 2026-12-09 every recording did, because the permission is judged against the helper and the helper had none), `meeting-title.sh` reads the titles from `win-list`, which needs Screen Recording rather than Accessibility. The first Teams window on screen counts as the front one. If that is unreadable too it exits 2; `rec-start.sh` then requests Accessibility, shows a notification and starts the reread, which no longer gives up on 2. Not yet checked in a real meeting: the names `win-list` returns under the helper, and whether a permission granted mid-recording takes effect without restarting it.

When there is no meeting name, the summary is made to write "タイトル: …" at the top, which is cut out and used as the heading. 20 characters at most (60 with `SUM_LANG=en`, where the line reads "Title: …").
If it is too long or missing, the title alone is regenerated with **a short generation given only the overview** (regenerating the summary body is expensive).
If it still does not fit, low-information suffixes such as "〜会議" or "〜の件" are dropped, a coordination ("A と B") keeps only its first half, and it is truncated at a clean break.

### Why aspect labels are stripped

The prompt asks for the bullets under "議題ごとの詳細" to make background, what was discussed, concerns and conclusions readable. Models took this as classification labels and sometimes began every line with "- 議論された内容: 〜" (over 300 lines in past notes). The same word repeated adds no information, so the prompt says not to label, with a bad example, and when labels appear anyway `sanitize` strips the label and keeps the text.

### Why checkboxes are stripped

At generation time it is not settled whose homework something is. Making them `- [ ]` makes Obsidian's dataview **list other people's items among your own to-dos**. Assigning them is a human job, and at that point you rewrite just your own as `- [ ]`.
"該当なし" lines are reduced to a bare "なし" too, so that empty tasks do not line up in the to-do list.

### Folding the material shown on screen into the summary (`SHOT_DESCRIBE`, off by default)

**What was taken** — the screenshots kept during the recording (section 8 below) are, after stopping, passed one at a time to Ollama's image input (`describe-shots.py`, the same gemma4 model as the summary) to write out "the content of the material", and lines such as `[12:34 画面] 見積 320万円／納期 2027/03/31…` are inserted into the transcript at the matching time before it goes to `summarize.py`.
The prompt says that a 画面 line is not speech, that the figures and item names in the material should be taken in, and that it must not be attributed to anyone as speech.

- **Off by default** — run across two real meetings, the descriptions were accurate but post-stop processing grew by 10–30 seconds per image. The user's judgement was that "having the image in the note is enough; a transcript of the screen is not needed", so the default became off (`SHOT_DESCRIBE=1` brings it back, and reprocessing with `SHOT_DESCRIBE=1 bin/process-audio.sh <recording>` can add it after the fact). With it off, only the images and their timestamps are embedded in the note and nothing is folded into the summary. The "no material" judgement also disappears, so dropping screens that only show participants' video rests entirely on the similarity threshold of section 8.
- **Not mixed into the transcript's body** — the body stays a raw record (section 5). The images and descriptions go in a separate section, "## 画面に出た資料", at the end of the note. They are folded only into the summary's input.
- **The reply's type is pinned with JSON** — `has_material` (whether material is shown) and `content`.
  Asking it to "write 資料: あり／なし on the first line" sometimes had the model skip the heading and start from the body, leaving the judgement unreadable. Giving Ollama's `format` a schema always returns this shape.
  A screen with `has_material=false` (only participants' video) goes into neither the summary nor the note. Ones you captured yourself (manual, ⌘⇧) go into the note regardless of the judgement.
- **Descriptions accumulate in `<BASE>_shots/desc.tsv`** — so that reprocessing (re-running `process-audio.sh`) does not redo the image descriptions. `--force` regenerates them.
- **10–30 seconds per image** — the long edge is shrunk to 1280 px and `think: false` is used. On a synthetic quotation slide (5 seconds) it picked up the amount, the delivery date, the table's values and the owner names exactly as written, and on a real Teams window (17 seconds) it correctly read the poster's name, the body and identifiers such as DAQ_CalibIMUStat. A whole screen (3024 px) took 27 seconds. Sixty images (`SHOT_MAX`) could take 10–30 minutes, so this depends on the thinning that keeps only what changed.

### Polishing: tidy the local LLM's prose with yomiyasu

A local LLM's summary picks up the content but is full of roundabout passives, nominalizations and metaphors — "提案がなされ", "合意形成されました", "着地しました" — that snag when you read it back.
So `polish-summary.py` calls Claude Code headless (`claude -p`) and has the `/yomiyasu` skill rework it before it is appended to the note.

**With `SUM_PROVIDER=ollama`, this is the only part that talks to the outside.** What is sent is the summary body alone; the audio and the transcript are not sent.
If you would rather not send it, `POLISH=off` (the default for new users from 2026-12; the old name `YOMIYASU=0` is read too). The method is chosen with `POLISH=off|api|claude-cli` (this section describes `claude-cli`).

```mermaid
flowchart TD
    S["The summary (summarize.py's output)"] --> W["Write summary.md in the work directory<br/>~/.cache/voice-notes/yomiyasu/"]
    W --> C["claude -p '/yomiyasu polish summary.md<br/>and save it to summary.final.md…'<br/>--model sonnet --allowedTools Read,Write,Edit,Bash(python3:*)"]
    C --> R{"Was summary.final.md<br/>written?"}
    R -- "no / failed / timed out" --> ORIG["Use the unpolished summary"]
    R -- yes --> V{"Validate<br/>summarize.validate +<br/>length, task count, topic heading count"}
    V -- fail --> ORIG
    V -- pass --> OUT["Use the polished body"]
```

**Why it goes through the skill rather than calling claude directly** — yomiyasu has polishing rules that put "do not change the meaning, do not add information" first, plus lint and diff inspection scripts. Riding on those rules causes fewer "it reads better but the content changed" accidents than writing a summary-specific prompt ourselves.

**Why the prompt constrains the structure** — it is told to treat the text as minutes, keeping the five `###` headings, the `####` topic headings, the "- " bullets and the task table (three columns: task / owner / due date) as they are.
The polished text goes through the same validation as `summarize.validate`, so a broken structure merely reverts to the unpolished version — but each revert wastes 30 seconds and the API cost. Better to get a passing shape the first time.

**Why the final text comes back in a file rather than on stdout** — after polishing, yomiyasu writes a report of "what was changed" and "the inspection record" into its reply. Having it save a file and sending the report to the `--stats` log (`/tmp/rec-stop.log`) is more reliable than cutting the body out of that.

**A failure never loses the summary** — `claude` missing (a minimal PATH from a GUI launch, or not installed), an API error, exceeding `YOMIYASU_TIMEOUT` (900 seconds by default), failing validation afterwards, an unexpected Python exception: every one of them emits the unpolished summary. Polishing is an extra; it must never destroy the meeting note.

**Why the work directory is fixed** — `mktemp` every time keeps adding session directories under `~/.claude/projects/`. A fixed location is emptied before each use.

**The model is sonnet** — polishing is routine work along a set of rules, not a job requiring judgement. Following the model-router's decision table, no expensive model is used. `YOMIYASU_MODEL` changes it.

## 7. Output: keep the summary and the note apart

When the full transcript went straight into the daily note, **80% of the note was transcript and it became hard to open**. So it was split out into its own file under `$VAULT/transcripts/`.

Because it lives inside the vault, Obsidian's full-text search still reaches it, and the daily note links to it with `[[a link]]`.

```
daily_notes/2026-10-21.md
  ## 🎙️ リリース判定の進め方 13:00〜14:05
  ### 概要 …（the summary）
  文字起こし: [[2026-10-21_1300_リリース判定の進め方]]

transcripts/2026-10-21_1300_リリース判定の進め方.md
  ---
  tags:
    - 文字起こし
    - SampleApp
    - 定例
  ---
  # リリース判定の進め方
  [[2026-10-21]] 13:00〜14:05 の録音メモの全文文字起こし。
  ```（the full text）```
```

### Tags: only what is in the dictionary

Past 200 transcript notes, titles and full-text search no longer bring up "every meeting about that project". So the notes get tags in their front matter.
It is the same YAML `tags:` as the vault's hand-written minutes (`meeting_minutes/`), so using the same tag names pulls up written minutes and recordings together, and Dataview can filter on them.

**What becomes a tag** — only the axes you will later filter on.

| Axis | Example | How it is applied |
|---|---|---|
| Kind of note | `文字起こし` | Fixed on every note (`TAG_BASE`) |
| Project / product | A product or project name | Keyword match plus the LLM |
| Customer / organization | A client or department name | Keyword match plus the LLM |
| Topic | Security, Azure, contracts | Proper nouns by keyword; general words by the LLM alone |
| Kind of meeting | Recurring, kick-off, 1-on-1 | Mainly the LLM (it is not decided by whether a word occurs) |

Personal names and dates are not tags. Speakers are only known as "me / them" and personal names are often misrecognized. Dates are reachable through the file name and the link to the daily note.

**What was taken** — a dictionary (`data/tags.tsv`) decides which tags are allowed, and `lib/tags.py` picks from the summary and the title in two ways.

1. Apply the tag whose dictionary keywords occur (deterministic; proper nouns are caught reliably)
2. Show the LLM the dictionary listing and have it pick what fits the subject. Words not in the listing are discarded
3. "Subjects not in the listing" that the LLM raises accumulate in `data/tag-candidates.tsv`, for a human to promote into the dictionary

**What was not taken, and why**

| Method | Why it was dropped |
|---|---|
| Let the LLM invent tags freely | The same thing splits into `efTIP`, `EFTIP` and `efTIPシステム`, and tags stop pulling anything up. The more tags there are, the less use they are |
| Find keywords in the raw transcript | Too many misrecognitions (ゴミピット→ゴミビッツ). The summary already has the spellings fixed by the glossary, with the small talk dropped |
| Keyword matching alone | General words like 定例 or 契約 attach to a meeting that merely mentioned them once. A stand-up that never says a product name gets nothing |
| The LLM alone | Nothing is tagged when it is down, and proper nouns get missed |
| Use the glossary (`terms.tsv`) as the tags | The glossary is a dictionary for fixing spellings, and most of it is words like Notion or SQL that nobody would filter on |
| Have tags produced in the same generation as the summary | The summary is already heavy with validation and regeneration. A short separate query means a failure does not affect the summary |

A general-word tag is prefixed with `?` in the dictionary, keeping it out of keyword matching and leaving it entirely to the LLM. It is the same idea as the glossary's `?` (do not substitute context-dependent words mechanically).

What the LLM is shown is not the whole summary but the title, the overview and the topic headings. What we want picked is the meeting's subject, not something mentioned once.
It still leaned towards picking broadly, so it is told "when in doubt, do not pick", with a cap of 3.

Tag selection passes `think: false` to Ollama. By default gemma4 thinks at length before answering and uses up the output budget doing so, **returning an empty response** (measured: 28 seconds and 920 tokens with thinking, 5 seconds and 24 tokens without). Picking from a list is not work that needs thought.

Tags are an extra, so a missing dictionary, a downed LLM or a failure in `tags.py` never stops the note being written (at minimum, `文字起こし` is attached).

### How the time and date are decided

| | Where it comes from | Why |
|---|---|---|
| Date | The recording's file name, `YYYYmmdd-HHMMSS` | A recording spanning midnight goes into **the start day's** note. The basis is when it was recorded, not when it was processed |
| Start time | The same file name | |
| End time | The recording file's modification time | A recording made with ffmpeg is more than a tenth shorter than the real elapsed time (the losses above). With `rec-audio` they agree, but old recordings get reprocessed, so the modification time is kept |

The recording file itself is never rewritten afterwards, so reprocessing it later still gives the right times.
If the end falls on the next day, "翌" is prefixed to mark it.

## 8. The control layer (the menu bar app)

```mermaid
flowchart LR
    ICON["Menu bar<br/>🎙️ idle / 🔴 elapsed"]
    ICON --> START["🔴 Start recording"] --> RST["rec-start-term.sh"] --> TERM["Terminal<br/>(reuses one window for recording)"] --> RS["rec-start.sh"]
    ICON --> STOP["⏹ Stop and transcribe"] --> BG["rec-stop-bg.sh<br/>nohup, returns at once"] --> RSTOP["rec-stop.sh"] --> PA["process-audio.sh"]
    POLL["recording.sh<br/>every 2s, checks whether the<br/>recording processes in /tmp/rec-pid are alive"] -.-> ICON
```

**Why our own menu bar app** — until 2026-12 the menu was a SwiftBar plugin. SwiftBar did little here (run `recording.sh` every 2 seconds, draw what it prints, run the clicked command), but it was a third-party app in the middle of the permission chain: the macOS 27.2.1 breakage below was TCC attributing the recording to SwiftBar. Installing it also took a cask, a `defaults write` for its plugin folder, a symlink and a login item added by hand. `bin/voice-notes-menu.app` (`lib/menubar.swift`, built by `lib/menubar-build.sh`) now does those three things itself ([issue #17](https://github.com/vtakaj/voice-notes/issues/17)). The menu script did not move and still prints SwiftBar's line format, so its text stays testable from the shell and the app only has to parse the handful of parameters the script uses. It is a second bundle (`local.voice-notes.menu`) rather than part of the recording helper, because an ad-hoc signature identifies a bundle by its hash: rebuilding the helper for a menu change would make macOS ask for the microphone again. A LaunchAgent written by `voice-notes menubar start` starts it — launchd runs the executable inside the bundle directly, at login and again after a crash — and `start` removes an earlier SwiftBar plugin symlink, since two menus would both run the automatic-recording decisions below. Checked on macOS 27.2 (2026-12-11) with a stand-in menu script: the title with its colour and font, the 2-second refresh, and that the menu opens. Not yet checked on a real machine: clicking each item under the new app, and the Automation dialog for Terminal, which is now asked in the name of "voice-notes メニュー". Whether a recording started directly by this app could get the microphone without Terminal and the helper is untested; the route below is unchanged.

There are two macOS-specific traps here.

**Why it goes through Terminal** — a recording process spawned directly by SwiftBar, the menu bar app this was first built on, is a grandchild CLI and **cannot obtain microphone permission**. The first design had Terminal — a frontmost GUI app that already had microphone permission — run it, so that Terminal became the responsible process. Today the window is only where the output is shown; the permissions live on the helper app below.

**Why it goes through the helper app** — macOS 27.2.1 (2026-12-08) broke the Terminal route: TCC now attributes a command that Terminal runs on an AppleScript `do script` to the app that sent the event, SwiftBar, which has no microphone usage description, so the request fails silently (tccd: `responsible={com.ameba.SwiftBar}`, `Unknown (None)`), rec-audio dies and the ffmpeg fallback records digital zeros. Every recording between the update and the fix had a silent microphone track; the far side still recorded because SwiftBar had been granted system audio earlier. The responsible process is now **`bin/voice-notes.app`** (bundle id `local.voice-notes.helper`): a small bundle built by `lib/app-build.sh` from `lib/app-run.swift`, ad-hoc signed, `LSBackgroundOnly`, whose Info.plist carries the usage descriptions for the microphone, system audio, Apple Events and speech recognition. `lib/app-run.sh` launches it with `open -n -g -a` (`-W` when the exit code is needed) and passes the command, the settings variables found in the environment and a status file through `--args`; the executable `posix_spawn`s the command, waits, forwards SIGINT/SIGTERM/SIGHUP and writes the exit code to the status file. Launched by `open`, the bundle is attributed to itself whatever started the chain (the menu bar app, Terminal, an editor's shell, Claude Code), so each permission is asked once, in the name of "voice-notes", and `doctor` no longer has to be run from Terminal. `rec-start.sh` and `lib/rec-shots-start.sh` re-exec themselves under it unless `VN_APP` is already set; `shots-target.sh`, the wizard's audio probe and `doctor` run `win-list`, `rec-tap --probe` and the System Events check through it. The ad-hoc signature identifies the binary by its hash, so a rebuild makes macOS ask again — `app-build.sh --if-needed` rebuilds only when the source changed. `VN_APP_RUN=0` bypasses the app (the tests use it); if the app cannot be built or `open` fails, the command runs directly with `VN_APP=direct` and says so. A failed `screencapture` or `osascript` does not put the helper into the Screen Recording or Accessibility list in System Settings; only the official requests (`CGRequestScreenCaptureAccess`, `AXIsProcessTrustedWithOptions` with the prompt option) do, so `win-list --request-access` makes them, and `doctor`, the wizard's meeting-title question and the watcher's first failed capture run it through the helper.

**One Terminal window is reused** — the first version opened a new window with `do script` every time, so one piled up per recording. Now the opened window's id is remembered in `/tmp/rec-term-window` and the next run is fed into it (if it has been closed or is busy with something else, a new one is opened and remembered).
The recording process is started by `rec-start.sh` in a new session (detached from the tty with perl's `setsid`), so closing that window does not stop the recording and does not ask "do you want to terminate the process". The responsible process for the permissions is the helper app, not the window.

**Why nohup returns at once** — transcription and summarizing take minutes. Waiting would freeze the menu. Failures land in `/tmp/rec-stop.log`.

**Why PATH is written out explicitly** — called from a GUI, PATH is minimal and Homebrew's `ffmpeg` and `whisper-cli` are not found. `config.sh` sets it explicitly.
Root resolution runs before that, so `/usr/bin/readlink` and `/usr/bin/dirname` are called by absolute path.

**The locale trap** — started from the menu bar (SwiftBar then, a LaunchAgent now) the locale is `C` and multibyte characters are broken. That is why `build-whisper-prompt.sh` counts characters in Python rather than in the shell.

### Automatic recording that follows the conferencing app

The counter-measure to the most common failure of all: forgetting to start the recording. When Teams starts using the microphone, recording starts; when it stops, recording stops.

```mermaid
flowchart LR
    CC["ControlCenter<br/>the unified log behind the<br/>microphone indicator"] -->|log stream| MW["mic-watch.sh"] --> ST["/tmp/mic-watch-state<br/>present / since / updated"]
    ST --> POLL["recording.sh<br/>decides every 2s"]
    POLL -->|"present=1 and not recording"| RST["rec-start-term.sh"]
    POLL -->|"present=0 past the grace period<br/>and /tmp/rec-auto exists"| BG["rec-stop-bg.sh"]
    POLL -->|"start it when on / kill it when off"| MW
```

**Why the unified log is the signal** — to show the microphone indicator in the menu bar, macOS writes a list of "which apps are using the microphone, camera or location right now" into the unified log.

```
subsystem == "com.apple.controlcenter" AND category == "sensor-indicators"
Sorted active attributions from SystemStatus update: [[mic] ffmpeg (), [mic] Microsoft Teams (com.microsoft.teams2)]
```

It distinguishes by app, so our own recording process (ffmpeg, in that example) using the microphone is not confused with Teams.
**The list is only emitted on a change; it is not emitted periodically** (measured on macOS 26.6; see the failure story below).
Teams' own logs (under Group Containers) have no line that states the call state directly — it would have to be inferred from window-placement records, and the shape changes with Teams updates — so they are not used.
No Teams setting, no Graph API permission and no Accessibility permission is needed.

That said, the wording of this log is an undocumented Apple detail and can change with a macOS update.
If it changes, automatic starting silently stops working, so the menu shows "last signal N seconds ago" to make it visible whether the watcher is alive. Even broken, it does not affect manual recording.

**Why the decisions and the actions live in the menu script** — the watcher script only writes a state file; the decision to start or stop and the action are taken by `recording.sh`, which runs every 2 seconds.
The menu bar app already has Automation permission over Terminal, so going through the same route as a manual "start recording" raises no new permission dialog. Calling osascript from a separate launchd agent would need its own permission over Terminal, and the dialog would appear in the middle of the first meeting. The script also looks after starting and stopping the watcher, so the watcher needs no launchd plist of its own; the only LaunchAgent is the one that starts the menu bar app.

**"It has stopped using it" is judged from change events alone** — the first version assumed "the list is emitted every 10 seconds or so while in use" and had the plugin treat "no line for over 60 seconds" as not in use. In reality the list is emitted **only on a change**, and a steady call commonly stays quiet for more than a minute.
The result was that, during a meeting, every 60 + 20 seconds of grace (about 80 seconds) it repeated "stop → restoring the output device makes Teams reopen the microphone → a new line appears and it restarts" (the meeting of 2026-10-29 11:31 was split into three).
Now it stops only when it sees a line with Teams gone from the list. The line where the microphone is released is reliably emitted (it caught both the 10:25 and the 11:54 endings).

As insurance against `log stream` dropping a line, the watcher rereads the most recent line with `log show` every 5 minutes (`MIC_WATCH_RESYNC_SEC`). At startup it also reads the last line from the past 6 hours before entering the stream, so restarting the watcher during a meeting still begins at present=1.
The timer is built not with `read -t` but with a separate process feeding TICK into a FIFO, because in the bash 3.2 that ships with macOS **a `read -t` timeout and EOF both return exit code 1** and cannot be told apart (4.0 and later return above 128).
The "Filtering the log data using …" header line at the top of `log stream` contains the predicate text verbatim, so lines are matched strictly, including `update: [`.
Stopping has a 20-second grace period (`AUTO_REC_STOP_GRACE`), so a momentary break from a device switch does not split the recording.

**Exactly one watcher, and the PID file is protected from /tmp's cleaner** — the owning watcher is the one that wrote its PID into `/tmp/mic-watch-pid`, and the plugin trusts the state file only when its `wpid` matches.
But twice a second watcher started at 00:00:01 when the date changed and the old one stayed (2026-11-03, 11-08).
The cause is `/usr/libexec/tmp_cleaner` on macOS 14 and later (launchd `com.apple.tmp_cleaner`, daily at 0:00). It deletes files directly under `/tmp` whose **atime, mtime and ctime are all older than three days** (`find -atime +3 -mtime +3 -ctime +3`, the same condition as periodic's `110.clean-tmps`, embedded in the binary).
macOS does not advance atime on reads, so a PID file written once at startup is deleted on the fourth day at 0:00 even though the plugin reads it every 2 seconds (10/29 12:03 start → 11/3 0:00, and 11/3 0:00 start → 11/8 0:00, both match; the state file and the log keep being written, so they survive).
Once it is gone the plugin takes the watcher for dead and starts another, and the old one is in nobody's PID file and cannot be stopped, so two of them fought over the same temporary file `/tmp/mic-watch-state.tmp` with `mv`, producing over ten thousand `mv: rename …: No such file or directory` lines.
The time during which `wpid` matched the owner shrank, and automatic starting and stopping silently stopped working (the stand-up of 11/10).

There are three counter-measures. (1) The watcher revisits the PID file on every TICK (5 minutes) (`keepalive`). If it is the owner it `touch`es the file to freshen it (which keeps it out of tmp_cleaner's condition); if the file is gone it rewrites it; if another live watcher has become the owner, it exits. That converges on one watcher within 5 minutes even if the PID file disappears.
(2) The state file's temporary name carries `$$`, so overlapping watchers do not fight over the `mv`.
(3) A safety net in the plugin: if the `wpid` that wrote the state is alive but differs from the PID file's owner, it is treated as stray and stopped — after confirming with `ps` that the command name is `mic-watch.sh` (so that PID reuse does not kill something unrelated). This also works when a watcher from the old code has gone stray.
Verified: starting two watchers (deleting the PID file, then starting a second) converged to one within a 3-second TICK, `wpid` and the PID file stayed in agreement, and there were zero `mv` errors.
Moving the PID file to `~/.config` was an option, but the point of /tmp — that it disappears on a restart, so "if the watcher dies, no marker is left" — was worth keeping, so protecting it with `touch` was chosen instead.

**Automatic stopping only stops what started automatically** — `/tmp/rec-auto` records "this call (`call_since`) was started automatically", and it only stops when that is there. It never stops a recording you started by hand.
If you stop by hand during the same call, `call_since` matches and it does not restart.
It also does not retry within the same call when starting failed (the error is in the Terminal window).
In case the watcher is restarted during a meeting, the most recent line is taken in with `log show --last 30s` before entering `log stream`.

### Screenshots of the screen during a recording (`lib/rec-shots.sh`)

**What was taken** — only for meetings where "📸 画面のスクショ" is on in the menu, `rec-start.sh` starts the watcher detached alongside the recording (`lib/rec-shots-start.sh`, the same style as rereading the meeting name). Every `SHOT_INTERVAL` (30) seconds the watcher captures **the frontmost window alone** with `screencapture -l <CGWindowID>`, compares it against the last kept image with ffmpeg's `ssim`, and keeps it in `<BASE>_shots/<seconds since start>.png` only when it is below `SHOT_SIMILAR` (0.80).

- **Why it is normally off** — in meetings with no material (one-to-one calls, chats) it only piles up images and makes the note heavy. Like automatic recording, it is held in a marker file (`SHOTS_FLAG`) and toggled from the menu. Turning it on during a recording makes the menu script start the watcher through Terminal with `rec-start-term.sh lib/rec-shots-start.sh` (the output goes to the recording window; the watcher then re-executes itself under the recording helper, which is where the permission belongs. It is tried once per recording, so a missing permission does not keep opening Terminal windows). Turning it off stops the watcher, but what was already captured still goes into the note at stop time.
- **Why it captures per window** — capturing the whole screen catches the menu bar (the 🔴 and the elapsed time), notifications, and whatever mail or chat happened to be open and has nothing to do with the meeting. A CGWindowID cannot be obtained through System Events (AX), so `lib/win-list.swift` (`CGWindowListCopyWindowInfo`) produces the list.
- **Why the frontmost window (`SHOT_TARGET=front`, the default)** — the first version was fixed to the Teams meeting window (`meeting`). That is enough while watching someone else share, but **when you are sharing, the material does not appear in the meeting window**, and the meeting of 2026-11-30 captured nothing but participants' video. The window showing the material is in front whether you or they are sharing, so capturing the front misses less. The frontmost app is decided with `lsappinfo front`, and among that app's windows the one that `win-list` puts in front at layer 0 and at least 300×200 is taken. `win-list`'s ordering alone is not used, because windows from another Space mixed in made the "on screen" flag unreliable (Finder came first while Chrome was frontmost). The recording's own Terminal window (which is in front just after the start) is excluded by name.
- **Why the meeting-window mode (`meeting`) is kept** — deciding which window is the meeting is left to `meeting-title.sh`'s judgement (exclude the main screens and take the front). If there is no meeting window, nothing is captured. That judgement depends on the shape of Teams window names (meeting name | organization | account), so it does not work for Zoom or Meet.
  For whole-screen capture (`SHOT_TARGET=screen`) and manual capture, the menu bar height in points from `win-list --screens`, multiplied by the Retina scale, is cropped off with ffmpeg's `crop` (`sips`'s `--cropOffset` cropped nothing, as far as it was tried).
- **Why a picked window (`window`) was added** — `front` follows whatever is in front, so when the user reads mail or chats during the meeting those windows are captured and the material is not. The request (issue #14) was to choose, when turning screenshots on, between the whole screen and one of the windows open at that moment. The choice lives in the settings file as `SHOT_TARGET=window` plus the window's app name, title and `CGWindowID` (`SHOT_WINDOW_*`), written by `bin/shots-target.sh window <id>`. A `CGWindowID` only lives as long as the window, so the watcher resolves the three in order: the id (while the same app still owns it), then a window of that app with the same title, then that app's frontmost window — a browser whose tab changed its title is still followed, and the log says which rule matched. If none matches, that round is skipped, as with `meeting`.
  The list of windows in the menu comes from `shots-target.sh --list` (the watcher's `win-list` filter: layer 0, at least 300×200, not the recording's Terminal; plus the system's panel services, whose owner ends in "Service" or is the AutoFill panel). The plugin runs it every 2 seconds with `VN_APP_RUN=0`, directly under the menu bar app rather than through the recording helper, so that no app is launched on every refresh. The menu bar app deliberately has no screen-recording permission, so `kCGWindowName` is empty there and the menu shows app name and size, the windows on screen first and those on another Space or minimised after; the "Terminal で" entry opens `shots-target.sh --pick` through `rec-start-term.sh`, where the titles are readable. Picking a window from the menu stores its title too, so the fallback by title works even when the menu could not display it. The "撮る対象" parent line carries a no-op action (`bash=/usr/bin/true`): SwiftBar 2.1.1 greys out an actionless submenu parent, for the rest of its run, as soon as a refresh changes its title or the number of its children ([swiftbar/SwiftBar#512](https://github.com/swiftbar/SwiftBar/issues/512), [#515](https://github.com/swiftbar/SwiftBar/issues/515); fixed only in the 2.1.2 betas), and this parent changes both whenever the target is switched or a window opens or closes. A parent with an action is not affected, which is also why the "📸 画面のスクショ" toggle above it never was. Our own menu bar app does not have this problem; the no-op action is kept so that the script still works under SwiftBar.
  The watcher rereads `SHOT_TARGET` and `SHOT_WINDOW_*` from the settings file before every automatic capture (`vn_config_get`, a few lines of file), so a change made from the menu during a recording applies from the next capture without restarting the watcher. Only values the file defines are reread; a value that came from the environment stays until the file names it.
- **Why only what changed is kept** — keeping everything every 30 seconds gives 120 images an hour, with the same slide over and over. They are compared by SSIM after shrinking to 256×144 greyscale. On a synthetic text slide, a small moving video gave 0.98 and a slide change 0.76, so the first version used 0.90 — but a real Teams window (participants' video only) came out at 0.84–0.90 from video jitter and kept 33 images in 30 minutes. A change of material was 0.65–0.76, so the threshold was lowered to 0.80.
- **Manual capture is only a signal** — the menu's "📸 画面を撮る" (`bin/rec-shot.sh`) only touches `/tmp/rec-shot-now`; the watcher does the capturing. That avoids giving the menu bar app "screen recording" permission (the same thinking as keeping microphone permission on the recording helper rather than on the menu), and it captures after the menu has closed. Manual captures are always kept, without the similarity check (`…m.png`).
- **⌘⇧3/4 screenshots are picked up too** — a human knows best which screen is worth showing. After stopping, `collect-shots.sh` takes files from the standard macOS location (`defaults read com.apple.screencapture location`) whose modification time falls inside the recording and whose Spotlight `kMDItemIsScreenCapture` is set, as `…u.png`. The originals are not deleted.
- **Permissions** — both `screencapture` and `kCGWindowName` need "screen recording" permission. The watcher runs under `bin/voice-notes.app`, so it is granted to that app ("voice-notes" in System Settings). Without it, `screencapture` fails with `could not create image` and every window title comes back empty. It notifies once for that recording and then stays quiet. Recording is unaffected.
- **Cleanup** — `<BASE>_shots/` is deleted along with the wav by `cleanup-recordings.sh`. Images put into a note are not lost, because a copy lives in the vault (`media/voice-notes/<recording id>/`).

### Guarding against forgetting to stop

At 90 minutes the elapsed time turns ⚠️ and at 180 minutes 🚨, with a notification shown once when a threshold is crossed (showing it every time would be noise, so a marker is left in `/tmp/rec-warned-<minutes>`).
Stopping the recording clears the markers.

### Clearing out old recordings

Even at 16 kHz mono, an hour of wav comes to 230 MB across mic and sys. Recording meetings every day means 2–3 GB a week and over 5 GB in two, and left alone it fills the disk. The transcript stays in the vault, so the wav is only needed when you change whisper settings or a dictionary and reprocess.
So `bin/cleanup-recordings.sh` deletes recordings that are "transcribed and older than `REC_KEEP_DAYS` (7 days)".

- **The menu script is what calls it** — rather than adding launchd or cron, the script that already runs every 2 seconds checks whether a day has passed, from the modification time of `~/.config/voice-notes/cleanup-last`, and throws it into the background with `nohup` (the same style as starting the watcher). The menu bar app is always running when you record from it, so the cleanup runs whenever recordings accumulate.
- **The date comes from the file name** — a modification time shifts on a copy or a reprocess. The same reason `process-audio.sh` takes the note's date from the recording's file name.
- **"Transcribed" is matched by file name** — `process-audio.sh` writes `transcripts/YYYY-MM-DD_HHMM_<title>.md`, so `YYYY-MM-DD_HHMM` is built from the recording id and anything starting with that prefix counts as done.
- **Untranscribed ones are treated separately** — there is no way to tell a failure from a silent skip, so past the deadline they are merely reported as held, and deleted at `REC_KEEP_DAYS_UNPROCESSED` (60 days). That leaves room to notice a failure and reprocess, without accumulating forever.
- **What it does not touch** — subfolders, names not in `YYYYmmdd-HHMMSS` form, and the file being recorded (`/tmp/rec-current`). So that things placed by hand for an experiment are not swept up.
- **It does not run away if it dies partway** — `cleanup-last` is touched as it starts, so dying midway does not have the menu script calling it again every 2 seconds.

## 9. Problems encountered, and the counter-measures

| Symptom | Cause | Counter-measure |
|---|---|---|
| Entirely silent (intermittently) | The aggregate device dies at startup | Move to one process per device |
| Neither your voice nor theirs | The multi-output's primary is Bluetooth | Make BlackHole the primary |
| Faint and quiet (-69 dB) | BlackHole's volume slider is low | Put the slider at maximum |
| "お疲れさまです" over and over | whisper's repetition-loop hallucination | Thresholds plus deduplication plus `noise.tsv` |
| The speaker ordering breaks | VAD pulls a segment's start time earlier | VAD off by default |
| Almost all content lost | The initial prompt sends whisper into a runaway | Initial prompt off by default |
| `[K` mixed into the note | Control codes from `ollama run` | Move to Ollama's HTTP API |
| Hallucinations appended even over silence | No guard | The silence guard (peak < -50 dB) |
| The summary's second half is missing | A local LLM omits or stops midway | Validate completeness and regenerate |
| Content cut off in a long meeting | A fixed num_ctx truncates the input | Decide it automatically from the length |
| The summary is roundabout and hard to read | A local LLM's style (passives, nominalizations, metaphors) | Polish with Claude's yomiyasu, reverting on failure |
| Other people's tasks in your to-do list | dataview picks up the checkboxes | Strip the checkboxes |
| Your own tasks filed as "waiting on them" | The LLM reads your name as a third party | `me.txt` |
| The note is buried in transcript | The full text was written into the note directly | Split out into `transcripts/` |
| The LLM picks no tags at all | gemma4's thinking uses up the output budget, leaving an empty response | `think: false` for tag selection |
| Nothing works when run from the GUI | Minimal PATH / microphone permission / locale | Set PATH explicitly, go through Terminal, process in Python |
| Your own voice is missing from every recording started from the menu (from macOS 27.2.1) | TCC attributes a command Terminal runs on SwiftBar's `do script` to SwiftBar, which cannot obtain microphone permission | Run the recorders under `bin/voice-notes.app`, a bundle that is its own responsible process |
| Terminal windows pile up with every recording | A new one was opened with `do script` every time | Remember one recording window by id and reuse it |
| The recording is a tenth shorter than elapsed / words drop / mic and sys drift | ffmpeg's avfoundation input loses audio buffers | Replace the recorder with `rec-audio` |
| The far side's remarks appear as "自分" too | Speaker audio bleeds into the microphone | Drop mic text matching a far-side segment from the same stretch (only on speakers) |
| The recordings folder fills the disk | There was no mechanism to delete wavs | The menu script deletes transcribed recordings older than 7 days, once a day |
| Two back-to-back meetings' transcripts get mixed, or one disappears | Two stop runs overlapped and fought over shared work files (/tmp/rec-seg-* and others) | process-audio.sh waits for the previous run to finish (/tmp/rec-process.lock) |
| Figures and items discussed on screen are missing from the summary | The transcript holds nothing from the screen | Capture the meeting window during the recording, have the LLM write out the material, and fold it into the summary |
| The "material / no material" judgement on an image cannot be read | The model skips the heading line and starts from the body | Pin the JSON type with Ollama's `format` |
| At 0:00 two microphone watchers appear and automatic recording silently stops | macOS's `tmp_cleaner` deletes `/tmp/mic-watch-pid` after three untouched days (reads do not advance atime) | The watcher touches, rewrites or stands down from the PID file every 5 minutes. The plugin also stops strays |

## 10. Current weak points

- **A screen with only participants' video is sometimes judged "has material"** — on a synthetic image of coloured tiles with name labels, gemma4 answered `has_material=true` and wrote the names out. How it judges a real Teams screen (faces on video) is unverified.
  Automatic capture keeps only what looks different, so a run of video-only screens will not accumulate, but one can get in.
  If it bothers you, set `SHOT_INTERVAL=0` and collect only manual and ⌘⇧ screenshots
- **Whether a meeting window on another Space can be captured is unverified** — `win-list` lists windows on other Spaces too (on screen = 0), but whether `screencapture -l` can capture them has not been tried. If it cannot, that round is simply skipped
- **A "popped out" screen-share window is not followed** — selection is by the meeting window's name
- **A popped-out Teams chat window is taken for a meeting window** — its name lines up in the same form as a meeting's ("chat name | channel name | organization | account"), so it passes `meeting-title.sh`'s test (not a main screen, therefore a meeting). In a real test "(EXT)川崎車両_efTIP_Fastener開発 | Fastener開発 | …" was selected (2026-11-27). Meeting-name detection has the same weakness.
  During a meeting the meeting window comes to the front, so the real harm should be small, but recording with a chat window left open can keep capturing that instead

- **A colleague remembered through Teams may go unnamed in an in-person meeting** — mic-side separation (`DIARIZE_MIC`) now splits into 自分, 話者A, …. But a colleague's voice picked up from across a room may not match the characteristics learned through Teams (in the in-person meeting of 11/19, all three scored under 0.6 against everyone; they may simply have been people it did not know — unverified).
  Teaching it from the in-person recording with `話者A=name` should cover it, but that has not been tried
- **The macOS recognizer sometimes drops utterances** — one recording came back about 20% shorter than whisper's (above). What it tends to drop is not yet understood
- **Bleed removal relies on text** — a passage the far side's transcription skipped, and short backchannels, survive under "自分" even when they are bleed. Judging by audio would remove them, but that has not been done
- **`suggest-corrections.sh` and `refix-notes.sh` do not work** — they assume the old note format. See "Known issues" in usage.md
- **`corrections.tsv` is not applied** — likewise

## 11. Design for making this usable by other people (2026-12)

The author's personal tool was made installable and usable on colleagues' Macs. The contract (variable names, file names, command names) and the alternatives considered are in [distribution-design.md](distribution-design.md); the user-facing explanations are in [the home page](index.md), [install.md](install.md), [usage.md](usage.md) and [config.md](config.md).

- **The UI was SwiftBar, and is now our own menu bar app** — the first decision kept SwiftBar, because a native app that holds the permissions needs signing and notarization, and kept the plugin thin to leave room. The room was used in 2026-12 (section 8): the menu bar app is built on the user's Mac and signed ad hoc, like the recording helper, so nothing has to be notarized, and the plugin stayed as the script that prints the menu
- **Distribution is `install.sh`** — clone from GitHub into `~/.local/share/voice-notes`, then `brew bundle` (ffmpeg, jq, switchaudio-osx), build the swift helpers and the menu bar app, symlink `~/.local/bin/voice-notes`, and go on to `voice-notes setup` (a nine-step wizard). Homebrew is never installed unasked. BlackHole and Ollama are installed only when chosen in the wizard
- **A hierarchy of settings** — environment variables > `~/.config/voice-notes/config.sh` (written by `voice-notes config set`) > the defaults in the repository's `config.sh`. Dictionaries, profiles and templates live in `VN_USER_DATA` (`~/.config/voice-notes/` by default), and the repository's `data/` holds shipped material only (`vn_user_file` / `vnpaths.user_file` look in the user's location, then `data/`). `VAULT`'s default is empty, and an empty value stops processing and prompts for setup
- **Summary templates** — the front matter of `templates/<name>.md` (`sections`, `task_table`, `title`) drives both the summary's validation and the polishing instructions. `data/summary-prompt.txt` became `data/templates/minutes.md`. Industry and role are inserted from `profile.txt` into `{{PROFILE}}`
- **The LLM layer** — unified in `lib/llm.py` (`ollama` / `openai` / `anthropic`, plus an OpenAI-compatible base URL). Networking is `urllib` alone. API keys come from the environment or the keychain. Polishing is `POLISH=off|api|claude-cli` (off by default for new users). Real traffic to anthropic / openai has only been checked with the call substituted in tests; it is unverified against the real APIs
- **Output** — `lib/write-notes.sh` writes the four combinations of `OUTPUT_TARGET=obsidian|folder` × `OUTPUT_LAYOUT=daily|meeting`. Folder names come from `NOTES_*_DIR`
- **Tap recording** — the far side is recorded with a Core Audio process tap (`SYS_CAPTURE=tap`, the default), and BlackHole has been demoted to the fallback (`blackhole`). Without permission it falls back in the order ScreenCaptureKit, BlackHole, microphone alone. That it records when launched from an app that has the permission is measured. Whether Terminal.app gets the dialog is unverified (section 2, "Recording without BlackHole")
- **State files (/tmp)** — left as they are in v1 (moving to `$TMPDIR` with an exclusive lock is a separate task)
