# Install Telltale

## You need

- A Mac with Apple silicon (M1 or later). The download is `arm64` only and does not run on an Intel Mac.
- macOS 15 or later. Telltale has been tried on macOS 26 only.

## Install

1. Open the downloaded `Telltale-<version>-arm64.zip`. It unzips to `Telltale.app`.
2. Move `Telltale.app` to your Applications folder.
3. Open it. macOS says it was downloaded from the internet; choose Open.

To check the download first, run `shasum -a 256 Telltale-*.zip` in Terminal and compare with the published `.sha256`.

## Allow the four permissions

Telltale opens its Settings window while a permission is missing. For each row, press Request, then turn Telltale on
in the System Settings pane that macOS names (Open System Settings takes you there). If macOS asks to quit and reopen
Telltale, accept.

| Permission | What Telltale uses it for |
| --- | --- |
| Screen Recording | the screen video |
| Input Monitoring | the log of keys, clicks, drags and scrolls |
| Microphone | your narration |
| Accessibility | the name of what you clicked |

Telltale records only between Start and Stop, and keeps everything on your Mac. Recordings are in `~/Movies/Telltale`.

For a transcript, press Install in the Settings window. It downloads a Whisper model (about 190 MB) once.
