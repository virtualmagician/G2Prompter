# G2 Prompter

Read a script on Even Realities G1 or G2 glasses, full-screen Mac displays, or both. Follow your voice at your own pace, or run the script against its subtitle timestamps. The Mac connects over Bluetooth without a phone or relay.

**[Download G2 Prompter for Apple silicon](https://github.com/virtualmagician/G2Prompter/releases/latest/download/G2-Prompter-macOS-arm64.zip)** · [Release notes and checksum](https://github.com/virtualmagician/G2Prompter/releases/latest)

Unzip the download, drag **G2 Prompter** into **Applications**, then open it. The release is signed with Developer ID and notarized by Apple. Timed playback requires macOS 15 or later. Speech following requires macOS 26 or later and a supported recognition language.

![G2 Prompter in Speech mode with the glasses microphone selected and eight lines of the Night Sky script. The third line is brightest.](docs/images/speech.png)

**Using an Even G1?** [Connect both arms](#connect-an-even-g1) and keep temple gestures off for the clearest display. Voice following works in plain text mode.

## First rehearsal with G2

1. Open the included [Night Sky demo](Resources/Night%20Sky.srt) or drop an SRT or WebVTT file onto the app. You can rehearse in the local preview before connecting the glasses.
2. Wake the G2, close any open lens page and release the connection from the Even phone app. On the Mac choose **Connect glasses**, allow Bluetooth if prompted and click **Scan for G2**.
3. Choose **Both arms** for the glasses microphone. The right arm drives both lenses and the left carries audio. For a Mac microphone or timed playback, **Automatic arms** can use the right arm alone.
4. Click **Connect** next to your pair. A green connection status means the G2 has acknowledged the page. Click **Done**.
5. Choose **Speech** or **SRT timestamps**, click a script row and press **Space**. Press **Space** again to pause.

The app remembers the last connected pair of glasses and retries after unexpected link loss. **Disconnect** suspends retries until the next launch. Turn off **Connect automatically** to keep connections manual. Your layout, timing, microphone, language, gestures, last file and position are saved locally. The app opens paused with the microphone off.

## Connect an Even G1

1. Release the glasses from other apps and wake both arms near your Mac. Open **Glasses Connection** with **⌘K**. If a G2 is connected, click **Disconnect** first.
2. Select **G1**, then **Scan for G1**. Click **Connect** when the matching left and right arms appear. If the glasses are in their open case, put them on when both arms link. The app allows up to 80 seconds for the lenses to confirm the first page after notifications start.
3. Choose **SRT timestamps** or **Speech**. For voice tracking, select **Even G1 glasses** or a Mac input, then press **Space**. With the glasses mic selected, **Listening · G1** confirms audio is arriving from the right arm. If audio drops, the app retries automatically. Repeat any words spoken during the gap.
4. Leave **Use temple gestures** off for plain text, the default for new G1 setups. Close the connection panel and press **Space** to play or pause and **B** to blank or restore the display. Blanking leaves playback and listening unchanged. Pause to stop the microphone.

The Mac remembers each model’s pair and gesture preference separately. Switching models pauses playback and keeps the current cue and saved G2 layout.

G1 shows five lines with a **>** marker on the reading line. While paused, the latest battery reading takes the place of a context line in the Mac preview and lenses. **L** and **R** identify the reporting arms if their readings differ. The case percentage appears when available. Full-screen Mac outputs keep all five script lines. Blanking hides the text and charge readout on the lenses.

**Optional temple controls.** Enable **Manage G1 → Use temple gestures** to tap either side for play or pause and double-tap to blank or restore. On some G1 glasses this mode can cause overlapping text or an Even AI message on the left lens. Turn gestures off to return to plain text. If needed, click **Refresh G1 display** to redraw both lenses without disconnecting.

## Use one or more full-screen displays

1. Click **Screens** (⌘D). Check each display that should show the script. Leave **Controls here** unchecked to keep the playback controls visible.
2. Choose **Show full screen**. The selected displays show green text on black. They follow the same cue, shading, layout and timing as the glasses. This also works with the glasses disconnected.
3. To change the live screens, open **Screens**, edit the checkboxes and choose **Update screens**. **B** blanks or restores every output while playback continues.
4. Press **Esc** in G2 Prompter or double-click a full-screen prompt to close all screen outputs. Playback and the glasses stay active.

The app remembers your checked displays. Start output explicitly after each launch. Use extended desktops for independent selection. Mirrored displays share a desktop.

![Full-screen output with two dim previous lines, a bright current line and five upcoming lines.](docs/images/fullscreen.png)

## Follow your voice

Choose **Speech** and select an input and language. The script follows the words you read in file order, ignoring the SRT timestamps. Take a breath or pause for the audience and the current line stays in place. Click a cue to get back on track after skipping a passage.

| Input | When to use it |
| --- | --- |
| Even G1 glasses | Connect both arms. The right arm sends audio. |
| Even G2 glasses | Use the glasses mic, including when the MacBook lid is closed. Connect both arms first. |
| Mac system default | Use the current macOS input when listening starts. |
| Named Mac input | Select a built-in mic, wireless receiver or audio interface without changing the system default. The [MacBook mic requires an open lid](https://support.apple.com/en-gb/guide/security/secbbd20b00b/1/web). |

For G2, the app initializes each temple separately at connection time and repeats the left-arm startup sequence if that arm reconnects. In **Manage G2**, the left startup count shows how many of the seven commands received matching replies. Some glasses return fewer than seven. **Left · streaming** confirms that audio is arriving.

Pause to change the input. The level meter shows incoming audio. If G2 audio packets stop, the current line stays on screen and the app shows **Recovering G2 mic…**. It retries the remembered mic arm and can refresh the same lens page without blanking it. When audio returns, repeat the highlighted line if you spoke during the gap.

With **Connect automatically** enabled, a full Bluetooth interruption also resumes an active speech session when the remembered pair reconnects. Press **Space** during recovery to cancel listening. Pausing, disconnecting manually or quitting keeps the microphone off. The app never switches to a Mac microphone on its own.

Speech recognition runs locally using [Apple SpeechAnalyzer](https://developer.apple.com/videos/play/wwdc2025/277/). macOS may download a language model on first use. The app does not save recordings or transcripts or send audio to a transcription service.

## Run to time

Choose **SRT timestamps** for a fixed pace. Scrub the timeline, rehearse at 0.5× to 2× speed or loop the script. A positive offset shows the words earlier. **Brief hold** bridges gaps up to 350 ms. **Hold** keeps a cue until the next one starts. **Clear** respects every subtitle end.

![G2 Prompter in timed Cue view showing the current line, a two-line preview, the timeline and offset controls.](docs/images/timed.png)

## Fit the text to your lenses

- **Script** displays 6, 7 or 8 lines. Place the reading line on row 2, 3 or 4. The line stays at full brightness. Choose separate shades for previous and upcoming text. The darkest level may appear almost invisible.
- **Cue** shows one to three lines per page with an optional preview of the next page. Long subtitles break at word boundaries where possible.
- The [G2 native font](https://hub.evenrealities.com/docs/build/display) is fixed. The preview approximates the lens. Reduce **Line width** if the glasses wrap a line unexpectedly.

## Controls

| Key | Action |
| --- | --- |
| Space | Play or pause, including listening in Speech mode |
| ← / → | Step to the previous or next cue |
| B | Blank or restore the glasses and screen outputs without stopping playback |
| R | Stop and return to the start |
| ⌘O | Open a script |
| ⌘K | Manage the glasses connection |
| ⌘D | Select full-screen displays |
| Esc | Close full-screen outputs when the controls are active |

Optional temple or ring gestures are in **Manage G2**. Tap to play or pause, swipe to change cues and double-tap to blank or restore text. Support depends on firmware.

## Troubleshooting

- **The glasses appear but won't connect.** Check that the phone has released Bluetooth, wake both arms near the Mac and rescan. Check the app's Bluetooth permission in System Settings.
- **Both G1 arms appear but drop during setup.** Disconnect other G1 apps and, if needed, temporarily turn off Bluetooth on the phone. Place the G1 in its open charging case near the Mac. Connect from the Mac, then put the glasses on as soon as both arms link. You can cancel while waiting for the first page.
- **The G2 display works but the glasses mic is silent.** Disconnect and rescan in **Both arms** mode. Wait for both arms to connect. With Speech running, check the microphone status in **Manage G2**. If recovery keeps repeating, choose **Copy connection log** to capture the timing of the outage, retries and returning audio.
- **You want to report a problem.** [Open an issue](https://github.com/virtualmagician/G2Prompter/issues) with your macOS version, glasses model, firmware and a description of what happened. The connection panel can copy a diagnostic log without your script text. Review it before posting.

## Build and test

Use Swift 6 and the macOS 26 SDK, including the command line tools. The LC3 codec sources are included. You do not need a package manager or developer certificate for a local build.

```sh
./build.sh
./test.sh
./test-ui.sh
./speech-test.sh
./mic-test.sh
```

The local build creates an ad hoc signed `dist/G2 Prompter.app`. The core tests cover timing, word alignment, text layout, Bluetooth frames, decoder behavior and preference restoration. The UI test checks script switching, display selection, full-screen sizing, cue changes and blanking in hidden windows. The G1 tests cover plain text, delayed first-page replies, model switching, battery reports, taps, display recovery, microphone loss and reconnects. The optional speech test uses a synthetic reading of the first five demo cues on macOS 26. The macOS 26 mic test checks startup on both simulated arms, interrupts audio for 14 seconds and checks that synthesized LC3 speech advances the script after reconnection. Neither test uses a real microphone or glasses.

## Credits and licensing

G2 Prompter is an independent project by Marco Tempest. Its direct Bluetooth implementation is unofficial and may need updates as firmware changes. Rehearse with your own glasses before a performance.

- ProgrammingAce’s [G2Link overview](https://gist.github.com/ProgrammingAce/4f3b2bf28278fa7b0d0e649931e7826f) and [wire protocol](https://gist.github.com/ProgrammingAce/a05a6674858879a24522dec717c11e77) provided the starting point.
- [Even G2 JS](https://github.com/mrahtz/even-g2-js/blob/main/g2.js), [G2CC protocol notes](https://github.com/expectbugs/G2CC/blob/master/docs/G2_BLE_PROTOCOL.md) and Even Realities’ [command](https://github.com/even-realities/enterprise_sdk/blob/main/native/ios/Sources/EvenDevicesSDK/G2EvenHubCommands.swift) and [audio](https://github.com/even-realities/enterprise_sdk/blob/main/native/ios/Sources/EvenDevicesSDK/G2AudioDecoder.swift) references informed device support.
- G1 support draws on [Even’s demo](https://github.com/even-realities/EvenDemoApp) and [G1 protocol observations for firmware 1.6.6](https://github.com/Cheddies1/even-g1-companion/blob/21a270a00e8de27238e2bafaf6c97e4d71680e1f/docs/protocol-reference.md).
- Printable ASCII widths were measured using [@evenrealities/pretext](https://www.npmjs.com/package/@evenrealities/pretext).
- The app and subtitle utilities adapted from StageWizard are distributed under the [MIT license](LICENSE). [Google liblc3 v1.1.3](https://github.com/google/liblc3/releases/tag/v1.1.3) is included under the [Apache License 2.0](Vendor/liblc3/LICENSE).
