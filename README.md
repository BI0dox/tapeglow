<p align="center">
  <img src="docs/banner.png" alt="Tapeglow: bring your VHS tapes home to your Mac" width="100%">
</p>

Tapeglow is a free Mac app that records VHS tapes through a USB video grabber and saves them as MP4 files.
It can also gently refresh the picture, sort your recordings into a small archive, and make copies to share with the family.

**[Download the latest version](https://github.com/Biodox13/tapeglow/releases/latest)** · Mac with Apple silicon · macOS 14 or later · English, German, French and Spanish

> [!NOTE]
> Tapeglow is new. Picture and sound processing are tested with synthetic video and audio, but a test with a real
> grabber and VCR is still pending. Make a short trial recording before you digitize a whole tape.

<p align="center">
  <img src="docs/screenshot-enhance.png" alt="A recording in Tapeglow, before and after refreshing the picture" width="820"><br>
  <sub>Refreshing the picture, shown with a drawn sample</sub>
</p>

## What it does

- **Helps you set up.** At the first launch it checks permission, grabber, picture and sound, and tells you what to try when something is missing.
- **Records your tapes.** Finds the grabber, shows picture and sound levels, and can stop by itself when the tape ends.
- **Tells you when something went wrong.** If frames or sound were lost during a recording, you find out right away.
- **Refreshes the picture, keeps the charm.** Calms noise and brings back some contrast, color and sharpness. You compare before and after, and choose how strong it should be.
- **Tidies up.** Cuts the empty start and end, splits a tape into separate films, and raises quiet sound.
- **Cuts.** Leave out the parts you do not need, or save a single scene as its own film.
- **Corrects colors.** Sliders for brightness, color and color casts, if a tape has turned blue or green over the years.
- **Opens videos you already have.** Add MP4, MOV or M4V files to refresh, cut and sort them too.
- **Remembers the details.** Title, date, people, notes and a photo of the sleeve. Search finds any of the text.
- **Reads the date in the picture.** Many camcorders wrote it there. Tapeglow suggests it as the recording date.
- **Finds chapters.** Marks where new scenes start, so you can jump to them, name them and add your own.
- **Keeps a second copy.** If you like, every recording is also saved to another disk and compared with the original. If the disk is not connected, the copy waits for it.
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

Later versions install from within the app: choose *Tapeglow → Check for Updates …*. Every update is checked against a
signature before it is installed. macOS may ask for access to the camera and microphone again afterwards.

### macOS says it cannot check the app

This is expected. Apple only checks apps from developers with a paid yearly membership, and Tapeglow is a free hobby
project without one. The complete source code is on this page, and you can also [build the app yourself](#build-it-yourself).

To open it the first time:

1. In the warning, click *Done*, not *Move to Trash*.
2. Open *System Settings → Privacy & Security* and scroll down to the message about Tapeglow.
3. Click *Open Anyway* and confirm.

After that, Tapeglow opens like any other app.

## Record your first tape

<p align="center">
  <img src="docs/screenshot-record.png" alt="The recording window with picture, sound level and settings" width="820">
</p>

1. Connect the VCR to the grabber, and the grabber to your Mac.
2. Open Tapeglow and follow the setup. It selects the grabber for you. Check that the sound input is not your Mac's own microphone, and
   choose the [TV standard](#pal-ntsc-or-something-else) of your tape.
3. Play the tape briefly. You should see the picture and the sound level should move.
4. Rewind, enter a title, start the recording and press *Play* on the VCR.
5. Stop at the end, or let the app stop after a set time or five minutes without picture and sound.

Keep the lid of your MacBook open while recording, or it will go to sleep.

<details>
<summary><b>Tips for a better picture</b></summary>

- **Thin horizontal lines when something moves?** Turn on *Remove stripes in motion*. The result has 50 frames per second for PAL tapes and about 60 for NTSC.
- **Movement jumps back and forth after that?** Swap the fields.
- **Black or flickering edges?** Click *Detect Borders* during a bright scene, or set them by hand. Areas marked in red are cut off, and the proportions stay correct.
- **Cheap grabber?** Some report their stereo sound incorrectly as 96 kHz mono. The advanced settings have a correction for this.

</details>

<details>
<summary><b>Where your files are</b></summary>

Recordings are saved in the folder you choose. Titles, notes and photos are kept next to them in a folder called `VHS-Archiv`.
Chapters are stored there too, not inside the video file.
Do not rename the video files in Finder, or the app can no longer match them with their details.

Tapeglow needs no account. It only goes online to look for updates, and asks you before it does that by itself.
Your videos stay on your Mac unless you share them or add them to Apple Photos, which may sync them to iCloud.

</details>

## PAL, NTSC or something else?

Tapes were recorded in the TV standard of their country. In the settings, *TV standard* tells Tapeglow which one to expect.
If you are not sure, look at where the tape was recorded, not where it is played.

| Tape from | Choose | Good to know |
| --- | --- | --- |
| Most of Europe, Australia, much of Asia and Africa | **PAL** | This is the default. |
| USA, Canada, Japan | **NTSC** | |
| USA, Canada or Japan, played in a European VCR | **NTSC** | Many PAL VCRs play these tapes as a mix called *PAL-60*. Not every grabber understands it. If the picture has no color or rolls, try an NTSC VCR or another grabber. |
| France, Eastern Europe, parts of Africa and the Middle East | **PAL** | These tapes may be *SECAM*. Size and frame rate are the same as PAL, but color only arrives if both the VCR and the grabber support SECAM. |

The VCR has to be able to play the tape, and the grabber has to recognize the signal. Tapeglow cannot switch the grabber to
another standard, it only asks for the matching picture size and frame rate. NTSC has not been tested with a real tape yet.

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
