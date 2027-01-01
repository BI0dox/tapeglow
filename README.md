<p align="center">
  <img src="docs/banner.png" alt="Tapeglow: bring your VHS tapes home to your Mac" width="100%">
</p>

Tapeglow is a free, open source Mac app that records VHS tapes through a USB video grabber and saves them as MP4 files.
Then it helps you turn them into something you want to watch: refresh the picture, cut out what you do not need, note who is
in the film, share it with the family, and put it back on the shelf.

[The library](#the-vhs-library) · [What it does](#what-it-does) · [What you need](#what-you-need) · [Install](#install) · [First tape](#record-your-first-tape) · [After recording](#after-recording) · [Questions](#questions)

**[Download the latest version](https://github.com/BI0dox/tapeglow/releases/latest)** · Mac with Apple silicon · macOS 14 or later · English, German, French and Spanish

> [!NOTE]
> Tapeglow is new. Picture and sound processing are tested with synthetic video and audio, but a test with a real
> grabber and VCR is still pending. Make a short trial recording before you digitize a whole tape.

## The VHS library

Most converters stop at the file. But part of the fun was always the shelf: running a finger along the spines, pulling out
a tape, hearing the recorder swallow it. Tapeglow gives you that back.

<p align="center">
  <img src="docs/screenshot-library.png" alt="A shelf full of tapes next to a video recorder and a small tube television" width="820"><br>
  <sub>Shown with sample tapes. Your shelf starts empty and fills with your own recordings.</sub>
</p>

- **Every recording becomes a tape on the shelf.** Drag one off with the mouse. It swings, it has weight, and if you let go, it drops.
- **Push it into the recorder,** and your film starts on the small tube television.
- **Lean in.** The room slowly zooms to a full screen that is curved like an old 4:3 tube. You decide how much, or switch the zoom off.
- **Design the covers** with your own pictures, lettering and a pen, down to the scribble on the spine.
- **Room for the whole collection.** Add shelves, put a name on each one and turn them like a carousel.

<p align="center">
  <img src="docs/screenshot-cover.png" alt="Designing the cover of a tape" width="820">
</p>

The library shows the same recordings as the rest of the app and only ever reads them. If you just want to record and cut,
you never have to open it.

## What it does

<p align="center">
  <img src="docs/screenshot-enhance.png" alt="A recording in Tapeglow, before and after refreshing the picture" width="820"><br>
  <sub>Refreshing the picture, shown with a drawn sample</sub>
</p>

**Record**

- **Guided setup.** At the first launch Tapeglow checks permission, grabber, picture and sound one by one, and tells you what to try when something is missing.
- **Stops by itself** after a set time, or after five minutes without picture and sound.
- **Honest about problems.** If frames or sound were lost, you find out right away, not years later.
- **Backup copy.** If you like, every new recording is also saved to another disk and compared with the original. If the disk is not connected, the copy waits for it.

**Improve**

- **Refresh picture.** Calms noise and brings back some contrast, color and sharpness, without taking away the VHS charm. You see before and after side by side.
- **Correct by hand.** Sliders for brightness, color and color casts, for tapes that have turned blue or green over the years.
- **Cut.** Remove the start or the end, take out parts in the middle, or save a single scene as its own film.
- **Larger copy for big TVs.** Makes a copy in HD size and sharpens it a little. No AI is involved, so nothing in the picture is made up.
- **Tidy up.** Remove empty parts, split a tape into separate films and boost quiet sound.

**Keep and share**

- **Your archive.** Title, date, people, notes and a photo of the sleeve. Search finds any of the text.
- **Preview in the list.** Rest the pointer on a recording, and short scenes from the whole film play without sound.
- **Find what was said.** Tapeglow writes down the spoken words of a recording. Type a name or a word, and jump to the moment where it is said. Needs macOS 26 or later.
- **Date from the picture.** Many camcorders wrote the date into the film. Tapeglow reads it and suggests it to you.
- **Chapters.** Tapeglow marks where new scenes start, so you can jump to them, name them and add your own.
- **Videos you already have.** Add MP4, MOV or M4V files and use everything above with them, too. They get a place on the shelf as well.
- **Memory film.** Tapeglow picks the liveliest moments of a whole tape and joins them to a short film with soft transitions. You watch the suggestion first and remove or exchange what you do not like.
- **Watch on TV.** Send your films to a television with AirPlay, one or several in a row.
- **Several at once.** Select a few recordings and enhance, share or describe them together.
- **Share.** Make a smaller copy for phones and messengers, or add the film to Apple Photos under the date it was shot.

Your original recording is never changed. Every improvement is a new copy.

## What you need

| | |
| --- | --- |
| **A Mac** | Apple silicon, macOS 14 or later |
| **A VCR** | Any VCR that plays your tapes and has a video output |
| **A USB video grabber** | One that works on a Mac *without its own driver* (USB Video Class, or UVC) |
| **Cables** | Usually yellow for picture, red and white for sound. A VCR with only a SCART socket needs a SCART adapter with an output. |
| **Disk space** | About 3.7 GB per hour of tape at the default quality |

<details>
<summary><b>How to choose a grabber</b></summary>

- Look for **UVC**, *driver-free* or *works with macOS without a driver* in the description. Grabbers that need their own Mac driver do not show up in Tapeglow.
- It needs inputs for the yellow, red and white plugs (composite video and stereo sound).
- Many grabbers have a wide USB-A plug. A Mac with only USB-C ports then needs an adapter.
- If your VCR only has SCART, use an adapter with a small IN/OUT switch and set it to **OUT**.

</details>

<details>
<summary><b>Quality and disk space</b></summary>

Approximate size of one hour of tape in H.264, which plays everywhere:

| Quality | Per hour |
| --- | --- |
| Normal | 1.9 GB |
| High (default) | 3.7 GB |
| Maximum | 6.8 GB |

HEVC makes the files about a third smaller, but older devices may not play them. Copies you create later need extra space.

</details>

## Install

1. Download `Tapeglow.zip` from the [latest release](https://github.com/BI0dox/tapeglow/releases/latest) and unzip it.
2. Drag Tapeglow into your *Applications* folder.
3. Open it once. **macOS will show a warning**, see below.
4. Allow access to the camera and microphone. macOS treats the grabber as both.

Later versions install [from within the app](#questions).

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
2. Open Tapeglow and follow the setup. It finds the grabber and checks picture and sound while the tape plays.
   You can open it again at any time under *Help → Set Up Tapeglow*.
3. Choose the [TV standard](#pal-ntsc-or-something-else) of your tape.
4. Rewind the tape, enter a title, click *Record* and press *Play* on the VCR.
5. Stop at the end, or let the app stop after a set time or five minutes without picture and sound.

A tape records in real time, so a two-hour film takes two hours. Keep the lid of your MacBook open, or it will go to sleep.

<details>
<summary><b>Tips for a better picture</b></summary>

- **Thin horizontal lines when something moves?** Turn on *Remove stripes in motion*. The result has 50 frames per second for PAL tapes and about 60 for NTSC.
- **Movement jumps back and forth after that?** Turn on *Swap fields if motion stutters*.
- **Black or flickering edges?** Click *Detect Borders* during a bright scene, or set them by hand. Areas marked in red are cut off, and the proportions stay correct.
- **Cheap grabber?** Some report their stereo sound incorrectly as 96 kHz mono. The advanced settings have a correction for this.

</details>

## After recording

Choose a recording on the left. The pages at the top follow the order in which you will probably use them:

| Page | What you do there |
| --- | --- |
| **Info** | Enter title, date, people and notes, and add a photo of the sleeve. If the camcorder wrote a date into the picture, Tapeglow suggests it. |
| **Chapters** | Jump from scene to scene, name the scenes, add or remove chapters. |
| **Cut** | Mark what to leave out. The parts in red will be missing from the new film. |
| **Enhance** | Refresh the picture, correct colors, remove empty parts, boost quiet sound, and make a larger copy for big TVs. |
| **Share** | Make a memory film, create a phone version, add the film to Apple Photos, or share the original file. |

<p align="center">
  <img src="docs/screenshot-info.png" alt="The Info page, suggesting two dates that were found in the picture" width="820"><br>
  <sub>Tapeglow found two dates in the picture and suggests them</sub>
</p>

To work on a video you already have, click *Add Videos …* below the list or drag the file onto it. Tapeglow makes a
copy and leaves your file where it is. On the same disk, that copy usually needs no extra space.

To get rid of a recording, choose *Remove …* from its right-click menu in the list. Tapeglow asks first, and then moves the video
and its details to the Trash, on request together with its backup copy.

### Several recordings at once

Hold the Command key and click recordings in the list, or select all with Command-A. Then create enhanced copies or phone versions of all of
them, add them to Photos, enter a year and people, or find their spoken words. Each recording keeps its own cuts and color corrections.

### Find what was said

Open *Chapters → Spoken Words*, choose the language that is spoken on the tape and click *Find Spoken Words*. From then on, the search
field above the list also finds spoken words, and a click plays that moment. The recording never leaves your Mac. Expect mistakes with old or
noisy sound: how well it works with real tapes has not been tested yet.

### Watch on your television

Click *Watch on TV* at the top of a recording, or the AirPlay button in the library, and choose your television. It needs AirPlay or an Apple TV, and
has to be in the same network as your Mac. A test with a real television is still pending.

### A short film for the family

<p align="center">
  <img src="docs/screenshot-memory.png" alt="A suggested memory film with its scenes, ready to be changed" width="820"><br>
  <sub>A suggested memory film, shown with a drawn sample</sub>
</p>

Hardly anyone watches three hours of tape at once. On the *Share* page, choose 30 seconds, one minute or two minutes and
click *Suggest Scenes*. Tapeglow looks for faces, voices, laughter and movement across the whole recording. Everything happens
on your Mac. The recording has to be at least one minute long. How well the choice fits real tapes has not been tested yet.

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

## Questions

<details>
<summary><b>Should I make the larger copy for big TVs?</b></summary>

It helps if your TV makes the film look blurry when it enlarges it. A normal 4:3 tape becomes 1440 × 1080 pixels. The copy
does not show more detail than the tape has, takes longer to create and needs about twice the space. The option is off by
default, and your original stays as it is.

</details>

<details>
<summary><b>Where are my files?</b></summary>

In *Movies/Tapeglow*, unless you choose another folder under *Save to*. Titles, notes, photos, chapters, cuts, shelves and covers are kept next to the videos in a folder
called `VHS-Archiv`. Do not rename the video files in Finder, or the app can no longer match them with their details.

</details>

<details>
<summary><b>Does Tapeglow send anything to the internet?</b></summary>

No videos and nothing about you. There is no account. Tapeglow only goes online to ask GitHub for a new version, and asks you
before it does that by itself. The date in the picture is read, the scenes for a memory film are chosen and spoken words are recognized on your Mac. For spoken words, macOS downloads
the language from Apple the first time. If you add a film to Apple Photos, Photos may sync
it to iCloud.

</details>

<details>
<summary><b>How do I get updates?</b></summary>

Choose *Tapeglow → Check for Updates …*, or let the app check by itself at every start and every three hours. Every update is checked against a signature before it
is installed. macOS may ask for access to the camera and microphone again afterwards.

</details>

<details>
<summary><b>How do I change the language?</b></summary>

Tapeglow uses the language of macOS. You can choose another one under *Tapeglow → Settings → Language*. It appears the next time you
open the app.

</details>

<details>
<summary><b>Can I record other tapes, such as Video8 or Hi8?</b></summary>

Tapeglow records whatever picture the grabber delivers. A camcorder with a video output that plays these tapes should work in
place of the VCR, but this has not been tested.

</details>

<details>
<summary><b>Does it run on a Mac with an Intel chip?</b></summary>

No, Tapeglow needs a Mac with Apple silicon (M1 or later).

</details>

## Build it yourself

You need Xcode 26 or later.

```sh
git clone https://github.com/BI0dox/tapeglow.git
cd tapeglow
scripts/build-app.sh --install
```

Run the tests with `swift test`. Recording and video processing are in `Sources/VHSKern`, the SwiftUI interface is in
`Sources/VHSDigitalisierer`, the library in `App/Library`.

## Help and license

Found a problem, or have a grabber that works well? [Open an issue](https://github.com/BI0dox/tapeglow/issues) and
include your macOS version and grabber model.

Tapeglow is released under the [MIT License](LICENSE). It uses [Sparkle](https://sparkle-project.org) for updates, and
[three.js](https://threejs.org) and [cannon-es](https://github.com/pmndrs/cannon-es) for the library.
