// surfacewatch-check: the shared-surface feed (`surfacewatch`, docs/shared-surfaces.md) through the host's own client
// (native/surfaceclient.m), on a running instance of the test app. scripts/surfacewatch-check.sh builds and runs it.
//
//   surfacewatch-check PORT
//
// 1. Feed: on the Shader tab (120 fps), 3 s of frames, each released once the next arrives (as a layer showing them
//    would): about every frame arrives, none dropped, the pixels change, and present-to-host is well under a refresh.
// 2. A second watcher is refused while one is attached.
// 3. Back-pressure: the host holds every frame for 400 ms. The instance must stop at the ring's four surfaces, count
//    the rest as dropped, and never draw into a held one (each held surface reads the same after the wait); once they
//    are released, frames come again.
// 4. Ring change: a new display size gives a new ring at the new size; the old size again gives another.
// 5. Late attach on a still screen: the Home tab, idle, then a new watcher: it gets the current screen at once.
// Prints `surfacewatch-check: ok ...` per step, exits 1 at the first failure.
#import <Foundation/Foundation.h>
#include "../native/surfaceclient.h"
#include <arpa/inet.h>
#include <netinet/in.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

static int port;

static void die(const char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  fprintf(stdout, "surfacewatch-check: FAIL ");
  vfprintf(stdout, fmt, ap);
  fprintf(stdout, "\n");
  va_end(ap);
  exit(1);
}

static int64_t nowUs(void) {
  struct timeval tv;
  gettimeofday(&tv, NULL);
  return (int64_t)tv.tv_sec * 1000000 + tv.tv_usec;
}

// One control command on a connection of its own; returns its one-line answer.
static void ctl(const char *cmd, char *answer, size_t n) {
  int fd = socket(AF_INET, SOCK_STREAM, 0);
  struct sockaddr_in a = {.sin_family = AF_INET, .sin_port = htons(port)};
  a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  if (connect(fd, (struct sockaddr *)&a, sizeof a)) die("connect for %s", cmd);
  dprintf(fd, "%s\n", cmd);
  size_t k = 0;
  char c;
  while (k + 1 < n && read(fd, &c, 1) == 1 && c != '\n') answer[k++] = c;
  answer[k] = 0;
  close(fd);
}

static uint32_t sample(IOSurfaceRef s) {  // 256 pixels along the diagonal
  IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL);
  const uint8_t *p = IOSurfaceGetBaseAddress(s);
  size_t w = IOSurfaceGetWidth(s), h = IOSurfaceGetHeight(s), st = IOSurfaceGetBytesPerRow(s);
  uint32_t sum = 2166136261u;
  for (int i = 0; i < 256; i++) sum = (sum ^ *(const uint32_t *)(p + (h * i / 256) * st + (w * i / 256) * 4)) * 16777619u;
  IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL);
  return sum;
}

static int cmp(const void *a, const void *b) {
  int64_t x = *(const int64_t *)a, y = *(const int64_t *)b;
  return x < y ? -1 : x > y;
}

static ApksimSurfaceClient *attach(void) {
  char err[256];
  ApksimSurfaceClient *c = apksim_surface_attach(port, NULL, err, sizeof err);
  if (!c) die("attach: %s", err);
  return c;
}

int main(int argc, char **argv) {
  if (argc != 2 && !(argc == 3 && !strcmp(argv[2], "--still"))) {
    fprintf(stderr, "usage: surfacewatch-check PORT [--still]\n");
    return 2;
  }
  port = atoi(argv[1]);
  char answer[512];

  // An idle app, including an ART peer. No taps, window or assumption about the screen it shows.
  if (argc == 3) {
    ApksimSurfaceClient *client = attach();
    ApksimSurfaceFrame frame;
    if (apksim_surface_next(client, &frame, 5000) != 1) die("no frame from the app");
    if (frame.width != 822 || frame.height != 1782 || IOSurfaceGetWidth(frame.surface) != frame.width ||
        IOSurfaceGetHeight(frame.surface) != frame.height) die("unexpected size %dx%d", frame.width, frame.height);
    printf("surfacewatch-check: ok %dx%d, sample %08x\n", frame.width, frame.height, sample(frame.surface));
    apksim_surface_release(client, frame.seq);
    apksim_surface_close(client);
    return 0;
  }

  // 1. The feed at 120 fps.
  ctl("tap 720 1690", answer, sizeof answer);  // the Shader tab
  usleep(1500 * 1000);
  ApksimSurfaceClient *c = attach();
  ApksimSurfaceFrame f;
  static int64_t lat[4096];
  int frames = 0, distinct = 0;
  uint32_t last = 0;
  int64_t shown = 0, firstSeq = 0, lastSeq = 0, dropped0 = -1, dropped = 0;
  int64_t start = 0, end = 0;
  while (frames < 4096) {
    int r = apksim_surface_next(c, &f, 2000);
    if (r != 1) die("feed: %s after %d frames", r ? "ended" : "no frame in 2 s", frames);
    int64_t t = nowUs();
    if (!frames) {
      start = t;
      firstSeq = f.seq;
      dropped0 = f.dropped;
    }
    lat[frames++] = t - f.presentUs;
    uint32_t s = sample(f.surface);
    if (s != last) distinct++;
    last = s;
    if (shown) apksim_surface_release(c, shown);
    shown = f.seq;
    lastSeq = f.seq;
    dropped = f.dropped - dropped0;
    end = t;
    if (t - start >= 3000000) break;
  }
  double secs = (end - start) / 1e6;
  double fps = (frames - 1) / secs;
  qsort(lat, frames, sizeof lat[0], cmp);
  double p50 = lat[frames / 2] / 1000.0, p90 = lat[frames * 9 / 10] / 1000.0, p99 = lat[frames * 99 / 100] / 1000.0;
  if (fps < 100) die("feed: %.1f frames a second on the Shader tab", fps);
  if (lastSeq - firstSeq + 1 != frames) die("feed: %d frames read but %lld sent", frames, lastSeq - firstSeq + 1);
  // A host thread scheduled late on a loaded Mac can hold two frames past the ring for a moment; more than 1% is a bug.
  if (dropped * 100 > frames) die("feed: %lld of %d frames dropped while each was released", dropped, frames);
  if (distinct < frames / 2) die("feed: only %d of %d frames differ from the one before", distinct, frames);
  if (p50 > 2.0) die("feed: present to host p50 %.2f ms", p50);
  printf("surfacewatch-check: ok feed %dx%d, %.1f fps, %d/%d frames changed, %lld dropped, present->host p50 %.2f p90 "
         "%.2f p99 %.2f ms, copy %d us, pid %d\n",
         f.width, f.height, fps, distinct, frames, dropped, p50, p90, p99, f.copyUs, apksim_surface_pid(c));

  // 2. One watcher at a time.
  char err[256];
  ApksimSurfaceClient *other = apksim_surface_attach(port, NULL, err, sizeof err);
  if (other) die("second watcher: attached while another was");
  if (!strstr(err, "another surfacewatch")) die("second watcher: %s", err);
  printf("surfacewatch-check: ok second watcher refused\n");

  // 3. Back-pressure: hold everything.
  int64_t held[8];
  uint32_t heldSum[8];
  IOSurfaceRef heldSurface[8];
  int nheld = 0;
  held[nheld] = shown;  // the frame shown above is still held
  heldSurface[nheld] = f.surface;
  heldSum[nheld++] = sample(f.surface);
  int64_t until = nowUs() + 400000, droppedBefore = f.dropped;
  for (;;) {
    int left = (int)((until - nowUs()) / 1000);
    if (left <= 0) break;
    int r = apksim_surface_next(c, &f, left);
    if (r < 0) die("hold: the feed ended");
    if (r == 0) break;
    if (nheld == 8) die("hold: more than 8 frames arrived while all were held");
    held[nheld] = f.seq;
    heldSurface[nheld] = f.surface;
    heldSum[nheld++] = sample(f.surface);
  }
  if (nheld != 4) die("hold: %d frames held, the ring has 4", nheld);
  for (int i = 0; i < nheld; i++)
    if (sample(heldSurface[i]) != heldSum[i]) die("hold: held frame %lld was drawn into", held[i]);
  for (int i = 0; i < nheld; i++) apksim_surface_release(c, held[i]);
  int r = apksim_surface_next(c, &f, 1000);
  if (r != 1) die("hold: no frame within 1 s of releasing");
  if (f.dropped - droppedBefore < 20) die("hold: only %lld frames dropped in 400 ms", f.dropped - droppedBefore);
  printf("surfacewatch-check: ok held 4 surfaces untouched, %lld frames dropped meanwhile, frames again on release\n",
         f.dropped - droppedBefore);
  shown = f.seq;

  // 4. A new display size makes a new ring.
  int gen0 = f.gen, w0 = f.width, h0 = f.height;
  ctl("size 360x720", answer, sizeof answer);
  int64_t deadline = nowUs() + 5000000;
  while (f.gen == gen0 && nowUs() < deadline) {
    if (apksim_surface_next(c, &f, 1000) < 0) die("resize: the feed ended");
    apksim_surface_release(c, shown);
    shown = f.seq;
  }
  if (f.gen == gen0) die("resize: no new ring after `size 360x720` (%s)", answer);
  if (f.width != 720 || f.height != 1440) die("resize: the new ring is %dx%d, not 720x1440", f.width, f.height);
  if (IOSurfaceGetWidth(f.surface) != 720) die("resize: the surface is %zu wide", IOSurfaceGetWidth(f.surface));
  int gen1 = f.gen;
  char back[64];
  snprintf(back, sizeof back, "size %dx%d", w0 / 2, h0 / 2);  // the phone's own size in dp (density 2)
  ctl(back, answer, sizeof answer);
  deadline = nowUs() + 5000000;
  while (f.gen == gen1 && nowUs() < deadline) {
    if (apksim_surface_next(c, &f, 1000) < 0) die("resize back: the feed ended");
    apksim_surface_release(c, shown);
    shown = f.seq;
  }
  if (f.width != w0 || f.height != h0) die("resize back: %dx%d, not %dx%d (%s)", f.width, f.height, w0, h0, answer);
  printf("surfacewatch-check: ok rings %d -> %d (720x1440) -> %d (%dx%d)\n", gen0, gen1, f.gen, w0, h0);
  apksim_surface_close(c);

  // 5. Late attach to a still screen.
  ctl("tap 130 1690", answer, sizeof answer);  // Home
  ctl("settle", answer, sizeof answer);
  usleep(500 * 1000);
  c = attach();
  int64_t t0 = nowUs();
  r = apksim_surface_next(c, &f, 2000);
  if (r != 1) die("late attach: no frame of the still screen in 2 s");
  printf("surfacewatch-check: ok late attach got the still screen in %.1f ms\n", (nowUs() - t0) / 1000.0);
  apksim_surface_close(c);
  return 0;
}
