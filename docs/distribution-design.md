# Design for making this usable by other people (v1)

2026-12-02. Getting voice-notes installed and working on Macs other than the author's. What the user asked for:
"macOS only", "installable", "initial setup (industry, dictionaries)", "choose a local or API summarizing LLM",
"choose the output shape", "change the prompt and templates", "change other settings", "speech recognition from macOS only".

This document is the contract with the implementation team. Variable names, file names and command names are implemented exactly as written here.
If one of them needs to change, change this document first.

## 0. Decisions (going with the recommended option; the reasoning is in "Alternatives considered" at the end)

| Question | Decision |
|---|---|
| Menu bar UI | **Keep SwiftBar.** Keep the plugin thin, leaving room to go native later. Superseded on 2026-12-11 by our own menu bar app (section 26) |
| Distribution | `install.sh` clones and updates `vtakaj/voice-notes` on GitHub. No Homebrew tap, no .pkg |
| Locations | Repository: `~/.local/share/voice-notes` (or wherever it is already cloned). User settings and data: `~/.config/voice-notes/` |
| Settings precedence | Environment variables > `~/.config/voice-notes/config.sh` > the defaults in the repository's `config.sh` |
| Where dictionaries and prompts live | The user's go in `~/.config/voice-notes/`. The repository's `data/` holds shipped material only (default templates, profiles, `*.example`) |
| Industry | `profile.txt` (free text) is inserted into the prompt. It is created by picking from the presets in `data/profiles/*.txt` |
| Summary templates | `templates/<name>.md` (front matter plus the prompt body). Validation (which sections, and the task table) also comes from the template |
| Summarizing LLM | Unified in `lib/llm.py`: `ollama` / `anthropic` / `openai` (including an OpenAI-compatible base URL). API keys go in the macOS keychain |
| Polishing | `POLISH=off\|api\|claude-cli`. The default for new users is `off`. `claude-cli` is the current yomiyasu (which needs Claude Code) |
| Output | `OUTPUT_TARGET=obsidian\|folder` × `OUTPUT_LAYOUT=daily\|meeting`. Whether the full transcript is kept is `OUTPUT_TRANSCRIPT=1\|0` |
| Speech recognition | Assume the macOS 26 recognizer only. whisper still works if chosen, but the installer does not install it. The automatic fallback on failure happens only when whisper-cli is present |
| CLI | `bin/voice-notes` (`setup` / `doctor` / `config` / `templates` / `profiles` / `update` / `uninstall` / `migrate` / `start` / `stop` / `process`) |
| Capturing the far side | **Do not use BlackHole.** Capture "what the Mac plays" directly with a macOS Core Audio process tap (`lib/rec-tap.swift`) (`SYS_CAPTURE=tap`, the default). BlackHole stays as the `SYS_CAPTURE=blackhole` fallback |
| State files (/tmp) | Left as they are in v1 (a separate task; Codex's review raised it too: move to `$TMPDIR/voice-notes-$UID` with an exclusive lock) |
| License | The user's call. Not adding one |

## 1. Directories and variables

```
$ROOT/                          The repository (as before; each script works out its own location)
  config.sh                     Defaults. Reads the user settings, then fills in the defaults
  bin/voice-notes               The CLI's front door (subcommands in lib/cli/<name>.sh)
  lib/config-lib.sh             Reading and writing the settings file (vn_config_get / vn_config_set / vn_user_file)
  lib/llm.py                    The LLM client used by summarizing, tagging, image description and polishing
  lib/vnpaths.py                Path resolution on the Python side (user data, then data/)
  lib/write-notes.sh            Writes the notes (summary, transcript, images). Called by process-audio.sh
  lib/setup/*.sh                The steps of the setup wizard
  data/templates/*.md           The shipped summary templates (minutes, oneonone, sales, lecture, simple)
  data/profiles/*.txt           Industry and role presets (it-engineer, sales, consulting, manufacturing, backoffice, general)
  data/polish-prompt.txt        The polishing prompt for POLISH=api
  data/*.example                Dictionary starters (existing)
  data/noise.tsv                The default noise dictionary (existing; both it and the user's are read when both exist)
  install.sh / uninstall.sh / Brewfile
  tests/                        unittest (python3 -m unittest discover tests) and the sh smoke tests

$VN_CONFIG_DIR/                 Default ${XDG_CONFIG_HOME:-$HOME/.config}/voice-notes
  config.sh                     User settings (KEY=value lines, written by voice-notes config set; editing by hand is fine)
  profile.txt                   Industry and role (free text; fills {{PROFILE}})
  me.txt terms.tsv tags.tsv vocab.txt vocab-ignore.txt noise.tsv voices.json tag-candidates.tsv
  templates/<name>.md           Templates the user added or edited (the same name wins over data/templates)
  speakers/ auto-rec shots cleanup.log cleanup-last   (existing)
```

### 1.1 The order config.sh is loaded in (implemented by A)

1. Decide `VN_CONFIG_DIR` (the default if the environment variable is absent). `VN_USER_DATA="${VN_USER_DATA:-$VN_CONFIG_DIR}"`.
2. If `$VN_CONFIG_DIR/config.sh` exists, take in **only the variables that are not set yet** (so that a one-off override such as `SUM_MODEL=x bin/rec-stop.sh` is not broken). "Not set" is judged with `${VAR+x}` (`${VAR:-}` would replace an empty string with the default too, making a deliberate empty such as `VAULT=` impossible to express). Everything taken in, and all the new variables in 1.2, is `export`ed (the Python side reads them).
   A line looks like `KEY=value`, `KEY="value"`, `export KEY=value` or `# comment`. A `~` or `$HOME` inside the value is expanded; nothing else is.
3. Fill in the defaults with `${VAR:-default}` (as before).

The functions in `lib/config-lib.sh` (bash; loaded with `. "$ROOT/lib/config-lib.sh"`):

```
vn_config_get KEY            → the value from the user settings file (empty with status 1 if absent)
vn_config_set KEY VALUE      → replace that line in the file, appending it if absent, creating the file if needed (0600)
vn_config_unset KEY
vn_config_path               → the path of the user settings file
vn_user_file NAME            → $VN_USER_DATA/NAME if it exists, else $ROOT/data/NAME (empty with status 1 if neither)
vn_template_path NAME        → NAME as-is if it contains /. Otherwise $VN_USER_DATA/templates/NAME.md → $ROOT/data/templates/NAME.md
vn_secret_get ACCOUNT        → security find-generic-password -s voice-notes -a ACCOUNT -w
vn_secret_set ACCOUNT        → takes no value argument; reads it from stdin (or read -s on a tty) and passes it to security add-generic-password -U -s voice-notes -a ACCOUNT -w (so the key never appears in process arguments)
```

The Python side is `lib/vnpaths.py` (implemented by B):

```python
user_data_dir() -> str                 # VN_USER_DATA or the default
user_file(name) -> str | None          # the first that exists, user data then data/
user_files(name) -> list[str]          # both (for files read in layers, such as noise.tsv)
template_path(name_or_path) -> str     # the same rule as vn_template_path
secret(account) -> str | None          # VN_API_KEY → <PROVIDER>_API_KEY → the keychain
```

### 1.2 New settings (add the default and a comment to config.sh, and list them in the README's table)

| Variable | Default | Meaning |
|---|---|---|
| `VN_CONFIG_DIR` | `~/.config/voice-notes` | Where user settings and data live |
| `VN_USER_DATA` | `$VN_CONFIG_DIR` | Where dictionaries, profiles and templates live |
| `OUTPUT_TARGET` | `obsidian` | `obsidian` (`[[links]]`, opened with `obsidian://`) / `folder` (relative links, opened with `open`) |
| `OUTPUT_LAYOUT` | `daily` | `daily` (append to a date note) / `meeting` (one file per meeting) |
| `OUTPUT_TRANSCRIPT` | `1` | Keep the full transcript in a separate file. 0 means the summary only |
| `NOTES_DAILY_DIR` | `daily_notes` | The date-note folder name under `$VAULT` |
| `NOTES_MEETING_DIR` | `meetings` | The folder name for `OUTPUT_LAYOUT=meeting` |
| `NOTES_TRANSCRIPT_DIR` | `transcripts` | The full-transcript folder name |
| `SUM_PROVIDER` | `ollama` | `ollama` / `anthropic` / `openai` |
| `SUM_MODEL` | per provider | ollama `gemma4:latest`, anthropic `claude-sonnet-5-5`, openai `gpt-5.5` |
| `SUM_BASE_URL` | per provider | ollama `http://localhost:11434`, anthropic `https://api.anthropic.com`, openai `https://api.openai.com/v1` (point this elsewhere for an OpenAI-compatible server such as LM Studio; Azure OpenAI has a different URL and auth shape, so it is out of scope for v1) |
| `SUM_TEMPLATE` | `minutes` | The summary template (a name, or a path to a `.md`) |
| `PROFILE_FILE` | `$VN_USER_DATA/profile.txt` | The industry/role text |
| `SHOT_PROVIDER` | `$SUM_PROVIDER` | The provider used for image description (the model is the existing `SHOT_MODEL`) |
| `POLISH` | `off` | `off` / `api` (`SUM_PROVIDER`'s LLM with `data/polish-prompt.txt`) / `claude-cli` (the current yomiyasu). The old `YOMIYASU=1` reads as `claude-cli` and `YOMIYASU=0` as `off` |
| `POLISH_MODEL` | `$SUM_MODEL` | The model for `POLISH=api` |
| `SYS_CAPTURE` | `tap` | How the far side (what the Mac plays) is captured. `tap` (a Core Audio process tap; nothing extra to install) / `blackhole` (the old way; needs BlackHole and a multi-output device) / `off` (do not capture it — for people who only hold in-person meetings) |
| `VN_API_KEY` | (none) | The API key for any provider (when passed through the environment). Failing that, `ANTHROPIC_API_KEY` / `OPENAI_API_KEY`, then the keychain (service `voice-notes`, account = the provider name) |

The existing `VAULT` is used as **where notes go** for both targets (the name is kept for compatibility).
`VAULT`'s default, `~/vtakaj/haru`, is specific to the author, so the default becomes empty, and an empty value stops the run with a prompt to run `voice-notes setup`.
`MIC_NAME`'s default, `MacBook Proのマイク`, is the same: when empty, the built-in microphone is chosen automatically (`rec-start.sh` takes the first input containing `Built-in`, `内蔵` or `MacBook` from `ffmpeg -list_devices`).

## 2. Summary templates (implemented by B)

`templates/<name>.md`:

```markdown
---
name: 議事録
description: 会議の議事録。概要・議題ごとの詳細・決定事項・タスク・未決
sections:
  - 概要
  - 議題ごとの詳細
  - 決定事項
  - タスク
  - 未決・要確認事項
task_table: タスク
title: true
---
(everything below is the instruction given to the LLM; put the body of the current data/summary-prompt.txt here)
{{PROFILE}}
...
```

- The front matter is parsed with the standard library alone (only `key: value` and `- item` lists are interpreted; no more YAML than that is used).
- `sections` — the `### ` headings in the body. `summarize.validate` uses **this list** to check that the sections are all present.
- `task_table` — validate the section of that name as a three-column table of task / owner / due date (a template without `task_table` skips the table check).
- `title: true` — require `タイトル: …` on the first line (the existing behaviour). `false` means it is not required and `--title-file` stays empty.
- Placeholders in the body: `{{PROFILE}}` (the contents of profile.txt, or a blank line), `{{ME}}` (the "this is what you are called" sentence built from me.txt, in the existing wording), `{{TERMS}}` (the output of `terms.py --prompt`), `{{SECTIONS}}` (`### name` headings joined by newlines). When the body has no placeholders, TERMS and ME are appended at the end as before (compatibility).
- `data/summary-prompt.txt` moves into `data/templates/minutes.md` (and the file is deleted; there is no need to keep compatibility with a user's own `$VN_USER_DATA/summary-prompt.txt` as the body).
- The shipped templates: `minutes` (the current minutes), `oneonone` (1-on-1: recent news, concerns, feedback, until next time), `sales` (sales call: the customer's situation, problems, proposal, next actions), `lecture` (lecture/webinar: key points, takeaways, questions), `simple` (overview, key points, to-dos). Each within 100–200 lines. Whether anything but minutes has a `task_table` is decided per template.
- `polish-summary.py`'s instruction text is also assembled from `sections` and `task_table` (no fixed wording about "five sections" or "the task table").
- CLI: `lib/summarize.py --list-templates`, `--template NAME` (the same as `SUM_TEMPLATE`), `--check-template PATH` (validate the front matter only).

## 3. The LLM client `lib/llm.py` (implemented by B)

```python
class LLM:
    def __init__(self, provider=None, model=None, base_url=None, api_key=None): ...   # omitted values come from the environment (SUM_*)
    def generate(self, prompt, *, system=None, images=None, max_tokens=8192,
                 num_ctx=None, temperature=None) -> Result   # images: a list of PNG/JPEG bytes
    def ping(self) -> str        # check the connection and that the model exists; raises on a problem (the message is in Japanese)
Result: .text, .done_reason ('stop' | 'length' | other), .usage (dict, {} when absent)
```

- Networking uses `urllib.request` alone (no extra packages). The read timeout is the environment variable `LLM_TIMEOUT` (default 600 s) and the connect timeout is 10 s. HTTP 429, 5xx and connection errors are retried up to twice with a wait (1 s, then 4 s; `Retry-After` is honoured when present). Any other 4xx is not retried and raises, with the response body's `error.message` attached to a Japanese explanation.
- `ollama` — `/api/generate` (as before; `num_ctx` is only passed to ollama; images go base64 in `images`).
- `anthropic` — the Messages API `POST /v1/messages`, headers `x-api-key` and `anthropic-version: 2023-06-01`. Images are `image` blocks (base64). `stop_reason` is mapped onto `done_reason` (`max_tokens`→`length`, `end_turn`→`stop`). Read the `claude-api` skill before implementing.
- `openai` — `POST {base_url}/chat/completions`, `Authorization: Bearer`. Images are data URLs in `image_url`. `finish_reason` is mapped over (`length`→`length`).
- API keys are found with `vnpaths.secret(provider)`. When none is found, raise in Japanese telling the user to run `voice-notes setup`.
- `summarize.py`'s automatic `num_ctx` only applies to `ollama`. The regeneration mechanism (validate, then retry) stays regardless of provider.
- `tags.py`, `describe-shots.py` and `polish-summary.py` (`POLISH=api`) use `LLM` too. `describe-shots.py` uses `SHOT_PROVIDER`.
- Tests: substitute `urllib.request.urlopen` and check each provider's request body and response parsing. Never call the real APIs.

### 3.1 Polishing (`POLISH`)

- `off` — do nothing (the default for new users).
- `api` — pass `data/polish-prompt.txt` (yomiyasu's core principles — do not change the meaning, do not add information, write auxiliary verbs in hiragana, keep the Markdown structure — condensed into 30 lines or fewer) plus the template's structural requirements to `LLM.generate`. Validation is the same as now (`check()`).
- `claude-cli` — the current `claude -p /yomiyasu` route. The `YOMIYASU_*` variable names stay usable.
- The old `YOMIYASU` is read for compatibility (`YOMIYASU=1`→`claude-cli`, `0`→`off`; an explicit `POLISH` wins).

## 4. Output: `lib/write-notes.sh` (implemented by C)

Move "3) saving the transcript", "3c) embedding images", "4) appending to the daily note" and "the notification" out of `process-audio.sh` and into `lib/write-notes.sh`, with process-audio.sh exporting the variables (`TITLE`, `TIME_RANGE`, `DATE`, `START`, `SUMMARY`, `TRANSCRIPT`, `TAGS`, `REC_ID`, `SHOT_TSV`, `SHOTS_DIR`) and calling it.
It prints "追記完了: path" and "文字起こし: path" on stdout, and leaves the path of the note written last in `$VN_CONFIG_DIR/last-note` (for the menu's "open the latest note").

| | `daily` (default) | `meeting` |
|---|---|---|
| Where the summary goes | A `## 🎙️ Title HH:MM〜HH:MM` section appended to `$VAULT/$NOTES_DAILY_DIR/YYYY-MM-DD.md` (as now) | A new `$VAULT/$NOTES_MEETING_DIR/YYYY-MM-DD_HHMM_Title.md` (suffixed `_2` if the name is taken). Front matter (date, time, title, tags; values wrapped in `"…"` with inner `"` escaped as `\"`) plus `# Title` plus the summary |
| Full transcript | `$VAULT/$NOTES_TRANSCRIPT_DIR/YYYY-MM-DD_HHMM_Title.md` (as now) | The same. With `OUTPUT_TRANSCRIPT=0` it is not created, and — rather than being appended to the summary file as a "## 全文" section — it is simply **not kept** (0 means "do not keep it") |
| How links are written | `obsidian`: `[[name]]` / `folder`: `[name](relative path)`. The relative path is computed from the two absolute paths, the destination and the target (the equivalent of `os.path.relpath`); never hardcoded as `../transcripts/` | The same |
| Images | `obsidian`: `![[media/voice-notes/ID/x.png]]` / `folder`: `![](../media/voice-notes/ID/x.png)` | The same |

- Rename `bin/open-daily-note.sh` to `bin/open-note.sh` (keeping the old name as a symlink or a one-line wrapper); `obsidian` opens `obsidian://open?path=`, `folder` runs `open <file>`. With no argument it opens `last-note`; `--today` opens today's date note (when `daily`).
- `lib/name-speakers.py` must work under both `OUTPUT_LAYOUT` values (in `meeting`, the whole file is the target), and must not break the `folder` link form either.
- Build every transcript and daily destination from `NOTES_*_DIR` (removing the hardcoded `daily_notes` / `transcripts` from `process-audio.sh`, `name-speakers.py`, `cleanup-recordings.sh`, `retag-notes.sh`, `dedup-notes.sh` and `suggest-corrections.sh`).
- Tests: run `lib/write-notes.sh` four ways (target × layout) with `VAULT=$TMPDIR/vault` and fake `SUMMARY`/`TRANSCRIPT`, and check what it produces.

### 4.1 Tidying up speech recognition (implemented by C)

- When `ASR_ENGINE=apple` fails to build or run: switch to whisper as before if `whisper-cli` is on PATH. If it is not, notify ("transcription failed; macOS 26 or later is required — check with `voice-notes doctor`") and stop processing that recording (keeping the recording file).
- The existing `WPROMPT` / `VAD` / `WHISPER_MODEL` settings stay as they are (for people who chose whisper). In the README's table, the whisper settings move down to "advanced".

## 5. The CLI `bin/voice-notes` (implemented by A; the contents of `setup` by D)

```
voice-notes setup [--defaults]      The setup wizard (re-runnable; existing values become the defaults). lib/setup/main.sh
voice-notes doctor [--report]       Checks dependencies, permissions, devices, the LLM connection and the templates. --report collects the logs and settings (keys masked) into one txt
voice-notes config list|get KEY|set KEY VALUE|unset KEY|edit|path
voice-notes templates list|show NAME|new NAME [--from BASE]|check NAME
voice-notes profiles list|show NAME|use NAME        (use copies into profile.txt and invites you to edit it)
voice-notes update                  Stops with "you have local edits" if `git status --porcelain` is not empty → git pull --ff-only → rebuild the swift binaries (rec-audio, rec-tap, speech-ja, win-list). On failure it prints the pre-pull SHA and how to get back
voice-notes migrate                 Moves the user dictionaries in $ROOT/data/ (terms.tsv, me.txt, tags.tsv, vocab*.txt, voices.json, tag-candidates.tsv, corrections.tsv) into $VN_USER_DATA (copy, confirm with cmp, then delete the original; an existing destination is set aside with a .bak suffix). For migrating the author's own machine
voice-notes uninstall               Calls uninstall.sh
voice-notes start [--no-mic] | stop | process <recording>   Wrappers around the existing scripts
voice-notes version                 git describe, or the short SHA
```

- Symlinked to `~/.local/bin/voice-notes` (install.sh creates it). The old symlinks in `$HOME/bin` are left alone.
- What `doctor` checks: macOS ≥ 26, whether it is Apple Silicon, the Xcode CLT (`swiftc`), `ffmpeg` / `jq` / `SwitchAudioSource`, the BlackHole input device, a multi-output device containing BlackHole, SwiftBar's installation and plugin symlink, that `VAULT` exists, the connection to `SUM_PROVIDER` (`llm.py --ping`), `claude` and the yomiyasu skill when `POLISH=claude-cli`, template validation, that `DIARIZE_PY` exists when `DIARIZE=1`, and Terminal's permissions (microphone, accessibility, screen recording — these cannot be read with `tccutil`, so they are judged indirectly by whether `bin/win-list`'s titles are empty and whether `osascript` can reach System Events, and anything that cannot be settled is reported as "unverified").
  The result is one ✅ / ⚠️ / ❌ line each, with the fix.

## 6. The installer and the wizard (implemented by D)

### 6.1 `install.sh`

The official procedure is two steps: `curl -fsSL -o /tmp/voice-notes-install.sh https://raw.githubusercontent.com/vtakaj/voice-notes/main/install.sh && bash /tmp/voice-notes-install.sh`. Running `./install.sh` from a clone works too. So that it does not break when run through a pipe (stdin not a tty), interactive `read` reads from `/dev/tty`. It must be safe to run any number of times (idempotent).

1. macOS 26 or later (`sw_vers -productVersion`). If not, explain and stop. On Intel, warn and continue.
2. Xcode Command Line Tools. If absent, trigger `xcode-select --install`, print "run the same command again once installation finishes", and exit (do not sit waiting).
3. Homebrew. If absent, print the official one-liner and **stop** (do not install things on someone else's Mac unasked).
4. The repository: clone into `VN_HOME` (default `~/.local/share/voice-notes`), or `git pull --ff-only` if it is already there. When run from inside an existing clone, use that location (the Brewfile is inside the clone, so the clone comes first).
5. `brew bundle --file="$VN_HOME/Brewfile"`. The Brewfile: `ffmpeg`, `jq`, `switchaudio-osx`, and the `swiftbar` cask. **BlackHole and Ollama are not in the Brewfile**: the default recording path (the process tap of section 12) does not need BlackHole. BlackHole is installed in a step of its own only when the wizard picks `SYS_CAPTURE=blackhole` (`brew install --cask blackhole-2ch`; say up front that an administrator password is needed, and afterwards wait until `ffmpeg -list_devices` shows BlackHole — if it does not, explain the restart and stop). Ollama is installed with `brew install --cask ollama` when the wizard picks `ollama`.
6. Build the swift binaries up front (so there is no wait when recording starts).
7. Symlinks: `~/.local/bin/voice-notes`, and the SwiftBar plugin `~/.config/swiftbar/plugins/recording.2s.sh`. If SwiftBar's plugin folder is unset, write `defaults write com.ameba.SwiftBar PluginDirectory "$HOME/.config/swiftbar/plugins"`.
8. Start `voice-notes setup` (`--no-setup` skips it).
9. Finish with a bullet list of "what is left for you to do by hand": the multi-output device (if creating it failed), Terminal's three permissions, and starting SwiftBar and having it start at login.
- `--dry-run` prints only what it would do (this is what the tests use; it does not run brew).
- `uninstall.sh`: removes the symlinks and the SwiftBar plugin (deleting only links whose `readlink` target is inside this repository) and asks whether to keep `$VN_CONFIG_DIR` and the recordings. It does not remove brew packages (they may be used elsewhere).

### 6.2 `voice-notes setup` (`lib/setup/main.sh` and `lib/setup/NN-*.sh`)

The dialogue is bash `read -p`. Each step offers the existing value as the default, as `[Enter で既定]`. `--defaults` fills everything in without asking (for tests). Writing goes through `vn_config_set`.

1. **Destination** — list the Obsidian vaults (`vaults[].path` from `~/Library/Application Support/obsidian/obsidian.json`) by number; picking one sets `OUTPUT_TARGET=obsidian` and `VAULT` to that path. "Specify a folder" sets `OUTPUT_TARGET=folder`. Then `OUTPUT_LAYOUT` (daily / meeting) and `NOTES_*_DIR` (the defaults are fine).
2. **The microphone and how to capture the far side** — pick `MIC_NAME` from the input list of `ffmpeg -f avfoundation -list_devices true -i ""`. The far side (what the Mac plays) defaults to a **process tap** (`SYS_CAPTURE=tap`, see section 12; nothing extra to install). `bin/rec-tap --probe` records two seconds, raising the permission dialog, and confirms that it worked. On failure, show why and offer `blackhole` (installing BlackHole, then trying to create the multi-output device with `lib/make-multi-output.swift` — CoreAudio's `AudioHardwareCreateAggregateDevice`, `kAudioAggregateDeviceIsStackedKey=1`, sub-devices = the default output plus BlackHole, master = BlackHole, drift compensation on the physical one — and showing the Audio MIDI Setup steps if that fails).
3. **Industry and role** — pick from `data/profiles/` and write `profile.txt`. After picking, ask for "an optional extra sentence". Ask **what you are called** and write `me.txt` (surname, nickname).
4. **The summarizing LLM** — `ollama` / `anthropic` / `openai` / `OpenAI-compatible (URL)`.
    - ollama: explain if it is not installed. Read the RAM with `sysctl hw.memsize` and propose `gemma4:latest` at 16 GB or more and `qwen2.5:7b` below that, then run `ollama pull` (letting the progress scroll through).
    - anthropic / openai: enumerate what will be sent and confirm (**the full transcript, the summary, the tag candidates, the screen images when `SHOT_DESCRIBE=1`, and the glossary and profile text**; the destination is `SUM_BASE_URL`). Ask y/N whether the organization's policy has been checked, and fall back to ollama on N. Read the key with `read -s` and pass it to `vn_secret_set`'s stdin for the keychain (never in an argument). Offer the default model name. Confirm the connection with `llm.py --ping`.
5. **Polishing** — `off` (default) / `api` / `claude-cli` (offered only when the `claude` command and `~/.claude/skills/yomiyasu` exist).
6. **Template** — pick `SUM_TEMPLATE` from the `templates list` listing.
7. **Optional features** — automatic Teams recording (`AUTO_REC_APPS`, and whether to add Zoom), meeting-title detection (`MEETING_TITLE`, noting that it needs Accessibility permission), speaker separation (whether to run `bin/setup-diarize.sh` now, noting that it needs a Hugging Face account and about 1 GB).
8. **Initializing the dictionaries** — copy from `*.example` when `terms.tsv`, `tags.tsv`, `vocab.txt` or `vocab-ignore.txt` is missing (leaving existing ones alone).
9. **Finishing up** — run `voice-notes doctor` and list what is left by hand (permissions, the multi-output device, starting SwiftBar).

### 6.3 Additions to the SwiftBar menu (`swiftbar/recording.2s.sh`, implemented by D)

At the end of the idle menu (before "📁 録音フォルダを開く"):

```
📝 要約テンプレート: 議事録 ▸      A submenu of template names (collected from `$VN_USER_DATA/templates/*.md` and `data/templates/*.md` with a bash glob, reading the front matter's name line with sed, so Python is not started every 2 seconds). Picking one runs `voice-notes config set SUM_TEMPLATE <file stem>` (passed as param1/param2; names may only contain `[A-Za-z0-9_-]`)
🤖 要約 AI: ollama / gemma4:latest  (display only; the submenu has "変更する（設定ウィザード）")
⚙️ 設定…                            voice-notes setup in Terminal (through rec-start-term.sh)
🩺 診断                             voice-notes doctor in Terminal
📝 最後のノートを開く                bin/open-note.sh
```

"📝 今日のノートを開く（Obsidian）" is shown only when `OUTPUT_LAYOUT=daily`, with "Obsidian" dropped from the wording.
When `VAULT` is empty (unset), "⚙️ まず初期設定を行ってください" is shown in place of starting a recording.

## 7. Documentation (implemented by E, after the implementation is done)

- `README.md` — rewritten for users (one screen: what it does → requirements → install → setup → everyday use → changing settings → when something goes wrong). The detailed explanations in the current README move to `usage.md` (features in detail) and `config.md` (the table of every variable). Nothing is cut; it is moved.
- `install.md` — a procedure document (the tejunsho skill): "from a brand-new Mac to your first recording", including the order the permission dialogs appear in.
- `architecture.md` — stays developer-facing. Add one section covering this design's decisions.

## 8. Tests and verification

- `tests/` — `python3 -m unittest discover -s tests` (template front matter, `validate` following the template, assembling requests and parsing responses for `llm.py`'s three providers, `vnpaths`'s ordering, `polish`'s `YOMIYASU` compatibility). And `tests/sh/*.sh` (`config.sh` precedence, `vn_config_set`'s replacement, `write-notes.sh`'s four combinations, `install.sh --dry-run`, that `voice-notes doctor` does not crash).
- End-to-end on real hardware — run one existing recording through `VAULT=$TMPDIR/vault OUTPUT_TARGET=folder OUTPUT_LAYOUT=meeting bin/process-audio.sh …` and confirm that ollama attaches a summary (the PM does this; the sandbox cannot reach localhost, so it runs outside).
- Compatibility — the author's own environment (`OUTPUT_TARGET=obsidian`, `OUTPUT_LAYOUT=daily`, `POLISH=claude-cli`) must produce the same output as before, and the same again after `voice-notes migrate` moves the dictionaries out of `data/`.

## 9. Who implements what, and who owns which file (two people never touch the same file)

| Owner | What they own |
|---|---|
| A — settings foundation and CLI | `config.sh`, `lib/config-lib.sh`, `bin/voice-notes`, `lib/cli/*.sh`, `bin/rec-start.sh` (the MIC_NAME auto-selection only), `bin/setup-diarize.sh`, `bin/suggest-corrections.sh`, `lib/build-whisper-prompt.sh`, `bin/retag-notes.sh`, `bin/dedup-notes.sh`, `bin/cleanup-recordings.sh` (`$DATA/x` → `vn_user_file x`, `transcripts` → `$NOTES_TRANSCRIPT_DIR`), `tests/sh/config*.sh` |
| B — LLM, templates, profiles | `lib/llm.py`, `lib/vnpaths.py`, `lib/summarize.py`, `lib/tags.py`, `lib/describe-shots.py`, `lib/polish-summary.py`, `lib/terms.py`, `lib/fix-transcript.py`, `data/templates/`, `data/profiles/`, `data/polish-prompt.txt`, `data/summary-prompt.txt` (deleted), `tests/test_*.py` |
| C — output and ASR | `bin/process-audio.sh`, `lib/write-notes.sh`, `bin/open-note.sh` (formerly `open-daily-note.sh`), `lib/name-speakers.py`, `bin/name-speakers.sh`, `tests/sh/write-notes*.sh` |
| G — recording without BlackHole | `lib/rec-tap.swift`, `bin/rec-start.sh` (after A's MIC_NAME change lands; starting the sys side and the output-switching branch), `bin/rec-stop.sh` (the output-restore branch), `tests/sh/rec-tap*.sh` |
| D — installer, wizard, menu | `install.sh`, `uninstall.sh`, `Brewfile`, `lib/setup/`, `lib/make-multi-output.swift`, `swiftbar/recording.2s.sh`, `bin/rec-start-term.sh` (if needed), `tests/sh/install*.sh` |
| E — documentation | `README.md`, `usage.md`, `config.md`, `install.md`, `architecture.md` (additions only) |

Shared rules: do not commit (the PM collects the work). Comments and messages in Japanese. `sed -i ''` (BSD). `rm` is `command rm`.
The sandbox cannot write to `~/.config`, so tests use `VN_CONFIG_DIR=$TMPDIR/…`. `open`, `osascript` and talking to localhost fail in the sandbox (that is not a defect in the code).

## 10. Alternatives considered

- **A native menu bar app** — permissions for the microphone, accessibility and screen recording could be granted to the app itself, removing the detour through Terminal. But it means rewriting the UI layer, and distribution needs signing and notarization (the Apple Developer Program). When the users are colleagues who are engineers, SwiftBar plus Terminal's permissions is enough. A candidate for the next stage. (Taken up in section 26, without notarization: the app is built and signed ad hoc on the user's Mac.)
- **A Homebrew tap** — `brew install vtakaj/tap/voice-notes` looks good, but there is the formula to maintain and the problem of where user data lives (the Cellar gets replaced). `install.sh` plus `voice-notes update` is enough.
- **Keeping whisper.cpp** — to match the request that "speech recognition from macOS is enough", it is dropped from the installer. The code stays, as `ASR_ENGINE=whisper` (cheaper than deleting it).
- **Making polishing mandatory** — yomiyasu is a Claude Code skill of the author's and does not exist on other people's Macs. `POLISH=api` carries a simplified prompt, and the default is off.
- **docx / txt output** — "output shape" in the request was read as the shape of the note (where it goes × its layout). docx needs pandoc, so it is deferred past v1. Room is left to add `OUTPUT_FORMAT` if it is ever needed.

## 12. Recording without BlackHole (implemented by G; an additional request from the user, 2026-12-02)

The request was "look into a way that does not use BlackHole" and "usable straight away, with nothing but install and setup".

### 12.1 The methods compared

| Method | Extra installation | Permission | Switches the output device | Notes |
|---|---|---|---|---|
| BlackHole plus a multi-output device (current) | A virtual device (administrator password, sometimes a restart) and creating the device in Audio MIDI Setup | Microphone only | Switches while recording (the volume slider stops working) | Proven. Making Bluetooth the primary causes a silent-recording accident |
| **A Core Audio process tap** (`CATapDescription` + `AudioHardwareCreateProcessTap`, macOS 14.2 or later) | None | "System audio recording" (System Settings > Privacy & Security > Screen & System Audio Recording; a dialog the first time) | Not needed | Takes what the Mac plays before the output device. Can also be narrowed per app (Teams alone). This tool assumes macOS 26 or later, so it is always available |
| ScreenCaptureKit audio capture (`SCStream`'s `capturesAudio`) | None | "Screen recording" | Not needed | Needs screen-recording permission even though no screen is captured. The second choice when the tap is unavailable |
| An aggregate device bundling the mic and BlackHole | BlackHole | Microphone | Not needed | The author tried it and everything went silent at startup (architecture.md, section 2). Not taken |

**What is taken**: the process tap becomes the default (`SYS_CAPTURE=tap`), with BlackHole left as the fallback (`blackhole`).

### 12.2 `lib/rec-tap.swift` (`bin/rec-tap`)

```
bin/rec-tap <out.wav>                  Records what the Mac plays to a 16 kHz mono WAV. Closes and exits on SIGINT/SIGTERM (like rec-audio)
bin/rec-tap --probe                    Records two seconds and reports success through the exit code (0: recorded / 2: no permission / 3: cannot create a tap). Used by the wizard and doctor. This is also what raises the permission dialog
bin/rec-tap --list                     Lists the output devices and the processes making sound (for investigation)
Environment variable REC_TAP_APPS      Space-separated bundle ids. When set, only those apps' audio is recorded (empty, the default, means everything; `CATapDescription(stereoGlobalTapButExcludeProcesses:)` excludes ourselves)
```

- How it is built: `CATapDescription` (`isPrivate = true`, `muteBehavior = .unmuted`) → `AudioHardwareCreateProcessTap` → an aggregate device holding only the tap (`kAudioAggregateDeviceTapListKey`, `kAudioAggregateDeviceIsPrivateKey = 1`, `kAudioAggregateDeviceTapAutoStartKey = 1`) → receive the input buffers with `AudioDeviceCreateIOProcIDWithBlock`, downsample to 16 kHz mono with `AVAudioConverter`, and write. Destroy the device and the tap on exit.
- Like `rec-audio.swift`, when a gap is found from a buffer's timestamp it is filled with silence, and the number and length of fills is logged on exit (`rec-stop.sh` copies it over; at most 5 seconds are filled at a time).
- Permissions: `bin/rec-tap` runs inside Terminal (the existing `rec-start-term.sh` route). The first time, macOS shows a dialog saying Terminal is trying to record system audio. If it is denied, `--probe` returns 2 and `rec-start.sh` notifies "allow Terminal under System Settings > Privacy & Security > Screen & System Audio Recording" and **keeps recording with the microphone alone** (losing no recording). **Whether this dialog appears at all for a CLI started from Terminal must be checked on real hardware** (if it does not, try a binary with `NSAudioCaptureUsageDescription` embedded in its `Info.plist` — `swiftc -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist` — and if that still fails, switch to ScreenCaptureKit audio capture; record which was taken and why in `architecture.md`).
- Before implementing, confirm Apple's own documentation (`CATapDescription`, `AudioHardwareCreateProcessTap`, `kAudioAggregateDeviceTapListKey`) with WebFetch. Do not write it from memory.

### 12.3 The branches in `bin/rec-start.sh` / `bin/rec-stop.sh`

- `SYS_CAPTURE=tap` — the sys side starts `bin/rec-tap "${BASE}_sys.wav"`. **The output device is not switched** (and `/tmp/rec-prev-output` is not written). Add `rec-tap` to `REC_PROC_PATTERN`. `rec-stop.sh` skips restoring the output.
- `SYS_CAPTURE=blackhole` — as it is now.
- `SYS_CAPTURE=off` — the sys side is not started (the opposite of `--no-mic`; with both off, stop).
- Bleed removal (`BLEED_DEDUP=auto`) decides from "the output device name at the start of the recording", so even with tap the name from `SwitchAudioSource -c -t output` is written to `${BASE}_out.txt` (check how it is written now and write to the same place).
- Everything downstream (`process-audio.sh` and later) is unchanged, because `_sys.wav` has the same shape.

### 12.4 Tests and acceptance

- `tests/sh/rec-tap-build.sh` — that it builds with `swiftc` (possible inside the sandbox).
- On real hardware (the PM and G do this outside): `bin/rec-tap --probe` raises the permission dialog and returns 0 → record 20 seconds while playing music or YouTube and confirm with `ffmpeg -af volumedetect` that the peak is above -50 dB → `bin/rec-start.sh` → record a minute of a Teams test call or a video's audio → `bin/rec-stop.sh` → `_sys.wav` is transcribed and "相手" lines appear.
- That existing BlackHole recording (`SYS_CAPTURE=blackhole`) still works as before.

### 12.5 What remains for "usable with nothing but install and setup"

With the tap as the default, only three things are left for the user to do by hand after installing (the end of the wizard and `doctor` list whichever are outstanding).

1. Allow the two permission dialogs that appear on the first recording (microphone, system audio recording).
2. Start SwiftBar and set it to start at login (the wizard tries `open -a SwiftBar` and adding a login item with `osascript`).
3. Only when using the optional features: meeting-title detection (Accessibility), screenshots (screen recording), speaker separation (a Hugging Face account).

Because choosing Ollama means a long model download (9.6 GB), the wizard states the timings up front: "an API is usable within minutes; a local LLM takes 10–30 minutes to download".

## 13. Where the implementation departed from the design (reported by the owners, confirmed and accepted by the PM)

- **Settings (A)** — `VN_USER_DATA`'s default is decided after the user settings file is read (so it can be set in the file). `config set` refuses `*API_KEY*`, `VN_CONFIG_DIR`, `PATH` and `HOME` (keys go to the keychain). `vn_secret_set` pipes the command into `security -i`'s stdin, and reads it back afterwards to confirm. `cleanup-recordings.sh` alone does not stop when VAULT is empty; it does nothing and exits 0 (because SwiftBar calls it every 2 seconds). Added `SHOT_BASE_URL`, `migrate --dry-run`, and `profiles use NAME` (which creates profile.txt). `migrate` creates profile.txt from `it-engineer` if there is none.
- **LLM (B)** — `temperature` is not sent to anthropic (Sonnet 5.5 returns 400). Anthropic proper gets `fallbacks: "default"`. API models have a `max_tokens` floor of 2048; summaries use 8192 on ollama and 16000 on an API. OpenAI proper uses `max_completion_tokens`, compatible servers use `max_tokens` plus `temperature`. `generate()` gained `think` (ollama), `json_schema` and `timeout`. An ollama summary still gets 3600 seconds when `LLM_TIMEOUT` is unset. A `title: false` template produces no title. The task table exists in minutes / oneonone / sales and not in lecture / simple. `POLISH` also accepts `0`/`none`→off and `1`/`yomiyasu`→claude-cli.
- **Output (C)** — in `meeting` layout the Obsidian links are written as vault-relative paths, `[[transcripts/name]]` and `[[meetings/name]]` (because the meeting file and the transcript share a name). When the meeting file gets a `_2`, the transcript is renamed to match. Even with `OUTPUT_TRANSCRIPT=0` the images go into the summary note (`### 画面に出た資料` → `#### mm:ss`). In `folder` relative links, only spaces, `(`, `)` and `%` are percent-encoded. The `open-daily-note.sh` wrapper resolves the real file with `readlink -f` (because it is called through a symlink in `~/bin`). Added: `open-note.sh --print`, `open-note.sh <file>`, `open-note.sh --today YYYY-MM-DD`, `write-notes.sh --name` (the single place that decides a note's file name), and `VN_NOTIFY=0` (for tests). name-speakers' backup location is a vault-relative path (to avoid collisions between identical names).
- **ASR (C)** — without whisper-cli, both `ASR_ENGINE=whisper` and an old single-WAV recording notify and exit 1.
- **Recording (G)** — besides the Core Audio process tap, `bin/rec-tap` has a second method, ScreenCaptureKit audio capture (`REC_TAP_ENGINE=sck`, permission "screen recording"). `--probe` plays a -80 dBFS sound itself and judges with a tap that captures only our own process, muted (because without permission the data still arrives as zeros, indistinguishable from silence). `TapAutoStart` is 0 (with 1 it waits for the first sound before starting, which skews the head against the mic). When the tap is unavailable, `rec-start.sh` falls back in the order sck → BlackHole (if present) → microphone alone. **The permission is judged against the responsible process that launched it (Terminal), not against rec-tap.** Started from Claude Code's shell, it was denied with no dialog, as an app with no `NSAudioCaptureUsageDescription` (measured, from tccd's log). Embedding an Info.plist in the binary did not change what is judged. Terminal.app's own Info.plist has no such key either, so Terminal may be denied as well (**unverified**; a script to check it is ready). If it is denied, rec-start.sh switches to sck (screen-recording permission) automatically. The real fix is to make rec-tap an `.app` and launch it with `open`, making it the responsible process itself (a candidate for v1.1; done in section 25).
- **Installer and wizard (D)** — `setup --only step,…` (the menu's "変更する" uses `--only llm`). Initializing the dictionaries copies the `.example` rows with their fictional company and personal names commented out with `# ` (`vocab-ignore.txt` alone is copied as is). A `--probe` result of 2 or 3 does not stop the wizard; it offers "again / BlackHole / leave it". The default for the API consent is N for a new provider and Y when it matches last time. An OpenAI-compatible URL on localhost is not asked for consent. The default for adding a login item is Y. "Turn automatic recording on/off" and "set DIARIZE=0 if speaker separation is declined" were added to the optional features. install.sh does not pull when run from inside an existing clone (updating is `voice-notes update`), uses `brew bundle --no-upgrade`, and skips the cask when SwiftBar was installed outside brew. uninstall moves things to `~/.Trash` rather than deleting them, and everything defaults to "keep". The template, LLM, settings and diagnostics menu items appear only while idle. `lib/make-multi-output.swift` has only been confirmed to build (creating a real device on hardware is unverified; the name it creates is "Mac と BlackHole" for the built-in speakers).
- **Post-review fixes, and implementation not in the design (PM)** — `$VN_CONFIG_DIR/processed.tsv` (write-notes.sh appends "recording id<TAB>note path", and cleanup-recordings.sh uses it to decide "processed" when `OUTPUT_TRANSCRIPT=0`). rec-start.sh reads the output name from `rec-tap --list` when SwitchAudioSource is absent. install.sh skips the pull when `VN_HOME` has local edits. uninstall.sh also asks about the keychain entries and the repository itself. doctor only checks BlackHole and the multi-output device when `SYS_CAPTURE=blackhole`. migrate moves `whisper-prompt.txt` too. `Speakers` (a Mac displaying in English) was added to `BLEED_OUTPUTS`'s default. `Speakers` and "otherwise `<output name>とBlackHole`" (the name make-multi-output.swift creates) were added to the blackhole output-switching table. The fallback to sck is tried not only on exit code 2 but on 3 and on a build failure. A stale `/tmp/rec-prev-output` is removed when a tap or off recording starts. `POLISH`'s aliases are normalized once, in config.sh. So that SwiftBar does not call cleanup every 2 seconds on a Mac with no recordings folder yet, cleanup leaves a marker and the plugin only calls it when the folder exists. `$VAR` immediately before a full-width character was unified to `${VAR}` (in the existing code too).
- **Review points not taken** — wrapping all of `install.sh` in a `main()` (the official procedure is now download-then-run in two steps, so the pipe problem is unlikely; interactive reads come from /dev/tty). Testing rec-start.sh's branches (it would need the hardcoded /tmp paths turned into variables, so it goes together with moving the state files, which is a separate task).

## 14. The bug where recording would not start from the menu (fixed 2026-12-03)

### Symptom
Pressing "🔴 録音開始" in SwiftBar did not start a recording. Automatic Teams recording left "開始: 対象アプリがマイクを使い始めた" in `/tmp/auto-rec.log` but produced no recording file either (all four attempts from 2026-12-02 13:59 onward). `voice-notes doctor` reported 23 ✅ / 1 ❌, with the microphone check passing.

### Cause (confirmed by measurement)
voice-notes settings were left **in a corrupted form** in Terminal.app's environment.

- `config.sh` `export`s the settings, so they spread into child processes as environment variables.
- Terminal.app holds on to the environment it was started with and passes it to windows opened later (`do script`). Once Terminal.app is launched from an environment carrying voice-notes settings, every window from then on has them as environment variables.
- Somewhere along that path, Japanese values were encoded as UTF-8 twice.
  `MacBook Proのマイク` (`e3 81 ae …`) → `MacBook Proã®ã¤ã¯` (`c3 a3 c2 81 c2 ae …`).
  `TAG_BASE` (文字起こし), `TEAMS_TITLE_PREFIXES` (会議への参加) and `TEAMS_MAIN_PAGES` were corrupted the same way.
  Where the double encoding happens is **unverified** (it looks like either Apple Events or LaunchServices).
- `vn_config_load` gives environment variables priority over the settings file (by design, for `SUM_MODEL=x bin/rec-stop.sh`).
  So the corrupted `MIC_NAME` won, `idx_of "$MIC_NAME"` matched nothing in the input list, and `rec-start.sh` exited 1 with "エラー: 入力デバイスが見つかりません".
- Running `doctor` from anywhere but Terminal (Claude Code's shell, for instance) gives a clean environment, so it passed and the symptom did not reproduce. That is the whole of "diagnostics pass but recording will not start".

`MIC_NAME` only began spreading as an environment variable with the distribution work. Before that it was a value written in the repository's `config.sh` (not `export`ed), but `voice-notes setup` started writing it into the user settings file, and `vn_config_load` started `export`ing it.

### What was fixed
1. **Anything the menu runs through Terminal runs from the settings file and the defaults alone.**
   `bin/rec-start-term.sh` inserts `lib/run-clean.sh`, which `unset`s the voice-notes settings variables before `exec`ing the real program. The names to drop are collected by `vn_env_strip_names` (`lib/config-lib.sh`) from the repository's `config.sh` and the user settings file. The location variables (`ROOT` / `DATA` / `LIB` / `VN_CONFIG_DIR` / `VN_USER_DATA` / `PATH` / `HOME`) are not dropped.
   A one-off override (`SUM_MODEL=x bin/rec-stop.sh`) does not go through this route and is unaffected.
   Listing `env -u` flags was rejected: the command line that can be passed to Terminal is cut at about 1000 characters, and with 60 variables it is severed midway and run anyway (measured).
2. **When a device is missing, do not give up on the recording — start with whatever can be recorded.**
   If the configured microphone is not in the input list, fall back to the built-in one; if BlackHole is absent, give up on the far side; exit 1 only when both fail. Losing a whole meeting is worse than a recording with the wrong microphone name.
3. Tests — checks for `vn_env_strip_names` and `lib/run-clean.sh` were added to `tests/sh/config-lib.sh`.

### What was confirmed
Recording was measured starting through the same route as the menu (`bin/rec-start-term.sh`), producing both `_mic.wav` and `_sys.wav` (BlackHole), with the output device switching to "Mac と BlackHole" and switching back on stop.
`MIC_NAME` was also confirmed to hold the correct bytes inside Terminal, with `idx_of` returning 1.

## 15. The author's Mac switched to tap (2026-12-03)

The question left open in section 12 — whether Terminal can be granted system-audio-recording permission — was measured, and it can. The author's Mac moved `SYS_CAPTURE` from `blackhole` to `tap` (the repository default).

| What was checked | Result |
|---|---|
| `rec-tap --probe` (tap method, inside Terminal) | Exit code 0. Sound in 4 of 10 buffers |
| `rec-tap --probe` (sck method, inside Terminal) | Exit code 0 |
| A real 32-second recording with `SYS_CAPTURE=tap` | `_sys.wav` at mean -22.6 dB / max -4.3 dB (`say` and Glass.aiff are in it). `_mic.wav` recorded too |
| The output device during recording | Does not switch (stays `MacBook Proのスピーカー`). `/tmp/rec-prev-output` is not created either |
| `voice-notes doctor` from Terminal | ❌ 0 / ⚠️ 0 / ✅ 23 |

BlackHole and the multi-output device are no longer used (they were not removed; switching back to `SYS_CAPTURE=blackhole` makes them work again).

### A false negative in doctor, fixed

System-audio-recording permission is judged against **the app that launched it**, not against rec-tap, so running `doctor` from anywhere but Terminal (Claude Code's shell, an editor's terminal) was always denied even when the permission was granted, producing a ❌ saying there was no permission. As with accessibility and screen recording, `TERM_PROGRAM != Apple_Terminal` now reports "unverified" and asks you to run it again from Terminal.

## 16. The menu's "設定" and "診断" appeared not to open (2026-12-03)

`bin/rec-start-term.sh` reuses a single Terminal window (opening one each time would pile them up with every recording).
AppleScript's `do script … in <window>` only feeds that window and does not bring Terminal to the front, so once reuse kicked in, both the setup wizard and the diagnostics were **running silently in a window behind everything else**.
All the user could see was "pressing it opens nothing" (when a new window is opened Terminal does come forward, so there is no way to notice until reuse begins).

`--front` was added. With it, `set index of <window> to 1` brings that window forward and `tell application "Terminal" to activate` brings Terminal to the front (`activate` happens outside the `tell`; coming forward while the window is still being searched for would steal the user's focus).

In the SwiftBar menu, `--front` is only attached to the things the user is meant to watch and type into.

| Menu item | --front |
|---|---|
| ⚙️ 設定… / ⚙️ まず初期設定を行ってください / "変更する" under the summary LLM / 🩺 診断 | Attached |
| 🔴 録音開始 / 🔴 録音開始（マイクなし） / starting the screenshot watcher during a recording | Not attached (so automatic recording does not put Terminal in front of Teams during a meeting) |

A check was added to `tests/sh/install-swiftbar-menu.sh` that the four items carry `param1=--front` and that starting a recording does not.

## 17. CI and a lint for the project's own conventions (2026-12-03, from the video and the cursor/plugins study)

The conclusion of studying how `cursor/plugins` is built was "move promises written in prose into gates a machine can enforce".
What was blank in this repository was static analysis and CI, so only those were filled in.

- `.github/workflows/test.yml` — two jobs. `lint` runs the conventions lint and `shellcheck -S error` on ubuntu (where shellcheck is already installed, so it is fast); `test` runs `tests/run.sh` on macOS.
  A change to `docs/**` or `README.md` alone does not trigger them — **the filters were removed on 2026-12-04; see section 21**.
  For shellcheck **only errors are a gate**; warnings and below are shown for reference with `continue-on-error`
  (it had never been run against this repository and the count was unknown, so making it a gate would have started CI off red).
  Raise it to `-S warning` once the count is cleared — **done on 2026-12-04; see section 20**.
- `tests/sh/lint-conventions.sh` — rules of this repository's own that shellcheck does not look at: four at first,
  and from section 24 on also the no-comment rule, the `--help` header ranges, `command rm` and ruff.
  The BSD form of `sed -i` (section 9), building note folder names from `NOTES_*_DIR` (section 4),
  keeping author-specific values out of what is distributed (section 1.2), and not adding more hardcoded `/tmp`.
  The last one is existing debt, so what it checks is "no more than the baseline of 116 (measured 2026-12-03)".
  Lower the baseline as things move to `$TMPDIR` (never raise it).
- `VN_TEST_SKIP="a.sh b.sh"` in `tests/run.sh` — to exclude tests whose environment CI lacks.
  Currently excluded: `rec-tap-build.sh` (it builds a Core Audio tap with swiftc; the version on GitHub's macOS runner is **unverified**).
- `Brewfile.dev` — for development. `install.sh` does not use it (users do not need shellcheck).
  shfmt is not included (it would rewrite all 66 files into one diff).

Verified on 2026-12-04, once it was pushed: `lint`, `test` and `docs` all pass on GitHub, and the `test` job
needs nothing from Homebrew on the macOS runner. Two things stayed open. `rec-tap-build.sh` is still excluded,
so whether the runner can build the tap is **unverified**. And `shellcheck` measured 28 warnings and below
across 19 files, 8 of them tests — the count the gate was waiting on, cleared the same day in section 20.

The ideas not taken were parallel agents (overkill for one person and 10,600 lines), banning comments (this repository deliberately uses Japanese comments as its explanation — **reversed on 2026-12-04; see section 19**), and a plugin manifest hierarchy (this is not a place where third parties ship extensions).

## 18. English as the project's language (2026-12-04)

The repository is public, so English became the language of everything written for other people: the documentation
(section 7 and the site below), commit messages, pull request titles and bodies, and the repository's description on GitHub.

- **The documentation is English-first with a Japanese twin.** Each page has a `.ja.md` beside it. `tools/docs-sync.sh`
  records both blobs in `tools/i18n-sync.tsv`, and `hooks/pre-commit` refuses a commit that changes only one side.
  `tests/sh/docs-i18n-sync.sh` checks the same thing in CI. After updating both sides, run `tools/docs-sync.sh --accept`.
- **`.ja.md`, not `_jp`.** mkdocs-static-i18n's suffix structure requires `.{locale}.md`; with `_jp` the language
  switcher does not work at all.
- **The site is MkDocs + Material + mkdocs-static-i18n**, published to GitHub Pages by `.github/workflows/docs.yml`
  when a change reaches `main`. English at `/voice-notes/`, Japanese at `/voice-notes/ja/`.
  Heading anchors use pymdownx's unicode-aware slugify; the default turns a Japanese heading into an id like `_2`,
  which breaks every cross-page link.
- **What stays Japanese**: everything the tool says to the person using it. CLI output, the SwiftBar menu, `voice-notes help`,
  the help text scripts print from their own header, the summarizing prompts and templates, and the test assertions.
  This is a tool for Japanese meetings and its prompts have to be in the language it summarizes.
  Translating the runtime strings is a separate task and is **not** part of this change.

## 19. Deleting the source-code comments (2026-12-04)

Section 17 recorded "banning comments" as an idea **not** taken, on the grounds that this repository used Japanese comments
as its explanation. That was reversed: the explanation moved into the documentation, and the comments were deleted.

**Why the reversal.** Once the documentation became the product (section 18), the same explanation existed twice —
in `docs/` and in a comment beside the code — and the two drift apart. One home is better than two, and the documentation
is the one people actually find.

**What was deleted**: 1,618 comments across 92 files — every `#` / `//` comment that only explained something.

**What was kept, because it is not explanation but behaviour:**

| Kept | Where | Why |
|---|---|---|
| Shebangs | every script | the kernel reads them |
| `# shellcheck disable=…` | `bin/teams-windows.sh` ×2, `lib/meeting-title.sh` | directives; deleting them makes CI fail |
| `# <bitbar.*>` metadata | `swiftbar/recording.2s.sh` | SwiftBar reads the plugin's title and description out of the head |
| The header block printed as `--help` | 12 scripts | `sed -n 'a,bp' "$0"` prints these lines verbatim. Deleting *any* earlier line shifts the range, so lines 1..b are frozen in each |

The twelve with a printed header are `install.sh`, `uninstall.sh`, `tests/run.sh`, `bin/open-note.sh`,
`bin/cleanup-recordings.sh`, `lib/setup/main.sh`, and `lib/cli/{config,doctor,migrate,profiles,templates,update}.sh`.

**Where the content went.** Design decisions and measurements were already in [architecture.md](architecture.md);
the variable reference is in [config.md](config.md); and the per-script purpose and options — which lived only in the
header comments — are now in [scripts.md](scripts.md).

**How it was done safely.** A line-based strip would have destroyed the tests: `tests/sh/write-notes.sh` has `#` and
`###` lines inside here-documents (they are the expected note content, compared byte for byte),
`tests/sh/setup-defaults.sh` and `tests/sh/config-lib.sh` write `#!/bin/bash` stubs inside here-documents, and
`tests/test_templates.py` holds `### 概要` inside Python strings. The tool therefore tracked shell here-documents and
multi-line quotes, used Python's own `tokenize` for the `.py` files, and tracked string literals in the Swift sources.
Verified afterwards: `bash -n` on every shell file, `py_compile` on every Python file, `swiftc -parse` on all five Swift
files, `tests/run.sh` 12/12 green (the byte-for-byte note comparison included), and `shellcheck -S error` clean.

Files that are configuration rather than source — `.gitignore` and the `Brewfile`s — kept their comments.

## 20. Raising the shellcheck gate to `-S warning` (2026-12-04)

Section 17 gated CI on `shellcheck -S error` only, because the warning count had never been measured and a
red CI from the first run would have taught everyone to ignore it. The count turned out to be 28 across 19
files. All 28 are gone and the gate is now `-S warning`, so a new one fails the `lint` job.

**What the 28 were, and what each became.** Two thirds were the same two false positives; the rest were real.

| Finding | Count | What was done |
|---|---|---|
| SC2088 tilde does not expand in quotes | 8 | Directive. Every one is code that stores, matches or prints a *literal* `~` — `expand_path`, `short_path`, `_vn_expand`, the SwiftBar plugin directory, and the tests that check a `~` survives a round trip. Expanding them would break the feature |
| SC2034 variable appears unused | 7 | Three were dead and deleted (`IN_PLACE` in `install.sh`, `best`/`best_mark` in `meeting-title.sh`, `i` in `10-output.sh`, `apps` in the SwiftBar plugin). Two needed a directive: `CHOICE` is `choose`'s return value, read by the sourced `lib/setup/[0-9][0-9]-*.sh`, and `SILENT_mic` is set through `eval "SILENT_$KEY=1"` |
| SC2155 declare and assign separately | 5 | Split, so `set -e` can see the command's exit status. In `install.sh` the fix also removed a duplicate `dirname "$BREW"` |
| SC2010 `ls \| grep` | 3 | Replaced with `find -mindepth 1 -maxdepth 1`, in the three test assertions that counted or looked for files |
| SC1090 cannot follow non-constant source | 3 | `# shellcheck source=/dev/null`. All three source a state file that only exists at run time |
| SC2046 quote to prevent word splitting | 1 | **A real bug.** See below |
| SC2209 use `var=$(command)` | 1 | `PRESET=env` quoted to `PRESET='env'`; it is the string, not the `env` command |

**The one real bug.** `vn_env_strip_names` in `lib/config-lib.sh` built `sed`'s argument list as
`"$ROOT/config.sh" $([ -f "$f" ] && printf '%s' "$f")`, relying on word splitting to add the user's config
file only when it exists. With a space anywhere in `VN_CONFIG_DIR` the filename split into two arguments,
`sed` failed, and `2>/dev/null` swallowed the error, so the user's own keys were silently missed. It now
builds an array. Measured both ways with a directory named `space dir`: the old code reported the key as
absent, the new code finds it. The default `~/.config/voice-notes` has no space, so this only ever bit a
user whose home or config path had one.

**`info` and below is not a gate** and is unlikely to become one: 118 findings, of which 72 are SC2016
(`'…'` does not expand — correct in the summarizing prompts and in tests that compare literal text) and 31
are SC2015 (`A && B || C` is not if-then-else — the shape every test assertion in this repository uses).
The `lint` job still prints them with `continue-on-error`.

**A directive is now the only way past the gate**, which makes the suppressions worth keeping honest. There
are 16, each with its reason on the same line; `grep -rn 'shellcheck \(disable\|source\)' --include='*.sh' .`
lists them. One pre-existing bare `disable=SC1090` in `bin/teams-windows.sh` was given a reason while here.

## 21. Required checks on `main`, and the end of the path filters (2026-12-04)

An evaluation of the repository settings found two gaps that the CLAUDE.md table of gates did not show. The
ruleset on `main` required a pull request but **no status check**, so a red `lint`, `test` or `build` never
stopped a merge; and a second ruleset added the same day required one approving review with no bypass, which
in a repository with a single contributor leaves every pull request unmergeable.

- The older ruleset is gone and `protect-main` is the only one: pull request required, zero approvals, review
  threads resolved, no force-push or deletion, and the `lint`, `test` and `build` checks **required to pass**.
- A required check that a workflow skips never reports, and the pull request waits for it forever. That is why
  both workflows **lost their `paths` / `paths-ignore` filters**: every pull request and every push to `main`
  now runs all three jobs. They take under a minute, and the hole in section 17 — a documentation-only change
  skipping the pair check — closes as a side effect. `docs.yml` also runs `tools/docs-sync.sh --check` itself.
- `docs.yml` keeps cancelling superseded builds on pull requests, but **no longer cancels the deploy on
  `main`**: when pull requests 2 and 3 merged twenty seconds apart, the first deploy was cancelled, and had the
  second failed the site would have stayed stale.
- The shellcheck target is now every `*.sh` **plus every tracked file whose first line is a bash shebang**,
  which adds `bin/voice-notes` and `hooks/pre-commit` (71 files instead of 69). `bin/voice-notes` needed two
  directives to pass the `-S warning` gate (`VN_ENV_BEFORE` is read by the sourced `lib/cli/config.sh`; the
  command file is sourced by name). The `grep` in section 20 only looks at `*.sh`, so it does not list these two:
  there are 18 directives in all.
- The reasons on all 18 directives were then **rewritten in English**. Developer-facing text in this repository is
  English (the documentation's source of truth, commit messages) and only what the tool shows its user is Japanese,
  so a reason beside a directive belongs on the English side. CLAUDE.md now says so, and also says what the reason
  is for: why the finding does not apply on that line, not what the code does — the one human-readable text the
  source keeps.

Verified: `tests/run.sh` 12/12, the CI file list under `shellcheck -s bash -S warning` clean, the conventions
lint clean, both workflow files parse, `mkdocs build --strict` exit 0.

## 22. Dependabot (2026-12-04, issue #8)

The repository had Dependabot alerts and security updates switched on in its settings, but no
`.github/dependabot.yml`, so a vulnerable dependency would have been reported and patched while an ordinary new
release of an action or of MkDocs would never have been offered. The file now asks for version updates too.

- Two ecosystems. `github-actions` for the six `uses:` in `test.yml` and `docs.yml`, and `pip` for
  `requirements-docs.txt`. The pip updater reads every `.txt` file in the directory
  ([supported ecosystems](https://docs.github.com/en/code-security/dependabot/ecosystems-supported-by-dependabot/supported-ecosystems-and-repositories)),
  so the non-standard file name needs no extra configuration; `directory: /` is also what GitHub Actions requires.
- Weekly, and **one grouped pull request per ecosystem** (`groups` with `patterns: ["*"]`), so that a Monday does
  not bring ten pull requests that each run the three required checks.
- `Brewfile` and `Brewfile.dev` are not a Dependabot ecosystem, so `shellcheck` and the other brew formulae stay
  on `brew upgrade`.
- Alerts and security updates were already enabled (checked through the API: `vulnerability-alerts` 204,
  `automated-security-fixes` enabled), so the issue's second item needed no change.

Verified: the YAML parses, `tools/docs-sync.sh --check` passes, `mkdocs build --strict` exit 0.

## 23. Summaries in the language of the meeting (`SUM_LANG`, 2026-12-04)

Section 18 kept the prompts Japanese because "this is a tool for Japanese meetings". Issue #6 asked for English
meetings, so the rule became "the language of the meeting", with Japanese still the default.

- **One setting, `SUM_LANG`**, defaulting to `ASR_LANG`, so `ASR_LANG=en voice-notes process …` is enough for one
  meeting. `vnpaths.lang()` (Python) and `vn_lang` (bash) normalize it to `ja` or `en`; whisper's `auto` reads as `ja`.
- **Language twins beside the original**: `minutes.en.md`, `it-engineer.en.txt`, `polish-prompt.en.txt`,
  `profile.en.txt` — the same `.<lang>.` convention as the documentation. Lookup is user `en` → shipped `en` → user →
  shipped, so a shipped English template beats a Japanese template the user customized: the language of the output
  matters more than the customization. Twins are hidden from `templates list`, `profiles list` and the menu.
- **Validation accepts both languages at once** instead of switching on the language: `Title:` / `タイトル:`,
  `None` / `なし`, `TBD` / `未定`; the table header is whatever row precedes the separator; vague owners are matched by
  word in English so that "All" does not hit "Allison". A Japanese summary never contains the English markers and vice
  versa, so the union costs nothing and the existing tests run unchanged.
- **Titles**: 60 characters in English, 20 in Japanese; `shorten` cuts English at a separator or a space.
- **`ASR_LANG=auto`** picks the language per recording in `process-audio.sh` before transcription: the meeting name
  first (`ASR_LANG_EN_TITLES` / `ASR_LANG_JA_TITLES`), then a trial `ja` pass of the far side's audio whose share of
  Latin letters decides (`lib/detect-lang.py`, threshold `ASR_LANG_AUTO_LATIN`). Measured on the 2026-12-04
  recordings: 94% for the English daily read as Japanese, 16% for a Japanese meeting with English jargon. The trial
  pass costs 3–4 seconds on an 11-minute recording, so it is not reused. With whisper, `-l auto` is whisper's own
  detection and `SUM_LANG` is taken from the `result.language` field of its JSON. Per-utterance detection was not
  attempted: both recognizers take one locale, and there is no basis for comparing two transcriptions of the same span.
- **Not done (the second half of the issue)**: the speaker labels 自分/相手/話者/画面 that process-audio.sh and
  diarize.py write, the note headings, the CLI output and the menu. The English templates explain the labels instead.

## 24. Turning the honour-system rules into lint gates (2026-12-04)

Section 19 kept four kinds of comment and left the rest to discipline, and the shell conventions had two rules "the
lint does not check". A coding agent follows prose until it does not, so the rules that were only written down became
checks in `tests/sh/lint-conventions.sh`, which runs in the `lint` job and again inside `tests/run.sh`:

- **No comments in the source**: every `*.sh` (plus `bin/voice-notes` and `hooks/pre-commit`), `*.py` and `*.swift`.
  Allowed: the shebang, `# shellcheck disable=…` / `source=…`, the two `# <bitbar.*>` lines, and the `--help` header
  block of the twelve scripts, whose range the check reads out of the file's own `sed -n 'a,bp'`. The shell scanner
  tracks here-documents, multi-line quotes and `$( )` inside quotes, so the `###` lines in the test fixtures and the
  `#!/bin/bash` stubs are not false positives; the `.py` files and the Python inside the `exec python3 - <<'PY'`
  wrappers go through Python's `tokenize`, so a `#` inside a string is not one either. If the scanner loses track of a
  quote it reports that as a failure rather than silently checking less.
- **The `--help` header ranges**: for each `sed -n 'a,bp'` that points at the script itself, lines a..b are all `#`
  lines, line b+1 is not, and when a is 2 line 1 is a shebang. This is the hole section 19 called "no test catches it".
- **`command rm`, never bare `rm`.**
- **ruff** (`ruff.toml`: `E9` syntax errors and `F` pyflakes, target Python 3.9, the version macOS ships) when it is
  installed. The CI job installs it and sets `VN_REQUIRE_RUFF=1`, so a missing ruff fails there instead of being skipped;
  locally the lint says it skipped. `Brewfile.dev` installs it.

What the first run found, and what was done about it:

- `voice-notes migrate --help` printed `DRY=0`: its range `2,7p` was one line too long, and `config`, `profiles` and
  `templates` ended on a blank line. Section 19 had deleted header lines without moving the ranges.
- 60 comments had survived section 19: a one-line title on line 1 of the 25 sourced shell files (`lib/cli/`, `lib/setup/`,
  `lib/config-lib.sh`, `config.sh`) and of the five Swift sources, which the tool had skipped as a possible shebang;
  13 full-line and 16 inline comments in the Python embedded in `bin/dedup-notes.sh`, `bin/retag-notes.sh`,
  `bin/suggest-corrections.sh` and `lib/build-whisper-prompt.sh`, whose here-document bodies it had skipped; and one in
  `swiftbar/recording.2s.sh`. All deleted. Removing line 1 of the six `lib/cli/` scripts with a header moved their ranges
  to start at line 1: `config` 1–7, `doctor` 1–7, `migrate` 1–5, `profiles` 1–5, `templates` 1–6, `update` 1–5.
- 36 bare `rm` in `bin/`, `lib/` and `swiftbar/` became `command rm`.
- ruff found one f-string without placeholders (`lib/name-speakers.py`). The wider rule sets were looked at and not
  adopted: `E4`/`E7` flag the `sys.path` edits before the imports and one-letter names, which is style, not defects.

Not done, on purpose: a baseline counter like `TMP_BASELINE` for the comments. Deleting a comment is free, unlike
moving a state file, so the gate starts at zero. The pre-commit hook still checks only the documentation pair; running
the lint there would also need shellcheck installed, and CI reports the same result within a minute.

## 25. The recording helper app `bin/voice-notes.app` (2026-12-09)

Every recording started from the SwiftBar menu between the macOS 27.2.1 update (2026-12-08 08:11) and this change had a
silent microphone track, while the far side recorded normally. The cause is in tccd's log: on 27.2.1 a command that
Terminal runs on an AppleScript `do script` is attributed to the app that sent the event
(`AttributionChain: responsible={com.ameba.SwiftBar}`), and SwiftBar has no `NSMicrophoneUsageDescription`, so the
microphone request ends as `Unknown (None)` with no dialog; rec-audio exits, rec-start.sh falls back to ffmpeg, and
ffmpeg records digital zeros. The attribute survives fork, exec and `setsid` and outlives the parent. On 26.6.2 the
same route had been attributed to Terminal, which is what sections 10 and 15 relied on.

The fix is the one section 10 named as the real one: a bundle that is its own responsible process.

- `lib/app-run.swift` → `bin/voice-notes.app` (bundle id `local.voice-notes.helper`, ad-hoc signed, `LSBackgroundOnly`,
  usage descriptions for the microphone, system audio, Apple Events and speech recognition). It `posix_spawn`s one
  command, waits, forwards SIGINT/SIGTERM/SIGHUP, and writes the exit code to a status file; stdio goes to a tty, a log
  or a pair of spool files. `lib/app-build.sh` builds it (`install.sh`, `voice-notes update`, and on demand with
  `--if-needed`); the bundle is in `.gitignore`.
- `lib/app-run.sh [--wait] [--tty] [--log] [--pid-file] [--env]… -- cmd` launches it with `open -n -g -a` (`-W` to wait),
  passing the settings variables that are in the environment. `VN_APP_RUN=0`, a failed build or a failed `open` fall
  back to running the command directly with `VN_APP=direct`.
- `rec-start.sh` and `lib/rec-shots-start.sh` re-exec themselves under it unless `VN_APP` is set. `shots-target.sh`,
  `setup`'s audio probe and `doctor` run `win-list`, `rec-tap --probe` and the System Events check through it.
  `doctor`'s "run it from Terminal" gate (section 15) is gone: it now needs the app, and `vn_perm_app` in
  `lib/config-lib.sh` names "voice-notes" in every permission message (the terminal's name only when the app is
  unavailable).
- Terminal stays for what the person looks at: the recording window, the wizard, `doctor`, the window picker.

Measured after the change: `responsible={identifier=local.voice-notes.helper}` for `win-list` and the System Events
check launched through the app. `tests/sh/app-run.sh` covers the build, the executable and the wrapper's fallbacks;
every other test sets `VN_APP_RUN=0` so it never launches the real app. An ad-hoc signature identifies the binary by
its hash, so a rebuild re-asks the permissions — acceptable for a tool one person runs on their own Mac, and the
reason `--if-needed` only rebuilds when the source changed. Not done: `bin/teams-windows.sh` still calls osascript
directly, so it tests the terminal's permission, not the helper's.

Follow-up (2026-12-10): after the merge the helper never appeared in the Screen Recording or Accessibility list, so
there was nothing to switch on. macOS adds an app to those lists only when it asks through the official call; a
`screencapture` or `osascript` that fails for lack of the permission leaves no trace. `win-list --request-access
[screen] [accessibility]` now calls `CGRequestScreenCaptureAccess` and `AXIsProcessTrustedWithOptions(prompt)`;
`doctor` runs it when a check fails, the wizard when meeting titles are turned on, and the watcher on its first
failed capture — each through the helper, so the entry that appears is voice-notes. Until then the way in was the
＋ button with the bundle's path.

## 26. Our own menu bar app replaces SwiftBar (2026-12-11, issue #17)

Section 25 moved the permissions to `bin/voice-notes.app`, which left the menu that drives it belonging to another
app. SwiftBar's part was small — run `swiftbar/recording.2s.sh` every 2 seconds, draw what it prints, run the clicked
command — and installing it took a cask, a `defaults write` for its plugin folder, a symlink into that folder and a
login item added through System Events. The request ([issue #17](https://github.com/vtakaj/voice-notes/issues/17))
was to do that part ourselves.

- `lib/menubar.swift` → `bin/voice-notes-menu.app` (bundle id `local.voice-notes.menu`, ad-hoc signed, `LSUIElement`,
  the Apple Events usage description for driving Terminal). An `NSStatusItem` whose title is the script's first line
  and whose `NSMenu` is built from the rest. `lib/menubar-build.sh` builds it (`install.sh`, `voice-notes update`,
  `voice-notes menubar start`, with `--if-needed`); the bundle is in `.gitignore`.
- **The menu script did not move and keeps SwiftBar's line format.** The alternative was to rewrite the menu in Swift;
  that would have taken the menu text out of reach of `tests/sh/install-swiftbar-menu.sh` and moved the reading of
  every state file into Swift. The app parses only what the script uses: `--` nesting, separators, and `bash`,
  `param1`…, `refresh`, `checked`, `href`, `color`, `font`, `size`. The script still runs under SwiftBar, which is
  what lets an existing install keep working until its owner switches.
- **A second bundle, not a mode of the recording helper.** One bundle would have put the menu and the permissions under
  one name, but an ad-hoc signature identifies a bundle by its hash, so every menu change would make macOS ask for the
  microphone again.
- **A LaunchAgent, not a login item.** `voice-notes menubar start|stop|restart|status` (`lib/cli/menubar.sh`) writes
  `~/Library/LaunchAgents/local.voice-notes.menu.plist` and loads it with `launchctl bootstrap`: it can be written,
  checked and removed from the shell, the tests can stub `launchctl`, and `KeepAlive` restarts the app after a crash
  but not after "メニューバーの voice-notes を終了". `SMAppService` was the alternative; it was not tried.
- **Switching over.** `menubar start` deletes a SwiftBar plugin symlink that points at this repository before it
  starts the app, because two menus would both run the automatic-recording decisions. `voice-notes update` builds the
  app and, when such a symlink is still there, says how to switch; it does not switch by itself. `doctor` warns about a
  leftover plugin. SwiftBar itself is never uninstalled.
- `install.sh` no longer installs or configures SwiftBar (the Brewfile has no cask left), the wizard's last step asks
  one question instead of two, and `uninstall.sh` unloads the agent and deletes its plist.

What was checked: `tests/sh/menubar.sh` (the build, the parser through `--dump` including the real script's output,
and the CLI against a stub `launchctl`). On the author's Mac (macOS 27.2) with a stand-in menu script: the title with
its colour and font, the 2-second refresh, and that the menu opens. Not checked on a real machine: clicking the items,
`voice-notes menubar start` against the real `launchctl`, and the Automation dialog for Terminal in the app's name.
Not done: the detour through Terminal is unchanged — whether this app could start a recording that gets the microphone
directly is untested.

The folder kept the name `swiftbar/` in that change. On 2026-12-12 the script moved from `swiftbar/recording.2s.sh` to
`menu/recording.sh`; the sections above keep the path they were written with. `voice-notes update` rebuilds the app
and restarts a running one, which rewrites the LaunchAgent with the new path. A SwiftBar plugin symlink left from
before now dangles, so `vn_swiftbar_links` and `uninstall.sh` also match a link by its old target.
