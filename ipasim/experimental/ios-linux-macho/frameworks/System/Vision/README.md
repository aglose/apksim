# Codes and rectangles: Vision, Core Image, VisionKit

One reader of ours (`frameworks/CoreImage/Scan*.c`, `ReedSolomon.c`) works for Vision, for `CIDetector` and against the generator filters. It is
written from the published standards (ISO/IEC 18004 for QR, 24778 for Aztec, 16022 for Data Matrix, 15438 for PDF417, 15417 for Code 128, 15420 for EAN and UPC,
16388 for Code 39, 16390 for interleaved 2 of 5).

## What is there

- **Read:** QR, Aztec, Data Matrix (ECC 200, all 30 sizes), PDF417, Code 128, 39 and 93, EAN-13 (and UPC-A), EAN-8, UPC-E, interleaved 2 of 5 (and ITF-14) and Codabar, in any direction, in several to a picture, with damage that their error correction covers.
- **Vision:** `VNImageRequestHandler` and `VNSequenceRequestHandler` over images, pixel buffers, sample buffers, files and data, with
  orientations and regions of interest; `VNDetectBarcodesRequest`, `VNDetectRectanglesRequest`; the observations and the functions that turn
  their coordinates. In Swift the API of iOS 18 as well: `ImageRequestHandler`, `DetectBarcodesRequest`, `DetectRectanglesRequest`,
  `NormalizedPoint` and `NormalizedRect`.
- **Core Image:** `CIDetector` for QR codes and rectangles, and the generators for QR, Aztec, Code 128 and PDF417 codes (`Barcodes.c`), also from the descriptors that Vision gives; not for Data Matrix.
- **VisionKit:** `DataScannerViewController.isSupported`, `VNDocumentCameraViewController.isSupported` and `ImageAnalyzer.isSupported` are false, as on a
  device without them. An app that goes on regardless gets their documented errors, with a gap.

## What is refused

- Every other request of Vision (text, faces, bodies, classification, saliency, tracking, models) fails with `VNErrorUnsupportedRequest` and
  the gap `Vision: <class>`, and so does `VNDetectHumanBodyPose3DRequest`, whose observations and points in space are only types.
  There is no Core ML, so `VNCoreMLModel` takes no model (`VNErrorInvalidModel`) and nothing gets as far as a `VNCoreMLRequest`. In Swift it is `VisionError.unsupportedRequest`: every request of iOS 18 has its name except `CoreMLRequest`, with
  what it would find, but nothing is ever found.
- `CIDetector` finds no faces and no text, with a gap. Kinds of code that are not read (the small forms of PDF417 and of QR, the bars of the GS1 family, MSI Plessey) each have a gap.
- Not read, without a gap because the picture does not tell: PDF417 without its right side ("compact"), the later rectangular sizes of Data
  Matrix (ISO/IEC 21471), messages in several codes as one. How PDF417's codewords lie in `errorCorrectedPayload` is a guess.
- Not in the headers: depth data. The two types of `simd` that points in space need are in `Vision.h`, as there is no `<simd/simd.h>` here.

## UNDOCUMENTED, so guessed

The numbers of the errors that the documentation only names; which symbologies are looked for when none are given (all that are read); that `perform` stops
at the first request that fails and gives its error; that a rectangle's largest aspect ratio is 1 and that 0 as the greatest number of observations means all;
that a file is turned as its orientation says when the app says nothing; how far a rectangle found by `CIDetector` may be from the aspect ratio
asked for. The confidence of a code is 1.

## How it was checked

`tests/barcodes.py` (natively) lays codes into 715 pictures, one or many in each, turned, slanted, blurred, noisy and in a shadow, and random pictures in which nothing may be found; the codes in
`tests/fixtures/barcodes.txt` were made by other programs. `apps/CheckVision` and `apps/CheckVisionSwift` go through the API in the runner.
