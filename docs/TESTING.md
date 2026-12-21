# Testing Notch

The project has three complementary test entry points. Run them from the repository on an Apple Silicon Mac with the SDK required by the build.

| Command | What it exercises |
| --- | --- |
| `./scripts/test-updates.sh` | Simulates GitHub releases and downloads a signed app fixture. Covers numeric version ordering, current and prerelease builds, missing or invalid signatures, corrupt caches and unavailable releases. |
| `./test.sh` | Gesture classification, shortcut and modifier state, settings, clipboard ownership, speech-model transitions, subprocesses, output naming, parsing and other feature logic. |
| `./scripts/test-app.sh` | Opens all seven Settings pages through their navigation buttons, checks keyboard focus and fast region selection, exercises a private pasteboard, and sends generated speech through Apple dictation. Records a moving window, decodes its pixels across pause and resume, checks its size against the actual window, plays and compresses it, and reads generated text with Vision. |
| `WARNINGS_AS_ERRORS=1 ./build.sh && ./scripts/rules.sh Notch.app` | Optimized production build, signing and project distribution rules. |

The native test requires an unlocked graphical session that can give the test window keyboard focus. Its capture filter selects a window by its ID and verifies that the test process owns it. It uses a separate preferences domain, generated media in a private temporary folder and a named pasteboard. The Apple speech check uses the installed English model and reports a skip when that model is unavailable. It leaves the microphone, camera, global keyboard shortcuts and the user's clipboard alone. It prints the failing assertion and retains its test folder on failure. To launch it manually, run `./scripts/test-app.sh --build-only`, open the app it prints, and read `result.txt` beside it.

The call-recording check feeds timestamped 44.1 kHz microphone and 48 kHz stereo computer audio into the production recorder, then decodes its finished MP4. It measures each signal independently in both channels for every recording quality and checks the microphone-only, computer-only and silent options. The handoff fixture changes from 16 kHz to 48 kHz and back, with a 400 ms interval without a microphone. It measures computer audio during the gap and both signals before and after each change. An injected input emits a single buffer and stalls. The real watchdog must open the fallback and reject a late callback after shutdown. Logic tests cover stale device lists, unavailable inputs, clock changes, retry timing, separate meters, digital silence, delayed speaker pickup, simultaneous speech and resume.

For a hardware check, record a test call with **MIC** and **MAC** on. Check both meters, disconnect the headset while speaking, then reconnect it and switch the call input again while paused. Resume and play back the MP4. Check that the other voice continued through each switch and the local voice returned on the new mic. Repeat with an explicit mute and check for the silence warning if the device sends digital silence.

The headless suite also generates a rotated 33 fps ProRes movie, low-bitrate stereo HE-AAC and a two-track audio mix. It uses the dropped-file chooser to estimate and export every preset, checks codec, dimensions, duration and frame count, and decodes the audio at both ends. It cancels a live encode and checks that no partial copy is published. The graphical suite presses Compress on a real recording card.

## Reliability audit for 0.10.25

The source review covered every production Swift file in the 0.10.24 baseline. The table identifies the review scope and the checks for the changes made in this release. A source review, a simulated failure and a test with a real macOS framework establish different things.

| Source area | Behaviors reviewed and exercised |
| --- | --- |
| App | Startup defaults, OCR warm-up, opening and closing Settings, handing back keyboard focus, orderly quit. Native checks cover background Settings and Vision reading known text. |
| Capture | Region selection, screenshot and OCR delivery, restart prompts, result cards, clipboard ownership, competing destinations and delayed completion. |
| Recording | Microphone selection, quality limits, capture borders, overlays, frame ordering, pause/resume, encoder failures and final file publication. The hardware check records and plays a generated moving window. |
| Compress | Source validation, presets, multi-track audio, progress, cancellation, completion, preserving the original and publishing the smaller copy. |
| Dictation | Starting and stopping, microphone changes, changing models during speech, processing failures, keeping partial speech, choosing a paste target and relinquishing an incognito clipboard on quit. |
| Transcribe | File and link input, queue transitions, provider discovery, cancellation, error/retry, parsing, export and removal of transcript files. Decoder failure cases use isolated subprocesses and temporary directories. |
| Keys | Registering and rebinding shortcuts, hidden tools, legacy settings, Hyper Key recovery and event-tap timeouts. Tests inject state and events without remapping a user's keyboard. |
| Windows | Title-bar targeting, desktop geometry, gesture replay and momentum, deliberate full-screen entry, preview visibility, Accessibility retries and app focus. |
| Panel | Gauges, app memory readings, tool availability, mirror interruptions and recording indicators. Camera lifecycle tests post framework notifications without opening a camera. |
| Settings | Feature visibility, shortcut changes, model selection, recording options, snapping practice, the keyboard preview, permission state and diagnostic export. |
| Shared | Defaults and migration, display and power-source detection, formatters, permissions, pasteboards, media-writer checks, private API fallbacks and logging. |
| Style | Glyphs, buttons, animation bounds and directional sounds. Checks include geometry, generated sound data and rendering in the native settings views. |
| Distribution | Build failure, staging and replacement, signed bundle contents, packaging rollback, archive readback, stable download links and the GitHub workflow. |

### What needs additional hardware or services

- Physical Caps Lock remapping, unplugging a real keyboard, trackpad haptic feedback and full-screen transitions across several physical displays need hands-on checks.
- A Bluetooth headset switching routes, a camera disconnecting during an actual call, and what a remote participant hears need a call on that device. A local audio loopback checks continuous delivery of a synthetic signal.
- Providers requiring external sign-in or an uninstalled model need their own end-to-end checks. A simulated decoder verifies queue, retry and cleanup behavior independently.
- A machine running the oldest supported macOS version provides a separate compatibility check from compiling with that deployment target.
