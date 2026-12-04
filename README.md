# voice-notes

[日本語版はこちら](README.ja.md) · **Documentation: <https://vtakaj.github.io/voice-notes/>**

Record a meeting on your Mac, transcribe it with the on-device speech recognizer, summarize it into minutes with an LLM, and write the result as a note into an Obsidian vault or a plain folder.
Day to day you only touch 🔴 and ⏹ in the menu bar (SwiftBar). It can also start and stop recording by itself, following your Teams meetings.

```
🎤 Microphone (your voice) ─────┐                                                         ┌→ Summary note
                               ├→ record → transcribe (macOS) → summarize (LLM) → polish ┤
🔊 What the Mac plays (others) ─┘                                      (optional)        └→ Full transcript note
```

Requires macOS 26 or later and [Homebrew](https://brew.sh). BlackHole is not needed — the far side's audio is captured through a Core Audio process tap.

## Install

```sh
curl -fsSL -o /tmp/voice-notes-install.sh https://raw.githubusercontent.com/vtakaj/voice-notes/main/install.sh && bash /tmp/voice-notes-install.sh
```

The script is saved to a file first so you can read it before it runs. It finishes by starting `voice-notes setup`.

## Documentation

English is the source of truth; every page has a Japanese twin, and the site has a language switcher.

| Page | What it covers |
|---|---|
| [Home](https://vtakaj.github.io/voice-notes/) | Overview, requirements, setup, everyday use |
| [Install](https://vtakaj.github.io/voice-notes/install/) | From a brand-new Mac to your first note, and what to do when a step fails |
| [Usage](https://vtakaj.github.io/voice-notes/usage/) | Speaker names, meeting titles, screenshots, dictionaries, running things by hand |
| [Configuration](https://vtakaj.github.io/voice-notes/config/) | Every variable |
| [Scripts](https://vtakaj.github.io/voice-notes/scripts/) | Every script, what it does, and its options |
| [Architecture](https://vtakaj.github.io/voice-notes/architecture/) | The design, and why it is the way it is |
| [Distribution design](https://vtakaj.github.io/voice-notes/distribution-design/) | Distribution, settings, templates, LLM switching, output shapes |

## Development

```sh
brew bundle --file=Brewfile.dev   # shellcheck
bash tests/run.sh                 # the whole test suite
git config core.hooksPath hooks   # enable the pre-commit checks
```

Documents come in pairs: `docs/x.md` (English, authoritative) and `docs/x.ja.md`. Change one and you must change the other — `tools/docs-sync.sh` enforces it, in the pre-commit hook, in the test suite and in CI.

To preview the site locally:

```sh
uv venv .venv-docs --python 3.12 && uv pip install --python .venv-docs/bin/python -r requirements-docs.txt
.venv-docs/bin/python -m mkdocs serve
```

## License

MIT License — [LICENSE](LICENSE)
