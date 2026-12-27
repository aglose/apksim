# Shared surfaces: an instance's screen in another process

A process on the same Mac can show a running instance's screen from the instance's own IOSurfaces: no encoding, no
decoding, no copy in the host. It is the frame path for anything that composites instances itself (a system shell
showing several apps, each in its own instance, or a host app such as Greenroom), where `stream` (JPEG or H.264,
docs/serve.md) is for viewers that are not on the Mac. Mac only.

Measured in spike S1 (PR 585; Apple M4 Pro, the test app headless on the Shader tab at 120 fps):

| Path | present → host p50 | p99 | instance work per frame | on the host's screen (plain layer, 120 Hz) |
| --- | --- | --- | --- | --- |
| shared surfaces | 0.21-0.24 ms | 0.29-0.87 ms | 0.16 ms copy | committed every refresh, 4.3 ms to the refresh after present |
| H.264 (`stream 80 h264 4000`) | 6.7-7.4 ms | 10-19 ms | 5-6 ms encode | 13-20 ms, 20-35 frames a run superseded |

`scripts/surfacewatch-check.sh` measures the first column again on each run (see "Checks").

## Using it

`native/surfaceclient.h` is the host's side, in C:

```c
#include "surfaceclient.h"   // build with native/surfaceclient.m: -framework Foundation -framework IOSurface -lbsm

char err[256];
ApksimSurfaceClient *c = apksim_surface_attach(7400, NULL, err, sizeof err);  // the instance's --control port
ApksimSurfaceFrame f;
int64_t shown = 0;
for (int r; (r = apksim_surface_next(c, &f, 1000)) >= 0;) {
  if (r == 0) continue;                           // no new frame in 1 s: a still screen
  layer.contents = (__bridge id)f.surface;        // a plain CALayer: no copy, no GPU work in the host
  if (shown) apksim_surface_release(c, shown);    // the frame it replaced may be drawn into again
  shown = f.seq;
}
apksim_surface_close(c);
```

Show a frame as a plain `CALayer`'s contents at the host's display link, as apksim's own window does. The spike's
`CAMetalLayer` host was held at 60 Hz with ~40 ms of its own to the glass, while the plain layer ran at 120 Hz.

## The protocol

On a control connection (after `auth TOKEN` where the instance asks for one):

1. The host checks in a Mach service under a name of its own (`bootstrap_check_in`; the client uses
   `dev.apksim.surfaces.HOSTPID.RANDOM`) and asks for `stats` to learn the instance's pid.
2. `surfacewatch NAME`. The instance looks the service up and answers `ok surfacewatch`, or `error: ...` (another
   watcher is attached, there is no such service, not a Mac). It then draws the current screen once, even a still one.
3. When the instance makes a ring of four BGRA surfaces (the first frame, a new display size or rotation), it sends
   their Mach send rights (`IOSurfaceCreateMachPort`) to the service in one message (`msgh_id` 0x51: four port
   descriptors, then int32 generation, width, height, count), then writes `s GEN W H 4`. The host maps them with
   `IOSurfaceLookupFromMachPort`, checking that the message's audit token is the instance's pid, and lets go of the
   previous ring (surfaces it still shows stay valid: it holds its own references).
4. Each presented frame: `f SEQ INDEX PRESENT_US COPY_US DROPPED`. INDEX is the ring's surface holding frame SEQ;
   PRESENT_US the present time in epoch microseconds (the clock of `FrameStream`'s header); COPY_US the instance's copy;
   DROPPED the frames dropped so far.
5. The host writes `r SEQ [SEQ...]` when it is done with frames. A surface is drawn into again only once its frame
   was released and no process has it in use (`IOSurfaceIsInUse`: WindowServer while compositing it). A surface that never held a frame skips that test: its own Mach port counts as a use until the host frees it, and before that skip every new ring dropped its first few frames. With no
   surface free the instance drops the frame rather than wait, and asks for the screen again after 8 ms, backing off to 250 ms
   while the host holds every surface, until a surface is free, so a slow host
   gets fewer frames, never a torn one, and always the latest screen.
6. The watch ends when the connection closes, and the instance closes the connection when it ends the watch itself
   (the host stopped reading, or its service refused a ring), so the host's client sees the feed end (-1), not a
   still screen. One watcher at a time.

To stop a feed from another thread, `apksim_surface_interrupt(c)` wakes a reader waiting on the socket.
Keep the client alive until the interrupt returns. The reader still calls `apksim_surface_close(c)` to
release its ring and Mach port. A host that retained a frame also releases its own reference and clears
the layer that showed it. The Mac shell does this when a peer finishes its last activity.
For a live task left in the background for a second, the Mac shell stops the watch and tries to
replace its last surface with a smaller Recents preview and a lossless compressed copy for Screenshot.
This happens once off the main thread, after streaming stops. Live frames take the same path as before.

To bring the instance's presents just before the host's refresh (half a refresh of the 4.3 ms above is phase), the
host can send its display link's timing as `vsync PERIOD_US SHIFT_US` on another control connection, as serve's page
does.

## Why it is built this way

- **Mach rights, not global IDs.** The spike tried both. Global IOSurface IDs (`kIOSurfaceIsGlobal`, deprecated) can be
  looked up by any process of the user that guesses a small integer: any app could read the device's screen. A Mach
  right reaches only the service it is sent to, and the client drops a ring message from any pid but the instance's.
- **No sandbox change.** Both the default and beam sandbox profiles allow the Mach lookup and IOSurface use (checked in
  the spike, with the JVM cold and from a warm standby). A profile that denied `mach-lookup` would need
  `(allow mach-lookup (global-name-prefix "dev.apksim.surfaces."))`.
- **The raster thread never waits.** It copies into a free surface and queues the lines and the ring message for a
  thread of the watch's own (`apksim-surfacewatch`), which sends the ring with a 100 ms timeout. A host whose
  service refuses a ring (its port's queue full: the client raises it from 2 messages to 16) or that leaves 32 lines
  unread beyond what the socket buffers hold (minutes of frames, measured) ends the watch; a host that only stops
  releasing holds the ring and gets no new frames, which is back-pressure, not an end; the instance draws on.
- **One copy.** HWUI draws headless frames into Robolectric's ImageReader, not an IOSurface, so the ring costs one
  `memcpy` per frame (0.16 ms at 822x1782, about 0.45 ms by bandwidth for a 2560x1600 tablet). Nothing is copied while
  no host watches.

## Checks

`scripts/surfacewatch-check.sh [APK] [PORT]` builds the client into `scripts/surfacewatch-check.m`, starts the test
app headless and checks: on the Shader tab frames arrive at ~120 fps with at most 1% dropped (none on an idle Mac; a host thread scheduled late on a loaded one can hold one past the ring), with present-to-host p50
under 2 ms (it prints p50/p90/p99); a second watcher is refused; a host that holds every frame gets exactly four,
which stay untouched while frames are dropped, and frames again on release; `size 360x720` gives a new 720x1440 ring
and the old size another; a watcher that attaches to a still screen gets it at once. Mac only, so not in CI.

## Not done

- A windowed instance copies too: it could share the window's own surfaces (`simwindow.m`'s `nativePresent` makes
  the same copy into them) instead of a second ring.
- Rendering straight into the ring would save the one copy; HWUI's target is the ImageReader today.
- The watch's round mask (`FrameStream` masks frames of a watch device) and skins are not applied: the host gets the
  bare display.
- Per-frame messages over the Mach port instead of the control connection, if the ~0.1 ms of the TCP line matters.
- Several watchers of one instance (a shell and a recorder at once).
- An XPC service instead of a checked-in name, for a host under the App Sandbox (`IOSurfaceCreateXPCObject` carries
  the same right). Not tried.
