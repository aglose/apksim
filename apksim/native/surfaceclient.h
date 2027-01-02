// The host's side of `surfacewatch` (docs/shared-surfaces.md): attach to a running instance's control port and get
// its screen as IOSurfaces, with no copy and no decoding. For a process on the same Mac that shows instances: a system
// shell compositing several apps, a host app. Plain C over Foundation; link with -framework Foundation -framework
// IOSurface -lbsm. Not thread-safe: one thread reads a client (apksim_surface_next), and may release from it too.
//
//   ApksimSurfaceClient *c = apksim_surface_attach(7400, NULL, err, sizeof err);
//   ApksimSurfaceFrame f;
//   int64_t shown = 0;
//   for (int r; (r = apksim_surface_next(c, &f, 1000)) >= 0;) {
//     if (r == 0) continue;                            // a still screen
//     layer.contents = (__bridge id)f.surface;          // on screen, no copy
//     if (shown) apksim_surface_release(c, shown);      // the frame it replaced may be drawn into again
//     shown = f.seq;
//   }
//   apksim_surface_close(c);
#ifndef APKSIM_SURFACECLIENT_H
#define APKSIM_SURFACECLIENT_H

#include <IOSurface/IOSurface.h>
#include <stddef.h>
#include <stdint.h>

typedef struct ApksimSurfaceClient ApksimSurfaceClient;

typedef struct {
  IOSurfaceRef surface;  // BGRA, the device's size; the client's reference: CFRetain it to keep it past the next ring
  int64_t seq;           // the frame's number; release it (apksim_surface_release) when it is no longer shown
  int index;             // which surface of the ring
  int gen;               // the ring's generation: a new one after a size change or rotation
  int width, height;
  int64_t presentUs;     // when the instance presented it, epoch microseconds (the clock gettimeofday reads)
  int copyUs;            // the instance's copy into the surface
  int64_t dropped;       // frames the instance dropped so far because every surface was held
} ApksimSurfaceFrame;

// Connects to the instance's control port on loopback, sends `auth TOKEN` when token is not NULL, checks in a Mach
// service of its own and asks for the feed. Returns NULL with a reason in err on failure.
ApksimSurfaceClient *apksim_surface_attach(int controlPort, const char *token, char *err, size_t errLen);

// Waits up to timeoutMs (-1: no limit) for the next frame. Returns 1 with *frame filled, 0 on a timeout, -1 when the
// feed ended (the instance quit or ended the watch, or a ring came from a process other than the instance).
int apksim_surface_next(ApksimSurfaceClient *c, ApksimSurfaceFrame *frame, int timeoutMs);

// Tells the instance the host is done with frame seq: its surface may be drawn into again. A host that holds every
// surface gets no new frames (they are dropped, then drawn again once one is released), never a torn one.
void apksim_surface_release(ApksimSurfaceClient *c, int64_t seq);

// The instance's process id, which every ring message was checked against.
int apksim_surface_pid(ApksimSurfaceClient *c);

// Wakes a reader waiting on the socket. Only this call may run on another thread, and it must finish
// before the reader closes the client. The reader still owns the ring and must call apksim_surface_close.
void apksim_surface_interrupt(ApksimSurfaceClient *c);

// Ends the feed and lets go of the ring and the connection.
void apksim_surface_close(ApksimSurfaceClient *c);

#endif
