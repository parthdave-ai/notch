// swift-tools-version: 6.0
import Foundation
import PackageDescription

// For the tests only: ./test.sh runs them. The app itself is built by build.sh, from every file in Sources.
// The tests build just the files listed here, where they live in Sources: each one needs no window, no screen
// and no permission.
let logic = [
    "Shared/Format.swift",
    "Dictation/Ordinals.swift",
    "Dictation/Backlog.swift",
    "Dictation/DictationModel.swift",
    "Dictation/DictationPasteTarget.swift",
    "Windows/AX.swift",
    "Dictation/LocalDictation.swift",
    "Dictation/MicrophoneSession.swift",
    "Dictation/Quiet.swift",
    "Shared/Clipboard.swift",
    "Capture/CaptureDelivery.swift",
    "Capture/TextLayout.swift",
    "Capture/RecordingCopy.swift",
    "Capture/RecordingResult.swift",
    "Recording/CallAudio.swift",
    "Recording/SpeakerEcho.swift",
    "Recording/RecordingBorder.swift",
    "Recording/RecordingFrameOrder.swift",
    "Recording/RecordingMicrophone.swift",
    "Recording/MicrophoneRoute.swift",
    "Recording/RecordingLevels.swift",
    "Recording/RecordingQuality.swift",
    "Recording/RecordingEncoderFailure.swift",
    "Windows/Layout.swift",
    "Windows/GestureReplay.swift",
    "Windows/Place.swift",
    "Windows/SnapHaptic.swift",
    "Settings/PracticeSurface.swift", // local responder tested with synthetic events and no window
    "Settings/LoginItem.swift", // approval states only; tests do not register or unregister a login item
    "Windows/WindowList.swift",
    "Windows/WindowRequests.swift",
    "Shared/Prefs.swift",
    "Shared/EventCodes.swift",
    "Style/Sounds.swift",   // only the wave is tested: nothing is played
    "Style/SnapSound.swift",
    "Keys/Hotkeys.swift",   // only the labels are read: no shortcut is saved or put to work
    "Keys/HyperState.swift",   // pure hyper-key state machine: stuck-key recovery and timeout breaker
    "Keys/CapsLockMapping.swift",
    "Panel/SMC.swift",      // its keys and arithmetic only: no test opens the SMC
    "Panel/CameraStatus.swift",
    // In each of these, only the parts that take their facts as arguments are tested: nothing reads the Mac,
    // asks for a permission or writes to the log.
    "Shared/AppInfo.swift",
    "Shared/Log.swift",
    "Shared/Hardware.swift",
    "Shared/Permissions.swift",
    "Shared/PrivateCalls.swift",   // Permissions reads a permission's record through it
    "Shared/Report.swift",
    "App/Launch.swift",            // only the warm helper's rule is tested: nothing is started or looked up
    "Transcribe/Link.swift",
    "Transcribe/RecordingModel.swift",
    "Transcribe/SpeechModelAsset.swift",
    "Transcribe/FileTranscriber.swift",
    "Transcribe/Transcript.swift",
    "Transcribe/Scribe.swift",     // only how its lines are read is tested: Scribe's program is never started
    "Compress/Preset.swift",       // the arithmetic of a smaller copy: no video is opened or written
]

// The rest of Sources is the app's alone. Each of those files is named as left out, or SwiftPM warns about it.
let rest = (FileManager.default.subpaths(atPath: Context.packageDirectory + "/Sources") ?? [])
    .filter { $0.hasSuffix(".swift") && !logic.contains($0) }

// As build.sh builds the app: Swift 5 language mode, and the optimiser on (-O), so the tests check the code as it
// ships, and the long ones take seconds, not minutes.
let settings: [SwiftSetting] = [.swiftLanguageMode(.v5), .unsafeFlags(["-O"])]

let package = Package(
    name: "NotchLogic",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "Logic", path: "Sources", exclude: rest, sources: logic, swiftSettings: settings),
        .testTarget(name: "LogicTests", dependencies: ["Logic"], path: "Tests/LogicTests", swiftSettings: settings),
    ]
)
