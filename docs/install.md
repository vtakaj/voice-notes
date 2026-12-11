# Installing voice-notes on a new Mac and producing your first note

| Item | Value |
|---|---|
| Version | 1.0 |
| Written / last updated | 2026-12-02 / 2026-12-02 |
| Last verified | Not verified (no install on real hardware yet; only a desk check of the procedure itself, 2026-12-02) |
| Next review | The first time it is installed on real hardware, or whenever `install.sh` or `lib/setup/` changes |
| Owner / feedback | The author of voice-notes / Issues at vtakaj/voice-notes on GitHub |
| Audience | Anyone installing voice-notes on their own Mac for the first time (able to paste a command into Terminal and run it) |
| Time required | About 20–40 minutes with an API for summaries. With Ollama, add the model download: 30–60 minutes (not measured on real hardware) |

## Goal

Install voice-notes on a Mac that has nothing on it, make one recording, and confirm that a summary note was produced.

## Before you start

- Mac: macOS 26 or later. Apple Silicon recommended (it runs on Intel, but Ollama and speaker separation are slow)
- Account: an administrator account on the Mac. Installing Homebrew and the Xcode Command Line Tools will ask for your password (nothing appears on screen while you type it)
- Disk: 15 GB free or more (the Ollama model is about 10 GB)
- Network: reachable GitHub and Homebrew
- Decide which summarizing LLM you want
    - If you are unsure, choose **Ollama** (summarizes inside this Mac, nothing leaves the machine, free, the model takes a while to download)
    - An **API** (Anthropic or OpenAI) is usable within minutes, but the meeting transcript is sent outside and it costs money.
      If you go that way, have an API key ready (issued in the Anthropic Console or the OpenAI Platform), and check your organization's policy on sending meeting content to an outside AI service
- To read notes in Obsidian: install Obsidian and open the vault you want notes in at least once (it then appears in the list during setup)
- Which terminal to use: the stock Terminal (Applications > Utilities > Terminal). The recording's output appears in this app; the permissions are granted not to it but to the recording helper "voice-notes" (`bin/voice-notes.app`), which the installer builds
- Entry condition: everything above is in place
- Exit condition: all three items under "Confirming you are done" match their expected result

> **Note**: what gets installed is the repository (`~/.local/share/voice-notes`), the Homebrew packages ffmpeg, jq and switchaudio-osx, and the `voice-notes` command (`~/.local/bin/voice-notes`). The menu bar app (`bin/voice-notes-menu.app`) is built inside the repository. Settings and dictionaries live in `~/.config/voice-notes/`. BlackHole is not installed.

### How to read the screen

- The numbers in this document are "step 1" through "step 23". The installer's own `▶ 1/9` and setup's `[1/9]` are different numbering
- When you see `[Enter で …]`, press Return alone to accept that value
- When you see something like `[Y/n・Enter で Y]`, type `y` or `n` and press Return. Return alone picks the capitalized one (Y in this example)
- When a numbered list appears, type a number and press Return. The one marked `← 今の設定・既定` is what Return alone selects

## Procedure

### Check the Mac

1. In Terminal, run `sw_vers -productVersion`. → The version is printed.
    - Check: look at the leading number. Expected: `26` or higher. If not: go to "macOS is older than 26" under "Exceptions and failures".
2. In Terminal, run `brew --version`. → A version such as `Homebrew 4.` is printed.
    - [Condition] If you get `command not found: brew`, go to step 3. Otherwise go to step 4.
3. Paste the one-liner from [brew.sh](https://brew.sh) into Terminal and run it. → It ends with `Next steps` and two or three commands to run.
    - Paste those commands and run them as shown. Quit Terminal, open it again, and return to step 2.

### Run the installer

4. Paste the following line into Terminal and press Return. → `🎙️ voice-notes をインストールします` appears, and it works through `▶ 1/9` onward.

    ```sh
    curl -fsSL -o /tmp/voice-notes-install.sh https://raw.githubusercontent.com/vtakaj/voice-notes/main/install.sh && bash /tmp/voice-notes-install.sh
    ```

    - [Condition] If it ends with a message starting with `curl:`, such as `curl: (6)`, check your network and redo step 4.
5. Look at whether the installer has exited (whether Terminal is back at a prompt).
    - [Condition] If it exited saying to run the same command again once installation finishes, the Xcode Command Line Tools dialog is open (look in the Dock if you cannot see it). Click Install and accept the license. When it finishes, return to step 4.
    - [Condition] If it exited saying Homebrew was not found, return to step 3.
    - Otherwise (the output has moved on), continue to the next step.
6. The installer runs from `▶ 3/9` to `▶ 7/9` without asking anything. Wait a few minutes. → `▶ 8/9 初期設定（voice-notes setup）` appears.
    - Check: look for a line starting with `❌` that it ended on. Expected: it reaches `▶ 8/9`. If not: go to "brew bundle failed" under "Exceptions and failures".
    - [Condition] If you see `💡 … が PATH に入っていません`, run the following line after step 18 (keep going for now).

        ```sh
        echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc
        ```

### Answer the setup wizard

After the installer's `▶ 8/9`, `🎙️ voice-notes の初期設定` follows (about nine questions).

7. At `[1/9] ノートの保存先`, type the number of the destination. → `→ VAULT="…"` is printed.
    - Using Obsidian: type the number next to `Obsidian の vault: …`. If it is not listed, open the vault in Obsidian once as described above; you can choose it later with `voice-notes setup --only output`. For now pick "specify a folder" and continue.
    - Not using Obsidian: type the number for "specify a folder", then press Return at "folder path" (`~/Documents/voice-notes`). Press Return (Y) at "it does not exist yet, create it?".
8. Still in `[1/9]`, at "how notes are written", press Return (`1`, daily — append a section per meeting to a per-date note).
    - Optional: type `2` if you want one file per meeting.
    - The following question about changing folder names (daily notes / meetings / transcripts) is about subfolders created inside the destination. Press Return (N).
9. At `[2/9] マイクと、相手の声の録り方`, at "microphone for your own voice", press Return (`1`, automatic — the Mac's built-in microphone).
    - [Condition] If you speak through a headset or external microphone, type the number next to its name.
10. At the following "how to capture the far side (what the Mac plays, e.g. in Teams)", press Return (`1`, tap). → A 2-second test recording runs. You do not need to play anything; the program makes a quiet sound itself to check.

    > **Caution**: during the test recording, a dialog may say that "voice-notes" wants to record system audio. If it appears, click Allow. Its exact wording is unverified on real hardware.

    - Check: expected: `✅ Mac の音を録れました`.
    - [Condition] If you see `⚠️ voice-notes に「システムオーディオ録音」の許可がありません`, type `3` (continue anyway). You will grant it in step 22.
    - [Condition] If you see `⚠️ この Mac ではプロセスタップを作れませんでした`, type `3` (keep tap for now). After "Confirming you are done", go to "No audio from the far side" under "Exceptions and failures".
    - [Condition] If you get some other `⚠️`, just continue. Step 22 checks the permissions.
11. At `[3/9] 業種・役割と、会議での呼ばれ方`, type the number of the preset closest to your work. → `写しました: …/profile.txt` is printed. If unsure, press Return (general).
    - At "add one sentence about what you do?", type a sentence if you want one, or press Return to skip.
    - At "what people call you", type the surname or nickname people use for you in meetings (separate several with "、"). It is used to tell your own remarks and tasks apart in the summary. Pressing Return to skip is fine.
12. At `[4/9] 要約 AI`, type the number of the LLM you decided on.
    - [Condition] If you chose `1` (ollama), go to step 13.
    - [Condition] If you chose `2` (anthropic) or `3` (openai), go to step 14.
    - [Condition] If you chose `4` (an OpenAI-compatible server), type the server URL and then go to step 14.
13. (ollama) Answer the following three. → The model download starts and progress scrolls by. It takes 10–30 minutes depending on your connection. When it finishes, go to step 15.
    - "install it with brew install --cask ollama?": Return (Y). This question does not appear if Ollama is already installed
    - "model": Return (the recommended model shown)
    - "download … now?": Return (Y)
    - Check: expected: a connection result starting with `✅` at the end. If `⚠️ 接続できませんでした`: carry on with setup, and after "Confirming you are done" go to "Cannot reach the summarizing LLM" under "Exceptions and failures".

    > **Warning**: answering `y` in step 14 means that, for every meeting from then on, the full transcript, the summary, the tag candidates and the glossary and profile text are sent to that API's company. If your policy does not allow it, that is an unauthorized disclosure. If you have not confirmed it, answer `n`. Answering `n` switches to ollama and continues with the same questions as step 13.

14. (API) Read the list of what gets sent, and answer `y` to "have you checked your organization's policy…". Then answer as follows. → `✅ キーチェーンに保存しました` and a connection result are printed.
    - "model": Return (the default model)
    - "API key for … (not shown on screen)": paste the key once and press Return. If your OpenAI-compatible server needs no key, press Return alone
    - Check: expected: a connection result starting with `✅`. If `⚠️ 接続できませんでした`: press Return (Y) at "enter the API key again?" and paste it again. If the third attempt also fails, answer `n`, and after "Confirming you are done" go to "Cannot reach the summarizing LLM" under "Exceptions and failures".
15. At `[5/9] 要約の推敲` (whether to have the LLM rewrite the summary once more), press Return (off).
16. At `[6/9] 要約テンプレート` (the order of sections in the summary), press Return (minutes).
    - Optional: if most of your meetings are 1-on-1s or sales calls, type that number. You can change it later from the menu.
17. At `[7/9] 任意の機能`, answer the four questions as follows.
    - "turn on automatic recording?": Return (N). You can turn it on later from the menu
    - "cover Zoom as well as Teams?": `y` if you hold meetings in Zoom, otherwise Return (N)
    - "detect meeting titles?": Return (Y). You grant Accessibility in step 22. Answer `n` if you would rather not
    - "set it up now?" (speaker separation): Return (N)
18. `[8/9] 辞書` needs no input. At the following `[9/9] 仕上げ`, press Return (Y) to this question. → 🎙️ appears in the menu bar.
    - "メニューバーに 🎙️ を出しますか": this starts the menu bar app and registers it to start when you log in (the same as `voice-notes menubar start`)
    - Check: look at the right-hand side of the menu bar for 🎙️. Expected: 🎙️ is visible. If not: go to "No 🎙️ in the menu bar" under "Exceptions and failures".
    - Diagnostics and `━━━ 残っている手作業 ━━━` follow, ending with `✅ インストールが終わりました。`. For any `❌` line, follow the `→` fix below it. `⚠️ 未確認` for microphone and screen recording is normal at this point. The permissions among the remaining manual steps are handled in step 22.
    - [Condition] If you noted the PATH line in step 6, run it now, then quit Terminal and open it again.

### Make your first recording

19. Click 🎙️ in the menu bar and click [🔴 録音開始]. → A Terminal window opens, recording starts inside it, and the menu bar icon becomes 🔴 with elapsed time.

    > **Caution**: the first time, permission dialogs appear one after another, in the name of "voice-notes" (the recording helper). Click Allow on all of them. If you are asked to quit and reopen, choose Later. The button names are unverified on real hardware.

    These dialogs may appear (inferred from the order the code runs; whether they appear and their wording are unverified on real hardware).
    1. voice-notes メニュー (the menu bar app) asking to control Terminal (Automation)
    2. voice-notes asking to record system audio (if you did not grant it in step 10). If you denied it, it may ask for screen recording instead
    3. voice-notes asking for the microphone
    4. voice-notes asking to control System Events, and Accessibility (if you chose to detect meeting titles in step 17)
    - Check: expected: the icon becomes 🔴. If it stays 🎙️: read the output in the Terminal window that opened, and for any `エラー` line go to the matching row under "Exceptions and failures".
20. Play a video or some music through the speakers and talk for about a minute. Including decisions and tasks, as you would in a meeting ("let's go with …", "… will do … by Friday"), makes the summary easier to check.
21. Click 🔴 and click [⏹ 停止して文字起こし]. → Within seconds the icon returns to 🎙️, and a few minutes later a "🎙 録音メモ" notification says the summary has been written.
    - [Condition] If no notification arrives after 10 minutes, go to step 22 (sometimes it is only that notifications are not permitted).
22. Open System Settings > Privacy & Security and check that voice-notes (the recording helper) is ON under each of these. Turn it ON if it is OFF. If it is not in a list yet, it has not asked for that permission: start and stop a recording once (steps 19 and 21) and come back.
    - Microphone
    - Screen & System Audio Recording (the system-audio-recording section; the section name is unverified)
    - Accessibility (if you chose to detect meeting titles in step 17)
    - Optional: for the screenshot feature, Screen & System Audio Recording (the screen-recording section)
    - If the recording from step 19 is missing the far side or your own voice, the next recording will have it.
23. Click 🎙️ and click [📝 最後のノートを開く]. → The note opens in Obsidian (if the destination is a vault) or in whatever app opens `.md` by default.
    - [Condition] If [📝 最後のノートを開く] is not in the menu, no note has been produced yet. Go to "No notification and no note" under "Exceptions and failures".

## Confirming you are done

- Check: look at the note you opened in step 23. Expected: under a heading of `## 🎙️ Title HH:MM〜HH:MM` (daily notes) or `# Title` (one file per meeting), the template's sections appear (for minutes: overview, details per agenda item, decisions, tasks, open questions).
- Check: open the link on the `文字起こし:` line at the end of that section. Expected: both `[mm:ss 自分]` lines and `[mm:ss 相手]` lines are present. If there are no `相手` lines: check the permissions in step 22 and redo steps 19–21. If they are still missing, go to "No audio from the far side" under "Exceptions and failures".
- Check: run `voice-notes doctor` in a new Terminal window. Expected: one of the last lines reads `まとめ: ❌ 0件 / …`.

## Exceptions and failures

| Symptom | Cause | What to do |
|---|---|---|
| macOS is older than 26 | Transcription uses a macOS 26 API | Update to 26 or later in System Settings > General > Software Update, then go to step 1 |
| `brew bundle に失敗しました` | Network, or an app of the same name installed outside Homebrew | Look at the package name in the few lines above. If it is the network, redo step 4 (anything already installed is skipped). If you cannot tell, copy the output into an Issue |
| `voice-notes: command not found` | `~/.local/bin` is not on PATH | Run `echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc` and open Terminal again |
| No 🎙️ in the menu bar | The menu bar app is not running, or it is hidden behind the notch | Run `voice-notes menubar start` in Terminal (`voice-notes menubar status` says whether it is running). On a Mac with a notch, remove some other menu bar icons |
| Two 🎙️ in the menu bar | An earlier install left the SwiftBar plugin in place | Run `voice-notes menubar start`, which removes the plugin. Quit SwiftBar if you use it for nothing else |
| The 🎙️ menu says "⚙️ まず初期設定を行ってください" | The note destination (VAULT) is not set | Click that item, or run `voice-notes setup` in Terminal |
| No audio from the far side (no `相手` lines in the note) | voice-notes lacks system-audio-recording permission | Grant it in step 22 and record again. If that fails, also turn on the screen-recording section (it records by the other method). If it still fails, run `voice-notes setup --only audio` and choose `blackhole` (this may need an administrator password and a restart) |
| voice-notes is not in the Screen Recording or Accessibility list | macOS creates the entry only when the helper asks for the permission through the official call; a failed `screencapture` or `osascript` does not | Run `voice-notes doctor`: it asks, and the entry appears with its switch off. Or press ＋ under the list and choose `~/.local/share/voice-notes/bin/voice-notes.app` (⌘⇧G to type the path) |
| No audio from your own voice | voice-notes lacks microphone permission | Turn voice-notes ON in System Settings > Privacy & Security > Microphone and record again. If it is not in the list, follow the `→` lines from `voice-notes doctor` |
| Cannot reach the summarizing LLM | Ollama is not running, the model is missing, or the API key or model name is wrong | Follow the `→` lines from `voice-notes doctor`. To choose again, run `voice-notes setup --only llm` |
| No notification and no note | Processing failed partway | Run `tail -50 /tmp/rec-stop.log` to see why. Once fixed, find the recording's name with `ls ~/recordings` (a timestamp such as `20261202-140000`) and reprocess it, e.g. `voice-notes process ~/recordings/20261202-140000` |
| You cannot tell what is wrong | — | Run `voice-notes doctor --report`. The txt it leaves on the Desktop contains meeting names and file names, so read it before attaching it to an Issue |

## Related

- Features in detail: [usage.md](usage.md)
- Every setting: [config.md](config.md)
- Design: [architecture.md](architecture.md), [distribution-design.md](distribution-design.md)
- Uninstalling: `voice-notes uninstall` (stops the menu bar app, removes the symlink and asks whether to clear settings, recordings and API keys; anything it clears goes to the Trash)

## Revision history

| Version | Date | Where | What | Why | By |
|---|---|---|---|---|---|
| 1.0 | 2026-12-02 | All | First version (incorporating the desk dry-run findings) | Written alongside the work that made the tool usable by other people | Documentation |

## Still to be confirmed

- Steps 10, 19, 22: the wording of the permission dialogs shown in the name of voice-notes (unverified on real hardware)
- Step 19: the order the permission dialogs appear in, and how "quit and reopen" behaves (inferred from the order the code runs; unverified on real hardware)
- Step 14: real traffic to anthropic / openai (only checked with the call substituted in tests; unverified against the real APIs)
- Step 22: the name of the section inside "Screen & System Audio Recording" (unverified)
- The time required (not measured on real hardware)
