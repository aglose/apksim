# Shared frames: an instance's raw pixels in another process

A process on the same computer can show a running instance's screen from memory the two share: no encoding, no decoding,
and no native code in the host. It is the frame path for a window of a desktop tool or an IDE, on Linux and on a Mac.
For viewers elsewhere there is `stream` (JPEG or video, [Serve](serve.md)); for a Mac host that composites with
CoreAnimation there are [shared surfaces](shared-surfaces.md), which its window can show without the copy into a picture
of its own.

Measured on Linux x86-64 (4 cloud cores, no GPU, the test app's list scrolling at 822x1782, three interleaved rounds), with
the frame read into a `BufferedImage`'s array each time:

| Path | frames shown | present → pixels p50 | p99 | app CPU | viewer CPU |
| --- | --- | --- | --- | --- | --- |
| nobody watching | - | - | - | 57% | 0% |
| shared frames | 120 fps | 1.4 ms | 1.8-3.5 ms | 65% | 11% |
| JPEG, decoded with ImageIO | 30-32 fps | 50 ms | 63-173 ms | 157% | 103% |

## From the JVM client

```java
try (ApksimRawFrames frames = app.rawFrames()) {
  while (showing) {
    ApksimRawFrame frame = frames.next(Duration.ofSeconds(1));   // null: nothing changed in that second
    if (frame != null) frame.copyTo(pixels);                     // 0xAARRGGBB, as BufferedImage.TYPE_INT_RGB has them
  }
}
```

`frame.pixels()` is the shared memory itself, for a toolkit that takes a buffer. It holds until `next` returns another
frame or the stream closes; then the app draws into it again. `next` returns the newest frame: a slow viewer misses
frames, never the last one.

## The protocol

On a control connection (after `auth TOKEN` where the instance asks for one):

1. `framewatch FILE`, in a folder both processes can reach (on a Mac a temporary one, not one
   under your home folder: the app's sandbox refuses to write there). The instance answers `ok framewatch` and draws the current screen
   once, even a still one.
2. For each display size it makes a file of four frames, readable by its user alone, and writes `s GEN W H 4 PATH`. PATH is
   `FILE.GEN`, GEN counting from 1; it must not exist yet. Buffer N starts at byte `N * W * H * 4`. A pixel is 4 bytes, blue, green, red, alpha, and
   rows have no padding. The host maps the file, read-only, and deletes it: the memory lives as long as either side has it
   mapped, and a killed process leaves nothing behind.
3. Each presented frame: `f SEQ INDEX PRESENT_US COPY_US DROPPED`. INDEX is the buffer that holds frame SEQ; PRESENT_US
   the present time in epoch microseconds; COPY_US how long the instance's copy took; DROPPED the frames dropped so far.
4. The host writes `r SEQ [SEQ...]` when it is done with frames. Until then that buffer is not written, so a frame is never
   torn. With no buffer free the instance drops the frame rather than wait, and draws the screen again at the next release.
5. The watch ends when the connection closes. The instance closes it when a host leaves 32 lines unread beyond what the
   socket holds, or when it cannot make the file (its log says why).

While the app is in the background the frames show the home or lock screen, as `stream` does, and nothing the app itself draws. Any number of watches may
be open, each with its own file and its own copy of each frame. With none, nothing is copied and no buffer or thread kept.

## Limits

- The bare display: no system bars, and no round mask on a watch.
- A phone's four frames are 23 MB of the folder's disk or, in a tmpfs, of memory.
- The host runs as the same user as the app.
- A host in another container needs the folder mounted at the same path in both.
- Checked by `scripts/client-check.sh`, on Linux x86-64 and on Apple Silicon.
