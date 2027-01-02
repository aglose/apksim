# PDFKit

Written from Apple's public documentation and ISO 32000. The files themselves are read and written by Core Graphics' own code
(`frameworks/CoreGraphics/CGPDFInternal.h`), so what is said there about damaged files, passwords and fonts goes for these classes too.

## What is there

- **`PDFDocument`**: from a file or data, or empty; pages put in, taken out and exchanged; the outline, attributes, passwords and what they allow;
  `string`, all the searches (`findString`, `beginFindString` with its delegate and notifications) and selections by place.
  `write` and `dataRepresentation` make a file again: pages of files come with all that they lead to, new ones and those of a subclass that draws
  itself are drawn, and annotations, fields, outline, labels and passwords are what the app has made of them.
- **`PDFPage`**: boxes, rotation, text with the bounds of each letter, thumbnails, drawing, a page from a picture. **`PDFSelection`** by lines, across pages, drawn.
- **`PDFAnnotation`** in the kinds of the format, with the look that the file has or one of our own (`PDFLooks.m`); a value set by key, by property or in the dictionary is
  the same value. **Fields**: text, comb and multiline ones, boxes, radio buttons, choices, buttons, and the action that clears them.
- **`PDFView`**: one page or two, one at a time or all of them, along or across, as a page view controller, from right to left, as a book. Two fingers zoom, taps follow links, turn boxes, open
  fields, choices and notes, a long press or two taps select, knobs move the ends, and the menu copies. History, highlighted selections, the find navigator, views of the app over
  pages, all notifications, printing. **`PDFThumbnailView`** follows it.
- For the reader (and `nodes`, `tap-text`) a page is its lines of text, links and fields.

## Writing

- **Passwords** in ASCII lock a file with RC4 and 128 bits, which every reader knows; with other letters it is AES with 256 bits (revision 6, PDF 2.0), as only that has one form for them.
- **Smaller pictures**: `saveImagesAsJPEGOption` makes a JPEG of what is none, `optimizeImagesForScreenOption` also takes pictures down to two pixels for each point of the longest side of a page
  (UNDOCUMENTED, as is the quality of 0.75). A picture stays as it was where that is no smaller, where it is a mask or has its mask in its own numbers.

## What is missing, each with a gap when it is used

Text read from pictures (`saveTextFromOCROption`), scripts and other actions than those that have a class, and the look of a kind of annotation that neither the file nor we have.

Without a gap: a document that had a password is written without one, unless the options of the writing have it. `isInMarkupMode` only keeps the finger from selecting, as nothing here draws with a pencil. A field of a file that has no place on any page is
not written again. `attributedString` has the page's sizes, but the system's font. Signatures are shown, not checked, and not kept valid by writing.

## UNDOCUMENTED, so guessed

The numbers of the enumerations and what is in the string constants (`CheckPDFKit` prints the numbers, so that a package built by Xcode says what they are);
where words and lines of a page end; where a selection lies in relation to its letters; margins, shadows, colours and the limits of the scale; what one tap, two taps and a long press do; how
line ends, icons and stamps look; the size of thumbnails and that they are drawn at once; that an annotation without a colour is black.

## How it was checked

`swift/fixtures/CheckPDFKit`: some 40 checks of the classes, most of several things at once, on files made in the app and written and read again, and then the view, by touches: buttons, history, zoom, links, selecting,
finding, pages side by side and swiped, thumbnails, two fingers, and a form filled in and cleared.
