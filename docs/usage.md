# Features in detail

A fuller account than "Everyday use" on the home page. Every setting is listed in [config.md](config.md); the reasoning behind the design is in [architecture.md](architecture.md).

`bin/` and `lib/` in this document are relative to the repository (`~/.local/share/voice-notes` if you installed with `install.sh`).
To run things by hand, move there first.

```sh
cd ~/.local/share/voice-notes     # or wherever you cloned it, if you work from the clone
```

The common ones are also reachable through the `voice-notes` command (`voice-notes start` / `stop` / `process <recording>`).

## How processing flows

```
🎤 Microphone ──────────┐                                                        ┌→ Date note (summary)
                        ├→ rec-audio / rec-tap → speech-ja → LLM → polish ───────┤
🔊 What the Mac plays ──┘     (record)        (transcribe)  (summarize) (optional) └→ transcripts/….md (full transcript)
   (tap)
```

- Your voice comes from the microphone, the far side from "what the Mac plays" (`SYS_CAPTURE=tap`, the default; BlackHole is not needed).
  The two are transcribed separately, so **speakers split into "自分" (me) and "相手" (them)**.
- The far side is then split by voice characteristics into 相手A, 相手B, … (`DIARIZE=1`, the default). Without the setup (`bin/setup-diarize.sh`), everyone stays 相手.
- Tell it once that "相手A in this recording is Kawachi" (`bin/name-speakers.sh`) and the note's labels become real names, and that voice is remembered.
  In later meetings a similar voice gets the name from the start. When in doubt, leave it unnamed as 相手A.
- For an in-person meeting (the people with you also reach your microphone, and the far side is silent) the mic side is split by voice too, writing 自分, 話者A, 話者B, … (`DIARIZE_MIC=auto`, the default).
  "自分" only appears once you have taught it your own voice (`bin/diarize-mic.sh` → `bin/name-speakers.sh … 話者A=自分`). Until then you are just one of 話者A, B, ….
- Transcription uses the macOS 26 speech recognizer (`ASR_ENGINE=apple`), because whisper.cpp would run away repeating the same sentence over silence, losing real speech with it. `ASR_ENGINE=whisper` switches back (you install whisper-cli yourself).
- The summary is written by `SUM_PROVIDER`'s LLM (Ollama on this Mac by default), following the template (`SUM_TEMPLATE`).
- The full-transcript note carries **tags** chosen from the summary (project, customer, topic, kind of meeting).
  Which tags are allowed is decided by the dictionary `~/.config/voice-notes/tags.tsv`.

### What leaves the machine

- Recording, transcription (the macOS speech recognizer) and speaker separation (pyannote) all run inside the Mac.
- With `SUM_PROVIDER=ollama` (the default) so does the summary. **Choosing `anthropic` or `openai` sends the full transcript, the summary, the tag candidates and the glossary and profile text to that API** (and the screen images too, with `SHOT_DESCRIBE=1`).
- `POLISH=claude-cli` sends the summary body to Anthropic. `POLISH=api` sends to the same place as `SUM_PROVIDER`.

## Recording

Day to day you only start and stop. Everything from transcription to writing the note happens in the background.

1. Menu bar 🎙️ → "🔴 録音開始" (a Terminal window opens and recording starts inside it)
2. Hold the meeting
3. "⏹ 停止して文字起こし" → the icon returns within seconds, processing runs in the background, and a notification arrives

While recording, the icon is 🔴 with the elapsed time. It becomes ⚠️ at 90 minutes and 🚨 at 180, and a notification about having forgotten to stop is shown once.

You do not need to change the speaker output of your conferencing app (`SYS_CAPTURE=tap` takes the audio before the output device).
Only people who chose `SYS_CAPTURE=blackhole` need to point the app's speaker at the system default or at a multi-output device containing BlackHole.

### When the far side is not recorded

Every time recording starts, `bin/rec-tap --probe` checks whether "what the Mac plays" can be captured.

1. If a process tap works ("system audio recording" permission), it is used.
2. Without that permission, ScreenCaptureKit is tried ("screen recording" permission). If you granted the recording helper "voice-notes" screen recording for the screenshot feature, this works.
3. If neither works, BlackHole is used when it is installed, and otherwise only the microphone is recorded (recording is not stopped).
   In that case a notification tells you to allow voice-notes under System Settings > Privacy & Security > Screen & System Audio Recording.

Granting permission the first time does not help that recording (the far side arrives from the next one).
The recorders run under the helper app `bin/voice-notes.app`, so the dialog is asked in the name of "voice-notes", whichever terminal or menu started the recording (see "Why it goes through the helper app" in [architecture.md](architecture.md)).

### Not recording your own microphone

For a meeting you only listen to, a webinar, or when you do not want your muted muttering in the note,
start with "🔴 録音開始（マイクなし）". Your microphone is never opened and only the far side (what the Mac plays) is recorded, so the note has no "自分" lines. The menu shows "🎤 マイクなし" while recording.

- **Muting yourself in Teams has no effect on this recording.** Teams merely stops sending your audio to the others; it does not stop the Mac's microphone. voice-notes opens the microphone device directly, so a normal "🔴 録音開始" transcribes what you say while muted as "自分".
- By hand: `voice-notes start --no-mic` (the environment variable `REC_MIC=0` does the same).
- Automatic recording (the one that follows Teams) still records both.

### Recording Teams meetings automatically

Turn on "🤖 Teams 会議の自動録音" in the menu and recording starts the moment Teams takes the microphone, then stops 20 seconds after it lets go and moves on to transcription. A notification is shown on each start and stop.

- Detection uses the macOS unified log (the list of which app is using the microphone, which Control Center writes in order to show its microphone indicator). Nothing has to be set or granted on the Teams side.
- Muting in Teams leaves the microphone open, so recording does not break.
- The microphone also opens on the pre-join screen, so recording begins a few seconds before you enter.
- **Only recordings that started automatically stop automatically.** A recording you started by hand is still stopped by hand.
  If you stop by hand in the middle of a call, it does not restart for that call.
- Add apps with `AUTO_REC_APPS` (bundle ids, space-separated). Zoom is `us.zoom.xos` (the "optional features" step of `voice-notes setup` can add it too).
- The menu bar app looks after the watcher (starting it when on, stopping it when off). Quitting it (the last item of the menu, or `voice-notes menubar stop`) also stops automatic recording. The on/off marker is the presence of `~/.config/voice-notes/auto-rec`, which survives a restart.

```sh
bin/auto-rec-toggle.sh on|off|status   # toggle without the menu
bin/mic-watch.sh                       # run just the watcher by hand (state appears in /tmp/mic-watch-state)
```

## Using the meeting name as the heading

When recording starts, the name of the Teams meeting window is read and used as the note's heading and as the transcript's file name (whether you started by hand or automatically). If it cannot be read, a title is generated from the summary.

- What is read is the items in the Teams "Window" menu. A meeting window is listed as "meeting name | organization | account", so the last two are dropped. Main-screen windows ("Chat | …" and so on) are excluded by screen name (`TEAMS_MAIN_PAGES`).
- With two or more meetings open, the frontmost one wins; if that still does not decide it, the title comes from the summary.
- In a one-to-one call, the other person's name becomes the meeting name.
- The pre-join screen prefixes the name with "会議への参加 |", which is stripped (`TEAMS_TITLE_PREFIXES`). Recording started before you enter therefore gets the same name as after.
- **The recording helper "voice-notes" needs "Accessibility" permission** (System Settings > Privacy & Security > Accessibility, turn on voice-notes), because recording starts under `bin/voice-notes.app`. The first time, a dialog also asks to let voice-notes control System Events; allow it (to change it later: System Settings > Privacy & Security > Automation).
  Without it, the same names are read from the window list, which needs the helper's "Screen Recording" permission instead. If neither is granted, a notification says so, voice-notes is put in the Accessibility list, and rereading continues, so turning it on during the recording can still attach the name. The recording itself is not affected.
- If nothing is found right after recording starts (you are not in the meeting yet and the window names are not in place), it rereads every 15 seconds for as long as recording continues (`MEETING_TITLE_RETRY_SEC`, up to `MEETING_TITLE_RETRY_MAX`=900 seconds). A notification is shown once it succeeds. It does not read after stopping, because an automatic stop happens when the meeting window has already closed.
- What was read and what was concluded is kept in `/tmp/rec-meeting-title.log` (`MEETING_TITLE_LOG`). If a meeting name is missing, look there first.
- If you would rather not grant the permission: `voice-notes config set MEETING_TITLE 0`.

```sh
lib/meeting-title.sh --debug      # what can be read right now, and what it concludes
bin/teams-windows.sh --watch      # print every Teams window name, each time one changes (for investigation)
tail /tmp/rec-meeting-title.log   # per-recording results and the progress of rereads
```

## Keeping screenshots of the screen during a recording

For meetings held around a document, the material shown on screen can be kept alongside the recording and embedded in the transcript note.
Leave it off normally and turn on "📸 画面のスクショ" in the menu only for the meetings that need it (the marker is `~/.config/voice-notes/shots`; it survives a restart, and turning it on mid-recording starts capturing from that point).

- When it is on, `lib/rec-shots.sh` runs in the background from the start of the recording and captures **the frontmost window alone** every 30 seconds (`SHOT_TARGET=front`, `SHOT_INTERVAL`). A capture is kept in `~/recordings/<recording id>_shots/` only when it looks different from the last one kept (SSIM below `SHOT_SIMILAR`=0.80). Participants' video merely moving does not keep one.
- The frontmost window is captured because **when you are the one sharing, the material does not appear in the Teams meeting window**. When you are watching someone else share, that Teams window is frontmost, so the same rule captures it. The same holds for Zoom, Meet, and in person. `SHOT_TARGET=meeting` (fixed to the Teams meeting window) and `screen` (the whole display, with the menu bar cropped off) are also available.
- **To capture something other than the frontmost window, pick it under "撮る対象" in the menu**, below "📸 画面のスクショ": the whole screen, the Teams meeting window, or **one of the windows open right now** (`SHOT_TARGET=window`). The menu bar app has no screen-recording permission and cannot read window titles, so that list shows each window as its app name and size, the ones on screen first; "ウィンドウ名を見て選ぶ（Terminal で）" opens a numbered list with the titles in Terminal (`bin/shots-target.sh --pick`). The choice is written to the settings file, so it stays until you change it, and a change made during a recording applies from the next capture. If the picked window is closed, the watcher looks for a window of the same app with the same title, then for that app's frontmost window, and logs which one it took.
- Because it captures per window (`screencapture -l`), **neither the menu bar nor its 🔴 appears**.
- To keep what is on screen right now, use "📸 画面を撮る（まとめに入れる）" in the menu. The menu only sends a signal; the watcher does the capturing, after the menu has closed.
- **Standard macOS screenshots taken with ⌘⇧3/4/5 during the recording are also collected on stop** (only for recordings where this is on). The location is read from `defaults read com.apple.screencapture location` (default ~/Desktop).
- Images are stored under `$VAULT/media/voice-notes/<recording id>/` and embedded with timestamps at the end of the transcript note under "## 画面に出た資料" (or in the summary note when `OUTPUT_TRANSCRIPT=0`). The count is added to the "文字起こし:" line in the date note.
- **To fold the material's content into the summary too, set `SHOT_DESCRIBE=1`.** After stopping, `lib/describe-shots.py` has an image-capable LLM (`SHOT_PROVIDER` / `SHOT_MODEL`, the same as the summary by default) write out what each image shows (10–30 seconds per image) and inserts it into the transcript at the matching time as a `[12:34 画面] …` line before summarizing. Screens that only show participants' video are discarded as "no material". This is off by default, because it makes post-stop processing long. With an API provider, the images are sent too.
- **The recording helper "voice-notes" needs "screen recording" permission** (System Settings > Privacy & Security > Screen & System Audio Recording, turn on voice-notes). Without it, one notification appears right after recording starts and no screenshots are taken for that recording (recording itself proceeds normally).

```sh
bin/shots-toggle.sh on|off|status                     # toggle without the menu
bin/shots-target.sh screen                            # what to capture: front / screen / meeting, or window <id> (ids from --list or bin/win-list)
bin/shots-target.sh --pick                            # pick one of the open windows from a numbered list (in Terminal, where titles are readable)
tail /tmp/rec-shots.log                               # what was captured and what was discarded
SHOT_DESCRIBE=1 voice-notes process ~/recordings/20261130-090005   # reprocess, folding the material into the summary
lib/describe-shots.py ~/recordings/20261130-090005_shots --stats    # just the image descriptions (they accumulate in desc.tsv; --force redoes them)
SHOTS_TEST=front lib/rec-shots.sh ~/.cache/voice-notes/t/20260101-000000  # capture the frontmost window once without recording (to check permissions; screen / meeting / window also work)
bin/win-list | awk -F'\t' '$4==0 && $9!=""'          # on-screen windows and their titles (empty titles mean no screen-recording permission)
```

## Separating and naming speakers

```sh
bin/setup-diarize.sh                  # prepare the Python environment and models for speaker separation (once; about 1 GB, needs a Hugging Face account)
bin/name-speakers.sh 20261110-140049 A=Kawachi B=Somi      # say who 相手A and 相手B were (preview only; --apply writes it)
bin/diarize-mic.sh 20261119-085936                          # split only the mic side by voice and show seconds per speaker (the step before teaching it your voice)
bin/name-speakers.sh --apply --voice-only 20261119-085936 話者A=自分   # learn your own voice; from then on "自分" is labelled in in-person meetings
```

The "optional features" step of `voice-notes setup` can run `bin/setup-diarize.sh` for you.
Once it is ready: `voice-notes config set DIARIZE 1`.

## Opening notes

- "📝 最後のノートを開く" in the menu — the note written last (`~/.config/voice-notes/last-note`)
- "📝 今日のノートを開く" in the menu — today's date note (shown only when `OUTPUT_LAYOUT=daily`)

```sh
bin/open-note.sh                      # the note written last
bin/open-note.sh --today              # today's date note (--today 2026-10-21 for that day)
bin/open-note.sh --print              # print what would be passed to open (a URI or a path) instead of opening
```

With `OUTPUT_TARGET=obsidian` it opens `obsidian://open?path=…`; with `folder`, the default application.
The old name `bin/open-daily-note.sh` remains as a wrapper that calls `open-note.sh --today`.

## Clearing out old recordings automatically

An hour-long meeting produces about 230 MB of wav across mic and sys, and left alone this eats the disk. The transcript stays in `$VAULT/transcripts/`, so the wav is only needed if you reprocess.
So **transcribed recordings older than 7 days are deleted automatically**.

- The menu bar script calls `bin/cleanup-recordings.sh` in the background once a day. You can also run it now from "🧹 古い録音を片付ける" in the menu, which shows the last result underneath.
- "How old" is decided from the file name (`YYYYmmdd-HHMMSS`). "Transcribed" is decided by whether a file beginning with the same timestamp exists in `$VAULT/$NOTES_TRANSCRIPT_DIR/`.
- Recordings with no transcript (processing failed, or they were skipped as silent) are not deleted but reported as held, and deleted once they are older than 60 days. `--dry-run` shows what is being held.
- Only recording files directly under `$REC_DIR` are deleted. Subfolders, differently named files, and the recording in progress are left alone.
- What was deleted and when is kept in `~/.config/voice-notes/cleanup.log`.
- Nothing happens at all while `VAULT` is unset.

```sh
bin/cleanup-recordings.sh --dry-run   # only show what would be deleted
bin/cleanup-recordings.sh             # delete now
REC_KEEP_DAYS=14 bin/cleanup-recordings.sh  # keep 14 days, just this once
```

To change the number of days: `voice-notes config set REC_KEEP_DAYS 14` (0 stops the cleanup).

## Running things by hand

```sh
voice-notes start                     # start recording (bin/rec-start.sh)
voice-notes start --no-mic            # start without your microphone, recording only the far side
voice-notes stop                      # stop, then transcribe → summarize → write the note (bin/rec-stop.sh)
voice-notes menubar start             # put 🎙️ in the menu bar, now and at every login (stop removes it, status says whether it is there)
voice-notes process ~/recordings/20261021-130000   # reprocess an existing recording (bin/process-audio.sh)
ASR_ENGINE=whisper voice-notes process ~/recordings/20261021-130000   # reprocess with whisper to compare (needs whisper-cli)
ASR_LANG=en voice-notes process ~/recordings/20261120-140034      # reprocess an English meeting: transcript and summary both in English (see "Meetings in English")
SUM_TEMPLATE=oneonone voice-notes process ~/recordings/20261120-140034   # summarize again with another template

cat transcript.txt | lib/fix-transcript.py --stats   # just the hallucination and repetition removal
cat transcript.txt | lib/summarize.py --stats        # just the summary
lib/summarize.py --list-templates                    # list the templates
cat summary.md | lib/polish-summary.py --stats       # just the polish (following the POLISH setting)
lib/llm.py --ping                                    # can the summarizing LLM be reached
lib/terms.py                          # list the glossary
lib/terms.py --prompt                 # the text inserted into the summary instructions
cat summary.md | lib/tags.py --pick --title TITLE --stats   # just the tag selection
lib/tags.py                           # list the tag dictionary
lib/tags.py --candidates              # tags not in the dictionary, most frequently proposed by the LLM first
bin/retag-notes.sh                    # re-tag past transcript notes (preview; --apply writes)
bin/dedup-notes.sh --since=2026-10-26 # drop bleed duplicates from past transcript notes (preview; --apply writes)
```

`~/.local/bin/voice-notes` is a symlink made by install.sh. If `~/.local/bin` is not on PATH, add `export PATH="$HOME/.local/bin:$PATH"` to `~/.zshrc` as install.sh tells you.

## Summary templates

A template is one `.md` holding both "the order of the summary's sections" and "the instructions to the LLM".

| Name | Display name | Sections | Task table |
|---|---|---|---|
| `minutes` (default) | 議事録 | 概要／議題ごとの詳細／決定事項／タスク／未決・要確認事項 | タスク |
| `oneonone` | 1on1 | 近況／相談・課題／フィードバック／次回まで | 次回まで |
| `sales` | 商談 | 顧客の状況／課題／提案／次のアクション | 次のアクション |
| `lecture` | 講演・ウェビナー | 要点／学び／疑問 | none |
| `simple` | シンプル | 概要／要点／ToDo | none |

Three ways to switch.

- Pick from the "📝 要約テンプレート" submenu in the menu (it applies from the next recording)
- `voice-notes config set SUM_TEMPLATE oneonone`
- Just once: `SUM_TEMPLATE=oneonone voice-notes process ~/recordings/<recording id>`

Writing your own:

```sh
voice-notes templates new teirei --from minutes   # creates ~/.config/voice-notes/templates/teirei.md
${EDITOR:-vi} ~/.config/voice-notes/templates/teirei.md
voice-notes templates check teirei                # validate the front matter
voice-notes config set SUM_TEMPLATE teirei
```

The front matter (it is parsed with the standard library, so only `key: value` and `- item` lists):

```markdown
---
name: 議事録                  # the name shown in the menu and listings
description: 会議の議事録。…   # the description shown in listings
sections:                     # the summary's ### headings; the summary is checked for all of them and regenerated if any is missing
  - 概要
  - タスク
task_table: タスク            # validate this section as a three-column table of task / owner / due date (omit it to skip the table check)
title: true                   # require a "タイトル: …" first line (false means no title is generated)
---
(everything below is the instruction to the LLM)
```

Placeholders you can use in the body: `{{PROFILE}}` (the contents of profile.txt), `{{ME}}` (a "this is what you are called" sentence built from me.txt), `{{TERMS}}` (the glossary), `{{SECTIONS}}` (the `### name` headings laid out).
For the same name, `~/.config/voice-notes/templates/` wins over the shipped `data/templates/`.

## Industry and role (profile)

This tells the summarizing LLM what kind of work you do, so it reads misheard everyday words in the context of your job (for an engineer, 補修 → 保守, 可動 → 稼働, for instance). It is free text in `~/.config/voice-notes/profile.txt`, and it fills `{{PROFILE}}` in the template.

```sh
voice-notes profiles list              # it-engineer / sales / consulting / manufacturing / backoffice / general
voice-notes profiles show sales
voice-notes profiles use sales         # copy it into profile.txt (the current contents move to profile.txt.bak)
${EDITOR:-vi} ~/.config/voice-notes/profile.txt   # add whatever fits your own work
```

## Meetings in English

`ASR_LANG=en` transcribes in English, and the summary follows: `SUM_LANG` (the language of the summary, its title, the tag prompt and the polished text) defaults to `ASR_LANG`, so one variable is enough for a one-off.

```sh
ASR_LANG=en voice-notes process ~/recordings/20261204-140023   # this one meeting, transcribed and summarized in English
voice-notes config set ASR_LANG en                             # every meeting from now on
voice-notes config set SUM_LANG en                             # keep Japanese transcription but write English summaries
```

Or let it decide per recording: `voice-notes config set ASR_LANG auto`. The meeting name is tried first (`English` or `英語` in it means English, `日本語` or `Japanese` means Japanese; the patterns are `ASR_LANG_EN_TITLES` / `ASR_LANG_JA_TITLES`). Otherwise the far side's audio is transcribed once in Japanese, which takes a few seconds, and the share of Latin letters decides: an English meeting read as Japanese comes out as a mix of Latin fragments and katakana, around 90% letters, while a Japanese meeting with English jargon stays around 10–20% (`ASR_LANG_AUTO_LATIN`, default 0.4). With `ASR_ENGINE=whisper` the `auto` is handed to whisper itself. Either way the summary follows the detected language. Detection is per meeting, not per utterance: a meeting that switches language mid-way is still transcribed in one language, and the other language's sentences come out garbled.

What changes with `SUM_LANG=en`:

- **Templates** — `data/templates/<name>.en.md` is used instead of `<name>.md`. All five shipped templates have an English twin with English section names (`Overview` / `Discussion by topic` / `Decisions` / `Tasks` / `Open questions` for `minutes`) and a `| Task | Owner | Due |` table. Lookup order: `~/.config/voice-notes/templates/<name>.en.md` → `data/templates/<name>.en.md` → `<name>.md` in the same two places, so a template of your own without an English twin is used as it is. `voice-notes templates list` does not show the twins as entries of their own; `templates show` and `templates new --from` pick the twin while `SUM_LANG=en`.
- **Profile** — `profile.en.txt` beside `profile.txt`, if you have made one (`SUM_LANG=en voice-notes profiles use it-engineer` writes it). If `profile.txt` is an unchanged copy of a shipped preset, that preset's English twin is used. Otherwise the Japanese text goes into the English prompt, which the LLM copes with.
- **Prompts** — the glossary block, the "how you are addressed" block, the title and tag prompts, the screenshot descriptions (`SHOT_DESCRIBE=1`) and the polishing instructions (`data/polish-prompt.en.txt`; with `POLISH=claude-cli`, a plain English instruction instead of `/yomiyasu`) are English. A title may run to 60 characters instead of 20.
- **Validation** — the checks that make a summary regenerate (a missing section, a truncated last line, a task table that is not three columns, a vague owner such as "the team") understand both languages, and `None` / `TBD` take the place of なし / 未定.

What does **not** change, which is the second half of [issue #6](https://github.com/vtakaj/voice-notes/issues/6): the speaker labels in the transcript (自分, 相手A, 話者A, 画面), the note's headings and the tags written to it, the CLI output and the menu. The English templates explain the labels to the LLM, so they do not leak into the summary. Your dictionaries (`terms.tsv`, `tags.tsv`, `me.txt`) are used as they are in either language.

## Polishing

`POLISH` decides whether the summary's prose is reworked by an LLM once more. The default is `off`.

- `api` — hands it to the summarizing LLM (`SUM_PROVIDER`) with the instructions in `data/polish-prompt.txt` (do not change the meaning, do not add information, keep the Markdown structure).
- `claude-cli` — reworks it with Claude Code's `/yomiyasu` skill (`claude -p`). Needs Claude Code and `~/.claude/skills/yomiyasu`. It sends the summary body to Anthropic.

Whatever goes wrong — the `claude` command is missing, it fails, it times out, or the reworked body fails validation — **the unpolished summary is used as it is**. Polishing can never lose the summary.
What was changed is recorded in `/tmp/rec-stop.log` as "変えたところ".

## Dictionaries (~/.config/voice-notes/)

Speech recognition gets proper nouns and jargon wrong. There are three ways to correct that, and **they do different jobs**.
They live in `VN_USER_DATA` (`~/.config/voice-notes/` by default), falling back to the repository's `data/`.

| File | Used at | Job |
|---|---|---|
| `terms.tsv` | Summary time | Attaches the correct spellings to the summary instructions and lets the LLM judge from context. If a wrong spelling survives into the summary, it is regenerated. As a last resort it also substitutes mechanically |
| `noise.tsv` | Right after transcription | Removes stock hallucinations such as "ご視聴ありがとうございました". Both the shipped `data/noise.tsv` and your own are read |
| `vocab.txt` | Transcription time | Material for whisper's initial prompt (only with `ASR_ENGINE=whisper` and `WPROMPT=1`). There is no way to pass vocabulary to the default Apple recognizer, so it **has no effect** there (see "Why vocabulary hints cannot be passed to Apple's recognizer" in architecture.md) |
| `vocab-ignore.txt` | Candidate hunting | Words already judged "not a misrecognition", so they stay out of suggestions |
| `corrections.tsv` | (nowhere) | **Read by nothing at all.** Move its contents into `terms.tsv` / `noise.tsv` (see "Known issue 2" below) |
| `me.txt` | Summary time | What people call you in meetings, so your own tasks are not filed under "waiting on them". Written by `voice-notes setup` |
| `tags.tsv` | After summarizing | The tags allowed on transcript notes, and the keywords that hint at each |
| `voices.json` | Speaker separation | Voice characteristics of the people you meet, with names. Accumulated by `bin/name-speakers.sh`; never written by hand. Your own voice can go in under the name 自分, so that you can be told apart in in-person meetings |

The "dictionaries" step of `voice-notes setup` creates `terms.tsv`, `tags.tsv`, `vocab.txt` and `vocab-ignore.txt` from the repository's `data/*.example` when they are missing (the sample rows are commented out and left as a guide to the format).
Dictionaries that already exist are left alone. It works without them (term normalization and the handling of what you are called stop working, and the only tag is `文字起こし`).

These dictionaries contain customer and personal names (and `voices.json` holds voice characteristics, which are biometric data), so they are not kept in the repository.
Anything you previously kept in the repository's `data/` can be moved to `~/.config/voice-notes/` with `voice-notes migrate` (`--dry-run` to look first).
`whisper-prompt.txt` is generated from `vocab.txt`.

### Growing the dictionaries

```sh
bin/suggest-corrections.sh            # scan transcript notes for frequent words not yet in a dictionary (the way into terms.tsv)
lib/tags.py --candidates              # tag candidates, most frequent first
bin/retag-notes.sh --apply            # after adding to tags.tsv, apply it to past notes too
```

`suggest-corrections.sh` scans `$VAULT/transcripts/*.md` and proposes candidates, excluding words already in `vocab.txt`, `vocab-ignore.txt` or `terms.tsv`.
If a word is a misrecognition, add the correct spelling and the mistaken form to `terms.tsv`; if it is not, add it to `vocab-ignore.txt`.

### Tags (tags.tsv)

Tags exist so that you can later pull up every recording about the same project or topic.
Inconsistent spellings make that impossible, so **only tags registered in `tags.tsv` are written to notes**.

```
tag <TAB> keywords (comma-separated) <TAB> note
efTIP	EFTIP	our own product
?定例		weekly or fortnightly recurring meetings
```

- When the tag name or one of its keywords appears in the summary or the title, the tag is applied (this suits proper nouns).
- Separately, the LLM looks at the list and picks up to `TAG_MAX` tags that fit the subject. It reads the note column.
- A word prefixed with `?` is never matched mechanically and is left entirely to the LLM's judgement. Use it for tags like 定例 or テスト, which you do not want applied merely because the word occurred.
- Words the LLM considers "the subject, but not in the list" are not written to the note; they accumulate in `~/.config/voice-notes/tag-candidates.tsv`. Review them most-frequent-first with `lib/tags.py --candidates`, and add the recurring ones to `tags.tsv`. After adding, apply them to past notes with `bin/retag-notes.sh`.

`bin/retag-notes.sh` rewrites only the `tags` field in the front matter, and keeps tags that are not in the dictionary (ones you added by hand). Before writing, it moves the originals to `.transcripts_backup_<timestamp>/` in the vault.

**The transcript body is never rewritten** — that is the policy. It stays as a raw record, and term normalization happens when the summary is written, with the context available.
Some words can only be told apart from context — 確度 and 撮影角度, for instance.

## Dependencies

What `install.sh` installs, what is installed only if you choose it, and what you install yourself. macOS only (it depends on `avfoundation`, `osascript`, `date -j` and so on).

| | How it is installed | What for |
|---|---|---|
| macOS 26 or later | — | Speech recognition (SpeechAnalyzer). macOS fetches the Japanese model itself on first use |
| Xcode Command Line Tools (`swiftc`) | `xcode-select --install` (install.sh triggers it) | Building the helper programs for recording, the tap, speech recognition and the window list. Without them the microphone is recorded with ffmpeg (about 10% of the audio is lost) |
| Homebrew | You install it (install.sh does not) | Installs the four below |
| ffmpeg / jq / switchaudio-osx | install.sh (`Brewfile`) | Preprocessing and listing input devices / the transcription JSON / reading and switching the output device |
| Ollama | When you choose `ollama` in the wizard (`brew install --cask ollama`) | Summarizing on this Mac (`http://localhost:11434`). The `gemma4:latest` model is about 9.6 GB |
| BlackHole 2ch | When you choose `blackhole` in the wizard (`brew install --cask blackhole-2ch`; needs an administrator password) | The old way of capturing the far side. It also needs a multi-output device with BlackHole as primary, made in Audio MIDI Setup |
| Claude Code (`claude`) + the yomiyasu skill | You install it | Only for `POLISH=claude-cli` |
| whisper.cpp (`whisper-cli`) | You install it | For `ASR_ENGINE=whisper`, and as the stand-in when apple fails |
| uv + pyannote.audio (optional) | `bin/setup-diarize.sh` | Speaker separation (`DIARIZE=1`). Created in `~/.cache/voice-notes/pyannote-venv` (about 1 GB). The first model download needs a Hugging Face account |
| python3 | Ships with macOS | Standard library only; no extra packages |

Where the models live (changeable with `voice-notes config set`):

- whisper — `~/whisper-models/ggml-large-v3-turbo.bin` (1.5 GB)
- Speaker separation — `~/.cache/voice-notes/hf/` (the pyannote models, 31 MB) and `~/.cache/voice-notes/pyannote-venv/` (the Python environment, about 1 GB)

## Directory layout

```
config.sh      Default settings. Reads your settings (~/.config/voice-notes/config.sh) and then fills in the defaults
install.sh / uninstall.sh / Brewfile
bin/           Entry points
  voice-notes           The CLI's front door (subcommands live in lib/cli/<name>.sh)
  rec-start.sh          Start recording (starts rec-audio and rec-tap, building them if missing; also reads the Teams meeting name)
  rec-audio             The microphone recorder the above builds (not in git)
  rec-tap               The "what the Mac plays" recorder the above builds (not in git)
  speech-ja             The speech recognizer process-audio.sh builds (not in git)
  rec-stop.sh           Stop → process-audio.sh
  rec-start-term.sh     Starts the above in a Terminal window (for the menu bar, so the output is visible; reuses a single window)
  rec-stop-bg.sh        Runs the above under nohup and returns at once (for the menu bar)
  mic-watch.sh          Watches the unified log for which app is using the microphone and writes a state file
  auto-rec-toggle.sh    Turns automatic recording on and off (for the menu bar; the decisions and the start/stop happen in the menu script)
  process-audio.sh      Transcribe → correct → summarize → write the note. The core
  cleanup-recordings.sh Deletes old recordings (wav). The menu bar script calls it once a day (--dry-run only looks)
  suggest-corrections.sh  Scans transcripts/ for frequent words not yet in a dictionary (the way into terms.tsv)
  retag-notes.sh          Re-tags past transcript notes (use after growing a dictionary)
  dedup-notes.sh          Drops the "自分" duplicates caused by speaker bleed from past transcript notes
  setup-diarize.sh        Prepares the Python environment and models needed for speaker separation (DIARIZE=1)
  name-speakers.sh        Tells it that "相手A is Kawachi". Puts real names in the note and remembers the voice (the front end for lib/name-speakers.py). "話者A=自分" learns your own
  diarize-mic.sh          Splits only the mic side of a recording by voice and keeps each speaker's characteristics (the step before learning your own voice; it does not touch notes)
  open-note.sh            Opens the latest note or today's date note (for the menu bar; the old open-daily-note.sh is a wrapper)
  teams-windows.sh        [diagnostic] Prints every Teams window name, for when the meeting name cannot be read
  rec-shot.sh             "📸 画面を撮る" (for the menu bar). It only signals the screenshot watcher
  shots-toggle.sh         Turns screenshots on and off (for the menu bar; turning it on mid-recording makes the menu script start the watcher)
  shots-target.sh         Chooses what the screenshots capture: the frontmost window, the whole screen, the meeting window, or one window you pick (for the menu bar; --pick lists them in Terminal)
  win-list                The window-listing program lib/rec-shots.sh builds (not in git)
lib/           Parts
  config-lib.sh         Reading and writing the settings file, finding user data, the keychain
  vnpaths.py            Path resolution on the Python side (user data, then data/) and the API-key lookup
  llm.py                The LLM client used by summarizing, tagging, image description and polishing (ollama / anthropic / openai)
  write-notes.sh        Writes the notes (summary, transcript, images). Called by process-audio.sh
  cli/                  The voice-notes subcommands
  setup/                The steps of the setup wizard
  rec-audio.swift       Records one input device to WAV. The source of bin/rec-audio
  rec-tap.swift         Records what the Mac plays to WAV (process tap / ScreenCaptureKit). The source of bin/rec-tap
  make-multi-output.swift  Creates a multi-output device containing BlackHole (used when the wizard picks blackhole)
  meeting-title.sh      Prints the name of the Teams meeting currently open, on one line (called by rec-start.sh)
  meeting-title-watch.sh Rereads the meeting name during a recording when it could not be read at the start
  rec-shots.sh          During a recording, periodically captures the chosen target (the frontmost window by default) and keeps only the ones that changed, in <BASE>_shots/
  rec-shots-start.sh    Starts the above for the current recording, detached, under the recording helper app
  app-run.sh            Runs a command under bin/voice-notes.app, the app the permissions belong to (rec-start.sh and others call it)
  app-build.sh          Builds bin/voice-notes.app from app-run.swift (install.sh and voice-notes update call it)
  menubar.swift         The menu bar app: runs menu/recording.sh every 2 seconds and shows its output as the 🎙️ menu. The source of bin/voice-notes-menu.app
  menubar-build.sh      Builds bin/voice-notes-menu.app from menubar.swift (install.sh, voice-notes update and voice-notes menubar start call it)
  win-list.swift        Prints the on-screen window list (CGWindowID, title, position). The source of bin/win-list
  collect-shots.sh      Collects the standard macOS screenshots taken with ⌘⇧3/4 during a recording into <BASE>_shots/ (called by process-audio.sh)
  describe-shots.py     Has an image-capable LLM write out what each screenshot shows, accumulating into desc.tsv
  speech-ja.swift       Transcribes with the macOS recognizer and writes JSON in the same shape as whisper's. The source of bin/speech-ja
  dedup-bleed.py        Drops the far side's voice that bled from the speakers into the microphone (the duplicates appearing under "自分")
  diarize.py            Splits the far side's transcript by voice into 相手A, 相手B, … (pyannote, when DIARIZE=1). Remembered voices get their names.
                        For in-person meetings it is applied to the mic side too (--label 話者), splitting into 自分, 話者A, 話者B, …
  name-speakers.py      Teaches the above a name. Rewrites the note's labels to real names and accumulates voices in voices.json
  fix-transcript.py     Compresses repetition loops and removes hallucinations
  summarize.py          Summarizes along the template. Validates completeness and regenerates when it fails
  polish-summary.py     Polishes the summary (POLISH=api / claude-cli). Reverts when it fails
  terms.py              Loads and applies the glossary (imported by summarize.py)
  tags.py               Picks the transcript note's tags from the summary (only tags in the dictionary)
  build-whisper-prompt.sh  vocab.txt → whisper's initial prompt
data/          Shipped data (templates/, profiles/, polish-prompt.txt, noise.tsv, the dictionaries' *.example)
docs/          Design documents
menu/          The script that prints the menu. bin/voice-notes-menu.app runs it every 2 seconds; the output keeps SwiftBar's line format
tests/         unittest and the sh smoke tests (tests/run.sh)
```

Each script works out the repository root from its own location.

```sh
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"
```

Because it goes through `readlink -f` (`os.path.realpath` on the Python side), being called through a symlink still resolves to the real file. Moving the whole repository elsewhere keeps it working.

## Outputs and temporary files

```
$VAULT/daily_notes/YYYY-MM-DD.md     Where the summary is appended (OUTPUT_LAYOUT=daily; the note for the day recording started)
$VAULT/meetings/YYYY-MM-DD_HHMM_<title>.md   The per-meeting note (OUTPUT_LAYOUT=meeting)
$VAULT/transcripts/<date>_<time>_<title>.md   The full transcript (tags in the front matter; not created when OUTPUT_TRANSCRIPT=0)
$VAULT/media/voice-notes/<recording id>/      Screenshots embedded in notes
~/.config/voice-notes/config.sh                 Your settings
~/.config/voice-notes/last-note                 The path of the note written last (for "open the latest note")
~/.config/voice-notes/tag-candidates.tsv        Tag candidates not in the dictionary (date, candidate, note name)
$REC_DIR/YYYYmmdd-HHMMSS_{mic,sys}.wav           The recordings
$REC_DIR/YYYYmmdd-HHMMSS_out.txt                 The output device name at the start (used to decide whether to remove bleed)
$REC_DIR/YYYYmmdd-HHMMSS_title.txt               The meeting name read from Teams at the start (absent if there was none)

/tmp/rec-pid           PIDs of the recording processes (two lines, mic/sys)
/tmp/rec-audio-*.log   The recorders' logs (length captured, and gaps filled with silence; mic/sys)
/tmp/rec-build.log     The recorder's build log
/tmp/rec-tap-build.log rec-tap's build log
/tmp/rec-tap-probe.log The result of rec-tap's permission check (--probe)
/tmp/rec-asr-build.log The speech recognizer's build log (bin/speech-ja)
/tmp/rec-asr.log       The speech recognizer's run log (audio length, processing time, segment count)
/tmp/rec-diarize.log   Speaker separation's run log (number of people, seconds per speaker, processing time; failures too)
/tmp/rec-diarize-mic.log   The same for the mic side (when it was applied for an in-person meeting)
~/.config/voice-notes/speakers/<recording id>.json   Per-speaker voice characteristics and seconds for that recording (a few KB). name-speakers.sh reads it later
~/.config/voice-notes/speakers/<recording id>.mic.json   The same for the mic side (in-person meetings, or made by bin/diarize-mic.sh)
/tmp/rec-current       The base name of the file being recorded
/tmp/rec-prev-output   The output device to return to (only with SYS_CAPTURE=blackhole)
/tmp/rec-stop.log      The stop processing log (it runs in the background from the menu bar, so failures land here; appended, with a dated separator per stop)
/tmp/rec-process.lock  The marker that processing is under way (a pid). When meetings end back to back and two stops overlap, the later one waits for this to disappear
/tmp/rec-warned-*      Markers that a forgotten-to-stop notification was shown
/tmp/rec-auto          The marker that the current recording started automatically (call_since/started_at). Automatic stopping acts only when it is present
/tmp/mic-watch-state   The watcher's state (present/since/updated/apps/wpid)
/tmp/mic-watch-pid     The watcher's PID (touched every 5 minutes so that macOS's tmp_cleaner does not remove it)
/tmp/mic-watch.log     The watcher's log (one line per change in microphone use)
/tmp/auto-rec.log      The automatic start/stop decision log (what it acted on)
~/.config/voice-notes/auto-rec   The marker that automatic recording is on (survives a restart)
~/.config/voice-notes/cleanup.log    A record of deleted old recordings (what, and when)
~/.config/voice-notes/cleanup-last   When the last cleanup ran, and its result. The menu bar script uses it to decide whether today's has already run

~/.cache/voice-notes/yomiyasu/   The workspace for polishing (POLISH=claude-cli): summary.md (before) and summary.final.md (after),
                                 plus yomiyasu's inspection record (.yomiyasu/). Cleared before each use
~/.cache/voice-notes/hf/             The speaker-separation models (pyannote), fetched by bin/setup-diarize.sh. Nothing is sent afterwards
~/.cache/voice-notes/pyannote-venv/  The speaker-separation Python environment (about 1 GB). Likewise
```

The date comes from **the day the recording started, not the day it was processed**. A recording spanning midnight goes to the start day.

## Known issues

Found during the work. 1 and 4 are fixed; 2 and 3 are **not**.

### 1. `suggest-corrections.sh` and `refix-notes.sh` found nothing (fixed on 2026-11-17)

Both looked, by regular expression, for this form inside the daily note:

```
<details><summary>全文文字起こし</summary>
```

But once full transcripts were split out into their own files in `transcripts/`, that form stopped being produced; all the daily note keeps is a `文字起こし: [[...]]` link. As a result both scripts always ended with "nothing found".

What was done:

- `suggest-corrections.sh` was pointed at `$VAULT/transcripts/*.md` instead (whose body is fenced with ```). The day filter now uses the date at the start of the file name, and leading `[mm:ss speaker]` is excluded from candidates. Known words are excluded using `vocab.txt`, `vocab-ignore.txt` and `terms.tsv` (both correct spellings and mistaken forms); `corrections.tsv` is no longer read. Candidates were confirmed to appear against 30 days of real data (105 files)
- `refix-notes.sh` was **deleted**. It rewrote stored transcript bodies, which contradicts the policy that the transcript stays a raw record and term normalization happens at summary time via `terms.tsv`. What it folded away (repetition loops and hallucinations) does not happen with the default Apple recognizer either, so adapting it to the new format was not worth it

### 2. The 59 entries in `corrections.tsv` are applied nowhere

`suggest-corrections.sh` used to read it as a "this word is known, so do not propose it" filter, but that dependency was removed on 2026-11-17, so now **nothing reads it**.

What actually has an effect is `noise.tsv` (7 entries, hallucination removal) and `terms.tsv` (41 words, normalization at summary time).
It seems the contents of `corrections.tsv` were simply left behind, never moved into `terms.tsv`, when the policy changed to not rewriting transcripts (the counts are from the author's own machine).

### 3. Changing `REC_DIR` breaks stray-process detection

To prevent overlapping recordings, `rec-start.sh` and `rec-stop.sh` use the pattern `pgrep -f "(rec-audio|rec-tap|ffmpeg.*avfoundation).*recordings/"` (`REC_PROC_PATTERN` in `config.sh`).
If you change `REC_DIR` to a different directory name, you have to change that pattern too (`voice-notes config set REC_PROC_PATTERN '…'`).

### 4. The microphone watcher (`mic-watch.sh`) could end up running several times over (fixed on 2026-11-10)

At 00:00:01, when the date changed, a new watcher started while the old one stayed, and on 2026-11-10 three were running at once (`/tmp/mic-watch.log` held more than ten thousand `mv: rename …: No such file or directory` lines, and recording did not start when Teams took the microphone for the morning stand-up).

The cause was macOS's `/usr/libexec/tmp_cleaner` (daily at 0:00). It deletes files directly under `/tmp` that have not been touched for more than three days, and because macOS does not advance atime on reads, `/tmp/mic-watch-pid` — written once at startup and never again — was deleted on the fourth day at 0:00. The menu bar script took that as the watcher having died and started another one, and the old one did not stop because it was not the one named in the PID file.

The fix: the watcher `touch`es the PID file every 5 minutes, rewrites it if it has disappeared, and exits if another watcher has become its owner. The state file's temporary name now carries the PID too. On the menu bar side, a watcher that wrote the state but is not the PID file's owner is stopped. Section 8 of `architecture.md` has the details.

**It does not help a watcher that was already running before the fix**, so rebuild it once after taking the fix (the menu bar starts a new one within 2 seconds; a recording in progress continues):

```sh
kill $(cat /tmp/mic-watch-pid)
```

To check:

```sh
ps -axo pid,lstart,command | grep '[m]ic-watch.sh'   # there should be exactly one
cat /tmp/mic-watch-pid; grep wpid /tmp/mic-watch-state   # they should match
```

### 5. Editing a script in `bin/` while processing runs stops that processing

bash does not read a script ahead; it reads as it runs. Rewriting the same file while `process-audio.sh` is running makes it read the rest from a shifted position and stop with an error such as `正:: command not found` (because of `set -e`), writing neither the summary nor the note (this happened to the recording of 2026-11-10 09:00; `voice-notes process ~/recordings/<id>` reprocesses it).
For a few minutes after a recording stops, do not edit the shell scripts in `bin/` and `lib/` (and do not run `voice-notes update`).
The Python and Swift programs are read fully at startup, so they do not have this problem.
