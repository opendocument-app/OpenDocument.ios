# Changelog

Developer-facing changes to OpenDocument Reader for iOS, in [Keep a
Changelog](https://keepachangelog.com/en/1.1.0/) format. Changes to odrcore are
listed under the release that shipped them. The store's "What's New" text is
written from these entries by `scripts/store-copy.py`.

Rules:

- Add an entry to [`changelog.d`](changelog.d/README.md) in the pull request
  that makes the change.
- `scripts/changelog.py cut <version>` writes the entries here, in the pull
  request that also writes the store copy.
- A second build of the same version goes under the cut heading, not into
  `changelog.d`.
- Add the date and the compare link once the version tag exists.

## [1.58]

### Added

- Unsaved changes are kept while you edit. If the app is stopped, it offers them again at the next
  start, and your file stays untouched until you save.
- A pen and an eraser for texts, slides and sheets, and an eraser for PDFs.
- A text box for drawings.
- The font, the numbering style and a restart of the numbering, and indents for any paragraph.
- New, move and delete for the sheets of a workbook, at the sheet tabs.
- Password-protected documents, workbooks and presentations can be edited, and are saved with
  the same password.
- An overview of the pages of a PDF, the slides of a presentation and the sheets of a workbook, to
  jump to one. With Pro, move, turn, add and delete them there while editing.

### Changed

- The edit tools fold one group at a time, so a wider screen shows more of them. On a tablet, undo
  and redo stand at the end of the tools, Save and Done are words, and sheet tabs are at the bottom.
- Changing to another sheet keeps the edits, without asking to save them first.
- Print prints all sheets of a workbook.
- The engine is odrcore 7.18.0, up from 7.16.1. Text typed with a Chinese, Japanese or other
  composing keyboard is always saved, pasted text keeps its formatting in text documents and on
  slides, scanned PDFs open much faster, and pictures and drawings on a sheet are no longer cut off.

### Fixed

- A document no longer shows a blank page for a moment as it opens.
- Text typed while a save is running is no longer lost.
- If another app changes the file while you edit it, your changes stay, and Save asks for a new place.
- Saving a password-protected Excel or PowerPoint file no longer removes its password.
- Undo in a PDF is on whenever there is a change to take back.
- A slide's text box can be moved and resized by touch.
- A damaged page of a PDF stays in the document, with what of it can still be read.
- An edit that cannot be saved no longer keeps the other edits from being saved.
- Pictures, tables and comments ask for the cursor before you pick or type something.
- A tap on Text color shows the colors to pick from.

## [1.57]

### Added

- The app in Dutch, Estonian, Finnish, Greek, Hindi, Hungarian, Indonesian, Korean,
  Romanian, Swedish, Traditional Chinese and Ukrainian.
- The App Store page and its screenshots in every app language the store has.
- A button that puts a text box on a slide, ready to type into.
- Settings has a text size for reading and a Signature screen to see, change or delete the kept signature.
- The signature pad can fill the screen: turn the phone sideways or tap its corner button.

### Changed

- Changelog entries go in `changelog.d`, one file per pull request, and
  `scripts/changelog.py cut` writes them into `CHANGELOG.md`.
- The engine is odrcore 7.16.1, up from 7.16.0. Line spacing matches office apps, and
  outlined slide text scales with the slide.
- Saving a file another app sent as a copy says that the copy was saved, and that the
  other app still has the old version.
- The store screenshots are taken by their own workflow, `screenshots.yml`. A
  release uploads a run's pictures only when given `screenshots_from_run`.
- Text documents start at the phone's own text size, and the menu shows the size.
- Signatures are drawn in blue, and the pad says they are ink, not a digital signature.

### Fixed

- Text typed with a Japanese or Chinese keyboard, into an empty line or over a selection
  is saved.
- Edits to rows and columns keep formulas on other sheets right.
- A file from another app no longer opens in edit mode by itself.

## [1.56]

### Added

- Lists, tables, pictures, comments, superscript and subscript while editing.
- Sign a PDF, and rotate, move, add and delete its pages.
- Choose whether your signature is kept, and whether backups include it.
- Edit Markdown files.
- Make the text of a document larger or smaller.
- Page by page also shows text documents one page at a time.

### Changed

- The engine is odrcore 7.16.0, up from 7.14.0.
- Slide shows start without loading the presentation again.
- Large old Office files (`.doc`, `.xls`, `.ppt`) open much faster.

### Fixed

- Documents open at the line you left, however long they are.
- Page borders, page by page and the text size keep your place in the document.
- A print waits for the pictures and fonts of the document.
- Opening another document asks about unsaved edits. An edge swipe cannot leave an edit.
- If iOS reports a failed move, New follows the file it created even after a rename.
- Read aloud disables Previous and Next when reading ends.
- Unlocking Pro keeps the current page and stops pending banner retries.
- A rating request waits for another launch after the free Pro screens or What's new.
- Store previews keep continuous motion. A failed screenshot run no longer blocks listing text.

## [1.55]

### Added

- The App Store's event cards can open the app.
- Documents open where you left them.
- Presentations play as a slide show.
- Page by page shows a PDF one page at a time.
- Add, delete and move slides while editing a presentation.
- A document opened from another app after an update points at What's new.
- RAR, tar and gzip archives open as a list of their files.
- Password-protected documents show Edit dimmed and say why they cannot be edited yet.

### Changed

- The home screen names the apps ODR and ODR Pro, which fit under the icon.
- New has one switch for OpenDocument or Office, and keeps the choice. Each row shows the ending it makes.
- The engine is odrcore 7.14.0, up from 7.12.6.
- The 7 free days of Pro say plainly that they are free and end by themselves, in every language. Smaller fixes to the translations.

### Fixed

- VoiceOver reads a picture's description, and skips a picture that has none.
- Old OpenOffice.org documents show all their content, and more damaged PDFs open.
- The store pictures and preview videos are taken on iOS 26.5 again. On iOS 27 the file browser stayed empty and none were made for 1.54.

## [1.54]

### Added

- The free app starts with 7 days of Pro: every editing tool and no ads. The
  days left show in the menu, the edit tools and Settings. When the trial ends,
  you pick a subscription, Pro or ads to keep using the app for free.
- Documents can be read aloud, from the menu. Reading starts where you are,
  highlights the words as they are spoken and scrolls along. It says what it
  is doing, and stays open at the end until you tap Done.
- Text documents show as separate pages.
- PDF marks have a redo button.
- Settings, behind a gear in the file browser: Show page borders, the privacy
  choices, Restore purchase, What's new, Help, Contact and the version. The
  Privacy button left the file browser's bar.
- After an update with news, What's new shows each change on a page of its own.
- New documents: Create Document in the file browser makes a text document, a
  spreadsheet or a presentation, in OpenDocument or Office format, and opens it
  for editing. In the free app it is a Pro feature once the trial is over.
- The file browser shows the first page of OpenDocument files, as it does for
  Office files and PDFs.

### Changed

- The home screen names the apps OpenDocument Reader and OpenDocument Reader
  Pro.
- Bold, italic and underline stay in view on a phone. Aa holds strikethrough,
  text size and alignment, and Table a spreadsheet's rows and columns. A wide
  screen shows every tool in one row.
- The reader's menu is a system menu: Share and Print, then Read aloud and
  Fullscreen mode, then Show page borders and, while the phone is dark, Keep
  documents light. Help moves to Settings.
- Every color tool opens one palette, with recent colors and the colors on the
  page. The text color button applies the color picked last.
- The app is built with Xcode 27 and the iOS 27 SDK, which App Store Connect
  requires from April 2027.
- Saving keeps your place in the document.
- The app asks for a rating when you close a document, once you have read
  three, at most once a version. It used to ask at launch.
- The file browser shows file name endings, such as .odt and .docx.
- The note about out-of-date formula results says that saving computes them
  again. In the free app it adds that Pro keeps totals live.
- The free app no longer asks about ads or tracking during the trial. It
  asks only once you pick "Support us with ads".
- In the free app, the ad for Pro takes the banner for the first minute of
  every fifth document. Before, it showed only when no other ad loaded.
- The engine is odrcore 7.12.6, up from 7.10.0.

### Fixed

- Russian and other non-Latin text in PDFs no longer goes missing, and PDF
  text no longer overlaps.
- Search results, selections and highlights in PDFs sit on their words.
- Damaged Word (.doc) files open.
- While editing, the page scrolls to the cursor, above the keyboard too.
- A formula that reads a removed sheet shows #REF!.

## [1.53]

### Added

- Text, spreadsheet, presentation and PDF files show their own icons in the
  file browser, and OpenDocument files no longer show as zip archives.
- Legacy Word (.doc) documents show their page size and margins, and their
  paragraph styles, alignment, indents and spacing.
- A spreadsheet's grid goes on past its content, and editing reaches the empty
  cells there.
- While editing a slide, its text boxes show their outline, and an empty one
  says "Tap to add text".

### Fixed

- Picking a keyboard suggestion while editing puts the word in instead of
  deleting the one being typed.
- Printing a PDF no longer adds a blank sheet after each page.
- Deleting a spreadsheet column shrinks the sheet by the column's width.
- Word tables with a fixed layout keep their column widths, and Word text uses
  the document's theme fonts.
- Excel cell borders show their weight and pattern.
- PowerPoint placeholders take their position, size and font from their slide
  layout.

### Changed

- The engine is odrcore 7.10.0, up from 7.8.0.

## [1.52]

### Added

- Text documents show their page headers and footers, and number headings and
  lists as LibreOffice does.
- Shapes and slides show their gradients, patterns, background pictures,
  shadows and Fontwork text.

### Fixed

- Slides no longer show "Click to edit" placeholders from their master.

### Changed

- The engine is odrcore 7.8.0, up from 7.7.0.

## [1.51]

### Added

- Locked Word, Excel, PowerPoint, Pages, Numbers and Keynote files open with
  their password.
- Lite sells a yearly pass for €3: no ads and all Pro features. The heart on
  the start screen, "Support the app" in the menu and the Pro gate offer it.

### Changed

- The engine is odrcore 7.7.0, up from 7.6.1.

## [1.50]

### Added

- The search shows which hit is selected and how many there are.
- Formulas can be typed into a spreadsheet in Pro, and formula cells show new
  results as the sheet changes.

### Changed

- The engine is odrcore 7.6.1, up from 7.5.2. Long documents open faster, and
  a long PDF loads its pages as the reader comes near.
- A cell of an array formula says why it cannot be edited.

### Fixed

- Words in a Word document no longer run together where the formatting changes.
- A font that is not installed falls back to one of the same kind.

## [1.49]

### Added

- Spreadsheets can insert and delete rows and columns in Pro.
- A CSV file can be edited and saved.

### Changed

- The engine is odrcore 7.5.2, up from 7.4.0.

### Fixed

- A PDF prints as the file itself, one page to a sheet. A PDF with a password
  or with unsaved marks prints from the screen as before.
- Printing starts on the paper and orientation of the document, for example A4
  or a landscape slide, where the printer has that paper.

## [1.48] - 2026-10-03

### Added

- Text and cells can be aligned left, centre or right, and text can be
  justified.
- Spreadsheet cells can be formatted: bold, italic, underline,
  strikethrough, text colour, fill colour and text size.

### Changed

- Shortened code comments and corrected editing and screenshot documentation.
- The engine is odrcore 7.4.0, up from 7.3.2.
- A document no longer loads images from the internet.

### Fixed

- Opening a full-screen dialog keeps the document and its unsaved edits open.
- Switching sheets asks before discarding edits and restores editing on the new sheet.
- Reloading a spreadsheet updates its tabs and keeps the selected sheet in range.
- Search handles pasted line breaks and special characters.
- HTML files cannot enable native editing controls through page messages.
- Imported files with duplicate names keep both copies.
- Document passwords are hidden while typed, and error logging is thread safe.
- Spaces and tabs in text and in cells stay as they were typed.
- Spreadsheet cells show their colours, also in dark mode.

## [1.47] - 2026-09-24

1.46 did not go out in the store either, so the store notes of 1.47 are the
same.

### Fixed

- A long document name no longer pushes the buttons off the bar. The buttons
  stay in place, and the name is shortened in the middle.

## [1.46] - 2026-09-24

1.45 did not go out in the store, so the store notes of 1.46 carry its changes
too.

### Changed

- The engine is odrcore 7.3.2, up from 7.2.2.
- Scanned PDFs open faster and use less memory.

### Fixed

- A drag with the pen draws on a PDF page that has no mark yet, instead of
  scrolling the page.
- Selecting text in a PDF no longer jumps to the start or end of the page.
- A text selection in a PDF stays on the line and covers the spaces between
  words.
- A Markdown file has a margin around its text.
- Some scanned PDFs no longer show a blank page.
- Some PDFs that did not open now open, and some show the right letters instead
  of empty boxes.

## [1.45] - 2026-09-21

### Added

- The name of the open document is shown at the top, between the buttons.
- Editing tools under the bar: bold, italic, underline, strikethrough, text
  colour, highlight and text size. A tap uses the tool, a long press picks its
  colour.
- Undo, redo and save sit in the bar while you edit.
- A PDF can be marked up with highlights, lines and drawings.
- Presentations, Excel files and plain text files can be edited and saved.

### Changed

- The engine is odrcore 7.2.2, up from 6.13.0.
- Entering an edit keeps your place in the document.
- The pencil turns editing on and off, and marks up a PDF as well.
- Lite opens every document for editing. The highlighter is in both apps; bold,
  italic, colours, text size, paragraphs and the other PDF marks are part of
  Pro.
- In the Lite app the advert sits above the bar, so the tools stand on the
  document.
- A very wide page, such as an A0 drawing, can be zoomed out to fit.
- A cell in a spreadsheet opens for editing on a single tap.

### Fixed

- An email address or a date in a PDF no longer has a link drawn over it,
  which showed the text twice.
- A mark on a PDF covers the letters it marks, and an underline sits under the
  text rather than through it.
- Selecting a word in a PDF keeps the word readable and gives it both handles.
- Drawing on a PDF puts the ink where your finger went, instead of about twice
  as far from the page's corner.

## [1.44] - 2026-09-05

### Changed

- The engine is odrcore 6.13.0, up from 6.11.0.
- A document is fitted to the screen by the engine, and its text keeps the size
  the document gives it instead of being enlarged.
- In a Word file a table draws its own borders, a floating picture sits where it
  was placed, and a page break starts a new page.
- In an OpenDocument file a chart is drawn from the chart rather than the picture
  saved beside it, a shape as the shape rather than as its box, and the older
  drawings a document carries are drawn at all.
- Lines in a PDF written by Canva come out at the width they were drawn at.
- A password protected document can no longer be edited: saving it wrote the
  content out without its password.
- The Lite app asks for a banner again after one does not fill, instead of
  leaving the slot empty until the next document is opened.

### Fixed

- A very wide or repetitive spreadsheet opens instead of running out of memory.

## [1.43] - 2026-08-29

### Added

- A zip file opens and lists what is inside. Tapping an entry shows it.
- Photos and text files the reader used to refuse now open.
- Rich text files open.
- Markdown files are shown as prose: a heading is a heading, and the hashes and
  stars are gone.

### Changed

- The engine is odrcore 6.11.0, up from 6.10.1.
- A file that will not open says so, and offers to write to us when something
  went wrong on our side.
- The app no longer offers itself for music and films.
- A link out of a document opens in the browser, rather than leading nowhere.
- Slides show their colours: text, highlights and the fill behind a shape.
- Text in a PDF no longer runs over the page in giant type, and can be selected,
  searched and copied where it came out as Chinese, Japanese or Korean.
- A PDF opens faster and zooms without stalling.
- A tall spreadsheet keeps many more rows before it stops; a very wide one keeps
  fewer.
- A single-file OpenDocument shows the document, not its source.

### Fixed

- A file saved by the reader opens in LibreOffice again.
- A presentation exported from Google Slides opens.
- A Photoshop or JPEG 2000 file says it will not open, instead of showing a
  blank page.

## [1.42] - 2026-08-21

### Added

- A password protected Word, Excel or PowerPoint file says so, instead of
  failing to open for no stated reason.

### Changed

- Text copied out of a PDF reads as words, marking it highlights the words, and
  a few more PDFs open at all.
- Documents keep the rows of a repeating table header, which had gone missing.
- A wide picture or scan fits the screen instead of running off its edge.

### Fixed

- A long document opens at the top of its first page on an iPad. It opened a
  page or more in.
- Pictures in a Word or Excel file show, rather than a broken image.
- The store screenshots go up once each. A language could end up with the same
  picture twice and a few of them missing.

## [1.41] - 2026-08-18

### Added

- Documents follow your light or dark appearance. PDFs stay light.

### Changed

- PDFs, text files and archives can be searched, and a PDF's text sits where the
  file puts it.
- PDFs show what was filled into their forms, a scanned page is no longer blank,
  Word documents keep the space between their paragraphs, and a large text file
  opens at once.
- A password protected PDF asks for its password the way the other formats do.
- The search button leaves the tool bar when the page cannot be searched,
  rather than greying out - the same as the edit button.
- The pencil turns into a save button while editing, as on Android. Saving from
  the bar ends the edit and shows what was written; a save that failed stays in
  it. Saving has left the menu; discarding is still there and now leaves edit
  mode.
- The App Store screenshots are taken by the release run, from the build going
  out, instead of being made by hand: six per device on an iPhone and an iPad,
  in every language the app speaks.

### Fixed

- Flat XML documents (`.fodt`, `.fodp`, `.fods`, `.fodg`), `.otm`, `.xlt` and
  `.xlm` can be picked in the document browser instead of being greyed out.
  The app could read them already; it claimed no type that reached them.
- The app is translated again. Every language but English was showing English
  for the privacy screen and the banner, and Danish, Catalan, Turkish and Czech
  showed it for most of the rest.
- Tapping a document sets the cursor, so an edit can be typed. The keyboard
  never came up before.
- A document opens at the top of its first page. On a wide screen it opened far
  enough down to cut off the heading.
- A text file with commas in it is shown as text, not as a table.

### Removed

- The three onboarding pages on first launch. The app opens on the document
  browser instead.

## [1.40] - 2026-08-15

### Changed

- A document wider than the screen opens fitted to it rather than running off
  the edge, which is what it has always done on Android.
- The way out of a document is a back chevron, not the words "Back to
  documents".
- Documents that can be edited offer a pencil next to the search button.
  Editing has left the menu, which is where it used to hide.

### Fixed

- The buttons above an open document no longer sit on the status bar, and the
  empty band below them is gone.

## [1.39]

### Changed

- The engine is odrcore 6.6.0, up from 6.5.0. Everything below is what it
  renders differently.
- Slides show text that was there all along but drawn in no font at all.
- Pictures sit where the document puts them: centred where the file centres
  them, inside their frame, and in the box a letter pins them to rather than
  adrift in the running text.
- Documents built on a template keep the margins that template leaves free, such
  as the room a letterhead needs.
- Spreadsheet cells are set in the font the file names, rather than the sheet's
  own throughout.
- Large documents take less memory to open.

### Fixed

- A document whose styles are built on one another many levels deep opens
  instead of taking the app down with it.

## [1.38] - 2026-08-10

### Added

- The Lite app offers the ad-free version in the banner slot when no ad fills
  it, rotating through three wordings, instead of leaving a gap.
- The Lite app asks for advertising consent before it shows its first ad, in
  the regions where Google's EU user consent policy requires a consent form.
  The form is Google's own (UMP), the same one the Android app uses.
- A "Privacy" entry in the document browser reopens that choice, and leads to
  the system tracking permission.
- CSV files open as spreadsheets. The separator is worked out from the file,
  quoted fields stay whole, and a value that only looks like a number is left as
  text. They used to be handed to the web view as plain text.

### Changed

- The tracking permission is asked after the consent form, and only where the
  answer allows an ad to carry an advertising identifier. Refusing consent
  leaves limited ads, which carry none, rather than no ads at all.
- Documents keep the side margins of a printed page, which is what they were
  written to look like.
- Documents with pictures open faster and hold less memory: the images are
  fetched as the page needs them instead of being built into it.
- Edit is offered only for a document the engine holds open for editing, rather
  than for anything it managed to render.
- Pro no longer contains the Google ad and consent SDKs. It is built as its own
  target now and links neither, taking its executable from 4.4 MB to 0.5 MB.
- The engine is odrcore 6.5.0, up from 6.2.0. Everything below is what it
  renders differently.
- Word documents break onto the pages they were written for, and numbered lists
  keep their markers when you copy text out of one.
- Spreadsheets are drawn in a quieter grid, under a row and column ruler that
  stays put while scrolling.
- XML files open properly laid out instead of as one long line.

### Fixed

- **Editing a document no longer destroys it.** The save is written to a file
  beside the original and moved into place once it is whole; it used to be
  written over the document it was still reading from, which left an unopenable
  file behind.
- The ad in the Lite app is resized when the device is rotated, instead of
  keeping the shape it was requested at.
- The ad slot in the Lite app no longer shows a brown bar. It was a placeholder
  colour left on the view, showing until an ad loaded and around any banner
  narrower than the screen.
- The promotion in the Lite app advances one wording per showing rather than
  two, so all three are seen.

## [1.37]

No user-facing changes. This release only changes how the app is built and
submitted.

## [1.36] - 2026-08-02

### Added

- Legacy Microsoft formats (.doc, .xls, .ppt) are read by our own
  implementation: character formatting, cell fonts and fills, embedded
  pictures, real slide sizes and slide names.
- OOXML documents: PowerPoint slide size and tables, Excel merged cells and
  value types, Word table merges and line breaks.
- ODF documents: subscript and superscript, percentage line height, first-line
  indent.
- Documents with fixed-size content open fit-to-width on phones.

### Changed

- Requires iOS 15 or later.
- The app no longer collects analytics and no longer reports crashes. All
  Firebase components were removed.
- Pages are rendered when you open them instead of all at once. Documents with
  many pages, slides or sheets open faster, and switching between them no
  longer re-reads the file.
- The page tabs were rewritten: they follow light and dark appearance, each tab
  takes only the width of its own title so one long sheet name no longer pushes
  the others off screen, and they are reachable with VoiceOver.
- File type detection is more reliable, so documents with a wrong or missing
  extension open more often.

### Fixed

- Failures are reported instead of ending the app. Documents where no page
  could be shown, failed imports and a few other states previously crashed.
- Saving an edited document no longer stalls for 30 seconds when the save
  fails; the error is reported right away.
- Word documents: line breaks inside paragraphs are kept.
- PowerPoint documents: read-only files are reported as read-only, and text
  split across several runs is no longer broken apart.

## [1.35] - 2025-06-12

### Added

- Support for the newer ODF encryption scheme, so encrypted documents that
  previously failed to open now open.
- Documents follow the system light and dark appearance.

### Changed

- Colors in OOXML documents are closer to the original.
- General improvements to page styling.

### Fixed

- An incorrect password is now reported as such instead of a generic failure.
- Page handling and decryption fixes when opening protected documents.

[1.52]: https://github.com/opendocument-app/OpenDocument.ios/compare/v1.51...v1.52
[1.51]: https://github.com/opendocument-app/OpenDocument.ios/compare/v1.50...v1.51
[1.50]: https://github.com/opendocument-app/OpenDocument.ios/compare/v1.49...v1.50
[1.49]: https://github.com/opendocument-app/OpenDocument.ios/compare/v1.48...v1.49
[1.48]: https://github.com/opendocument-app/OpenDocument.ios/compare/v1.47...v1.48
[1.47]: https://github.com/opendocument-app/OpenDocument.ios/compare/v1.46...v1.47
[1.46]: https://github.com/opendocument-app/OpenDocument.ios/compare/v1.45...v1.46
[1.45]: https://github.com/opendocument-app/OpenDocument.ios/compare/v1.44...v1.45
[1.44]: https://github.com/opendocument-app/OpenDocument.ios/compare/v1.43...v1.44
[1.43]: https://github.com/opendocument-app/OpenDocument.ios/compare/v1.42...v1.43
[1.42]: https://github.com/opendocument-app/OpenDocument.ios/compare/v1.41...v1.42
[1.41]: https://github.com/opendocument-app/OpenDocument.ios/compare/v1.40...v1.41
[1.40]: https://github.com/opendocument-app/OpenDocument.ios/compare/v1.39...v1.40
[1.39]: https://github.com/opendocument-app/OpenDocument.ios/compare/v1.38...v1.39
[1.38]: https://github.com/opendocument-app/OpenDocument.ios/compare/v1.37...v1.38
[1.37]: https://github.com/opendocument-app/OpenDocument.ios/compare/v1.36...v1.37
[1.36]: https://github.com/opendocument-app/OpenDocument.ios/compare/v1.35...v1.36
[1.35]: https://github.com/opendocument-app/OpenDocument.ios/compare/v1.34...v1.35
