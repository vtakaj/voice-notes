# voice-notes

Record a meeting on your Mac, transcribe it with the on-device speech recognizer, summarize it into minutes with an LLM, and write the result as a note into an Obsidian vault or a plain folder.
Day to day you only touch 🔴 and ⏹ in the menu bar (SwiftBar). It can also start and stop recording by itself, following your Teams meetings.

```
🎤 Microphone (your voice) ─────┐                                                         ┌→ Summary note
                               ├→ record → transcribe (macOS) → summarize (LLM) → polish ┤
🔊 What the Mac plays (others) ─┘                                      (optional)        └→ Full transcript note
```

- Your voice and the other side are recorded on separate tracks, so the transcript is split into "me" and "them". With several people on the far side, voices can be separated into "them A", "them B", … (optional)
- The summarizing LLM is either Ollama running on this Mac, or an API (Claude / OpenAI / an OpenAI-compatible endpoint)
- The shape of the summary comes from a template (minutes, 1-on-1, sales call, lecture, simple), and you can write your own

## Requirements

- macOS 26 or later (transcription uses a macOS 26 API)
- An Apple Silicon Mac is recommended (it runs on Intel, but Ollama summaries and speaker separation are slow)
- [Homebrew](https://brew.sh) — the installer will not install it for you, so set it up first
- Xcode Command Line Tools (the installer opens the system prompt if they are missing)
- For Ollama: about 10 GB of free disk space, and 16 GB of memory or more is recommended (below that, the installer suggests a smaller model)

**BlackHole is no longer needed.** The far side's audio is captured directly through a macOS facility (a Core Audio process tap).
BlackHole remains selectable as a fallback for Macs where the tap does not work.

## Install

Run this one line in Terminal (the stock Terminal.app). It saves the script to a file first, so you can read it before it runs.

```sh
curl -fsSL -o /tmp/voice-notes-install.sh https://raw.githubusercontent.com/vtakaj/voice-notes/main/install.sh && bash /tmp/voice-notes-install.sh
```

If you have already cloned the repository, run `./install.sh` inside it. Running it again is safe: it skips whatever is already in place and only updates.
It finishes by starting the setup wizard (`voice-notes setup`).

Step-by-step instructions, from a brand-new Mac to your first note: [Install](install.md)

## Setup

`voice-notes setup` asks about nine things. Your answers are stored in `~/.config/voice-notes/`, and you can run it again as often as you like (or just one part, with `voice-notes setup --only llm`).

1. Where notes go (an Obsidian vault or a folder), and whether to append to a daily note or write one file per meeting
2. Your microphone, and how to capture the far side (`tap` is recommended; it makes a 2-second test recording)
3. Your industry, your role, and what people call you in meetings
4. The summarizing LLM (ollama / anthropic / openai / OpenAI-compatible)
5. Whether to polish the summary (off by default)
6. The summary template
7. Optional features (automatic recording of Teams meetings, meeting-title detection, speaker separation)
8. Creating starter dictionaries
9. Finishing up (starting SwiftBar, running diagnostics, listing whatever is left for you to do by hand)

It takes a few minutes if you summarize through an API. With Ollama, downloading the model (about 10 GB) takes 10–30 minutes.

> **Choosing an API means the full transcript of every meeting leaves your machine** (so do the summary, the tag candidates, and the glossary and profile text; screen descriptions send images too, if you turn them on).
> The recorded audio is never sent. The wizard shows you what would be sent and asks whether you have checked your organization's policy. If you would rather send nothing, choose ollama.
> API keys are stored in the macOS keychain, never written to a file.

## Everyday use

1. Menu bar 🎙️ → "🔴 Start recording" (a Terminal window opens and recording starts inside it)
2. Hold your meeting
3. "⏹ Stop and transcribe" → processing continues in the background, and you get a notification when it is done
4. "📝 Open the latest note" in the menu to read it

- The first recording asks for microphone and system-audio permission (steps 19 and 22 in [Install](install.md))
- For a meeting you only listen to, use "🔴 Start recording (no microphone)"
- Turn on "🤖 Auto-record Teams meetings" and recording starts when Teams takes the microphone, then stops and processes when it lets go
- Turn on "📸 Screenshots" to embed the slides that appeared on screen into the note (the recording helper "voice-notes" needs screen-recording permission)

More about the features — naming speakers, meeting titles, screenshots, cleaning up old recordings, running things by hand, and growing the dictionaries: [Usage](usage.md)

## Changing settings

```sh
voice-notes config list                        # current settings and where each came from
voice-notes config set SUM_TEMPLATE oneonone   # change one (unset returns it to the default)
voice-notes setup --only llm                   # pick the summarizing LLM again (API keys too)
```

| What you want to change | How |
|---|---|
| Summary template | Menu → "📝 Summary template", or `voice-notes templates list` → `config set SUM_TEMPLATE <name>` |
| Write your own template | `voice-notes templates new <name> --from minutes` → edit `~/.config/voice-notes/templates/<name>.md` → `voice-notes templates check <name>` |
| Industry and role | `voice-notes profiles list` → `voice-notes profiles use <name>` → add to `~/.config/voice-notes/profile.txt` |
| Summarizing LLM | `voice-notes setup --only llm`, or menu → "🤖 Summary LLM" → "Change" |
| Output shape | `OUTPUT_TARGET` (`obsidian` / `folder`), `OUTPUT_LAYOUT` (`daily` / `meeting`), `OUTPUT_TRANSCRIPT` (`1` / `0`) |
| Misheard terms | Add the correct spelling to `~/.config/voice-notes/terms.tsv` |

Every variable: [Configuration](config.md)

## When something goes wrong

```sh
voice-notes doctor            # checks dependencies, permissions, devices, the LLM and templates one line at a time (✅ / ⚠️ / ❌ with the fix)
voice-notes doctor --report   # collects diagnostics, settings and logs into one txt (API keys are masked; read it before sharing)
```

- Permissions belong to "voice-notes", the small helper app the recording runs under (`bin/voice-notes.app`), whichever terminal or menu starts it. To change them later: System Settings > Privacy & Security > "Microphone", "Screen & System Audio Recording", "Accessibility"
- Symptom-by-symptom fixes (no far-side audio, no note produced, …): "Exceptions and failures" in [Install](install.md)
- The post-stop processing log is at `/tmp/rec-stop.log`
- Update with `voice-notes update`, remove with `voice-notes uninstall` (it asks whether to keep your settings and recordings)

## For developers

- [Architecture](architecture.md) — the design, and why it is the way it is
- [Distribution design](distribution-design.md) — distribution, settings, templates, LLM switching, output shapes, and BlackHole-free recording
- Tests: `tests/run.sh`

## License

MIT License — [LICENSE](https://github.com/vtakaj/voice-notes/blob/main/LICENSE)
