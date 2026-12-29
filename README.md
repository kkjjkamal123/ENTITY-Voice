<div align="center">

<img src="docs/icon.png" width="110" alt="ENTITY Voice icon">

# ENTITY Voice

**Hands-free voice control for macOS. On-device, instant, and it finishes what you ask.**

<sub>Formerly <b>Vox</b>. The wake word is still “Hey Vox”.</sub>

[![Download](https://img.shields.io/badge/Download-ENTITY%20Voice%201.6%20(.dmg)-2f6feb?style=for-the-badge&logo=apple)](https://github.com/kkjjkamal123/ENTITY-Voice/releases/latest)
![Tests](https://img.shields.io/badge/tests-231%20cases-brightgreen?style=for-the-badge)
<!-- 221 run without Apple Intelligence; the 10 model cases need it -->

![Platform](https://img.shields.io/badge/macOS-26%2B-black?logo=apple)
![Chip](https://img.shields.io/badge/Apple%20silicon-arm64-lightgrey)
![Swift](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![Offline](https://img.shields.io/badge/speech%20%2B%20LLM-on--device-brightgreen)
![Idle power](https://img.shields.io/badge/idle%20power-tens%20of%20mW-blueviolet)

<br>

<img src="docs/hud.png" width="760" alt="The Liquid Glass ENTITY Voice popup running two commands from one sentence">

*Say **"Hey Vox, open YouTube and play a random LTT video"**. The Liquid Glass popup shows what it heard,
each action as it runs, and the answer, and it stays readable over any wallpaper.*

</div>

---

Say **"Hey Vox"** (or **"Hey Entity"**) or hold **⌥Space** and talk. Commands start **while you're still speaking**, and ENTITY Voice goes back
to sleep after each one. Speech recognition and the language model run on-device, so your voice never leaves the Mac.
Only lookups you ask for go to the web: a question's text (to DuckDuckGo, to ground the answer; can be turned off
in Settings → General → Privacy), weather (for your location, or for the city of your internet address when Location
is off), exchange rates, and song and video searches (YouTube, Spotify, or DuckDuckGo to find a song's Spotify link).
If the Mac doesn't have Apple's speech model yet, the first launch downloads it.

## A look around

| Welcome | Permissions | About |
|---|---|---|
| <img src="docs/welcome.png" width="260" alt="Welcome page with the ENTITY Voice mark"> | <img src="docs/permissions.png" width="260" alt="Permissions page saying You're all set, with Try It"> | <img src="docs/about.png" width="260" alt="About ENTITY Voice"> |

The ENTITY Voice mark is the ENTITY pixel "E" inside a pixel microphone. It lives in the menu bar too, and its
capsule fills in while ENTITY Voice is listening. The menu lists your recent commands (kept in memory only).
Settings has one page each for setup, permissions, listening, the voice, and a searchable list of what you can say.

## Download

| | |
|---|---|
| **ENTITY Voice 1.6 for macOS** | [`ENTITY-Voice-1.6.dmg`](https://github.com/kkjjkamal123/ENTITY-Voice/releases/latest) from the Releases page ([what's new](CHANGELOG.md)) |
| **Requires** | macOS 26 or later on Apple silicon (built and used daily on macOS 27, MacBook Air) |
| **Not available for** | Windows or Linux. ENTITY Voice is built on macOS-only frameworks: Speech, AppleScript, Accessibility and Apple's on-device Foundation model |

1. Open the DMG and drag **ENTITY Voice** to **Applications**. Updating from Vox 1.3? Quit Vox and delete `/Applications/Vox.app` (`./build.sh` does this for you).
2. The app is ad-hoc signed, not notarized, so the first time **right-click → Open** (or *System Settings → Privacy & Security → Open Anyway*).
3. Allow **Microphone**, **Speech Recognition** and **Accessibility** when asked, and allow ENTITY Voice to control each app it drives (Spotify, Safari, Messages …).
   Updating from Vox (1.3 and earlier) keeps these permissions and your settings: the bundle identifier is still
   `local.vox.assistant` and every build is signed with the same identity, so macOS sees the same app under its new name.

## See it think

ENTITY Voice parses speech **word by word**, so the first command fires before you finish the sentence. This is real output from the
simulator that the test suite uses (`Vox --simulate`; the command-line binary keeps its short name):

```text
$ Vox --simulate "open safari and youtube and play a random LTT video"
   heard "open safari"  →  Open Safari
   heard "open safari and youtube and play"  →  Open Youtube
   final  →  Play a random ltt video on YouTube

$ Vox --simulate "set a timer for 10 minutes and turn the volume to 30"
   heard "set a timer for 10 minutes and turn"  →  Timer 10 minutes
   final  →  Volume 30%

$ Vox --simulate "what's 15 percent of 2400"
   final  →  360

$ Vox --simulate "message mom I'm on my way"
   final  →  [to on-device model] "message mom I'm on my way"

$ Vox --simulate "hey vox open spotify" --wake
   woke at "hey vox"
   final  →  Open Spotify
```

## How it works

```mermaid
flowchart LR
    M["🎙️ Mic<br/>(Mac mic, even with BT headphones)"] --> G{"Volume gate<br/>adaptive noise floor"}
    G -- speech --> R["On-device speech<br/>recognizer (Neural Engine)"]
    G -- silence --> Z(["sleep · ~3 ms CPU/s"])
    R --> W{"Wake word<br/>'Hey Vox' · 'Hey Entity' · ⌥Space"}
    W --> P["Streaming parser<br/>word by word"]
    P -- understood --> E["Executor<br/>AppleScript · Shortcuts · system APIs"]
    P -- not understood --> B["On-device LLM<br/>rewrites into commands"]
    B --> E
    E --> S["Spotify · YouTube · Music<br/>Messages · Calendar · Mac controls"]
    E --> H["Popup + spoken reply"]
```

## What it does
| Area | Examples |
|---|---|
| Apps & web | open / quit / switch apps, websites, Google/YouTube/Amazon search, tabs, back, scroll, find on page |
| Music & video | play songs (Spotify, Apple Music library, YouTube), play/watch videos ("random", "latest"), pause/next, "what's playing" |
| Typing & text | live dictation, summarize/explain/translate/rewrite/fix grammar for the selection, page or clipboard |
| Messages | iMessage, WhatsApp and email to contacts (always asks before sending) |
| Time & plans | timers, alarms, reminders with dates, calendar agenda, add events, notes |
| Answers | web-grounded answers, weather and rain, math done by rule (never by the model), unit and currency conversion, date/time, battery, storage |
| Maps & files | directions, places near me, Spotlight file open, folders, Settings panes |
| Mac | volume/brightness levels, Wi-Fi, dark mode, window tiling, screenshots, lock, Shortcuts, restart/shut down (asks first) |

Anything the rules don't understand is rewritten by the on-device model into these commands.

## Principles
- **Finish the request.** "Play X" plays X; it never stops at a search page. Results are checked:
  Spotify tracks skipped in your region fall back to the next match, YouTube is nudged to play if autoplay is blocked,
  and failures are said out loud (unless Spoken replies is set to Silent). A song Spotify can't
  find plays on YouTube instead of stopping at a search page.
- **Never launch Apple Music by accident.** Play, pause and next go to the app that's actually playing (Spotify, Music
  or a browser tab), not to the media key, which opens Music when nothing is playing.
- **Song-title fixes must sound like what was heard.** Lone fragments aren't rewritten.
- **Ask before anything irreversible**, such as sending a message or shutting down.
- **Check before replacing text.** "Fix grammar" and "make this more formal" recheck the selected text and the location
  the app reports. If either has changed, ENTITY Voice tells you the rewrite is on the clipboard.
- **Don't fire early.** Unfinished clauses ("play a …", "cancel the …") wait, and so does a short command that
  starts a different longer one ("quit…", "stop…", "send…", "play…") when you pause after it, so "quit… Spotify"
  never presses ⌘Q on the app in front. "Yes" never presses keys; "send it" sends. What you say in a message, an email
  or a note is its text, never a command, and it waits until you finish.
- **Never hang.** AppleScript, keychain reads, contact searches and helper tools run off the main thread, AppleScript
  with a hard deadline, and no single command can hold up the ones after it for more than two minutes. If macOS hasn't
  allowed ENTITY Voice to control an app (or can't ask, on the lock screen), it says how to fix it instead of freezing.
- **Don't lend out permissions.** Developer modes that use the mic, keystrokes or other apps (`--exec`,
  `--listen-test`, `VOX_LOG` …) are compiled only into `./build.sh --dev` builds, so no other program can borrow
  ENTITY Voice's Microphone or Accessibility access by launching it with arguments.
- **Recover by itself.** If the mic or recognizer stops (headphones connect, sleep, an error), hands-free
  restarts, backing off if it keeps failing.
- **Use the right mic.** With Bluetooth headphones as the input, ENTITY Voice listens with the Mac's mic: a headset mic
  switches the headphones into call mode (muffled music, first words cut off). Settings can turn this off, and
  "Hear me over music" uses the headset mic.
- **Rest means rest.** In the menu bar ENTITY Voice uses 0.0% CPU and about 14 MB; closing Settings releases it.
- Every command and every fixed bug gets a test: `Tests/commands.txt` (use `--` for a pause mid-sentence),
  `Tests/wake.txt`, `Tests/brain.txt`, `Tests/songs.txt`, plus helper checks in `Vox --self-test`.
  `./test.sh` must pass before installing.

## Power (MacBook Air, measured with powermetrics)
- **Waiting for "Hey Vox":** ENTITY Voice 0.3–0.8% CPU (~3–8 ms per second), plus ~0.1 core in coreaudiod, which is the Mac mic's own
  processing and the same for any app that listens. In total, tens of milliwatts. A volume gate (two loud 100 ms
  buffers in a row, adaptive noise floor) feeds the recognizer only while someone speaks. It closes one second
  after the last loud moment, and 0.8 s of silence then lets the recognizer finish the phrase.
  ⌥Space only (hands-free off): 0.
- **During a command:** it peaks around 13 ms/s of CPU. The popup's orb is drawn by Core Animation (about 1% CPU
  while shown, down from ~5%). Recognition is a few tens of mW on the Neural Engine.
- **The language model is the only big burst** (about 1 s at 5–6 W on the Neural Engine). It runs only for phrasing
  the rules don't understand, questions, text you ask it to rewrite, translate or summarize, and song titles that need
  correcting, never on wake.
- Echo cancellation ("Hear me over music") costs about 20% CPU, so it's off by default.

## Proof: the test suite

Every command and every fixed bug gets a test, and `./test.sh` must pass before `build.sh` installs anything.
The 1.6 release has **231** cases. The two on-device model suites need Apple Intelligence. The other 221 run on their own.

| Suite | File | Cases | What it checks |
|---|---|---:|---|
| Commands | `Tests/commands.txt` | 115 | phrase fed word by word (like live speech) → exact actions, in order |
| Wake word | `Tests/wake.txt` | 24 | strong / weak / no wake for near-miss phrases |
| On-device model | `Tests/brain.txt` | 4 | rewrites of phrasing the rules don't know |
| Song titles | `Tests/songs.txt` | 6 | mis-heard titles corrected to what was meant |
| Helpers | `Vox --self-test` | 82 | message text and confirmations, timers, microphone start and stop, where rewritten text is pasted, the popup's steps, every example in "What Can I Say?", email addresses, YouTube titles, screenshot names, maths, song matching, the ENTITY mark |

```text
$ ./test.sh                      # with Apple Intelligence on
231/231 passed
$ ./test.sh                      # without it
On-device model unavailable: modelNotReady: skipping the model and song-title cases.
221/221 passed, 10 skipped (no on-device model)
```

## Build from source

```bash
xcode-select --install          # Swift 6 toolchain
./test.sh                       # run the regression suite
./build.sh                      # tests, builds, signs and installs /Applications/ENTITY Voice.app
./build.sh --dmg                # same, plus dist/ENTITY-Voice-<version>.dmg
./build.sh --no-install --out ~/Desktop   # test, build and put the signed app on the Desktop
./build.sh --dev                # also compile the developer modes below (never ship this build)
```

## Known issues

- Ad-hoc signed: other Macs need right-click → Open the first time. Public distribution needs an Apple Developer ID and notarization.
- The signature's designated requirement is the bundle identifier alone (that is what keeps permissions across
  rebuilds without a Developer ID). macOS would therefore also grant ENTITY Voice's permissions to another ad-hoc app that
  claims the identifier `local.vox.assistant`. A Developer ID signature removes this.

## Developer test modes
    .build/release/Vox --simulate "open safari and youtube" [--wake]    # parse only, word by word
    .build/release/Vox --brain "put on some arijit"                     # on-device model rewrite / answer
    .build/release/Vox --song "chan marrier"                            # song-title correction
    .build/release/Vox --self-test                                      # helper checks
    .build/release/Vox --model-status                                   # is the on-device model ready?
    open -n "/Applications/ENTITY Voice.app" --args --permissions /tmp/p.log   # which apps it may control
    open -n "/Applications/ENTITY Voice.app" --args --hud-test 20 [--answer] [--backdrop]   # live popup: drawing cost, screenshots

Only in a `./build.sh --dev` build. The first two draw the app without running a command or opening the mic; the others
use the app's mic, Accessibility and Automation permissions:

    …/ENTITY Voice.app/Contents/MacOS/ENTITY Voice --snapshots /tmp/shots [--only popup]   # every popup state and page → PNG
    …/ENTITY Voice.app/Contents/MacOS/ENTITY Voice --idle-test 15                 # CPU: popup open and hidden, Settings open and closed
    open -n "/Applications/ENTITY Voice.app" --args --exec "<command>" /tmp/x.log  # REALLY executes, logs outcomes
    open -n "/Applications/ENTITY Voice.app" --args --listen-test 8 /tmp/l.log [--continuous]   # mic → transcript, gate stats
    open -n "/Applications/ENTITY Voice.app" --args --lifecycle-test /tmp/c.log   # start/stop the listener 30 times
    open --env VOX_LOG=/tmp/vox.log "/Applications/ENTITY Voice.app"              # trace wakes, commands and outcomes

---

Made by **Kamalesh VS** · [github.com/kkjjkamal123](https://github.com/kkjjkamal123) · [kkjj.me](https://kkjj.me)
