// The same RGBA comparison and difference map as Android's ImageDiff. Decode on
// the control thread, independently of UIKit and of the currently displayed frame.
#include <png.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static unsigned char *read_rgba(const char *path, png_image *image) {
  image->version = PNG_IMAGE_VERSION;
  if (!png_image_begin_read_from_file(image, path)) return NULL;
  image->format = PNG_FORMAT_RGBA;
  if (image->width > 8192 || image->height > 8192) return NULL;
  unsigned char *pixels = malloc(PNG_IMAGE_SIZE(*image));
  if (pixels && !png_image_finish_read(image, NULL, pixels, 0, NULL)) {
    free(pixels);
    return NULL;
  }
  return pixels;
}

void ios_image_diff(int argc, char **argv, char *reply, size_t cap) {
  char *end;
  long delta = argc == 5 ? strtol(argv[4], &end, 10) : 0;
  if (argc < 3 || argc > 5 || (argc == 5 && (*end || end == argv[4] || delta < 0 || delta > 255))) {
    snprintf(reply, cap, "error: diff GOLDEN ACTUAL [MAP [DELTA 0..255]]");
    return;
  }
  png_image a = {0}, b = {0};
  unsigned char *gold = read_rgba(argv[1], &a), *actual = gold ? read_rgba(argv[2], &b) : NULL;
  if (!actual) {
    snprintf(reply, cap, "error: cannot read PNG (up to 8192x8192): %s", argv[gold ? 2 : 1]);
  } else if (a.width != b.width || a.height != b.height) {
    unsigned w = a.width > b.width ? a.width : b.width, h = a.height > b.height ? a.height : b.height;
    snprintf(reply, cap, "size %ux%u %ux%u pixels=%u total=%u maxDelta=255", a.width, a.height, b.width, b.height, w*h, a.width*a.height);
  } else {
    unsigned total = a.width * a.height, changed = 0, over = 0;
    int maximum = 0;
    for (unsigned i = 0; i < total; i++) {
      unsigned char *g = gold + 4*i, *c = actual + 4*i;
      int d = 0;
      for (int k = 0; k < 4; k++) {
        int v = abs(g[k] - c[k]);
        if (v > d) d = v;
      }
      if (d > maximum) maximum = d;
      changed += d > 0;
      over += d > delta;
      if (argc >= 4) {
        int grey = 200 + (3*g[0] + 6*g[1] + g[2]) / 10 * 55 / 255;
        g[0] = d ? 255 : grey;
        g[1] = d ? (d > delta ? 0 : 192) : grey;
        g[2] = d ? 0 : grey;
        g[3] = 255;
      }
    }
    if (argc >= 4 && !png_image_write_to_file(&a, argv[3], 0, gold, 0, NULL))
      snprintf(reply, cap, "error: cannot write difference map: %s", a.message);
    else
      snprintf(reply, cap, "size %ux%u pixels=%u total=%u maxDelta=%d changed=%u", a.width, a.height, over, total, maximum, changed);
  }
  png_image_free(&a);
  png_image_free(&b);
  free(gold);
  free(actual);
}
