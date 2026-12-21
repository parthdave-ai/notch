# Changelog

What changed in each release of Notch, newest first. A version is three numbers, like 1.0.0, and its git tag is
`v1.0.0`. The part under a version becomes its release notes on GitHub (`release.sh` copies it).

## 0.10.48 - 2026-12-21

- Keep **MIC** and **MAC** on to record both sides of an interview in one MP4. You can also set **Microphone** and **Computer Audio** independently in Settings → Recording. Notch remembers your choices.
- If your AirPods disconnect or your call changes microphones, Notch looks for the call input, the macOS default and the built-in microphone while screen and computer audio continue. It retries a stalled input and keeps the previous working mic until a replacement sends audio.
- Watch the two live meters separately. **RETRY** means a source stopped sending audio. **SILENT** means the mic is sending silence. Check your mute switch or input. A disconnect can leave a brief gap while the next mic starts.

## 0.10.47 - 2026-12-14

- Press ⌘V after taking a screenshot, finishing a screen recording or transcribing a file. Notch copies the image, video file or transcript text as soon as it saves. With multiple transcripts the latest completed one is ready to paste.
- **Settings → System → Automatically Copy Results** starts on. Turn it off to copy manually. Desktop saves, dictation and text capture still work as before.

## 0.10.46 - 2026-12-14

- Window snapping works through click-through overlays on either display. Interactive overlays still receive their own gestures.

- Dropping a MOV, MP4 or M4V opens the video actions immediately. The choice stays open when you move away. Use the close button to skip it or the back button to change actions.
- Drop more videos while Notch is working. Each drop keeps its place and you can choose a preset for a group. Compression runs in order, reports progress and continues past a failed file. Show in Finder selects the completed copies.
- A background window that you snap comes to the front even when the other app is finishing activation.
- Window snapping follows the display holding most of the window. On a larger display, Notch checks again after the app finishes adjusting its size. A new gesture or manual move takes priority.

## 0.10.44 - 2026-12-04

- From a half-width or smaller window, one two-finger swipe up fills the desktop work area and keeps the menu bar and Dock available. A second swipe enters the same native full-screen Space as the green window button. You can also leave both fingers down, pause, and push up again.
- The Window Snapping practice guide and website demo show both strokes.

## 0.10.43 - 2026-12-04

- Dictate prepares its input queue while idle and starts the microphone on the shortcut. On a cold start, capture can begin while Apple Speech gets ready. The listening indicator follows the first audio buffer. Apple Dictation prefers the on-device dictation engine for earlier live words and can fall back to SpeechTranscriber.
- Select **Download Whisper Base** or **Download Parakeet TDT v3** in either Speech model menu. Notch verifies the download, selects it and runs the bundled decoder locally. Existing model files still work.
- Snapping brings the selected window to the front. From a half-width window, a short upward swipe fills the desktop and continuing upward in the same gesture enters native full screen.

## 0.10.41 - 2026-12-04

### Changed

- Window snaps have short, damped clicks. Halves lean left or right in stereo, full screen has a more open resonance, minimise sweeps down, and close ends with a muted tap.
- Window Snapping gives one native trackpad click when a gesture lands. Moving between preview outlines is silent. Settings → Window Snapping → Trackpad Feedback controls the click independently of Sound Effects.

## 0.10.40 - 2026-12-04

### Fixed

- Two fingers up fills the desktop as you swipe. Continuing upward with the same fingers enters a native macOS full-screen Space. Swiping up on an already-filled title bar also enters full screen.
- A quick second upward swipe at the original pointer position continues the fill on the same foreground window. Downward swipes still minimise and inward pinches still close.

## 0.10.39 - 2026-12-04

### Fixed

- Notch checks a public release index for updates and can fall back to GitHub’s release API. A shared network reaching the API request limit can still download and verify the signed update.
- Interrupted or expired update downloads get one fresh request. Settings identifies the failed request and offers Download for Mac when the in-app update fails.

## 0.10.38 - 2026-12-04

### Fixed

- Dictate starts capturing speech promptly with background noise removal enabled. When Notch mutes the Mac, an input-only microphone sends 20 ms buffers through Apple’s local voice isolation. The microphone closes on Stop and the filter delivers the last syllable before transcription finishes.
- Dictate keeps macOS echo cancellation for audible speaker playback and detects input or output changes during capture.

## 0.10.37 - 2026-12-03

### Fixed

- Continuing an upward title-bar swipe into the green outline enters native full screen immediately. Holding still, continuing to scroll and lifting all belong to the same command. A short upward swipe still fills the desktop on release.

## 0.10.36 - 2026-12-03

### Fixed

- Dictate prepares Apple’s speech model in advance, shows each live result immediately and accepts a new press while the previous dictation finishes. Microphone startup avoids building a redundant input path when background noise removal is on.
- Swiping up on a title bar selects desktop fill. Continuing upward with the same fingers turns the outline green. Lift to enter native macOS full screen.

## 0.10.35 - 2026-12-03

### Changed

- Settings gives the native scrollbar its own gutter and uses matching bordered groups for gauges, tools, speech, recording and shortcuts. Recording quality and frame rate now use segmented controls.
- The sidebar uses a text-only Quit Notch button with its keyboard shortcut. Start at Login uses a window symbol.

## 0.10.34 - 2026-12-03

### Changed

- Settings uses graphite switches and a light update button with dark text to match the rest of Notch.

## 0.10.33 - 2026-12-03

### Changed

- System Settings groups software updates and preferences into cards. Automatic Updates, Start at Login, Sound Effects and Incognito use native switches. Permissions open macOS settings and Copy Report is a labeled button.
- The Notch page uses individual switches for gauges and tools. Shortcut assignments are displayed as keycaps.

## 0.10.32 - 2026-12-03

### Fixed

- Switching between Settings pages keeps the preview, sidebar and page controls in place, including when the keyboard illustration appears.
- Settings → System shows a labeled Check for Updates button beside the installed version. After a signed download it changes to Install and Restart.

## 0.10.31 - 2026-12-03

### Changed

- Quit Notch is pinned to the Settings sidebar on every page. The glass button shows a power symbol and the ⌘Q shortcut.

### Fixed

- Stopping or quitting after microphone startup fails releases playback without trying to open the microphone again.

## 0.10.30 - 2026-12-03

### Added

- Settings → System shows the installed version beside Check for Updates. Automatic Updates checks GitHub daily, downloads signed stable releases and restarts the installed copy when its work is idle. Turn the switch off to check and restart manually.

## 0.10.29 - 2026-12-03

### Fixed

- Screen recordings start with MIC and SOUND enabled and remember explicit changes. Start verifies that microphone samples arrive. The recording strip reports an unavailable input or a microphone that stops delivering samples.
- Call recordings play both sides through a single stereo audio track. Notch uses the recorded computer audio to reduce delayed speaker pickup in the microphone while preserving simultaneous voices.
- Canceling an active compression job tears down the reader and writer once, including when both tracks stop together. Dictation waits for the first microphone buffer before starting the speech analyzer, so a failed input can close promptly.

## 0.10.28 - 2026-12-03

### Fixed

- WhatsApp uses the available 480p bitrate budget for longer clips, measures the completed MP4 against its chat size limit and adjusts the retry bitrate using the actual encode. Its 30 fps cap also handles intermediate and variable source frame rates.
- Best and Balanced measure short video estimates with a full trial encode, including sound. Dropped-file exports now have native regression tests in the headless CI suite for the actual codecs, rotated pictures, frame counts and single- and multi-track audio.

## 0.10.27 - 2026-12-03

### Fixed

- Video compression now selects an AAC bitrate supported by the Mac for the output channel count. Recordings with a measured audio bitrate between encoder settings could previously fail as soon as compression started.

## 0.10.26 - 2026-12-03

### Fixed

- With Mute the Mac enabled, solo dictation silences playback before opening the microphone and skips the audible start cue. The strip shows Starting until the first audio arrives, and Stop works during device discovery.
- The dotted snap preview follows the target window’s system corner radius, including square windows and native full screen. The practice window and its preview use the same corner shape.

## 0.10.25 - 2026-12-03

### Fixed

- Dictation detects a microphone that stops delivering audio partway through a session. Starting a recording during dictation restores playback, and quitting waits for local decoders to release their private audio files.
- Pressing Dictate again cancels a pending microphone or speech-model request. Turning Dictate off in Settings stops listening and sends the words heard so far to the clipboard, including in Incognito.
- The recording strip shows Starting until its writer opens. Cancel works during startup, and Stop responds immediately to a click after a short pause or resume.
- Screenshots and recordings use the display’s backing scale when ScreenCaptureKit reports no pixel scale. Settings measures its content before centering the window.
- Fast screenshot drags use the mouse-up position. A newer selection supersedes older OCR work, and a rejected clipboard write now produces a failure message.
- Quitting waits for accepted screenshots, recordings and recording-card exports. Copies preserve existing files, and canceled compression jobs finish cleaning up before the app exits.
- The mirror retains its measured hover area. Hiding a tool in Settings closes its active panel. Settings and region selection retain keyboard focus while their controls need it.
- Keyboard resets preserve the original Caps Lock mapping. Window snapping respects foreground overlays and drops obsolete placement requests after a display, focus or session change.
- A failed update can restore the running app. The ZIP and disk image are packaged from the same signed build.

## 0.10.24 - 2026-12-02

### Fixed
- MIC now starts off for each screen recording, including when you enabled it last time. To record a call's incoming audio, leave SOUND on. To include your own voice, turn on MIC for that recording. When macOS identifies a shareable call microphone, Notch uses that same input.
- Starting dictation during a call or a screen recording keeps playback audible. Dictation also leaves voice processing alone while another app uses the microphone.
- SMALL records up to 720p and BALANCED up to 1080p, reducing the work the Mac does to capture and encode a Retina display. SHARP keeps the selection's native resolution.
- Window snapping draws its preview along the edges so the middle of a playing video stays visible. An upward swipe fills the desktop. To enter a separate full-screen Space, pause and continue swiping up before lifting your fingers.
- After a snap, Notch consumes the rest of that swipe's momentum. A late scroll event from the same gesture could previously reach the media player after the window had moved.

## 0.10.23 - 2026-12-01

### Fixed
- Dictation keeps track of the editor that had the insertion point when you stopped. If you switch fields while transcription finishes, the text stays on the clipboard for manual paste.
- Recording begins when you press Start. Smaller border and overlay windows reduce the work macOS does to composite the selected area.
- Recording compression preserves mono audio and the final held video frame. Size estimates are advisory. Sharing presets can try one smaller encode when the first copy is too large, and keep it only if it actually saves space.
- Recording notifications can be dismissed after an export, cancellation, or error. Closing a notification during compression lets the export continue.

## 0.10.22 - 2026-11-30

### Changed
- Hidden gauges stop sampling. The notch polls only the readings needed on screen or for an enabled warning. Settings checks hardware and permissions on the pages that display them.
- Settings, recording and notch controls support keyboard focus and accessibility actions. The Speech picker can change the running dictation model. Mirror explains when the camera is unavailable.
- Short local dictation phrases can appear after a pause. Live text now wraps when the transcript changes, and interleaved microphone input preserves the first channel's frames.
- Ordinary scrolling returns to the app after the buffered beginning of a gesture. Snapping verifies the original window before applying a delayed placement, and Hyper Key preserves existing Caps Lock mappings.
- Simultaneous captures, transcripts and compressed exports get distinct filenames. Compression estimates start when the size chooser opens. Recording and save callbacks stay with the recording that started them.
- The installer verifies the replacement before quitting the running app and can restore the previous copy if the replacement fails to open.

## 0.10.21 - 2026-11-30

### Added
- Snaps have short directional sounds. Halves land on their side, upper and lower quarters rise or fall, and fill, full screen, minimise and close each have their own cadence. Practice and Watch play the same sounds when Sound Effects is on.

## 0.10.20 - 2026-11-30

### Changed
- Click the practice desktop or choose a gesture to start practicing. Move the pointer to preview a placement and click to snap the sample.
- Real window snaps use the tutorial’s dashed destination outline and 180 ms ease-out. The pointer stays visible throughout the gesture.

## 0.10.19 - 2026-11-30

### Changed
- Hyper Key and Window Snapping use small switches in their page headings. The snapping tutorial demonstrates two-finger gestures and lets you snap a practice window by swiping or dragging its title bar.

## 0.10.18 - 2026-11-30

### Changed
- Hyper Key now has a pinned MacBook keyboard preview. Its Caps Lock indicator follows activation, and the four modifier keys light up when Hyper Key is ready.

## 0.10.17 - 2026-11-30

### Changed
- Hyper Key shows a lit Caps Lock capsule when active and an amber indicator while waiting. Window Snapping previews all ten gestures on a miniature desktop.

## 0.10.16 - 2026-11-30

### Changed
- Window Snapping and Hyper Key each have a Settings page with a usage guide. Tool key assignments now live in Shortcuts.

## 0.10.15 - 2026-11-30

### Changed
- Every Settings page has a pinned MacBook display preview. It follows the enabled gauges and tools and uses the notch’s own segmented gauges and hover labels.

## 0.10.14 - 2026-11-30

### Changed
- The finished-recording card shows where the movie was saved, reveals its actions on hover or focus, confirms file copies, and offers Save a copy as.
- Settings now has Notch, Speech, Recording, Controls and System pages. Speech has separate preferences for dictation and files.

## 0.10.13 - 2026-11-30

### Changed
- Click the model name on the live DICTATE strip to switch while listening. The new model takes the next microphone buffer, and both parts appear in the same transcript.

## 0.10.12 - 2026-11-30

- Settings → Dictation → Model selects Apple SpeechTranscriber, Scribe or locally installed Whisper and Parakeet weights for microphone dictation. The strip shows the active model. Local engines transcribe during pauses and finish the last phrase on stop.

## 0.10.11 - 2026-11-30

### Changed
- TRANSCRIBE shows the active recording model. Choose Scribe, a local OpenAI Whisper model or a local Parakeet model. Each queued recording remembers its model.
- Recording and compression validate media tracks before attaching them, so an unavailable encoder can report an error safely.
- Live dictation identifies Apple's SpeechTranscriber. The open panel samples gauges off the UI thread and ranks processes only while FREE is visible.

## 0.10.10 - 2026-11-30

### Changed
- When a title-bar swipe starts, the arrow fades and four corner brackets open from its tip around a miniature layout in 190 ms. The selection tracks your fingers, and releasing early snaps immediately.
- Halves, quarters, fill and native full screen now mark their actual window corners for 120 ms. Minimise and close animate at the pointer. Reduce Motion keeps the preview static.

## 0.10.9 - 2026-11-29

### Changed
- Left and right half-screen snaps meet edge to edge. A one-pixel white line grows from the center of the split and fades in 90 ms after the window lands. Reduce Motion skips the effect.

## 0.10.8 - 2026-11-29

### Changed
- Half, quarter and fill snaps ask the target app fewer questions and skip a redundant resize when the new size fits.
- A quick half-screen swipe during native full-screen entry requests an exit immediately. Notch places the window on its first confirmed desktop frame and rechecks the final position after the Space transition.

## 0.10.7 - 2026-11-29

### Fixed
- After entering native full screen with the green button or a title-bar swipe, a quick sideways swipe at the same spot requests a half-screen placement as soon as the window can leave its Space.

## 0.10.6 - 2026-11-29

### Fixed
- SWIPE TITLE BARS checks the window's current top section on every gesture, including after a snap or Space change.
- Window lookups and scroll replay run off the input callback, and the swipe preview cannot take keyboard focus.

## 0.10.5 - 2026-11-28

### Changed
- TRANSCRIBE now saves finished `.txt` transcripts directly on your Desktop (numbered rather than overwriting if a file
  with that name is already there, and grouped in a folder on the Desktop for channels or playlists), just like SHOT
  and REC — so the transcript stays on your Desktop automatically even if you take no action before the card dismisses.

## 0.10.4 - 2026-11-27

### Fixed
- CAPS LOCK IS HYPER KEY stays enabled at launch when CoreGraphics delivers the initial `tapDisabledByUserInput`
  notification queued by `EventTap.make` before enabling the tap.

## 0.10.3 - 2026-11-27

### Fixed
- CAPS LOCK IS HYPER KEY no longer calls `IOHIDManagerOpen`, so Notch never attaches a raw kernel `IOHIDLibUserClient`
  handle to the built-in SPI keyboard (`AppleHIDTransportHIDDevice`) or external keyboards across sleep/reset cycles,
  and cleanly unschedules keyboard matching when stopped.
- Closed-panel temperature polling samples `AppleSMC` every 10 seconds (and skips it altogether when `TEMP` is switched
  off) instead of every 2 seconds, cutting background kernel SMC analytics noise by 80%.

## 0.10.2 - 2026-11-26

### Fixed
- Closing Settings, finishing a selection, or dragging the recording strip no longer leaves Notch as the focused app
  with no key window (which silently swallowed typing until another app was clicked), and floating panels no longer
  hide when Notch deactivates. Settings also responds to ⌘W and ⌘Q.
- CAPS LOCK IS HYPER KEY takes a zero-overhead fast path on ordinary typing and never extends a missed Caps Lock
  key-up across subsequent keystrokes, so continuous typing recovers automatically within seconds even if an F18
  release event is ever dropped.
- The Accessibility watchdog listens to macOS's Accessibility notification and checks `AXIsProcessTrusted()` directly,
  eliminating periodic `tccd` IPC traffic in the background.
- SWIPE TITLE BARS verifies native `AXWindow` attributes and traffic-light bounds directly instead of calling
  `AXUIElementCopyElementAtPosition`, eliminating Chromium/Electron first-swipe timeouts and DOM accessibility wakeups,
  working across the top bezel of notched MacBooks in full screen and stationary green-button swipes, and responding
  crisply to quick two-finger flicks.
- Simplified notch hover tracking (`FloatingPanel`), full-screen exit Space settling (`Windows`), open-panel process
  sampling (`Stats`), and speech-engine shutdown timeouts (`Recognizer`).

## 0.10.1 - 2026-11-26

### Fixed
- Windows in macOS full screen (whether entered with the green button or a swipe up) snap out to left, right, quarters
  or fill reliably — both immediately without moving the pointer from where it entered full screen, and at any time
  later from the top band or revealed full-screen title/tab strip (`AXFullScreenWindow` and floating full-screen
  toolbar layers included). Exiting full screen refreshes the Desktop's usable frame and re-acquires replaced window
  elements so the window lands cleanly beside the menu bar and Dock.

## 0.10.0 - 2026-11-26

### Added
- COMPRESS for any video: drop a video on the notch and it asks TRANSCRIBE or COMPRESS. COMPRESS offers three sizes,
  each with what the copy will weigh and how much smaller that is, worked out from a few seconds of the video: BEST
  (the same picture, looks the same), BALANCED (1080p) and WHATSAPP (720p, in the kind of file every phone plays, under
  WhatsApp's limit for a video). The notch shows how far it is and offers STOP COMPRESSING under the pointer; when the
  copy is made, one line shows its size, how much smaller it is, and SHOW IN FINDER. The copy goes next to the
  original, named like `Trip small.mp4`; the original is never touched. An iPhone's HDR video keeps its colours.

- REMOVE BACKGROUND NOISE, on from the start: macOS cleans the microphone's sound before DICTATE reads it, taking out
  noise and the echo of what the Mac plays. While you dictate, the microphone modes in the menu bar offer Voice
  Isolation for Notch as well.

### Changed
- A video dropped on the notch is no longer transcribed at once: the notch asks first. Sound files, links and several
  files dropped together go to TRANSCRIBE as before.
- A video can be dropped on the notch without the Scribe app: the notch then offers the sizes at once.
- TRANSCRIBE stays visible in the panel before the Scribe app is installed, and says what is needed when pressed or
  when a sound file or link is dropped on the notch.
- COMPRESS on a recording's card now keeps a tall recording upright at 1080 × 1920 instead of fitting it into 1080
  points of height.

### Fixed
- The closed notch no longer opens when the pointer is merely near it after an earlier expansion. Its tracking area
  collapses back to the physical notch immediately on close and verifies the pointer's screen coordinates.
- SWIPE TITLE BARS acts strictly on the top title-bar strip and empty top toolbars of resizable standard windows —
  never on tabs, buttons, sidebars, scroll views, sub-windows or page content — and uses calmer travel thresholds and
  polar direction cones so slight finger twitches neither hide the pointer nor misfire.
- Window snapping verifies title bars in a few milliseconds instead of timing out on busy apps, places windows cleanly
  across constrained and multi-display layouts, and never drops the next swipe after scrolling a page.
- The keyboard stays responsive: the Accessibility watchdog no longer creates temporary HID event taps every few
  seconds, the hyper-key tap makes no WindowServer calls while typing, a Caps Lock release missed during Secure Input
  (password fields, Touch ID, 1Password) no longer leaves ⌃⌥⇧⌘ stuck on later keys, and selection overlays release
  keyboard focus cleanly when switching apps.
- Dragging a file near the notch and letting go elsewhere or pressing Esc no longer leaves the drop band open.
- DICTATE hears AirPods that were connected just before it started. A dictation started while they were still
  connecting got a microphone that sent nothing, and every later one kept it, so DICTATE heard nothing until Notch
  restarted. Now a microphone that sends nothing for a second and a half is started again.
- A dictation whose microphone kept changing ends instead of staying on with nothing to hear.
- CAPS LOCK IS HYPER KEY works on a Bluetooth keyboard that connects or wakes while Notch runs.

## 0.9.0 - 2026-11-20

The first public version: any Mac with Apple silicon, on macOS 26 or newer.

### Added
- A one-line installer, `install.sh`, and the source under the MIT license.
- Runs on macOS 26 as well as 27.
- A welcome card, shown once: where the panel is, that nothing you do here leaves this Mac, a START AT LOGIN choice,
  and that each tool asks for its permission the first time.
- PERMISSIONS in Settings: SCREEN, MICROPHONE, CAMERA, ACCESSIBILITY and SYSTEM AUDIO, each ON, OFF or NOT ASKED, with
  a key that opens the right pane of System Settings.
- COPY REPORT in Settings: the version, the Mac, macOS, the displays, the sensors found and the permissions, as text to
  paste into an issue. Notch sends nothing.
- The version and build number at the bottom of Settings.
- Downloads on GitHub Releases: a disk image and a zip, with SHA-256 sums. They are signed ad hoc, not notarized, so
  macOS asks you to allow the app once. The release notes say how.
- How to uninstall, in the README.
- TRANSCRIBE: writes down what is said in a video or a sound file. PASTE LINK takes the link on the clipboard, CHOOSE
  FILE lists your newest recordings, and a recording or a link can be dropped on the notch. A channel or a playlist
  asks how many. The notch shows how far it is and offers STOP TRANSCRIBING under the pointer; a card offers COPY, OPEN
  and SHOW for the text. The work is done by the Scribe app, which must be installed: without it TRANSCRIBE hides.

### Changed
- Macs without a notch get a slimmer black stand-in at the top centre.
- A status line too long for the notch widens the black shape, as the COPIED band does, then takes a second line.
- TEMP reads the sensors the Stats app lists for each chip, and hides when none answers. It no longer shows 0.
- What a Mac lacks is hidden: no microphone hides DICT and MIC, no camera hides MIRROR and CAM, and DICT hides where
  Apple's speech engine does not run. Without a trackpad, SWIPE TITLE BARS says NEEDS A TRACKPAD.
- Run from outside Applications, START AT LOGIN says to move Notch there first, and adds no login item.
- Opening a second copy shows the first one's Settings.
- One plain line goes with macOS's question for Screen Recording, and a RESTART key comes once you allow it.
- Pasting without Accessibility says so once. Your text is on the clipboard.
- CAPS LOCK IS HYPER KEY and SWIPE TITLE BARS check every 2 seconds that macOS still lets them watch keys and scrolls.
  If it stops, as it is expected to once Accessibility is taken away, both switch off and Caps Lock works again. They
  start again once it is allowed: with Settings open, or at the next launch.
- The text-reading model is prepared at launch only the first time and after a macOS update, and only when TEXT is
  on. Before, it was prepared at every launch.
- Every status line and caption in one voice. No springs when Reduce Motion is on.

### Fixed
- Caps Lock always comes back: when you quit, when you switch CAPS LOCK IS HYPER KEY off (even if macOS had stopped
  the key watch), and at the next launch after a crash. Only Notch's own Caps Lock mapping is removed, and a
  keyboard's earlier mapping is put back.
- The Mac's sound comes back at the next launch if Notch stopped while MUTE THE MAC WHILE DICTATING had it muted.
- DICTATE follows the microphone when it changes: AirPods switching to their call mode, or being connected or taken
  out, no longer leave it hearing nothing.
- COMPRESS writes the copy's sound as plain AAC, which every player and chat app plays. Before, some played the
  picture in silence.
- A shortcut on the comma key keeps its label after a restart.
- SHORTCUT TAKEN shows when macOS refuses a shortcut.
- A recording over an hour reads the same on the strip and the card: 1:01:05.
- No crash when macOS lists no screens.
- Notch starts even on a macOS without the private call FREE uses to count helpers with their app. Each process then
  counts alone.
- The app needed macOS 27.2 while it said 27.0. Now the app and its Info.plist say the same.

### Removed
- The development log of every trackpad scroll.
- Code left over from development.

### Under the hood
- The code is grouped by feature in `Sources/`, one subject per file. Nothing you see or hear changes.
- Tests for the logic that needs no screen: `./test.sh`.
- Each private call is looked up by name, in one file, with a fallback.
- Natural scrolling is read from each scroll event, not from a hidden setting. The System Audio permission is asked
  for the public way.
- Log lines (`os.Logger`) only at real failures. Never dictated text, clipboard text or window titles.
- CI builds every push and pull request, runs the tests, and checks that the app has no network code.
