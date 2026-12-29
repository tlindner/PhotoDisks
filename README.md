# PhotoDisks

Photographs a stack of floppy disks with an iPhone (Continuity Camera) or any other Mac camera,
crops each photo to the disk, and saves numbered JPEGs.

![An iPhone on a stand facing a floppy disk on a second stand, with white card behind the disk and a lamp above](docs/setup.jpg)

The setup: the iPhone on one phone stand, the disk on another, white card behind the disk and a light above it.

## Install

Download the zip from [Releases](https://github.com/tlindner/PhotoDisks/releases), unzip it and open `PhotoDisks.app`.
Needs macOS 14 or later, on Apple silicon or Intel.

The app is not notarized by Apple, so macOS blocks it the first time. Try to open it once, then go to
System Settings > Privacy & Security and click Open Anyway.

To build it yourself, run `./build.sh` (needs Swift 5.9 or later). `./release.sh` makes the zip.

## Use

| Key | Action |
| --- | --- |
| Space or Return | Take a photo |
| Up/Right, Down/Left | Next / previous number |
| Cmd-O | Choose the destination folder |
| Cmd-Z | Move the last photo to the Trash and go back to its number |

The first photo of a number is `001.jpg`. A second one renames it to `001 front.jpg` and is saved as
`001 back.jpg`; more become `001 extra 1.jpg` and so on. Files are never overwritten.

Text on the disk is read with macOS's built-in OCR and saved in the photo's caption (IPTC
Caption/Abstract and matching fields), so Spotlight can find it. Print reads well; handwriting is hit and miss.

JPEG quality defaults to 80% at full camera resolution. On a 5.25" test disk that was about 600 KB;
small print and handwriting looked the same as at 100% (2.1 MB).

Tests need Xcode: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test`
