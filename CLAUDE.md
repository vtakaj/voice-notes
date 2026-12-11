# Working on voice-notes

A macOS meeting recorder and note generator: shell + Python + a little Swift.
`bin/` is the commands, `lib/` the implementation, `swiftbar/` the script that prints the menu bar menu, `data/` the templates.
Nothing is built ahead of time: the shell and Python run from the checkout, and the seven `.swift` helpers are
compiled on demand with `swiftc` by `install.sh`, `lib/cli/update.sh`, `lib/setup/20-audio.sh` and the scripts
that use them, which cache the binary under `bin/`.

## Commands

```sh
bash tests/run.sh                        # the whole suite: 14 shell tests, then the Python unittests (15 entries)
bash tests/run.sh --sh-only              # the shell tests only
bash tests/run.sh -v                     # show every test's output, not only the failures
bash tests/sh/lint-conventions.sh        # this repository's own conventions (runs ruff too when it is installed)
VERBOSE=1 bash tests/sh/lint-conventions.sh   # …and list the /tmp hits behind the baseline
brew bundle --file=Brewfile.dev          # shellcheck and ruff, for the lint below
git config core.hooksPath hooks          # once per clone, to enable the pre-commit check
```

`VN_TEST_SKIP="a.sh b.sh"` excludes shell tests by name; CI uses it for `rec-tap-build.sh`.

## What will reject a change

| Gate | Where |
|---|---|
| `tests/run.sh` | `.github/workflows/test.yml`, the `test` job (macOS) |
| `tests/sh/lint-conventions.sh` | the same workflow, the `lint` job (ubuntu), and again inside `tests/run.sh`. Checks the conventions below, the no-comment rule, the `--help` header ranges and `command rm` |
| `ruff check .` (`ruff.toml`: `E9`, `F`, target 3.9) | the same `lint` job, through `lint-conventions.sh` with `VN_REQUIRE_RUFF=1`. Locally it runs when ruff is installed and says so when it is not |
| `shellcheck -s bash -S warning` | the same job. Covers every `*.sh` plus the files whose first line is a bash shebang (`bin/voice-notes`, `hooks/pre-commit`). `info` and below are shown but do not fail |
| `mkdocs build --strict` | `.github/workflows/docs.yml`. A dead link or a missing anchor fails it |
| `tools/docs-sync.sh` | `hooks/pre-commit`, and `tests/sh/docs-i18n-sync.sh` inside `tests/run.sh` |

Neither workflow filters on paths: both run on every pull request and every push to `main`. The ruleset on
`main` requires the `lint`, `test` and `build` checks to pass before a merge, and a path-filtered required check
never reports on the pull requests it skips, which leaves them unmergeable — so do not add `paths` or
`paths-ignore` back. A documentation-only change therefore still runs the pair check twice: `docs-i18n-sync.sh`
inside `tests/run.sh`, and `tools/docs-sync.sh --check` in `docs.yml`. The local `hooks/pre-commit` catches a
half-updated pair before it is pushed, so install the hook.

## Do not add comments to the source

The 1,618 comments that used to explain the code were deleted on purpose (`docs/distribution-design.md`
section 19). The explanation now lives in `docs/`, once, and a comment beside the code would be a second
copy that drifts. Adding explanatory comments back is a regression, however helpful it looks, and `lint-conventions.sh` rejects it:
every `#` line in a shell file (here-documents and multi-line quotes are tracked, so fixtures are not hit), every
comment token in Python (the `.py` files and the Python embedded in the `exec python3 - <<'PY'` wrappers go through
`tokenize`), and every `//` line in Swift, outside the allowed set below.

This applies to `*.sh`, `*.py` and `*.swift` (plus `bin/voice-notes` and `hooks/pre-commit`). Files that are
configuration rather than source — the workflows, the `Brewfile`s, `.gitignore` — kept their Japanese comments.

What is kept is behaviour, not explanation: shebangs, the `# shellcheck disable=…` and
`# shellcheck source=…` directives, the two `# <bitbar.*>` metadata lines in `swiftbar/recording.2s.sh` that
SwiftBar reads, and the header block that twelve scripts print as their own `--help`.

A directive is the only way past the shellcheck gate, so each one carries its reason on the same line, after a
second `#`, **in English**. That reason is the one piece of human-readable text allowed in the source, and it is not
an explanatory comment: it says why the finding does not apply on that line, never what the code does. English
because every developer-facing text here is English (the documentation's source of truth, commit messages);
only what the tool says to its user is Japanese. The set of them is worth reading before adding another:

```sh
grep -rn 'shellcheck \(disable\|source\)' --include='*.sh' . bin/voice-notes hooks/pre-commit
```

Each of those twelve prints `sed -n 'a,bp'` of its own source (a is 1 in the sourced `lib/cli/` files, 2 after a
shebang), so **lines 1 to b are frozen: inserting or deleting a line there prints the wrong text**.
`lint-conventions.sh` checks that lines a to b are all `#` lines and line b+1 is not, so a shifted range fails the
lint instead of going unnoticed; when you change a header, move the range with it. To see each range:

```sh
grep -rnE "sed -n '[0-9]+,[0-9]+p'" --include='*.sh' .
```

The twelve are `install.sh`, `uninstall.sh`, `tests/run.sh`, `bin/open-note.sh`,
`bin/cleanup-recordings.sh`, `lib/setup/main.sh` and `lib/cli/{config,doctor,migrate,profiles,templates,update}.sh`.

Put the explanation in `docs/` instead: design decisions in `architecture.md`, variables in `config.md`,
what each script does and its options in `scripts.md`.

## Language

- **Documentation is English, with a Japanese twin.** Every `docs/x.md` has a `docs/x.ja.md`, and `README.md`
  has `README.ja.md`; `tools/i18n-sync.tsv` is the list. Change one side and you must change the other, then
  run `tools/docs-sync.sh --accept` to re-record the pair. The pre-commit hook refuses a half-updated pair.
  English is the source of truth. This file is not in the pair list and has no Japanese twin.
- **Everything the tool says to the person using it stays Japanese**: CLI output, the menu bar menu,
  `voice-notes help`, the summarizing prompts and templates, and the test assertions that compare them.
  This tool summarizes Japanese meetings; its prompts have to be in the language it is reading.
- Commit messages and pull requests are English.

## Shell conventions

`lint-conventions.sh` enforces all of these:

- `sed -i ''` — the BSD form. macOS `sed` requires the argument; the GNU form breaks on other people's Macs.
- Note folder names come from `NOTES_DAILY_DIR` / `NOTES_TRANSCRIPT_DIR` / `NOTES_MEETING_DIR`,
  never written out as `daily_notes` / `transcripts` / `meetings`. Checked in `bin/`, `lib/`, `swiftbar/`,
  `install.sh`, `uninstall.sh` and `config.sh` — not in the tests, which may name folders literally.
- No author-specific defaults in what is distributed (no home-directory paths, no personal vault names).
- Temporary files go under `"${TMPDIR:-/tmp}"`, not `/tmp`. The existing hardcoded `/tmp` is tracked debt:
  `TMP_BASELINE` in `lint-conventions.sh` is the allowed count, **116** today. You may lower it as paths move
  but must never raise it, so a new state file goes to `$TMPDIR`.

- `command rm`, never bare `rm`, which is commonly aliased to `rm -i`.

This one the lint does not check, so it is on you:

- Tests point `VN_CONFIG_DIR` and `HOME` at a temporary directory, because the sandbox cannot write `~/.config`.

## Things that fail in the sandbox and are not bugs in the code

`open`, `osascript`, and connecting to localhost are blocked. A test that needs them is skipped rather than
worked around.

`lib/rec-tap.swift` uses the Core Audio process tap (`CATapDescription`, `AudioHardwareCreateProcessTap`),
which needs a recent macOS SDK to compile. `tests/sh/rec-tap-build.sh` builds it with `swiftc`, and CI
excludes that one test through `VN_TEST_SKIP` because the SDK version on GitHub's macOS runner is unverified.
