# OpenDocument.ios ![](https://github.com/opendocument-app/OpenDocument.ios/actions/workflows/build_test.yml/badge.svg) ![](https://github.com/opendocument-app/OpenDocument.ios/actions/workflows/format.yml/badge.svg)

The iOS app of [OpenDocument.core](https://github.com/opendocument-app/OpenDocument.core).
It opens and edits office documents and PDFs.

## Setup

Open `OpenDocumentReader.xcodeproj` in Xcode. Swift Package Manager resolves
everything, including odrcore as the prebuilt `OdrCoreObjC.xcframework`. There
is no conan step and no C++ toolchain.

To use an unreleased odrcore, point the package reference at a local checkout
and build the xcframework there:

```sh
cd ../OpenDocument.core
apple/build_xcframework.py slice && apple/build_xcframework.py assemble
```

Then set `ODR_XCFRAMEWORK=OdrCoreObjC.xcframework` in the environment of every
`xcodebuild` call.

## The two apps

| target | scheme | bundle id | ad sdk |
| --- | --- | --- | --- |
| `OpenDocumentReader` | `ODR Full` | `at.tomtasche.reader` | no |
| `OpenDocumentReader Lite` | `ODR Lite` | `at.tomtasche.reader.lite1` | yes |

They are two targets, not two configurations, because a linked package cannot
be removed by a build setting. Each folder is a synchronized group, so a new
file joins the build on its own:

| folder | in |
| --- | --- |
| `OpenDocumentReader/` | both |
| `Ads/` | Lite |
| `NoAds/` | Full |
| `OpenDocumentReaderTests/` | the test bundle |
| `configs/full`, `configs/lite` | `Info.plist` and privacy manifest of each app |

The app's sources are sorted by topic:

| folder in `OpenDocumentReader/` | what it holds |
| --- | --- |
| `App/` | start, settings, what's new, features of each app |
| `Browser/` | the file browser and new documents |
| `OpenDocuments/` | the open documents and their list |
| `Reader/` | the reader, its bars, the overview and the reading place |
| `Editing/` | the edit tools, their bar and the signature |
| `Page/` | the web view and what the app and the page say to each other |
| `Core/` | the document, odrcore and its page server |
| `Autosave/` | checkpoints of unsaved changes |
| `Store/` | the pass, the trial and the offers of Pro |
| `Views/` | small views and colours used all over |
| `Logging/` | the local logs |

Rules:

- Only `Ads/` names a type from an ad sdk. `AdSlot` and `AdPrivacy` have a
  no-op twin in `NoAds/`. Build both schemes after you change one of them.
- Code asks `Features.withAds` or `Features.advancedEditing`, never the bundle
  id. The constants behind them live in `Ads/Linked.swift` and
  `NoAds/Linked.swift`.
- Lite edits with the scope `paragraph`. odrcore refuses a larger change with
  `outOfScope`, and the app offers Pro. In a sheet, that change is a typed
  formula. The scope does not reach the row and column tools, so the app locks
  them itself.
- The gate is on the tool, not on the mode. Both apps open every editable
  document, and a locked `EditToolBar` dims the Pro tools. The highlighter
  works in both apps. Do not gate the whole edit mode.
- `scripts/make-test-fixtures.py` writes the test documents. It stays outside
  the test folder, because everything in there goes into the test bundle.

## How a document reaches the screen

`CoreWrapper` gives the file to odrcore and gets an `HtmlService`. odrcore's
HTTP server binds to `127.0.0.1` on a free port, and the web view loads
`http://127.0.0.1:<port>/file/<prefix>/<page>.html`. odrcore renders a page
only when the web view asks for it. The `<prefix>` changes on every
translation, because the web view caches by URL.

`Document` does this off the main thread and swaps the new `CoreWrapper` in once
it is there. What odrcore said about the file is its `Translation`.

If the socket cannot open, the translate fails. There is no file fallback.
`file:` URLs are used only for formats odrcore does not handle.

This needs no entitlement and no permission prompt. It needs
`NSAllowsLocalNetworking` in both `Info.plist`s, because App Transport
Security blocks plain HTTP.

## Editing

- The pencil calls `odr.editing.enable()`. The page stays in place. The same
  pencil marks up a PDF.
- On a phone the bar holds undo, redo and save. In a wide window undo and redo
  stand at the end of the strip, and Save and Done are words.
- The strip (`EditToolBar`) folds one group at a time where the window is
  narrow. It asks the page (`supports`, `formats`) and leaves out what the page
  refuses, so plain text files show no strip.
- A workbook with up to 200,000 cells renders as one page with all its sheets
  (`sheetsShareOnePage`), which the sheet tools (`SheetTools`) need. A larger
  one gets a page per sheet and no sheet tools.
- A tap uses a tool. A long press opens its colours. Do not add chevrons.
- The magnifier is hidden during an edit.
- A PDF tool is armed by the page (`odr.annotation.press`). Leaving markup
  or replacing a signature clears the current tool.
- A save takes the edits with `odr.editing.takeOperations()`, or reads
  `odr.annotation.getAnnotations()`. odrcore writes the file next to the open
  one and then moves it into place. The page stays. Only a PDF, or a sheet with
  formulas to compute, is rendered again.
- The app talks to the page through `DocumentPage`, and all its JavaScript is
  there. What the page says by itself arrives as a `PageMessage`.
- Back asks about unsaved edits. An incoming file joins the open documents and
  asks nothing. Each document has a page server of its own.

## Overview

`OverviewViewController` shows the pages, slides or sheets. It covers a phone's
reader and stands beside the page in a wide window. The app makes the pictures
(`PagePictures`): odrcore renders one page at a time into a hidden web view that
loads nothing from outside, and the app keeps the ones near the visible part.
`OpenedFile` keeps the file as it was opened and what was saved since. The page
names its elements after that state, so rebuild from it, not from the saved file.

## Autosave

While a document is edited, `Autosave` keeps a checkpoint in the app's private
storage (`Checkpoints`): the page's changes applied to a fresh decode of
`OpenedFile`, off the main thread. It never writes the document's own file. A
file with a password is only ever kept encrypted. What a stopped app left is
offered in the browser and in the reader; `Document.restored` is then what the
document reads from, while Save still goes to its own file.

Another app may change the file under an edit, or before a restore. Then
`Document.needsNewPlace` is set, Save asks for a place, and the document goes on
there. A save takes the edits out of the page in one call, so a change that
comes while it is written stays unsaved. Until the file has them, they are only
in `CoreWrapper`, and a save that fails leaves them there for the next one.

## Several open documents

`DocumentsViewController` holds the open documents over the browser, each with a
reader (`DocumentViewController`) of its own. The one touched last is in front:
it has the bar, the keys and the banner. Side by side, both readers fill the
window and each keeps its page in its half. Readers that are not shown may go to
free memory; `OpenDocument` brings them back, with their edits from a checkpoint.
`OpenDocuments` keeps the list, which survives a restart in
`open-documents.json`.

## Search

The search bar calls `odr.search`, and the page sends the count back as
`searchChange`. Do not use the find of the web view. odrcore lays out only the
part near the viewport, and that find does not reach the rest.

The count sits in a pill below the bar, because the search field does not show
a right view.

## Lazy loading

odrcore lays out and loads only the part near the viewport. It keeps an
editable text file or sheet whole, so `CoreWrapper` asks for an editable page
only where the app can save the file. A part that has not loaded prints as
empty space, so the app loads every part before a print from the web view.

## Formatting

`scripts/format.sh` runs `swift-format` from the active Xcode toolchain, with
`.swift-format` as its configuration. Run it before you commit. CI runs
`scripts/format.sh --check`.

## Continuous integration

| workflow | what it does |
| --- | --- |
| `format` | `scripts/format.sh --check` on every push and pull request |
| `build_test` | unit tests on the simulator, plus a device build of both apps |
| `release` | upload to App Store Connect, started by hand |
| `screenshots` | the store screenshots, started by hand |
| `app previews` | the store preview videos, started by hand |

## Releasing

```sh
gh workflow run release.yml -f version=1.38
gh workflow run release.yml -f version=1.38 -f screenshots_from_run=<id>   # with new pictures
gh workflow run release.yml -f version=1.38 -f previews_from_run=<id>      # with new videos
```

The run uploads both apps and never submits for review. It makes no pictures
or videos: without `screenshots_from_run` and `previews_from_run` the store keeps
the ones it has. Its jobs:

| job | what it does |
| --- | --- |
| `build` | builds and signs both `.ipa`s |
| `event` | draws the In-App Event pictures, for a version that has an event |
| `upload` | one job per app, uploads its `.ipa` |
| `listing` | one job per app, writes the store text, and the screenshots of `screenshots_from_run` |
| `preview-upload` | one job per app, replaces the English preview videos of the version with those of `previews_from_run` |
| `record` | tags the build and drafts the GitHub release |

Before the run, do these steps in the pull request that cuts the version:

1. Run `scripts/changelog.py cut <version>`, which writes the `changelog.d`
   entries into `CHANGELOG.md`.
2. Run `scripts/store-copy.py <version>` and read the diff. See
   `fastlane/metadata/README.md`.

The run refuses a version without a changelog section or without release notes
in every locale. `scripts/resolve-version.py` and
`scripts/changelog_section.py` show what a dispatch would do.

Inputs:

| input | what it does |
| --- | --- |
| `version` | the marketing version, without `v` |
| `dry_run` | builds and signs, uploads nothing, needs no version |
| `screenshots_from_run` | id of a `screenshots` run: its `framed` pictures go up with the listing, and the event pictures are drawn from its captures |
| `previews_from_run` | id of an `app previews` run: its videos go on the version |
| `listing_only` | builds and uploads no app, only the listing and what the two inputs above name, for a version already uploaded |

Common cases:

- One upload fails: press "Re-run failed jobs". The `.ipa` and its build number
  are kept.
- New preview videos: run `app_previews.yml` after a change to what the walk
  shows, then release with its run id. The videos are kept for 90 days.
- New pictures or videos for a version already uploaded: `listing_only` with
  `screenshots_from_run` or `previews_from_run`.
- A `listing` job says a set has too few screenshots: App Store Connect dropped
  some, and sending them again failed too. Re-run the job later.

### Screenshots

```sh
gh workflow run screenshots.yml
gh workflow run screenshots.yml -f languages=de-DE,fr-FR   # a look at two, not a set
```

Run it after a change to what the screens show or to the languages the store
is listed in, then release with its run id. A release without one keeps the
pictures the store has. The run photographs each device in four groups of
locales, one runner each, because one locale takes about eight and a half
minutes; more runners than the organisation's five macOS ones at once queue.
`set` joins the groups, checks every locale is whole and keeps `framed` and
the raw `screenshots` for 90 days, the most GitHub allows. After that, take
the pictures again. A run narrowed by `languages` is not checked as a set.

### Version and build number

Nothing in the tree changes for a release:

| | comes from | checked in |
| --- | --- | --- |
| `MARKETING_VERSION` | the `version` input | `0.0.0` |
| `CURRENT_PROJECT_VERSION` | one above the highest build of either app in App Store Connect | `1` |

Both apps get the same build number, so one `(version, build)` pair names one
commit.

### Tags

| tag | who writes it | what it means |
| --- | --- | --- |
| `build/v<version>/<build>` | the workflow, after both uploads | this commit went up as that build |
| `v<version>` | you, when you publish the draft release | this is what shipped |

No tag is pushed before a build, and no tag starts a build. Publish the draft
after App Store Connect shows the build as live:

```sh
gh release edit v1.38 --draft=false
```

### Secrets

| secret | what it is |
| --- | --- |
| `ASC_KEY_ID` | App Store Connect API key id |
| `ASC_ISSUER_ID` | issuer id of that key |
| `ASC_KEY_CONTENT` | the `.p8` private key, base64 encoded |
| `SIGNING_CERTIFICATE_P12` | Apple Distribution certificate and key, base64 encoded `.p12` |
| `SIGNING_CERTIFICATE_PASSWORD` | password of that `.p12` |

Signing is manual. The run downloads the App Store provisioning profile of
each bundle id, so both apps need one. A key below Admin cannot create a
profile, and the run stops in its first seconds if one is missing. Profiles
expire after a year.

### Local lanes

```sh
ODR_VERSION=1.36 bundle exec fastlane deployPro
ODR_VERSION=1.36 bundle exec fastlane deployLite
ODR_DRY_RUN=true bundle exec fastlane deployPro   # build and sign only
bundle exec fastlane uploadListingPro              # text, plus screenshots if present
bundle exec fastlane screenshots                   # see fastlane/screenshots/README.md
```

`deployPro` is `buildPro` and then `uploadPro`. `fastlane/README.md` lists all
lanes.

## License

[Mozilla Public License 2.0](LICENSE).
