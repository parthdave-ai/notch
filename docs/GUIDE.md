# The Notch guide

Everything about using Notch: what each tool does, what it needs, how to install, build, set up and remove it.
Back to the [front page](../README.md).

![The panel open under the notch: five gauges, and a row of tools along the bottom](images/panel.png)

## What it does

- **Gauges.** MEM, CPU, TEMP, FAN and BAT. FAN becomes SWAP while no fan spins. A gauge turns amber, then red, when it
  needs a look. With the panel closed, a short line in that colour shows under the notch.
- **SHOT.** Drag over part of the screen. Notch saves the image to your Desktop and copies it by default. A card shows it for
  six seconds: COPY, SHOW in Finder, or × to move it to the Trash.
- **TEXT.** Drag over any text on the screen, even text you cannot select. It is read on your Mac and copied, with its
  line breaks and indents.
- **REC.** Drag over part of the screen and record it. Add your camera (CAM), your voice (MIC), what the Mac plays
  (MAC) and your clicks (CLICKS). Pause when you like. Notch saves the recording to your Desktop and copies the video file by default. Hover over an icon to reveal **Copy file**, **Compress**, or **Show in Finder**. After copying, press ⌘V in an app that accepts files. **More → Save a copy as…** saves to another folder. After compression, **Copy smaller file** copies the smaller movie.
- **DICTATE.** Talk, and your words appear under the notch. Click the model name under the words to switch while speaking. The microphone stays open, earlier speech stays in the same transcript, and your choice carries over to the next dictation. Stop with the shortcut or click the words or meter. The text goes
  into the text box you are in, and onto the clipboard. While you talk, the Mac's sound is off, so the microphone hears
  only you. Or switch on HEAR THE MAC'S SOUND TOO, and what the Mac plays is written down as well: the other side of a
  call, a video. With **Mute the Mac while dictating** and **Remove background noise** enabled, Dictate opens the microphone on demand and isolates your voice locally. When the speakers stay audible, macOS sets up echo cancellation before listening.
- **TRANSCRIBE.** Writes down what is said in a video or a sound file. Press it, then PASTE LINK for the link on your
  clipboard, or CHOOSE FILE for one of your newest recordings. Or drag a video, a sound file or a link onto the notch.
  The notch shows how far it is; point at it for STOP TRANSCRIBING. The transcript is saved right on your Desktop as a
  `.txt` file (even if you ignore the card), each speaker named while SPEAKERS is on, and a card offers COPY, OPEN and
  SHOW. By default, each finished transcript also goes to the clipboard as text, including speaker labels when available.
  TRANSCRIBE → MODEL shows which model will run. Scribe is the default and reports its own model name.
  The progress strip shows the active model while it works. For local recordings you can also choose an OpenAI
  Whisper or NVIDIA Parakeet model with weights compatible with the corresponding whisper.cpp command.
  Select **Download Whisper Base** (148 MB) or **Download Parakeet TDT v3** (669 MB). Notch shows progress, verifies
  the weights and selects the model. Both speech menus share the installed weights. The app includes both decoders.
  Notch also lists compatible models in `~/whisper-models/`. Use **Choose model file** for weights elsewhere.
  Scribe handles links, playlists and speaker labels. Live **DICTATE** has its own chooser under **SET → Speech → Dictation → Model**.
  Apple Dictation previews words as you speak. Scribe and local Whisper or Parakeet weights start decoding
  after a 1.2-second pause. Once a phrase reaches eight seconds, a 0.6-second pause is enough. Stopping sends the remaining speech for decoding. The microphone closes immediately. You can cancel
  processing with the shortcut or the CANCEL key. The result goes to the clipboard if focus has moved.
  Local models use private temporary audio files that Notch removes when decoding finishes or is cancelled.
- **COMPRESS.** Drop one or more MOV, MP4 or M4V files onto the notch. Choose TRANSCRIBE or COMPRESS.
  Move away and the choice stays open. Use × to skip this drop or the back arrow to return from the preset list.
  More drops wait in order. Choose a preset for each drop, including while another video is exporting. Each queue
  runs one file at a time until it finishes, you press STOP QUEUE or you quit Notch. A failed export leaves later
  files in line. SHOW IN FINDER selects the completed copies. Single videos show estimated savings for each preset.
  BEST keeps the original dimensions. BALANCED tries up to 1080p, then up to 720p at 30 fps if the first copy is larger than or equal to the input.
  WHATSAPP uses H.264 and can try a lower bitrate for sharing. The notch publishes a copy only when its actual file size is smaller.
  The progress strip offers STOP COMPRESSING. When the copy is made, the notch
  shows its size, how much smaller it is, and SHOW IN FINDER. The copy goes next to your video, named like
  `Trip small.mp4`. Your video is never changed. This needs no Scribe: it is done by your Mac's own video chip.
- **MIRROR.** Your camera, flipped like a mirror, inside the panel. The camera is on only while the mirror shows.
- **FREE.** The four apps using the most memory, their helpers included. Press one to force-quit it. Unsaved work in
  that app is lost.
- **Hyper Key.** Hold Caps Lock with another key, and it counts as Control, Option, Shift and Command at
  once. No app uses that combination, so every Caps Lock shortcut is yours. Off at first.
- **Window Snapping.** With two fingers on a window’s title bar, swipe left or right for half the screen, diagonally
  for a quarter, or down to minimise. Swipe up once to fill the desktop work area and keep the menu bar and Dock
  available. Swipe up again to enter native full screen. You can also keep both fingers down, pause briefly, then
  push up again. The green outline confirms the second push. Pinch to close. A dashed outline shows
  the destination on the display holding most of the window. If two displays share the window equally, the
  pointer breaks the tie. The window you snap comes to the front. When a snap lands, a supported trackpad gives one light click per gesture. You can turn this off in **Settings → Window Snapping → Trackpad Feedback**. Lift for a desktop placement and the outline settles
  into place. Full screen uses green, minimise uses yellow, and close outlines the window in red. Reduce Motion keeps
  the preview static. In Settings → Window Snapping, click the illustrated desktop, move the pointer to preview a
  placement, then click again to snap the sample. You can also practice with two fingers on the sample’s title bar.
  With **Settings → System → Sound Effects** on, each landing has a short sound. Halves lean left or right in stereo,
  upper quarters rise, and lower quarters fall. Practice a gesture or press **Watch** to hear its sound.
  For another swipe, put the pointer on the
  window's new title bar. Immediately after entering full screen, you can also swipe sideways from the same spot
  to take half the screen. Later, use the top edge or the revealed title bar. Off at first.
- **INCOGNITO.** DICTATE and TEXT work without showing or playing anything, and their text leaves the clipboard soon
  after. Off at first.
- **Shortcuts.** ⌃⌥S for SHOT, ⌃⌥T for TEXT, ⌃⌥R for REC, and ⌃⌥⇧⌘D for DICTATE, which is Caps Lock-D with the hyper
  key. They work in any app. Change them in Settings.

![Dictating: the sound level beside the notch, the time, the word count, and the words under it](images/dictation.png)

![What a swipe on a title bar does: half, quarter, fill, minimise, full screen, and a pinch to close](images/swipe-states.png)

Notch has no Dock icon and no menu-bar icon. SET, the last key in the panel, opens Settings, and so does opening the
app again. A short line under the notch says what happened (COPIED 120 CHARS) or what is needed (NEEDS MICROPHONE).

## Requirements

- A Mac with Apple silicon (M1 or later).
- macOS 26 (Tahoe) or later.
- A notch is optional. Without one, the panel hangs from the top centre of the main screen.
- Window Snapping needs a trackpad, built in or a Magic Trackpad. Trackpad feedback uses the macOS alignment haptic on supported hardware.
- DICTATE needs a microphone and Apple's on-device speech engine, which Apple does not list by Mac; without either,
  DICTATE hides. It listens in your Mac's language when the engine has it, and in US English otherwise.
- MIC in a recording needs a microphone. Switch MIC off to record without one. MIRROR and CAM hide when no camera is connected.
- TRANSCRIBE with its default model needs the [Scribe](https://github.com/parthdave-ai/scribe) app. Selecting Scribe or starting a Scribe job checks that it is installed. Links also need yt-dlp, which Scribe's installer adds. A channel or a playlist needs a Scribe
  that can list one (`scribe --list`): an older one gets UPDATE SCRIBE.

So far Notch is used every day on a 14-inch MacBook Pro (M1 Pro) with macOS 27. Not tried yet: macOS 26, Macs
without a notch, other chips, desktop Macs. If you have one of those, a report helps: open an issue and paste
COPY REPORT from Settings into it.

## Install

**Install with Finder**

1. Download and open the current [Notch.dmg](https://github.com/parthdave-ai/notch/releases/latest/download/Notch.dmg). If you already have Notch, quit the running copy.
2. Drag **Notch** onto **Applications** in the disk image. Eject the disk image when the copy finishes.
3. Open **Notch** from **Applications**. If macOS says Apple could not verify the app, dismiss the alert.
4. If you trust the download and want to proceed, open **System Settings → Privacy & Security**, scroll to **Security**, and choose **Open Anyway** beside Notch. Confirm when prompted. [Apple’s first-open guidance](https://support.apple.com/guide/mac-help/mh40617/mac).

If you prefer a [ZIP archive](https://github.com/parthdave-ai/notch/releases/latest/download/Notch.zip), double-click it in Finder, move **Notch** into **Applications**, then follow steps 3 and 4.

**Install from Terminal.** The installer downloads the packaged app from the repository, checks its signature, stages it in Applications and opens it after replacement. [Read the installer](../install.sh).

```sh
curl -fsSL https://raw.githubusercontent.com/parthdave-ai/notch/main/install.sh | sh
```

On first launch, a card under the notch introduces the panel and offers START AT LOGIN. Each tool requests its permissions when you first use it.

**About the signature.** This release uses an ad hoc signature and has no Apple notarization ticket. To check the installed bundle’s integrity, run `codesign --verify --strict /Applications/Notch.app`. A successful check exits silently. Download a fresh copy from the [GitHub releases](https://github.com/parthdave-ai/notch/releases) if verification fails.

**Updates.** From 0.10.30, open **Settings → System → Check for Updates**. Notch compares your installed version with the latest stable release on GitHub. Automatic Updates checks daily, verifies the signed download and restarts an installed copy when capture, dictation and file work are idle. Turn that switch off to check manually and use **Install and Restart** when convenient. Earlier copies receive this feature through the usual installer. From 0.10.39, Settings offers **Download for Mac** if an update fails. Open the disk image, quit Notch, and drag the app into Applications to replace your copy.

## Build from source

You need Xcode 27 or later, for the macOS 27 SDK. Xcode 27.2 runs on macOS 26.6 or later. The Command Line Tools
alone are not enough: the build needs the SwiftUI macro plugin, which comes only with Xcode.

```sh
git clone https://github.com/parthdave-ai/notch Notch
cd Notch
./build.sh
open "Notch.app"
```

- `build.sh` is one `swiftc` call: no Xcode project, no packages, nothing downloaded. It takes about 45 seconds on an
  M1 Pro.
- A copy you build opens without the warning, because it was never downloaded.
- `./build.sh install` builds, then puts the app in /Applications in place of the copy there, and opens it.
- It has the same bundle id as a downloaded copy, `local.notch`, so the two share their settings and permissions.
- One copy runs at a time. Opening a second one brings up the first one's Settings, and the second one quits. To try
  your build, quit the other copy first (QUIT Notch in Settings).
- Start it with `open`, not the program inside it. Otherwise macOS gives the permissions to Terminal.
- If the build stops with `plugin for module 'SwiftUIMacros' not found`, the Command Line Tools are selected instead
  of Xcode. Fix it with `sudo xcode-select -s /Applications/Xcode.app`.

## Permissions

Notch asks for nothing at launch. Each permission is asked the first time you use the part that needs it. You can
change any of them later in **System Settings → Privacy & Security**. PERMISSIONS in Settings shows where each one
stands, and opens its list there.

| Permission | For | Why | macOS asks |
|---|---|---|---|
| Screen & System Audio Recording | SHOT, TEXT, REC | To see the part of the screen you chose. In a recording with MAC on, also to hear what the Mac plays | at the first SHOT, TEXT or REC |
| Microphone | DICTATE; MIC in a recording | To hear you | at the first dictation; the first time you start a recording with MIC on |
| Speech Recognition | DICTATE | To turn your speech into text, on this Mac | at the first dictation, if macOS asks for it at all |
| Camera | MIRROR; CAM in a recording | To show you | at the first MIRROR; the first time you switch CAM on |
| System Audio Recording Only | HEAR THE MAC'S SOUND TOO | To write down what the Mac plays while you dictate | when you switch it on in Settings |
| Accessibility | PASTE INTO ACTIVE TEXT BOX | To check that a text box has the keyboard, then press ⌘V there | when you press the switch in Settings |
| Accessibility | Hyper Key | To see each key press, and add ⌃⌥⇧⌘ while Caps Lock is held | when you switch it on |
| Accessibility | Window Snapping | To see two-finger scrolls and pinches, ask apps where their title bars are, and move, minimise or close their windows | when you switch it on |

Good to know:
- **Screen Recording:** the first time, a short line under the notch goes with macOS's question. macOS lets an app
  see the screen only after it starts again, so once you allow it, Notch shows a RESTART Notch key: press it,
  and Notch quits and opens again.
- **Accessibility:** with Settings open, the switch starts working the moment you allow it. PASTE INTO ACTIVE TEXT BOX
  starts on but asks nothing by itself: until you allow Accessibility, a dictation is only copied. The first time, a
  line under the notch says so, once, and Settings says NEEDS ACCESSIBILITY PERMISSION. Press the switch off and on
  again, and macOS asks.
- **Before you take Accessibility away**, switch Hyper Key and Window Snapping off. Taking it away from
  an app while such a keyboard or trackpad watch runs has been reported to freeze the keyboard and pointer.
- **System Audio Recording:** macOS asks once. After a no, only its switch in Privacy & Security turns it on. MAC in
  a recording needs nothing extra: it comes with Screen Recording.
- **MIC in a recording** asks at Start and continues when you allow access. If access was denied, enable it in Privacy & Security or turn MIC off in the strip. Switching CAM on for the first time closes the selection while macOS asks for camera access.
- **Desktop:** macOS may ask once whether Notch may use your Desktop folder, where shots and recordings go. The
  gauges, FREE, the shortcuts and START AT LOGIN need no permission.
- **TRANSCRIBE** has no permission of its own. CHOOSE FILE looks in your Desktop, Downloads and Movies folders for
  recordings, and macOS may ask once for each; so may a file dropped from one of them, and the folder the texts are
  saved in.
- **COMPRESS** has no permission of its own either. The copy goes into the folder your video is in, and macOS may ask
  once for that folder.

## Privacy

- **Release checks.** A separate updater requests public release metadata and signed downloads from GitHub. GitHub sees the connection and the updater’s user agent. Captures, transcripts and diagnostics stay on your Mac. Automatic Updates can be turned off in Settings → System.
- **Everything runs on your Mac:** text reading with Apple's Vision, dictation with Apple DictationTranscriber or SpeechTranscriber, Parakeet or Whisper,
  recording with your Mac's own video encoder.
- **Speech models.** macOS prepares Apple’s model for your language when Apple Speech is selected. Choosing a downloadable
  Whisper or Parakeet model fetches its public weights from Hugging Face once. Your voice stays on your Mac.
- **One more, when you ask: a link.** TRANSCRIBE with a link hands that link to Scribe, a separate app, which fetches
  the video's sound from its site with yt-dlp. The site sees that request, as it would from a browser. The words are
  then worked out on your Mac, and nothing is uploaded. A file on your Mac is never sent anywhere. The transcription tool starts Scribe and reads its output locally. (The first time ever, Scribe fetches its
  speech models, about 1 GB.)
- **Files it writes:** shots and recordings on your Desktop, named like `Shot 2026-11-16 18.30.00.png`,
  `Rec 2026-11-16 18.30.00.mp4` and, from COMPRESS, `Rec 2026-11-16 18.30.00 small.mp4`. The smaller copy of a video
  you drop on the notch, next to that video, or in Downloads when its folder cannot be written to; while it works out
  the sizes, a few seconds of the video in the Mac's temporary folder, removed at once. Transcripts, on your Desktop as
  `.txt` files named after their recordings (and in a folder of the channel's or playlist's name on your Desktop for a
  collection). Nothing else. It keeps no history of what you dictate, read or copy.
- **The Mac's log.** When something fails, such as a window that will not move or a recording that stops, Notch
  writes one line to the Mac's own log: what failed, and macOS's number for why. Never what you dictate, copy or
  read, nor the name of a window or a file. To see the last day's lines, run in Terminal:
  `/usr/bin/log show --last 1d --predicate 'subsystem == "local.notch"'`
- **COPY REPORT** in Settings puts a few lines on the clipboard: the version, the Mac and macOS, the displays, the
  sensors found, the permissions, which parts are on, and the name of Notch's newest crash report, if there is one.
  They name no person, no window and none of your files. You read them and paste them into an issue yourself.
- **Settings** are kept by macOS in `~/Library/Preferences/local.notch.plist`. `defaults read local.notch` shows them. macOS also
  keeps its text-reading model, compiled for your Mac, in `~/Library/Caches/local.notch`.
- **The clipboard.** In **Settings → System**, turn off **Automatically Copy Results** to keep screenshots, screen recordings and transcripts off the clipboard until you choose Copy. This switch starts on. Each saved transcript replaces the previous one in a batch. A manual copy made during the final save takes priority.
  TEXT and dictation still copy their text. macOS may pass clipboard content to
  your other devices (Universal Clipboard), and clipboard managers may keep it. PASTE LINK reads the clipboard once,
  at the press, and only for a link.
- **With INCOGNITO on**, the text of DICTATE and TEXT is:
  - marked the way password managers mark a password, so clipboard managers that follow those marks (see
    nspasteboard.org) leave it out;
  - kept on this Mac, never passed to your other devices;
  - handed over only when an app pastes it;
  - gone soon after: half a second after a dictation is pasted, or after 90 seconds for TEXT and for a dictation that
    went into no text box. The clipboard then gets back what it held before, unless you copied something meanwhile.
- **What INCOGNITO cannot stop:** an app that ignores the marks can still read the text while it is there.
- **Calls.** Recording or transcribing a call can need the other people's consent where you live.

## Settings

![Pinned MacBook preview with the enabled gauges and tools](images/settings-preview.png)

SET opens seven pages. **Quit Notch** is always visible at the bottom of the sidebar. You can also press **⌘Q** while Settings is open. The preview stays at the same height on every page. Long pages scroll independently, with space between the controls and the scrollbar. The display preview uses example readings and follows the gauges and tools you enable. Hover over a tool in the preview to see its name. **Notch** controls which gauges and tools appear. **Speech** has separate tabs for dictation and files. **Recording** controls your microphone, computer audio, quality and frame rate. **Window Snapping** has a hands-on tutorial. Choose a gesture or click the illustrated desktop to start practicing. Move the pointer and click again to snap the sample. You can also swipe or pinch on its title bar, or press Watch for a demonstration. Reset brings it back. The tutorial works with snapping switched off. **Hyper Key** shows a MacBook keyboard in the pinned header. The Caps Lock light and the four modifier keys show when Hyper Key is active. Switch Hyper Key on or off beside the page title. **Shortcuts** lets you change the keys assigned to each tool. **System** holds startup, privacy, permissions and the diagnostic report.

![MacBook keyboard header with Caps Lock and the four Hyper modifiers lit](images/settings-keyboard.png)

| Setting | Starts | What it does |
|---|---|---|
| GAUGES | all on | Show or hide MEMORY, CPU, TEMPERATURE, FAN / SWAP and BATTERY. A hidden gauge raises no warning. |
| TOOLS | all on | Show or hide SHOT, TEXT, RECORD, DICTATE, TRANSCRIBE, MIRROR and FREE. A hidden tool's shortcut does nothing either. MODEL in TRANSCRIBE switches the recording engine. |
| SHORTCUTS | ⌃⌥S ⌃⌥T ⌃⌥R ⇪D | Press a row, then the new keys, with at least one of ⌃⌥⇧⌘. Esc keeps the old ones. SHORTCUT TAKEN means macOS refused those keys: choose others. |
| Hyper Key | off | Caps Lock stops locking capitals. Held with a key, it adds ⌃⌥⇧⌘. It says QUIT HYPERKEY FIRST while the Hyperkey app runs. |
| Window Snapping | off | Swipes and pinches on title bars move, fill, minimise and close windows, as above. Without a trackpad it says NEEDS A TRACKPAD. |
| PASTE INTO ACTIVE TEXT BOX | on | A finished dictation goes into the text box you are in. Off: it is only copied. |
| MUTE THE MAC WHILE DICTATING | on | Mutes playback during solo dictation. Playback stays audible while another app uses the mic, while Notch records the screen, or with HEAR THE MAC'S SOUND TOO enabled. |
| REMOVE BACKGROUND NOISE | on | Enables macOS voice processing during solo dictation. When another app uses the mic, Notch leaves its voice processing alone. |
| HEAR THE MAC'S SOUND TOO | off | Dictation also writes down what the Mac plays. The sound keeps playing. |
| QUALITY | BALANCED | SMALL fits the selection within 1280 × 720, BALANCED within 1920 × 1080, and SHARP keeps native pixels. The limits rotate for a portrait selection. |
| Microphone | on | Records your voice and follows input changes. |
| Computer Audio | on | Records calls and other sound playing on the Mac. |
| FRAMES / SEC | 60 | For recordings: at most 30 or 60 frames a second. |
| START AT LOGIN | off | Opens Notch when you log in. Run from outside the Applications folder, it adds nothing and says MOVE TO APPLICATIONS FIRST. |
| SOUND EFFECTS | on | Ticks, clicks and soft tones. Silent while recording either way. |
| Automatically Copy Results | on | Copies each saved screenshot as an image, each screen recording as a file, and each transcript as text. |
| INCOGNITO | off | DICTATE and TEXT show and play nothing, and their text leaves the clipboard soon after (see Privacy). |
| PERMISSIONS | | SCREEN, MICROPHONE, CAMERA, ACCESSIBILITY and SYSTEM AUDIO, each ON, OFF or NOT ASKED. Each has a key that opens its list in System Settings, where it is switched on and off. |
| COPY REPORT | | Copies a few lines about your Mac and how Notch is set up, to paste into an issue (see Privacy). Notch sends nothing. |
| Quit Notch (sidebar) | | Quits Notch. A recording under way is finished first. Caps Lock and the Mac's sound come back. |

### Recording interviews

Leave **Microphone** and **Computer Audio** on in **Settings → Recording**. The **MIC** and **MAC** keys
in the recording strip control the same choices. Both start on and remember changes. White keys are on.
With both enabled, the MP4 plays both voices together on one stereo track. Notch reduces matching speaker
sound in the mic using the captured computer audio.

While recording, speak and check the **MIC** meter. Watch **MAC** when the other person speaks.
Hover over **MIC** for the current device name. The indicators have separate meanings.

- **OFF** means you chose to leave that source out. Stop and enable it for a new recording.
- **RETRY** means the source has stopped sending samples. Notch tries to reconnect it. The other source continues.
- **SILENT** means the mic sent five seconds of digital silence. Check the mute control and the input selected in your call.

Notch looks for a shared call input, the macOS default, then the built-in microphone. When switching,
it keeps using a working input until its replacement sends audio. If all inputs are unavailable at Start,
Notch asks you to check the microphone. If a device disconnects during recording, speech can be missing
until an input becomes available. Notch flags a detected interruption when saving.
TRANSCRIBE's SPEAKERS switch is in the panel, beside PASTE LINK and CHOOSE FILE,
and is kept too; it starts on. Settings → System shows the version and the build number, like
Notch 0.9.0 (123).

## Uninstall

1. In Settings, switch START AT LOGIN off.
2. Press QUIT Notch in Settings. Quitting gives Caps Lock and the Mac's sound back.
3. Drag Notch from Applications to the Trash. Your shots and recordings stay on the Desktop: they are yours.
4. To remove its settings, its cache and its permissions as well, run in Terminal:

   ```sh
   defaults delete local.notch
   rm -rf ~/Library/Caches/local.notch
   tccutil reset All local.notch
   ```

   A copy you built yourself has the same id, so these lines cover it too. A permission still listed afterwards can
   be removed in its list in Privacy & Security.

- **Deleted it with START AT LOGIN on?** Remove it in System Settings → General → Login Items & Extensions, under
  Open at Login.
- **Caps Lock does nothing?** Notch was stopped without quitting while Hyper Key was on. Restart the
  Mac, and Caps Lock is back.

## FAQ

**My Mac has no notch.** Notch still works. A small black block sits at the top centre of the main screen, in the
menu bar. Move the pointer up into it to open the panel. On a narrow screen the block can cover a menu title.

**I use more than one display.** The panel stays on the built-in screen with the notch, or on the main screen if no
screen has one. SHOT, TEXT and REC work on whichever screen the pointer is on.

**Does it run on an Intel Mac?** No. It is built for Apple silicon only, and macOS will not open it on an Intel Mac.
No Intel Mac has a notch, and the temperature reading, the recorder and dictation were written for Apple silicon.

**It uses private Apple calls. What if Apple changes them?** A few details use calls Apple does not publish. Each is
looked up by name when first needed, and each has a plainer fallback. If a macOS update removes or changes one, that
detail stops working, the rest carries on, and Notch still opens.

| Part | Relies on | If Apple changes it |
|---|---|---|
| FREE | which app a helper process belongs to | each process counts alone |
| TEMP, FAN | sensor names in the Mac's SMC, read with public calls; they differ by chip | TEMP hides; FAN shows SWAP |
| SWIPE | whether a screen shows a full-screen Space, and a window's full-screen state | full-screen windows may not move as they should |
| SWIPE | a window's number | windows are found by position and size |
| SWIPE | which trackpad gesture is a pinch | pinches pass through to the app |
| HEAR | asking macOS whether System Audio Recording is allowed | it tries anyway, and macOS asks |
| PERMISSIONS in Settings, the RESTART key | macOS's own record of each permission | SCREEN and ACCESSIBILITY show only ON or OFF, and SYSTEM AUDIO UNKNOWN; after you allow Screen Recording, quit Notch and open it again yourself |

With SWIPE and HEAR off, as they start, their rows do not apply.

**Why not the Mac App Store, or Homebrew?** The App Store takes only sandboxed apps that use public calls, and a
sandboxed app cannot move other apps' windows. Homebrew's main catalogue takes only apps that pass Gatekeeper, the
check described under Install, without a way around it.

**TEMP is missing.** Each chip names its temperature sensors its own way, and Apple does not publish the names.
Notch reads the names the Stats app lists for your chip, and hides TEMP when none of them answers, rather than show
a wrong number. So far TEMP has been tried on one chip, the M1 Pro. If yours is missing, open an issue and paste
COPY REPORT from Settings into it: it lists the sensors found.

**FAN shows SWAP.** The fourth gauge shows the fastest fan while one spins, and swap (memory moved to disk, in GB)
while none does. Apple silicon fans often rest, and some Macs have none.

**TRANSCRIBE says TRANSCRIBE NEEDS THE SCRIBE APP.** Install the [Scribe](https://github.com/parthdave-ai/scribe)
app in Applications (or as the `scribe` command its installer leaves), and TRANSCRIBE works right away.

**TRANSCRIBE says UPDATE SCRIBE, or NEEDS YT-DLP.** A channel or a playlist needs a Scribe that can list one; update
Scribe. Links need yt-dlp: in Terminal, `brew install yt-dlp`. Files on your Mac need neither.

**Where did my transcript go?** Straight onto your Desktop as `<Title>.txt` (or inside `<Channel>` on your Desktop for a
channel or playlist), whether or not you press COPY before the card slides away. The card's SHOW key selects it in Finder.

**Caps Lock does nothing.** Notch was stopped without quitting (a crash, or Force Quit) while Hyper Key
was on. Open Notch again, and Caps Lock works again. Restarting the Mac does it too.

**The Mac stayed silent after a dictation.** Notch was stopped while you dictated with MUTE THE MAC WHILE DICTATING
on. Open Notch again and the sound comes back, or unmute it yourself.

**My dictation did not go into the text box.** Turn on **Paste into active text box** in Speech settings and allow
Notch in **System Settings → Privacy & Security → Accessibility**. Notch sends the paste to the editor that was
focused when you stopped dictating. If you switch apps, windows, or identifiable text fields while the final words
are processing, Notch leaves those words on the clipboard. Editors that expose only a window can still receive
the paste while that window remains active.

**Why do I see two copies of Notch in Activity Monitor?** The first time Notch opens, and again after each macOS
update, a short-lived second copy reads one made-up picture, so that macOS prepares its text-reading model before your
first TEXT. It quits by itself once that is done, after about a minute. With TEXT switched off in Settings, it does
not run.

**Do I grant the permissions again after an update?** No. macOS knows Notch by its bundle id, `local.notch`, so a new
version keeps the old one's permissions. The other side: an app that took the same bundle id could get them too. So
install the packaged app from this repository, or build it yourself. [SECURITY.md](../SECURITY.md) has more.

## Contributing

Bug reports and fixes are welcome, and so are reports from Macs it has not been tried on. COPY REPORT in Settings
copies your Mac, chip, displays and macOS version for a bug report.

[CONTRIBUTING.md](../CONTRIBUTING.md) · [ARCHITECTURE.md](../ARCHITECTURE.md) · [SECURITY.md](../SECURITY.md) ·
[CODE_OF_CONDUCT.md](../CODE_OF_CONDUCT.md) · [ACKNOWLEDGEMENTS.md](../ACKNOWLEDGEMENTS.md) ·
[CHANGELOG.md](../CHANGELOG.md)

## License

[MIT](../LICENSE). Use it, change it, fork it, ship your own: keep the copyright notice, and that is all. Please give
a fork its own name, icon and bundle id, so the two apps never share permissions.
