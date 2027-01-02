# PencilKit

## What is there

- `PKDrawing` with strokes, points and masks, joined, moved and scaled; `image(from:scale:)`; `PKInk` in the seven kinds; the tools.
- `PKCanvasView`: a finger draws (or scrolls, by `drawingPolicy`), two fingers scroll and zoom, the bitmap and the vector eraser, undo and redo through the responder
  chain's undo manager, the delegate's messages. Ink is kept in tiles of the screen's surroundings.
- The lasso: a loop chooses the strokes that lie in it by half or more; a finger in their frame moves them, two scale and turn them, a tap there offers to cut, copy,
  delete and duplicate them, a tap elsewhere to paste. The same by the responder's actions, and all of it can be undone.
- The ruler: one finger moves it, two turn it; ink near its edge lies on the edge and none comes under it.
- `PKToolPicker` with its observers and, with `stateAutosaveName`, its state in the defaults: a palette with the tools, colours, undo and redo, which follows the first responder.
  A tap on the tool that is chosen already opens a panel with its width and opacity, or the widths and the controller of a custom item. `accessoryItem` stands beside undo.
- `PKResponderState` (`pencilKitResponderState`): a picker and its visibility for a responder and all that come after it, without naming each to the picker.
- **`dataRepresentation()` is a form of our own**, a property list after the line `apksim drawing 1`, because Apple's is not documented. It reads back what it wrote. A
  drawing that a device saved is refused with an error and the gap `PencilKit: a drawing in Apple's form is not read`; a device cannot read ours either.

## What is missing

Only Apple's form of a drawing. Without a gap: the ruler does not guide an eraser. Not written: what iOS 26 and later added (`PKStrokeRecognizer`,
identities of strokes, erasing along a path), and `PKStrokeRenderState` and `PKConvertedBezierPoint`, which have a name in the documentation and no description. There is no pencil: pressure and tilt are constant, hover and double tap never come.

## UNDOCUMENTED, so guessed

How the lasso chooses, moves and turns (by two fingers with their middle in the frame, at most 20 times larger or smaller at once); how near ink must come to the ruler, and where the ruler is at first; the key of a saved state of the tool picker.

The identifiers of inks and items; the widths, their limits and how each ink looks; that the curve begins and ends at the first and last
control point; that an empty drawing's bounds are `CGRectNull`; that `canvasViewDrawingDidChange` comes when the app sets a drawing too; that the eraser's
width is on the screen, whatever the zoom; how colours change in dark mode; the palette's look; the numbers
of `PKToolPickerVisibility`; how the panel opens, and that a custom item's width goes from 1 to 50 or twice its own.

## How it was checked

`apps/CheckPencilKit` draws, erases, undoes and scrolls by touches, zooms by the canvas's `zoomScale` (not by a pinch), and looks at the
pixels; it writes and reads drawings, damaged ones too. `apps/CheckRestMore` has the lasso, the ruler and the saved state, `apps/CheckLeftovers` the panel, the accessory and the responder's state.
