<p align="center">
  <img src="docs/banner.png" alt="Tapeglow: bring your VHS tapes home to your Mac" width="100%">
</p>

Tapeglow is a free Mac app that records VHS tapes through a USB video grabber and saves them as MP4 files.
It can also gently refresh the picture, sort your recordings into a small archive, and make copies to share with the family.

Mac with Apple silicon · macOS 14 or later · English and German

> [!NOTE]
> **The first download is on its way.** Tapeglow is being prepared for its first public release, which will appear under
> [Releases](https://github.com/Biodox13/tapeglow/releases). This page describes that version.
>
> Picture and sound processing are tested with synthetic video and audio, but a test with a real
> grabber and VCR is still pending. Make a short trial recording before you digitize a whole tape.

<!-- Screenshots: add docs/screenshot-record.png and docs/screenshot-library.png here once the new interface ships. -->

## What it does

- **Records your tapes.** Finds the grabber, shows picture and sound levels, and can stop by itself when the tape ends.
- **Tells you when something went wrong.** If frames or sound were lost during a recording, you find out right away.
- **Refreshes the picture, keeps the charm.** Calms noise and brings back some contrast, color and sharpness. You compare before and after, and choose how strong it should be.
- **Tidies up.** Cuts the empty start and end, splits a tape into separate films, and raises quiet sound.
- **Remembers the details.** Title, date, people, notes and a photo of the sleeve. Search finds any of the text.
- **Shares.** Makes a smaller copy for phones and messengers, or adds the film to Apple Photos under the date it was shot.

Your original recording is never changed. Every improvement is a new copy.

## What you need

| | |
| --- | --- |
| **A Mac** | Apple silicon, macOS 14 or later |
| **A VCR** | Any VCR that plays your tapes and has a video output |
| **A USB video grabber** | One that works on a Mac *without its own driver* (USB Video Class, or UVC) |
| **Cables** | Usually yellow for picture, red and white for sound. A VCR with only a SCART socket needs a SCART adapter with an output. |
| **Disk space** | About 3.7 GB per hour at high quality (PAL) |

## Install

1. Download `Tapeglow.zip` from the [latest release](https://github.com/Biodox13/tapeglow/releases/latest) and unzip it.
2. Drag Tapeglow into your *Applications* folder.
3. Open it once. **macOS will show a warning**, see below.
4. Allow access to the camera and microphone. macOS treats the grabber as both.

### macOS says it cannot check the app

This is expected. Apple only checks apps from developers with a paid yearly membership, and Tapeglow is a free hobby
project without one. The complete source code is on this page, and you can also [build the app yourself](#build-it-yourself).

To open it the first time:

1. In the warning, click *Done*, not *Move to Trash*.
2. Open *System Settings → Privacy & Security* and scroll down to the message about Tapeglow.
3. Click *Open Anyway* and confirm.

After that, Tapeglow opens like any other app. macOS may ask again after an update.

## Record your first tape

1. Connect the VCR to the grabber, and the grabber to your Mac.
2. Open Tapeglow. It selects the grabber for you. Check that the sound input is not your Mac's own microphone.
3. Play the tape briefly. You should see the picture and the sound level should move.
4. Rewind, enter a title, start the recording and press *Play* on the VCR.
5. Stop at the end, or let the app stop after a set time or five minutes without picture and sound.

Keep the lid of your MacBook open while recording, or it will go to sleep.

<details>
<summary><b>Tips for a better picture</b></summary>

- **Thin horizontal lines when something moves?** Turn on the option that removes them. The result has 50 frames per second for PAL tapes.
- **Movement jumps back and forth after that?** Swap the fields.
- **Black or flickering edges?** Let the app detect the edges during a bright scene, or set them by hand. Areas marked in red are cut off, and the proportions stay correct.
- **Cheap grabber?** Some report their stereo sound incorrectly as 96 kHz mono. The advanced settings have a correction for this.

</details>

<details>
<summary><b>Where your files are</b></summary>

Recordings are saved in the folder you choose. Titles, notes and photos are kept next to them in a folder called `VHS-Archiv`.
Do not rename the video files in Finder, or the app can no longer match them with their details.

Tapeglow needs no account and never goes online by itself. Your videos stay on your Mac unless you share them or add them to
Apple Photos, which may sync them to iCloud.

</details>

## Build it yourself

You need Xcode 26 or later.

```sh
git clone https://github.com/Biodox13/tapeglow.git
cd tapeglow
scripts/build-app.sh --install
```

Run the tests with `swift test`. Recording and video processing are in `Sources/VHSKern`, the SwiftUI interface is in
`Sources/VHSDigitalisierer`.

## Help and license

Found a problem, or have a grabber that works well? [Open an issue](https://github.com/Biodox13/tapeglow/issues) and
include your macOS version and grabber model.

Tapeglow is released under the [MIT License](LICENSE).
