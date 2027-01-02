# Printing, links, thumbnails, metrics, the home, the car, tips

What of these frameworks is there, what is refused and what is guessed. All of it is written from Apple's public documentation.
What a device without the ability answers is answered too; what is missing is a gap with its name in the log.

## Printing (`frameworks/UIKit/printing`)
There is no printer. The one offered is "PDF" and writes `Library/.apksim/printed/JOB.pdf` in the app's container (`JOB 2.pdf` when it is
there already); the log says `printed "JOB" (N pages) to PATH`, and the run has the gap `UIKit printing: there is no printer, ...`.
- `UIPrintInteractionController` with its sheet (paper, orientation, Cancel, Print), delegate, completion and errors; a renderer, a
  formatter, one item or several (pictures, PDF data, file URLs; in their order, but a PDF document is not joined with others: it is a
  file of its own between those of the pictures before and after it, and the log says "file 2 of 3"); `UIPrinterPickerController`; `printToPrinter:`.
- `UIPrintPageRenderer` with headers, footers and formatters by page; the text, attributed, markup and view formatters break pages at
  whole lines. They draw into any PDF context as well, which is how many apps make their PDF files.
- The share sheet has a "Print" row when it can print what is shared.
- Guesses (UNDOCUMENTED): the papers offered, their margins (18 pt), the look of the sheet. `UIPrintInfo.duplex` and the number of copies are
  kept and do nothing. Cutter lengths and roll paper are not offered.

## LinkPresentation (`frameworks/System/LinkPresentation`)
- `LPMetadataProvider` fetches the page by NSURLSession and reads title, Open Graph, `twitter:` and icon tags; then picture and icon, unless
  `shouldFetchSubresources` is off. One provider fetches once. Cancel, time-out and failure are `LPError`s. A file URL gives its name.
- `LPLinkView` draws the card, small without a picture, and opens the URL. A link's video is not played (gap). Its sizes are guesses.
- A page is read up to 2 MB, a picture up to 10 MB, and nothing else than its headers of what is neither. Pictures and icons come from `http`, `https` and
  `data` addresses only. The text is read by the charset of the header, the page or, without one, the bytes; HTML 5's names of characters that HTML 4
  has not stay as they are written. The type of a picture is that of its bytes.
- Not there: `LinkMetadata` of iOS 26.4.

## QuickLookThumbnailing (`frameworks/System/QuickLookThumbnailing`)
Thumbnails of pictures, films, text and PDF files, in the size and scale asked for.
Other files get an icon of ours with their extension, or `generationFailed` when only a thumbnail was asked for. Apps' own thumbnail
extensions are not started (gap).

## MetricKit (`frameworks/System/MetricKit`, `overlays/MetricKit`)
All payload classes are there and no payload ever comes, which `addSubscriber:` says as a gap. Launch tasks keep the documented rules.
The values of `MXError` are guesses. `mxSignpost` writes a signpost.

## HomeKit (`frameworks/System/HomeKit`)
What a device without homes and without an iCloud account answers: it asks for access (`NSHomeKitUsageDescription`), then
`homeManagerDidUpdateHomes:` with an empty list; `addHome` fails with `notSignedIntoiCloud`; the browser finds nothing. Event triggers, their
events and predicates, and the camera classes can be made and looked at; accessory setup ends with that same error. Requests to
add an accessory and network profiles have their classes, and none is ever sent. A setup request takes a Matter payload:
`frameworks/System/Matter` reads and writes the QR codes and the manual codes of the published specification, with the elements of a maker and
several codes in one. Nothing else of Matter is there, as no accessory could answer.

## CarPlay (`frameworks/System/CarPlay`, `overlays/CarPlay`)
The templates of audio apps (tabs, lists, grids, now playing, information, alerts), the scene and its delegate. They keep what they are given; no car ever
connects, so none is drawn. Maximum counts are guesses. Maps, points of interest, voice and contacts are gaps.

## TipKit (`overlays/TipKit`)
- `Tip` with title, message, image, actions, rules and options; events with donations and their time ranges; `configure`, `resetDatastore`, the testing calls;
  display frequency, `MaxDisplayCount`, `IgnoresDisplayFrequency`; `status`, `statusUpdates`, `shouldDisplayUpdates`, `TipGroup`.
- `TipView`, `popoverTip`, `TipViewStyle` and the modifiers, `TipUIView`, `TipUIPopoverViewController` and the collection view classes.
- What happened to tips is in `.tipkit.json` in Application Support, or where the app says; the format is ours. It is not synced (gap).
- With a display frequency, of several new tips that could be shown at once the first gets the place; if it does not come to the screen within a
  second (its view is not seen), another may (UNDOCUMENTED). The time on the screen is kept when the app stops being active.
- **Published apps**: the macros `@Parameter` and `#Rule` write calls of initializers that are not in the documentation. Ours are a guess, so an app
  with rules made by Xcode may miss them, which the log then says by their names. No published app at hand uses TipKit. The look is a guess too.

## How it was checked
`apps/CheckPrinting` reads the pages, sizes and content of the PDF files; `apps/CheckKits` fetches links from a server of the test's, makes
thumbnails and asks the home, car and metrics; `apps/CheckTips` goes through rules, limits, launches, groups and UIKit, and
`apps/CheckTipsKept` through a daily frequency, private tips, a folder of the app's and a reset. Published apps with
these builds: Axolotl printed a note, Mizu asked for Health access and was connected, ScriptWidget, HomeRoll, Hackers and CasaNative show
their first screens with no gap in these frameworks. In a Hackers run there was no network, so no link was fetched by it.

HealthKit, HomeKit, CarPlay and MetricKit are among the libraries of their own (`PARTS` in build.py): an app that uses none of them does not pay for their
class tables and constants, which are written to when a library is loaded. CheckPrinting's own memory at its first frame, eight runs each in
turns: 30.4 MB with all in the kit, 29.7 MB so, and no difference in the time to it (0.42 s). LinkPresentation (the share sheet draws its cards) and
printing stay in the kit, 29 kB of such data; so do older frameworks, of which Core Data (57 kB) and AVFoundation (51 kB) have the most.
