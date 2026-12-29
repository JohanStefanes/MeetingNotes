# MeetingNotes for iPhone

Records in-person meetings, transcribes them on the phone and works out who said what. English interface, same
meeting files as the Mac app. iPhone 15 Pro or newer recommended, iOS 26 or later.

<img src="screenshots/list.jpg" width="24%"> <img src="screenshots/live.jpg" width="24%"> <img src="screenshots/summary.jpg" width="24%"> <img src="screenshots/transcript.jpg" width="24%">

## Install

1. Open `iOS/MeetingNotes.xcodeproj` in an Xcode that supports the iPhone's iOS version.
2. Targets *MeetingNotes* and *MeetingNotesWidget* › Signing & Capabilities: choose your team.
3. Select the iPhone and press Run. The first launch downloads the speech models (about 700 MB).

Without a Mac: a commit message containing `[testflight]` uploads a build from GitHub Actions. It needs the secrets `ASC_KEY_ID`, `ASC_ISSUER_ID`
and `ASC_KEY` (App Store Connect team key, role Admin) and an app record; `appstore.yml` checks both.
iCloud sync is only in the build once the container `iCloud.com.johankoller.MeetingNotes.mobile` exists and is assigned to the app ID
(developer.apple.com › Identifiers); Apple's API can't create it.

## How it works

- **Recording** goes straight to a WAV file. Transcription reads that file, so a crash, a missing model or an imported
  file all take the same path as a live meeting. Unfinished work continues when the app is opened again.
- **Speech**: Silero voice detection, whisper-tiny for the language, large-v3-turbo for the text (WhisperKit), and
  FluidAudio for speakers. CPU and Neural Engine only, because iOS allows no GPU work in the background.
- **Summaries and questions** go to the Claude API with your own key (Keychain). Only text is sent, and only when you ask
  or have turned on automatic summaries.
- **Sync**: phone and Mac each keep a full copy and exchange text, notes, photos and the dictionary through iCloud Drive.
  Audio stays on the device that recorded it. If both sides changed a file, the newer one wins and the other is kept in
  `.conflicts`.

| Folder | Content |
|---|---|
| `App`, `Shared`, `Widget` | The app, the Live Activity and the shortcuts |
| `MeetingCore` | File format, prompts, speaker logic, sync; tests run with `swift test`, also on Linux |
| `MeetingEngine` | The speech models; `engine-check file.wav` runs them on a Mac |

`.github/workflows/ios.yml` builds everything, measures word error rates and takes screenshots (`-demo list|summary|live|…`).
