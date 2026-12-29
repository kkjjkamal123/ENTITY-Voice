# Changelog

## 1.6 (build 160) · 2026-12-28

**A clearer popup and new Settings.** You can see at a glance what ENTITY Voice heard, what it is doing and what it answered.

### New
- **The popup shows each step as it runs.** Each action gets its own row (the last four stay in view) with a
  spinner that turns into a check, a warning or an offline sign, and room for its full name. The answer is now the
  headline and what was heard steps back.
  A yes/no question keeps its step: "yes" finishes it, "no" marks it cancelled.
- **It keeps its size while you talk** and stays readable over any wallpaper. Long sentences are cut between words, long
  answers get nine lines, and while a step is still running the popup stays a few seconds longer to show how it turns out.
- **New Settings window** with Liquid Glass cards over the blurred desktop, a grouped sidebar and a live status pill
  ("Waiting for “Hey Vox”") in the toolbar. Settings say what they do in one line, and the window can be resized.
- **What Can I Say?** is a searchable list in seven groups, and every example in it is checked by the test suite.
- **Setup shows the next step.** Welcome has three steps with live status, and Permissions names the one thing to allow
  next, with required and optional permissions in separate cards.
- **Clearer text** and action list in the popup and Settings, in light and dark.
- The menu has icons and sections, and Spotify can be connected from Settings → General too.

### Fixed
- **"Fix grammar" and "make this more formal" check the selection again before pasting.** If the text or the reported
  location changes, the result waits on the clipboard. Copying the selection again lets the check work in apps that
  don't report a selection range. A clipboard write failure is shown in the popup.
- **Rewritten text keeps the line breaks and spaces around it**, so a paragraph no longer runs into the next one.
- **"Don't send it" cancels the message, also with a pause in the middle.** "Don't … send it" used to be heard as
  "send it". A new message also drops the question about the one before it.
- **Rewriting a very long selection keeps all of it.** Only the first 6,000 characters are rewritten at once, and a longer
  selection used to be replaced by just those. ENTITY Voice now asks for a shorter part.
- **A quick double ⌥Space with Bluetooth headphones just closes the popup.** It used to say "No microphone is available"
  and then ignore ⌥Space for up to three seconds. A quick tap also stays a tap when the headset takes a moment to connect.
- **⌥Space takes priority while the previous microphone session closes.** If you cancel the queued start, “Hey Vox”
  resumes when hands-free is enabled. A microphone that fails to open is released so you can try again.
- A missing microphone and a finished timer show their own messages. Single-unit timers use wording like “Your 10-minute timer is done.”

### Measured (MacBook Air, macOS 27, popup and Settings only, microphone off)
- Popup hidden and Settings closed: 0.02% CPU, as in 1.5.1. With Settings open: under 1%.

## 1.5.1 (build 151) · 2026-12-23

**Your words stay in your message.** Everything you say after "message Rahul saying …" is the message.

### Fixed
- **Messages, email bodies and notes keep their full text.** A comma, a full stop or an "and" used to end the text, and
  the rest ran as a command: "message Rahul saying lock the door and restart my Mac" asked to restart the Mac, and
  "… dinner is ready and yes" answered the "Send it?" question by itself. Now all of it is the text, ENTITY Voice waits
  until you finish, and only a "yes" to the question sends it. A message can also end in a word like "to" ("what are you up to").
- **Yes/no questions are always read out, with time to answer.** When a question came up after listening had ended,
  opening the mic for the answer cut the question off. The time to answer now starts when the question has been read,
  so a long message can be confirmed too.
- **Listening always ends by itself.** With hands-free on, tapping ⌥Space and then saying nothing kept the popup and the
  recognizer running until the next sound. Silence now ends it after a few seconds, and an unanswered question too.
- **Timers understand full lengths of time:** "1 hour 30 minutes", "an hour and a half", "2 and a half minutes", "1.5 hours"
  and "twenty five minutes" set exactly that (the first two used to set one hour). An impossibly long timer no longer
  quits the app.
- **"Remind me in 10 minutes to call mom"** creates that reminder; it used to come out empty. Commas in reminders and
  events stay in them ("remind me to buy milk, eggs and bread").
- **"Turn on dark mode" and "light mode" set that mode** instead of switching to the other one when it was already on.
  "Toggle dark mode" still switches.

## 1.5 (build 150) · 2026-12-15

**A new look with its own ENTITY mark.** ENTITY Voice now has its own mark: the ENTITY pixel "E" inside a pixel
microphone. It is the app icon, the menu bar glyph and the picture on the Welcome and About pages. The menu bar
glyph fills in while ENTITY Voice is taking a command, so you can see at a glance that it is listening.

### New
- **The popup speaks with you.** While ENTITY Voice reads a reply, the orb slows down and breathes with it; when a
  step fails it ends on an orange warning instead of a green check.
- **Recent commands** in the menu bar menu: the last eight things ENTITY Voice did, with their answers. They are
  kept in memory only and are gone when the app quits.
- **About ENTITY Voice** in the menu, with links to the website and this changelog.
- **Setup ends with "You're all set".** Once Microphone and Accessibility are allowed, the Permissions page says
  so and offers **Try It**, which closes the window and starts listening.
- Opening ENTITY Voice again from Finder, Spotlight or Launchpad while it runs shows Settings.
- **Clear answers offline.** Weather, exchange rates and songs on Spotify or YouTube say "You're offline" instead
  of "I couldn't find …" when the Mac has no connection.
- Pressing ⌥Space with Microphone access off shows that in the popup and opens Permissions; pressing it while
  speech recognition is still getting ready (the first launch downloads the speech model) says so instead of beeping.
- Reduce Motion: the orb stops spinning and breathing and the popup fades instead of dropping in. Reduce
  Transparency: the popup and its chips use solid backgrounds instead of glass.

### Fixed
- **Settings kept working after you closed it.** A closed Settings window stayed in memory, and after a visit to
  Permissions it went on checking permissions and redrawing every 2 seconds (about 6 wakeups a second, for good).
  Closing the window now releases it: idle wakeups go back to zero and memory drops from 48 MB to 39 MB.
- The Microphone and Accessibility rows no longer say "Required" twice.
- `Vox --model-status` says "available" only when the on-device model really answers, so `./test.sh` skips the
  model cases (and says why) when the model reports ready but its safety check fails.

### Measured (MacBook Air, macOS 27)
- Idle in the menu bar: 0.0% CPU and 14 MB, the same as 1.4; after opening and closing Settings: 0 wakeups
  (1.4: ~6 a second after the Permissions page).
- ⌥Space to listening: ~150 ms to open the mic and recognizer, as in 1.4.

## 1.4 (build 140) · 2026-12-08

**Vox is now ENTITY Voice.** It installs as `/Applications/ENTITY Voice.app` (`./build.sh` quits and removes the old
`Vox.app`), and the DMG is `ENTITY-Voice-1.4.dmg`. The bundle identifier stays `local.vox.assistant`, so your
Microphone, Speech Recognition, Accessibility and Automation permissions, settings, timers and Spotify connection
carry over. "Hey Vox" still wakes it; "Hey Entity" works too. A login item set up by 1.3 is moved to the new app,
and screenshots are now named "ENTITY Voice Screenshot …".

### Fixed
- **Hands-free and ⌥Space could crash the app as soon as the mic opened.** The audio callback inherited the main
  actor's isolation, and Swift's runtime check stopped the app the first time audio arrived off the main thread.
- **"Next song" on Spotify could stay paused or replay the same song.** At the end of an album, playlist or a
  single Spotify stops on a paused track. ENTITY Voice now checks that a *different* song is really playing: it
  starts the paused one, or goes on with more songs by the same artist, and says so if there's nothing to play.
- Sending a WhatsApp message or an email after "yes" pressed Return (or ⇧⌘D) in whatever app was in front, even
  if it wasn't WhatsApp or Mail. It now brings the app back to the front first, and doesn't send if it can't.
- "Skip to the next song" is understood.

## 1.3 (build 130) · 2026-11-06

Updating keeps your Microphone, Speech Recognition, Accessibility and Automation permissions: the app is
signed with the same identity as 1.2.

### Fixed
- **A command could stall Vox for good.** "Open file …" with a broad name made Spotlight print more than a pipe
  holds, and Vox waited for it forever; every later command queued behind it. Helper tools are now read while
  they run, with a time limit, and no single command can hold the queue for more than two minutes.
- **"Next song" on Spotify could leave the next track paused** and reply "nothing queued". It now starts it.
- **Push-to-talk dictation typed ⌥-characters.** Text typed while ⌥Space was still held carried the Option key
  (shortcuts or odd symbols in some apps); typed text no longer inherits held modifiers.
- **Screenshots overwrote each other.** Each one now gets its own name ("Vox Screenshot 2026-11-06 at 10.15.30.png").
- **Emailing a spoken address** ("email john at gmail dot com saying …") looked the address up as a contact name.
- **Contacts were searched on the main thread**, freezing the popup and hotkey with a large address book. A denied
  Contacts permission now says so instead of "I couldn't find … in your contacts".
- Turning Wi-Fi on or off no longer blocks the main thread while it finds the Wi-Fi interface.
- "Cancel all timers" and "how much time is left" read naturally ("Cancelled one timer and two alarms.",
  "1 hour and 5 minutes left", no more "1 seconds").
- YouTube titles with accents, quotes or other escaped characters are shown and spoken correctly.
- An empty model answer no longer shows an empty popup or risks leaving the mic muted.
- If speech setup fails at first launch (for example offline while the speech model downloads), Vox retries every
  minute instead of staying deaf until relaunched.
- Song titles with a backslash no longer break the Apple Music library search.

### Security and privacy
- Developer modes that use the microphone, keystrokes or other apps (`--exec`, `--listen-test`,
  `--lifecycle-test`, `--test-spotify`, the `VOX_LOG` trace) are compiled only into `./build.sh --dev` builds.
  In 1.2 any program could launch Vox with these arguments and use Vox's Microphone and Accessibility
  permissions, for example to transcribe the room into a file.
- The approximate-location lookup for weather now uses HTTPS (it went over plain HTTP); the App Transport
  Security exception is gone.
- New setting **Look up answers on the web** (Settings → General → Privacy). Questions were always sent to
  DuckDuckGo to ground answers, which the README's "nothing you say leaves the Mac" didn't mention; the docs and
  the Permissions page now say exactly what goes out, and you can keep answers fully on-device.
- AppleScript error messages (which can quote a message body or phone number) are kept private in the system log.
- Spotify credentials: a failed Keychain save is reported instead of showing "connected", and they can be removed
  (Connect Spotify… → Disconnect).

### Improved
- Swift 6 language mode: the compiler now checks the whole app for data races. The audio thread no longer reads
  listener settings that the main thread can change.
- The menu says when Microphone access is off (with a shortcut to fix it) and when another app has taken ⌥Space.
- About shows the build number.
- `./test.sh` skips (and reports) the on-device-model cases when Apple Intelligence isn't available instead of
  failing them, and runs new helper checks (`Vox --self-test`). `Vox --model-status` tells whether the model is ready.
- `./build.sh --no-install [--out DIR]` builds and signs without quitting or replacing the installed app.

## 1.2 (build 120)

First public release: hands-free "Hey Vox" and ⌥Space push-to-talk, streaming command parsing, on-device
speech and language model, Spotify / YouTube / Apple Music playback, messaging with confirmation, timers,
calendar, weather, text tools and Mac controls.
