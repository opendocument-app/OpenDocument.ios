# Store screenshots

The pictures App Store Connect shows of the app. Nothing here is committed. A
capture run writes the raw pictures to this directory and the framed set to
`fastlane/framed`, and the `screenshots` workflow archives both as artifacts.
A release takes its pictures from a run of it, named as `screenshots_from_run`.

```sh
python3 -m pip install -r scripts/requirements.txt   # storeframe and sampledoc
bundle exec fastlane ios screenshots      # capture, then frame
python3 -m storeframe frame fastlane/frames/frames.json --platform ios \
  --captured fastlane/screenshots --out fastlane/framed   # frame again, without a capture
```

The lane does these steps:

1. `scripts/make-screenshot-documents.py` writes the localized sample
   documents with [sampledoc](https://github.com/opendocument-app/sampledoc).
   They are build output and go into Debug builds only.
2. `fastlane snapshot` builds the `ODR Screenshots` scheme once and launches
   the app once per screen and locale, with `-ODRScreenshot <screen>`. See
   `OpenDocumentReader/App/ScreenshotMode.swift`.
3. [storeframe](https://github.com/andiwand/storeframe) puts each capture on a
   device frame with a headline from `fastlane/frames/frames.json`. Install it
   with `python3 -m pip install -r scripts/requirements.txt`.
4. `scripts/store_screenshots.py` checks the framed set against the sizes the
   store accepts.

## The set

Six screens per device, in store order. The edit is taken twice:

| | |
| --- | --- |
| `01-browser` | the document browser, with one file of each format |
| `02-text` | a text document with search results |
| `03-sheet` | a spreadsheet, with its sheet tabs |
| `04-edit` | a document in edit mode, keyboard up |
| `04-edit-lite` | the same, as Lite shows it: the Pro tools dimmed |
| `05-pdf` | a PDF |
| `06-office` | a Word file |

Two devices: a 6.9" iPhone and a 13" iPad. `Fastfile` lists the simulator
names to look for, newest first. `scripts/store_screenshots.py` lists the
pixel sizes the store accepts.

## Locales

Nine of the eleven store locales have app translations. `hi` and `sv` get the
English pictures, because the app has no Hindi or Swedish UI.
`scripts/store_screenshots.py --languages` prints the locales to capture.

## Both apps

The set is taken once, with the `ODR Screenshots` scheme. That scheme builds
the Pro target, which links no ad sdk, so no consent form can appear.

The two apps differ only in the edit. `-ODRScreenshot edit-lite` turns the Pro
tools off in the Pro build, so Lite's edit is taken from the same build.
`scripts/store_screenshots.py --stage DIR --app lite` puts that picture in
place of `04-edit`, and each listing gets its own set. Both edits share the
headline of `04-edit` in `fastlane/frames/frames.json` (`04-edit-lite` is an
alias of that screen).
