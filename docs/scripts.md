# Scripts reference

Every script, what it does, and its options. Day-to-day use is in [usage.md](usage.md); the variables are in
[config.md](config.md); why things are built this way is in [architecture.md](architecture.md).

Paths are relative to the repository (`~/.local/share/voice-notes` after `install.sh`).
Anything under `lib/` is called by something else; you only run it by hand to test one step.

## The `voice-notes` command

`bin/voice-notes` is the entry point. `install.sh` symlinks it to `~/.local/bin/voice-notes`.
Each subcommand lives in `lib/cli/<name>.sh` and is sourced into the same shell, so it sees `config.sh`'s
variables and functions.

| Command | What it does |
|---|---|
| `voice-notes setup [--defaults]` | the setup wizard. Run it as often as you like; it offers the current values as defaults |
| `voice-notes setup --only llm[,audio…]` | only some steps (`output`, `audio`, `profile`, `llm`, `polish`, `template`, `options`, `dictionary`, `finish`) |
| `voice-notes doctor [--report [file]]` | check dependencies, permissions, devices, the summarizing LLM and the templates |
| `voice-notes config list \| get KEY \| set KEY VALUE \| unset KEY \| edit \| path` | read and change the user settings |
| `voice-notes templates list [--names] \| show NAME \| new NAME [--from BASE] \| check NAME` | summary templates |
| `voice-notes profiles list [--names] \| show NAME \| use NAME` | industry/role presets (`use` copies one to `profile.txt`) |
| `voice-notes start [--no-mic]` | start recording |
| `voice-notes stop` | stop, then transcribe and summarize |
| `voice-notes menubar start \| stop \| restart \| status` | put 🎙️ in the menu bar and keep it there across logins, remove it, or say whether it is there |
| `voice-notes process <recording>` | reprocess an existing recording |
| `voice-notes update` | `git pull --ff-only`, then rebuild the Swift helpers and the menu bar app (restarting it if it is running) |
| `voice-notes migrate [--dry-run]` | move dictionaries from the repository's `data/` into `~/.config/voice-notes/` |
| `voice-notes uninstall` | run `uninstall.sh` |
| `voice-notes version` | `git describe`, or the short SHA when there is no tag |
| `voice-notes help` | the list |

**`doctor`** prints one line per check — ✅ fine / ⚠️ works but something is unavailable or cannot be determined /
❌ must be fixed — with the fix on a `→` line. It always exits 0; read the output.
The recording helper's permissions (`bin/voice-notes.app`: microphone, accessibility, screen recording) cannot be read from macOS directly, so they are
inferred from the last recording's logs and from actually trying through the helper; what cannot be settled is reported as 未確認.
When accessibility or screen recording turns out to be missing, `doctor` requests it through the helper (`win-list --request-access`),
so voice-notes appears in the System Settings list with its switch off and the `→` line says so. `VN_OSASCRIPT` replaces
`/usr/bin/osascript` in the tests.
`--report` collects **only** the diagnosis, the settings list (with API keys masked) and the last 200 lines of
`/tmp/rec-*.log` into one `.txt` for sending to someone. With no filename it writes
`voice-notes-report-<timestamp>.txt` to the Desktop (or `~/.config/voice-notes/`).

**`config`** never writes API keys to a file; `voice-notes setup` stores them in the macOS keychain.
`config list` shows each value and where it came from (environment / user settings / default).

**`templates`** resolves a name as `$VN_USER_DATA/templates/<name>.md` first, then `data/templates/<name>.md`;
a user template of the same name wins. `check` validates the front matter.

**`menubar`** manages the menu bar app `bin/voice-notes-menu.app` through a LaunchAgent
(`~/Library/LaunchAgents/local.voice-notes.menu.plist`). `start` builds the app if needed, removes an earlier SwiftBar
plugin symlink that points at this repository (two menus would both run the automatic-recording decisions), writes the
plist and loads it with `launchctl bootstrap`; from then on the app starts at every login and is restarted if it
crashes. `stop` unloads it and deletes the plist. `status` exits 0 when it is running and 1 when it is not.
`VN_LAUNCHCTL`, `VN_LAUNCH_AGENTS`, `VN_MENU_BUNDLE` and `VN_MENU_ID` replace `launchctl`, the LaunchAgents folder, the
bundle path and the label, for the tests. The app's standard error goes to `~/.config/voice-notes/menubar.log`.

**`update`** stops without doing anything if `git status --porcelain` is not empty, so local edits are never lost.
On failure it prints the SHA you were on and how to go back.

**`migrate`** copies, compares with `cmp`, and only then removes the original, so a failure halfway leaves the original
in place. An existing file at the destination is moved aside to `<name>.bak` first. Before migrating, every script
looks in `$VN_USER_DATA` and then `data/`, so things work either way.

## Recording and processing

### `bin/rec-start.sh`

```sh
bin/rec-start.sh            # record both your microphone and the far side
bin/rec-start.sh --no-mic   # record only the far side (same as REC_MIC=0)
```

Starts one recording process per device and writes `$REC_DIR/YYYYmmdd-HHMMSS_{mic,sys}.wav`.
It also leaves `<BASE>_out.txt` (the output device at the time, used to decide on bleed removal) and,
when it can read one, `<BASE>_title.txt` (the meeting name).

`--no-mic` is for meetings you only listen to, and for not keeping what you say while muted — Teams' mute only stops
Teams from sending; this records the microphone device directly.

How the far side is captured follows `SYS_CAPTURE`: `tap` (a Core Audio process tap, the default; no BlackHole and no
output switching), `blackhole` (switch the output to a multi-output device while recording), or `off`.
If `tap` cannot be used it falls back to ScreenCaptureKit, then BlackHole, then the microphone alone — recording is
never abandoned. The same holds for the devices: if the configured microphone is not found it records what it can,
because losing the whole meeting is worse than a recording with the wrong microphone name.

### `bin/rec-stop.sh`

Sends SIGINT to both recording processes (so the WAV header is rewritten), copies each recorder's closing report
(length recorded, and gaps filled with silence) into the log, restores the output device if it was switched,
and calls `bin/process-audio.sh`.

### `bin/process-audio.sh`

```sh
bin/process-audio.sh ~/recordings/20261021-130000
ASR_ENGINE=whisper bin/process-audio.sh ~/recordings/20261021-130000   # redo with whisper to compare
ASR_LANG=en        bin/process-audio.sh ~/recordings/20261120-140034   # a mostly-English meeting (summary in English too)
ASR_LANG=auto      bin/process-audio.sh ~/recordings/20261120-140034   # decide ja / en from the meeting name, else a trial transcription
SUM_TEMPLATE=oneonone bin/process-audio.sh ~/recordings/20261120-140034
SHOT_DESCRIBE=1    bin/process-audio.sh ~/recordings/20261021-130000   # also write out what was on screen
```

Transcribe → separate speakers → merge → clean up → summarize → polish → tag → write the note.
Two runs never overlap: the work files (`/tmp/rec-seg-*.tsv` and others) are shared, so it waits on
`/tmp/rec-process.lock` for the previous run and takes over if that run's owner is gone.

The note's date comes from the recording's **file name**, so a recording that crosses midnight lands in the
starting day's note and reprocessing later still gets it right.

### `bin/rec-stop-bg.sh`

For the menu bar: runs the stop and the processing in the background and returns at once, so the menu does not
freeze for the minutes transcription and summarizing take. The log is appended to, not overwritten, because two
meetings ending back to back produce two stop runs.

### `bin/rec-start-term.sh`

```sh
bin/rec-start-term.sh                           # run rec-start.sh
bin/rec-start-term.sh <script> [args…]          # run another script in the same Terminal window
bin/rec-start-term.sh --front <command> [args…] # bring Terminal to the front as well
```

For the menu bar: starts things in a Terminal window so that the output can be seen. Until macOS 27.2.1 this
window was also what gave the recording its microphone permission (Terminal was the responsible process); now the
permissions belong to `bin/voice-notes.app`, which `rec-start.sh` re-executes itself under (see `lib/app-run.sh`
below), and Terminal is only the display. One Terminal window is reused (its id is remembered);
`--front` is for the wizard and the diagnosis, which the person has to look at and type into — recording deliberately
does not use it, so automatic recording never pushes Terminal in front of a meeting.

## Maintenance

### `bin/cleanup-recordings.sh`

```sh
bin/cleanup-recordings.sh             # delete
bin/cleanup-recordings.sh --dry-run   # only list what would go
```

Deletes transcribed recordings older than `REC_KEEP_DAYS`, and untranscribed ones older than
`REC_KEEP_DAYS_UNPROCESSED`. "When was it recorded" comes from the file name, not the modification time, which shifts
on a copy or a reprocess. It touches only `$REC_DIR/YYYYmmdd-HHMMSS{,_mic,_sys,_clean}.wav` and that recording's
`_out.txt` / `_title.txt` / `_shots/`; subfolders and differently named files are left alone, as is whatever is being
recorded right now. The menu bar script calls it once a day in the background.

### `bin/dedup-notes.sh`

```sh
bin/dedup-notes.sh                          # preview only
bin/dedup-notes.sh --apply                  # rewrite (a backup is taken first)
bin/dedup-notes.sh 2026-11 efTIP            # only notes whose filename contains all of these
bin/dedup-notes.sh --since=2026-10-26       # only notes from this date on
bin/dedup-notes.sh --show 2026-11-05_0900   # show the lines dropped and the fragments kept
```

Removes, from past transcript notes, the 自分 duplicates that speaker bleed produced — for recordings made before
`lib/dedup-bleed.py` existed. The idea is the same, but a note has no whisper segments left, so it compares note lines
instead. It only rewrites 自分 lines, and leaves a note alone when fewer than `LEAK_MIN` of them look like bleed
(that is a meeting heard on headphones, where the repetition is real). Summaries are not corrected.

### `bin/retag-notes.sh`

```sh
bin/retag-notes.sh                 # preview only
bin/retag-notes.sh --apply         # rewrite (a backup is taken first)
bin/retag-notes.sh --no-llm        # keywords only (fast, and the same result every time)
bin/retag-notes.sh 2026-11 efTIP   # only notes whose filename contains all of these
```

Re-tags past transcript notes after you have grown `tags.tsv`. Tags come from the summary, as at recording time,
so it follows the link back to the daily note to find the right section. Only the front matter's `tags` changes;
the body and any hand-written tags not in the dictionary are kept.
With the LLM each note takes seconds to tens of seconds and the result varies slightly between runs, so use
`--no-llm` when you want the write to match the preview.

### `bin/suggest-corrections.sh`

```sh
bin/suggest-corrections.sh     # the last 30 days
bin/suggest-corrections.sh 7   # the last 7 days
bin/suggest-corrections.sh 0   # everything
```

Scans the full transcripts and lists words that are not in the dictionaries, most frequent first, in three groups:
repetition loops (whisper running away), hallucination-shaped stock phrases, and unregistered frequent words.
It writes nothing. The loop is to move what it finds into `noise.tsv` (stock phrases), `terms.tsv` (misrecognized
terms) or `vocab-ignore.txt` (not a misrecognition after all).

### `bin/name-speakers.sh`

```sh
bin/name-speakers.sh 20261110-140049 A=河地 B=ソミ                      # show what would change
bin/name-speakers.sh --apply 20261110-140049 A=河地 B=ソミ              # write it
bin/name-speakers.sh --apply --no-voice 20261119-140300 A=小池 C=自分   # relabel only; do not learn the voice
bin/name-speakers.sh --apply --voice-only 20261119-085936 話者A=自分    # learn the voice only; leave the note
```

Tells the system that 相手A in one recording is a particular person: the note's labels become the real name and that
voice is remembered under it. `A=` means the sys side (相手A); `話者A=` means the mic side.
Use `--no-voice` when you do not want that voice recorded (a clump of two people mixed together, or your own voice
that bled into the far side). Before rewriting, the original note is copied to `$VAULT/.notes_backup_<timestamp>/`.

### `bin/diarize-mic.sh`

```sh
bin/diarize-mic.sh 20261119-085936
```

Separates the mic side of a recording by voice and leaves each speaker's voice characteristics in
`$SPEAKERS_DIR/<recording id>.mic.json`. It does not touch the transcript or the notes; it is the step before
teaching the system your own voice. Voices it already knows get a name, so the longest of the unnamed speakers is you:

```sh
bin/name-speakers.sh --apply --voice-only 20261119-085936 話者A=自分
```

### `bin/setup-diarize.sh`

Prepares speaker separation: a Python environment with pyannote (`~/.cache/voice-notes/pyannote-venv`, about 1 GB,
built with `uv`) and the `pyannote/speaker-diarization-community-1` model in `~/.cache/voice-notes/hf`.

The model needs a free Hugging Face account. Accept the terms on the model's page, create a read token, and log in
with `~/.cache/voice-notes/pyannote-venv/bin/hf auth login` after the environment exists.
Once the model is downloaded the token is no longer needed and `process-audio.sh` never talks to the network.

### `bin/teams-windows.sh`

```sh
bin/teams-windows.sh           # show the window names once
bin/teams-windows.sh --watch   # read every 2 seconds, print only on a change (Ctrl-C to stop)
```

A diagnostic: shows every window name the conferencing app is publishing, read two ways (the AX window list, and the
items of the "Window" menu), so you can see which one the meeting-name detection should pick.
It affects nothing. It calls osascript itself, not through the recording helper, so the accessibility permission being
tested is the terminal's own, not the one `rec-start.sh` uses (voice-notes); a failure here does not mean recording lacks it.
Output is also appended to `TEAMS_WINDOWS_LOG`.

### Menu helpers

| Script | What it does |
|---|---|
| `bin/auto-rec-toggle.sh [on\|off\|status]` | automatic recording on/off (the marker is `AUTO_REC_FLAG`) |
| `bin/shots-toggle.sh [on\|off\|status]` | screenshots during a recording on/off (the marker is `SHOTS_FLAG`) |
| `bin/rec-shot.sh` | "take a screenshot now" — only touches `SHOT_NOW_FLAG`; the watcher takes it |
| `bin/shots-target.sh [status\|front\|screen\|meeting\|window <id>\|--list\|--pick]` | what the screenshots capture (`SHOT_TARGET`). `window <id>` records the app, title and id of that window (`SHOT_WINDOW_*`); `--list` prints the windows that can be picked as `id<TAB>label` for the menu; `--pick` chooses from a numbered list, in Terminal, where titles can be read |
| `bin/open-note.sh [--today [DATE]] [FILE] [--print]` | open the last note written, a daily note, or a file |
| `bin/open-daily-note.sh` | the old name; calls `open-note.sh --today` |
| `bin/mic-watch.sh` | watch which app is using the microphone and write `MIC_WATCH_STATE` |

`status` returns exit code 0 for on and 1 for off.
`bin/rec-shot.sh` does not take the picture itself, so that the menu bar app never needs screen-recording permission and so
that the closed menu is not in the shot.
`bin/shots-target.sh --list` runs from the menu bar app, which has no screen-recording permission, so window titles come back
empty there and a window shows as its app name and size; `--pick` runs in Terminal and shows the titles.
`bin/open-note.sh` only opens the remembered last note if it still exists, is a regular file, and resolves to
somewhere under `$VAULT`.

**`bin/mic-watch.sh`** decides nothing and operates nothing; `menu/recording.sh` reads its state file and acts.
It writes `present` / `since` / `updated` / `apps` / `wpid`. Exactly one watcher runs: the owner is whoever wrote
`MIC_WATCH_PID`, and every tick it re-checks that file, `touch`ing it when it is the owner (so macOS's `tmp_cleaner`
does not delete it after three untouched days), rewriting it when it is gone, and standing down when another live
watcher has taken over. Start it by hand with `bin/mic-watch.sh &` and stop it with `kill $(cat /tmp/mic-watch-pid)`.
`MIC_WATCH_INPUT=<file>` reads that file instead of `log stream`, for tests.

## Internal steps (`lib/`)

Each of these is one stage of `process-audio.sh`. Running one by hand is how you test that stage.

```sh
cat transcript.txt | lib/fix-transcript.py --stats   # compress repetition, drop hallucinations
cat transcript.txt | lib/summarize.py --stats        # just the summary
lib/summarize.py --list-templates                    # list the templates
cat summary.md | lib/polish-summary.py --stats       # just the polish (following POLISH)
lib/llm.py --ping                                    # can the summarizing LLM be reached
lib/terms.py                                         # list the glossary
lib/terms.py --prompt                                # the text inserted into the summary instructions
cat summary.md | lib/tags.py --pick --title TITLE --stats
lib/tags.py                                          # list the tag dictionary
lib/tags.py --candidates                             # tags the LLM proposed that are not in the dictionary
```

| File | What it is |
|---|---|
| `lib/dedup-bleed.py` | drop the far side's words that bled into the microphone. `lib/dedup-bleed.py [--stats] mic.tsv sys.tsv > kept.tsv` |
| `lib/diarize.py` | split a track by voice. `lib/diarize.py [--stats] [--device auto\|mps\|cpu] [--threshold 0.6] [--label 相手] [--save speakers.json] sys.wav sys.tsv` (a `tsv` of `-` means "voice characteristics only") |
| `lib/fix-transcript.py` | compress repetition loops, delete `noise.tsv`'s stock phrases, tidy up. stdin → stdout |
| `lib/summarize.py` | summarize, validate completeness, regenerate on failure. `--title-file PATH` writes the extracted title out separately |
| `lib/polish-summary.py` | polish the summary following `POLISH` (`off` / `api` / `claude-cli`). Any failure returns the unpolished summary unchanged |
| `lib/tags.py` | pick tags from the dictionary, using the summary and the title |
| `lib/terms.py` | the glossary: build the prompt block, find leftovers, substitute mechanically |
| `lib/llm.py` | the LLM client (`ollama` / `anthropic` / `openai`). `urllib` only |
| `lib/name-speakers.py` | the body of `bin/name-speakers.sh` |
| `lib/describe-shots.py` | write out what is in each screenshot. `lib/describe-shots.py <shots_dir> [--stats] [--force] [--no-llm]` |
| `lib/write-notes.sh` | write the notes. `--name` prints just the note's filename |
| `lib/collect-shots.sh` | pick up ⌘⇧3/4 screenshots taken during the recording. `lib/collect-shots.sh <BASE> <end epoch>` |
| `lib/rec-shots.sh` | the screenshot watcher. `lib/rec-shots.sh <BASE>`. When a capture fails for lack of screen recording it requests the permission once (`win-list --request-access screen`), so the helper appears in the System Settings list, and warns |
| `lib/rec-shots-start.sh` | start that watcher for the current recording. `--force` ignores the on/off marker. A lock directory next to `SHOTS_PID` makes two starts in the same second (the menu's and `rec-start.sh`'s) leave one watcher |
| `lib/meeting-title.sh` | print the current meeting's name. `--debug` explains the decision on stderr. Reads the Teams "Window" menu, or `bin/win-list` when Accessibility is missing. Exit 0 got it / 1 none / 2 cannot read (neither permission) |
| `lib/meeting-title-watch.sh` | keep re-reading the meeting name while the recording continues. `lib/meeting-title-watch.sh <BASE>` |
| `lib/build-whisper-prompt.sh` | build whisper's initial prompt from `vocab.txt`, truncating at the 224-token limit |
| `lib/config-lib.sh` | read and write the user settings file, find user data, and the keychain |
| `lib/run-clean.sh` | drop voice-notes' variables from the environment, then exec the command |
| `lib/vnpaths.py` | the Python side of the same path contract |
| `lib/setup/*.sh` | the nine steps of the wizard, plus `common.sh` and `main.sh` |

Several of these have a test hook so they can run without the real thing:
`MEETING_TITLE_INPUT=<file>` for `meeting-title.sh` and its watcher, `MIC_WATCH_INPUT=<file>` for `mic-watch.sh`,
and `SHOTS_TEST=screen|front|meeting|window` for `rec-shots.sh` (take one picture and exit, for checking permissions and
cropping). `WIN_BIN=<path>` makes `rec-shots.sh`, `shots-target.sh`, `meeting-title.sh` and the menu bar script use a stand-in for
`bin/win-list`; `VN_OSASCRIPT` and `VN_LSAPPINFO` do the same for the two system commands `meeting-title.sh` calls.

**`lib/run-clean.sh`** exists because `config.sh` exports its settings, Terminal.app keeps the environment it was
started with and hands it to every later window, and a Japanese value in there gets double-encoded as UTF-8 and
breaks. A broken environment value then beat the settings file and recording stopped starting.
Anything run through the menu therefore goes through this and is decided by the settings file and the defaults alone.

## Swift helpers

`rec-start.sh`, `process-audio.sh` and `rec-shots.sh` build these with `swiftc` the first time, and again whenever
the binary is older than the source. `voice-notes update` rebuilds all of them.

| Built as | Source | What it does |
|---|---|---|
| `bin/rec-audio` | `lib/rec-audio.swift` | record one input device to 16 kHz mono WAV. `rec-audio <device> <out.wav>`, `rec-audio --list` |
| `bin/rec-tap` | `lib/rec-tap.swift` | record what the Mac plays, with no BlackHole. `rec-tap <out.wav>`, `rec-tap --probe`, `rec-tap --list` |
| `bin/speech-ja` | `lib/speech-ja.swift` | transcribe with the macOS recognizer, writing whisper-shaped JSON. `speech-ja <wav> <out.json>` |
| `bin/win-list` | `lib/win-list.swift` | list on-screen windows with their `CGWindowID`. `win-list`, `win-list --screens`. `win-list --request-access [screen] [accessibility]` asks macOS for those permissions through the official calls, which is what puts the helper into the System Settings lists, and prints `screen`/`accessibility` with 1 or 0 |
| `bin/voice-notes.app` | `lib/app-run.swift` | the recording helper app: runs one command as its child so that macOS judges the permissions against the app. Built by `lib/app-build.sh`, launched through `lib/app-run.sh` (below), never by hand |
| `bin/voice-notes-menu.app` | `lib/menubar.swift` | the menu bar app: runs `menu/recording.sh` every 2 seconds and shows what it prints as the 🎙️ menu. Built by `lib/menubar-build.sh`, started by `voice-notes menubar start` (below) |
| (temporary) | `lib/make-multi-output.swift` | create a multi-output device containing BlackHole. Called by the wizard |

`rec-tap --probe` returns 0 (recorded), 2 (no permission) or 3 (cannot create a tap).
`REC_TAP_APPS` narrows the capture to particular bundle ids; `REC_TAP_ENGINE=sck` uses ScreenCaptureKit instead of a
process tap, which needs screen-recording permission rather than system-audio-recording permission.

`make-multi-output` takes `--blackhole`, `--output`, `--name` and `--dry-run`, and returns 0 (made, or already there),
1 (could not) or 3 (BlackHole or the output was not found).

Both recorders fill a detected gap with silence of the same length rather than leaving a hole, because mic and sys are
merged by timestamp and a time shift does more harm than missing audio. They print how many gaps they filled, and how
long, when they exit.

### `lib/app-run.sh` and `lib/app-build.sh`

```sh
lib/app-run.sh [--wait] [--tty] [--log FILE] [--pid-file FILE] [--env K=V]... -- <command> [args…]
lib/app-build.sh [--if-needed] [--quiet]
```

`app-run.sh` runs a command under the recording helper `bin/voice-notes.app`, so that the microphone, system-audio,
screen-recording and accessibility permissions are asked for and granted to "voice-notes" rather than to whatever
started the chain (the menu bar app, Terminal, an editor's shell). Without `--wait` it only launches and returns 0; with it, it
waits and exits with the command's exit code. `--tty` connects the command to the current terminal (without one, the
output is spooled and printed afterwards), `--log` appends everything to a file, `--env` adds variables on top of the
settings variables that are already in the environment. It builds the app first (`app-build.sh --if-needed`), and falls
back to running the command directly, with `VN_APP=direct` and one line of explanation, when `VN_APP_RUN=0`, when the
app cannot be built, or when `open` fails. `rec-start.sh` and `lib/rec-shots-start.sh` call it on themselves;
`shots-target.sh`, the wizard and `doctor` call it on `win-list`, `rec-tap --probe` and `osascript`.
`app-build.sh` compiles `lib/app-run.swift`, writes the Info.plist (bundle id `local.voice-notes.helper`, the usage
descriptions, `LSBackgroundOnly`) and signs the bundle ad hoc; `install.sh` and `voice-notes update` run it. A rebuild
changes the signature's hash, so macOS asks for the permissions again.

### `lib/menubar.swift` and `lib/menubar-build.sh`

```sh
bin/voice-notes-menu.app/Contents/MacOS/voice-notes-menu [--plugin FILE] [--interval SECONDS] [--timeout SECONDS]
bin/voice-notes-menu.app/Contents/MacOS/voice-notes-menu --dump < menu-output
lib/menubar-build.sh [--if-needed] [--quiet]
```

The menu bar app replaces SwiftBar. It runs the menu script (`--plugin`, by default `menu/recording.sh` beside
the bundle) with `/bin/bash` every `--interval` seconds (2), and renders its output: the first line is the menu bar
title, everything after the first `---` is the menu. It reads the part of SwiftBar's line format that the script uses —
`--` prefixes for nesting, a line of dashes for a separator, and after ` | ` the parameters `bash`, `param1`…, `refresh`,
`checked`, `href`, `color`, `font` and `size` (`terminal` is accepted and ignored; nothing is ever run in a terminal by
the app itself). A line with no action is shown greyed. Clicking an item runs its `bash` command detached and, with
`refresh=true`, reruns the script when the command exits. While the menu is open the script keeps running, so the
automatic-recording decisions are not delayed, and the menu is rebuilt when it closes. A script still running after
`--timeout` seconds (60) is terminated; one instance runs per menu script (a lock file in the temporary directory).
The last item, "メニューバーの voice-notes を終了", quits the app until the next login or `voice-notes menubar start`.
`--dump` parses standard input and prints one tab-separated line per entry (`title`, `sep`, `item` with level, title,
on/off, checked, refresh, style and the command), which is how the tests check the parser without a window server.
`menubar-build.sh` compiles the source, writes the Info.plist (bundle id `local.voice-notes.menu`, `LSUIElement`, the
Apple Events usage description for driving Terminal) and signs the bundle ad hoc. It is a separate bundle from the
recording helper on purpose: rebuilding the helper changes its signature and makes macOS ask for the microphone again.

## Tests

```sh
bash tests/run.sh             # tests/sh/*.sh in turn, then the Python unittests
bash tests/run.sh --sh-only   # only tests/sh/*.sh
bash tests/run.sh -v          # show every test's output (the default shows only failures)
VN_TEST_SKIP="a.sh b.sh"      # skip those sh tests (for what CI's environment lacks)
KEEP=1 bash tests/sh/<name>.sh   # keep the working directory
```

`tests/sh/` is picked up by a glob, so tests can simply be added. Each file runs on its own and returns a non-zero
exit code if anything failed; `run.sh` judges on the exit code alone. Each test points `VN_CONFIG_DIR` and `HOME` at a
temporary directory, so they run in a sandbox and never touch `~/.config` or the real dictionaries.

| Test | What it covers |
|---|---|
| `sh/app-run.sh` | `lib/app-build.sh` builds the helper into a temporary directory; the executable's usage, exit codes, status/pid files, environment and signal forwarding; `lib/app-run.sh` through a stub `open`, and its direct-run fallbacks |
| `sh/cli-commands.sh` | `config` / `templates` / `profiles` / `migrate` / `version` / `setup`, against a fake repository |
| `sh/cli-doctor.sh` | `doctor` exits 0 and prints to the end; `--report` collects only what it should and masks keys |
| `sh/config-layering.sh` | environment > user settings > defaults; `~` and `$HOME` expansion; per-provider defaults; the old `YOMIYASU` |
| `sh/config-lib.sh` | `vn_config_get` / `set` / `unset` / `path`, `vn_user_file`, `vn_template_path`, `vn_secret_*` (the keychain is stubbed) |
| `sh/docs-i18n-sync.sh` | every document has its Japanese twin and the pair is recorded |
| `sh/install-dry-run.sh` | `install.sh --dry-run` plans without acting; the version/CLT/Homebrew gates; symlinks are idempotent; SwiftBar is neither installed nor configured; `uninstall.sh` stops the menu bar app and removes only this repository's links |
| `sh/install-swiftbar-menu.sh` | the menu script's output keeps SwiftBar's line format and starts no Python every 2 seconds |
| `sh/lint-conventions.sh` | this repository's own conventions: BSD `sed -i`, `NOTES_*_DIR`, no author-specific values, the `/tmp` baseline, no comments in the source, the `--help` header ranges, `command rm`, and ruff when it is installed (sections 17 and 24 of the distribution design) |
| `sh/menubar.sh` | `lib/menubar-build.sh` builds the menu bar app into a temporary directory; `--dump` parses the line format, including the real menu script's output; `voice-notes menubar start/stop/status` against a stub `launchctl`, including removing an earlier SwiftBar plugin |
| `sh/rec-tap-build.sh` | `lib/rec-tap.swift` builds and prints its usage. It never touches the Core Audio HAL, so it runs in a sandbox |
| `sh/setup-defaults.sh` | the wizard with `--defaults` and with answers on stdin; every external command is stubbed |
| `sh/write-notes.sh` | all four `OUTPUT_TARGET` × `OUTPUT_LAYOUT` combinations, compared byte for byte against the output from before the code was split out |
| `test_llm.py` / `test_polish.py` / `test_templates.py` / `test_vnpaths.py` | the Python units |

Whether a recording actually works has to be checked on a real machine (`bin/rec-tap --probe`, and section 2 of
[architecture.md](architecture.md)).

## Documentation tooling

```sh
tools/docs-sync.sh            # are the English and Japanese pairs in step? (the default, --check)
tools/docs-sync.sh --staged   # the same, over what is staged (hooks/pre-commit calls this)
tools/docs-sync.sh --accept   # record the current pairs as in step
tools/docs-sync.sh --list     # list the pairs
```

English is the source of truth: write the English side, then mirror it into `*.ja.md`.
`hooks/pre-commit` stops a commit that changed only one side; enable it once with:

```sh
git config core.hooksPath hooks
```

To change one side on purpose, pass `--no-verify`.

## Install and uninstall

```sh
curl -fsSL -o /tmp/voice-notes-install.sh https://raw.githubusercontent.com/vtakaj/voice-notes/main/install.sh \
  && bash /tmp/voice-notes-install.sh
```

```sh
./install.sh --dry-run    # show what it would do, acting on nothing
./install.sh --no-setup   # do not start the setup wizard at the end
```

`install.sh` can be run as often as you like: what is installed is skipped, and the repository is updated with
`git pull --ff-only`. `VN_HOME`, `VN_REPO_URL` and `VN_BIN_DIR` override where things go.
It never installs Homebrew for you, and it installs BlackHole and Ollama only if you choose them in the wizard.

```sh
./uninstall.sh             # show what will be removed, asking as it goes
./uninstall.sh --dry-run   # show what it would do, changing nothing
```

`uninstall.sh` stops the menu bar app and deletes its LaunchAgent, then removes the `voice-notes` symlink and any
earlier SwiftBar plugin symlink, and only those that actually point into this repository. Your settings, dictionaries, recordings, keychain entry and the repository itself are kept
unless you say otherwise, and even then they are moved to the Trash rather than deleted.
Homebrew packages are never removed, since something else may be using them.
