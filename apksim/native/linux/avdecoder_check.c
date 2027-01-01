// Checks avdecoder_linux.c's decoding without a JVM (built and run in the image's build stage, not shipped):
//   avdecoder_check FILE h264|h265 WIDTH HEIGHT
// FILE is an Annex B clip of FFmpeg's testsrc2 with access unit delimiters. It is split at them as
// dev.apksim.video.SelfTest.codec() does and decoded twice through the functions the JNI methods call:
//  1. pts in decode order. Every unit must give a picture by the end of the drain, each pts exactly once; for H.264 the
//     pictures must come out in another order than they went in (the clip has B-frames: the reordering is what this
//     checks).
//  2. After avd_reset, pts in presentation order (as the first pass found it): pictures must come out with strictly
//     increasing pts, the size must be right, and after avd_picture_to_rgba (RGBA and BGRA, at full size and halved,
//     from another thread) the pixel at (w/16, h/2), testsrc2's leftmost bar, must be red.
//  3. libwebrtc's way: the same pixel red after avd_picture_to_i420 (rows wider than the picture, untouched past it)
//     and avd_i420_to_rgba, and a full-range picture coming out as limited range.
//  4. Every pixel of pictures of many widths, multiples of 16 or not, at one size and scaled, to RGBA and to I420, and
//     nothing written past the end of the pixels (check_widths).
// Exits 0 when all hold, 1 on a failed check, 2 on bad arguments or input.
#define AVDEC_NO_JNI 1
#include "avdecoder_linux.c"

#include <malloc.h>
#include <stdio.h>

#define MAX_UNITS 4096
#define STEP 33333

static int failures;
#define CHECK(cond, ...)                                  \
  do {                                                    \
    if (!(cond)) {                                        \
      fprintf(stderr, "FAIL: " __VA_ARGS__);              \
      fputc('\n', stderr);                                \
      failures++;                                         \
    }                                                     \
  } while (0)

typedef struct {
  const uint8_t *data;
  int w, h;
  int bgra;
  uint8_t *out;
  AVFrame *pic;
  int ok;
} Convert;

static void *convert_thread(void *arg) {
  Convert *c = arg;
  c->ok = avd_picture_to_rgba(c->pic, c->w, c->h, c->out, c->bgra);
  return NULL;
}

// Converts on a thread of its own and reports the pixel at (x, y).
static int pixel(AVFrame *pic, int w, int h, int bgra, int x, int y, int rgb[3]) {
  Convert c = {.w = w, .h = h, .bgra = bgra, .pic = pic, .out = malloc((size_t)w * h * 4)};
  pthread_t t;
  pthread_create(&t, NULL, convert_thread, &c);
  pthread_join(t, NULL);
  int ok = c.ok;
  if (ok) {
    const uint8_t *p = c.out + ((size_t)y * w + x) * 4;
    rgb[0] = bgra ? p[2] : p[0];
    rgb[1] = p[1];
    rgb[2] = bgra ? p[0] : p[2];
    CHECK(p[3] == 255, "alpha %d at (%d,%d) in %dx%d", p[3], x, y, w, h);
  }
  free(c.out);
  return ok;
}

static int isRed(const int rgb[3]) { return rgb[0] > 180 && rgb[1] < 70 && rgb[2] < 70; }

// avd_picture_to_i420 into rows 24 and 12 bytes wider than the picture's, 0xEE before.
typedef struct {
  uint8_t *plane[3];
  int stride[3];
} I420;

static I420 to_i420(const AVFrame *pic) {
  I420 o = {.stride = {pic->width + 24, (pic->width + 1) / 2 + 12, (pic->width + 1) / 2 + 12}};
  for (int p = 0; p < 3; p++) {
    size_t size = (size_t)o.stride[p] * (p ? (pic->height + 1) / 2 : pic->height);
    o.plane[p] = malloc(size);
    memset(o.plane[p], 0xEE, size);
  }
  CHECK(avd_picture_to_i420(pic, o.plane, o.stride), "conversion to I420 failed");
  for (int p = 0; p < 3; p++)
    CHECK(o.plane[p][p ? (pic->width + 1) / 2 + 8 : pic->width + 16] == 0xEE, "plane %d written past its width", p);
  return o;
}

static void free_i420(I420 o) {
  for (int p = 0; p < 3; p++) free(o.plane[p]);
}

static void check_webrtc(const AVFrame *pic, int w, int h) {
  I420 o = to_i420(pic);
  uint8_t *out = malloc((size_t)w * h * 4);
  for (int bgra = 0; bgra < 2; bgra++) {
    CHECK(avd_i420_to_rgba((const uint8_t *const *)o.plane, o.stride, w, h, out, bgra), "I420 to RGBA failed");
    const uint8_t *px = out + ((size_t)(h / 2) * w + w / 16) * 4;
    const int rgb[3] = {px[bgra ? 2 : 0], px[1], px[bgra ? 0 : 2]};
    CHECK(isRed(rgb) && px[3] == 255, "I420 as %s is %d,%d,%d,%d, not red", bgra ? "BGRA" : "RGBA", rgb[0], rgb[1], rgb[2], px[3]);
  }
  free(out);
  free_i420(o);

  // Full range, as cameras often send: white on the left half, black on the right.
  AVFrame *full = av_frame_alloc();
  full->width = 320, full->height = 180, full->format = AV_PIX_FMT_YUVJ420P;
  CHECK(av_frame_get_buffer(full, 0) >= 0, "no full-range frame");
  for (int y = 0; y < 180; y++) {
    memset(full->data[0] + y * full->linesize[0], 255, 160);
    memset(full->data[0] + y * full->linesize[0] + 160, 0, 160);
  }
  for (int p = 1; p < 3; p++) memset(full->data[p], 128, (size_t)full->linesize[p] * 90);
  o = to_i420(full);
  int white = o.plane[0][90 * o.stride[0] + 40], black = o.plane[0][90 * o.stride[0] + 280], grey = o.plane[1][45 * o.stride[1] + 40];
  CHECK(abs(white - 235) <= 1 && abs(black - 16) <= 1 && abs(grey - 128) <= 1, "full range came out as %d..%d, chroma %d, not 16..235, 128",
        black, white, grey);
  free_i420(o);
  av_frame_free(&full);
}

// Looks at one conversion to w x h, made into [out] with 256 bytes of 0xEE after it: [grey] all over, or with 0 the
// stripes grey_picture draws.
static void check_width(const char *what, int ok, const uint8_t *out, int w, int h, int grey) {
  int wrong = 0, column = 0, past = 0;
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      const uint8_t *p = out + ((size_t)y * w + x) * 4;
      int want = ((grey ? grey : 40 + x % 7 * 25) - 16) * 255 / 219;
      if (abs(p[0] - want) > 3 || abs(p[1] - want) > 3 || abs(p[2] - want) > 3 || p[3] != 255) wrong++, column = x;
    }
  }
  for (int i = 0; i < 256; i++) if (out[(size_t)w * h * 4 + i] != 0xEE) past = i + 1;
  CHECK(ok && !wrong && !past, "%s to %dx%d: %d pixels wrong (one in column %d), written %d bytes past the end", what, w, h, wrong, column, past);
}

// A picture of one grey, or with 0 of seven greys in turn, one per column, so a column missed or moved shows.
static AVFrame *grey_picture(int w, int h, int grey) {
  AVFrame *f = av_frame_alloc();
  f->width = w, f->height = h, f->format = AV_PIX_FMT_YUV420P;
  CHECK(av_frame_get_buffer(f, 0) >= 0, "no %dx%d frame", w, h);
  for (int y = 0; y < h; y++)
    for (int x = 0; x < w; x++) f->data[0][y * f->linesize[0] + x] = grey ? grey : 40 + x % 7 * 25;
  for (int p = 1; p < 3; p++) memset(f->data[p], 128, (size_t)f->linesize[p] * ((h + 1) / 2));
  return f;
}

// A picture of one colour to RGBA and to I420: every column has the first one's, and nothing is written past the end.
static void check_even(const char *what, int format, int w, int h) {
  int cw = (w + 1) / 2, ch = (h + 1) / 2;
  size_t rgba = (size_t)w * h * 4, i420 = (size_t)w * h + 2 * (size_t)cw * ch;
  uint8_t *out = malloc(rgba + 256), *planes = malloc(i420 + 256);
  AVFrame *f = av_frame_alloc();
  f->width = w, f->height = h, f->format = format;
  CHECK(av_frame_get_buffer(f, 0) >= 0, "no %dx%d frame", w, h);
  static const uint8_t yuv[3] = {120, 90, 170};
  for (int p = 0; p < 3; p++) {
    int rows = p ? AV_CEIL_RSHIFT(h, av_pix_fmt_desc_get(format)->log2_chroma_h) : h;
    int own = av_image_get_linesize(format, w, p);
    for (int y = 0; y < rows; y++) {  // past its own columns another colour
      memset(f->data[p] + y * f->linesize[p], 255 - yuv[p], f->linesize[p]);
      memset(f->data[p] + y * f->linesize[p], yuv[p], own);
    }
  }
  memset(out, 0xEE, rgba + 256);
  int ok = avd_picture_to_rgba(f, w, h, out, 1), wrong = 0, past = 0;
  for (size_t i = 0; i < rgba; i++) wrong += abs(out[i] - out[i % 4]) > 3;
  for (int i = 0; i < 256; i++) if (out[rgba + i] != 0xEE) past = i + 1;
  CHECK(ok && out[2] > out[0] + 60 && !wrong && !past, "%s %dx%d to RGBA: %d bytes wrong, %d written past the end", what, w, h, wrong, past);
  uint8_t *const dst[3] = {planes, planes + (size_t)w * h, planes + (size_t)w * h + (size_t)cw * ch};
  memset(planes, 0xEE, i420 + 256);
  ok = avd_picture_to_i420(f, dst, (const int[3]){w, cw, cw}), wrong = past = 0;
  for (size_t i = 0; i < i420; i++) {
    int p = i < (size_t)w * h ? 0 : i < (size_t)w * h + (size_t)cw * ch ? 1 : 2;
    int want = !avd_full_range(f) ? yuv[p] : p ? 128 + (yuv[p] - 128) * 224 / 255 : 16 + yuv[p] * 219 / 255;
    wrong += abs(planes[i] - want) > 3;
  }
  for (int i = 0; i < 256; i++) if (planes[i420 + i] != 0xEE) past = i + 1;
  CHECK(ok && !wrong && !past, "%s %dx%d to I420: %d bytes wrong, %d written past the end", what, w, h, wrong, past);
  av_frame_free(&f);
  free(planes);
  free(out);
}

static void check_widths(void) {
  static const int wider[] = {166, 411, 822, 1080}, heights[] = {2, 3, 90};
  for (int i = 1; i <= 66 + 4; i++) {
    int w = i > 66 ? wider[i - 67] : i;
    for (int j = 0; j < 3; j++) {
      check_even("full-range 4:2:0", AV_PIX_FMT_YUVJ420P, w, heights[j]);
      check_even("4:4:0", AV_PIX_FMT_YUV440P, w, heights[j]);
      check_even("4:2:2", AV_PIX_FMT_YUV422P, w, heights[j]);
      check_even("4:4:4", AV_PIX_FMT_YUV444P, w, heights[j]);
      int h = heights[j], cw = (w + 1) / 2, ch = (h + 1) / 2;
      size_t size = (size_t)w * h * 4 + 256;
      uint8_t *out = malloc(size), *planes = malloc((size_t)w * h + 2 * (size_t)cw * ch);
      // four times as high, no more: shrunk 24 times and over, swscale's x86 rounding alone makes a picture darker
      AVFrame *f = grey_picture(w, h, 0), *large = grey_picture(640, h * 4, 100);
      uint8_t *const dst[3] = {planes, planes + (size_t)w * h, planes + (size_t)w * h + (size_t)cw * ch};
      const int stride[3] = {w, cw, cw};
      CHECK(avd_picture_to_i420(f, dst, stride), "no I420 of %dx%d", w, h);
      memset(out, 0xEE, size);
      int ok = avd_i420_to_rgba((const uint8_t *const *)dst, stride, w, h, out, 1);
      check_width("I420", ok, out, w, h, 0);
      memset(out, 0xEE, size);
      ok = avd_picture_to_rgba(f, w, h, out, 1);
      check_width("a picture of that size", ok, out, w, h, 0);
      memset(out, 0xEE, size);
      ok = avd_picture_to_rgba(large, w, h, out, 1);
      check_width("a picture 640 wide", ok, out, w, h, 100);
      av_frame_free(&f);
      av_frame_free(&large);
      free(planes);
      free(out);
    }
  }
}

// Decodes the units with pts[i] each; the output pts in order of arrival go to outPts. Returns how many pictures came.
static int decode(AvDec *d, const uint8_t *all, int (*units)[2], int n, const int64_t *pts, int64_t *outPts, int w,
                  int h, int checkPixels) {
  int got = 0;
  AVFrame *first = NULL;
  for (int i = 0; i <= n; i++) {
    if (i < n) {
      int r = avd_send(d, all + units[i][0], units[i][1] - units[i][0], pts[i]);
      CHECK(r >= 0, "send of unit %d: %d", i, r);
    } else {
      CHECK(avd_send(d, NULL, 0, 0) >= 0, "drain");
    }
    int64_t t;
    AVFrame *f;
    while ((f = avd_receive(d, &t))) {
      if (got < MAX_UNITS) outPts[got] = t;
      got++;
      CHECK(f->width == w && f->height == h, "picture %d is %dx%d, expected %dx%d", got, f->width, f->height, w, h);
      if (checkPixels && !first) {
        first = f;
        continue;
      }
      avd_release_picture(f);
    }
  }
  if (first) {
    for (int bgra = 0; bgra < 2; bgra++) {
      int rgb[3] = {0};
      CHECK(pixel(first, w, h, bgra, w / 16, h / 2, rgb), "conversion to %s failed", bgra ? "BGRA" : "RGBA");
      CHECK(isRed(rgb), "%s pixel (%d,%d) is %d,%d,%d, not red", bgra ? "BGRA" : "RGBA", w / 16, h / 2, rgb[0], rgb[1],
            rgb[2]);
      int rgb2[3] = {0};
      CHECK(pixel(first, w / 2, h / 2, bgra, w / 32, h / 4, rgb2), "scaled conversion failed");
      CHECK(isRed(rgb2), "scaled %s pixel is %d,%d,%d, not red", bgra ? "BGRA" : "RGBA", rgb2[0], rgb2[1], rgb2[2]);
    }
    check_webrtc(first, w, h);
    avd_release_picture(first);
  }
  return got;
}

int main(int argc, char **argv) {
  // --absent h264|h265: the build has no such decoder (0), or has one (1). Asked of libavcodec itself, so a decoding
  // failure cannot pass for absence.
  if (argc == 3 && strcmp(argv[1], "--absent") == 0) {
    if (strcmp(argv[2], "h264") != 0 && strcmp(argv[2], "h265") != 0) return 2;
    int present = avcodec_find_decoder(strcmp(argv[2], "h265") == 0 ? AV_CODEC_ID_HEVC : AV_CODEC_ID_H264) != NULL;
    printf("%s decoder: %s\n", argv[2], present ? "present" : "absent");
    return present ? 1 : 0;
  }
  if (argc != 5) {
    fprintf(stderr, "usage: %s FILE h264|h265 WIDTH HEIGHT | --absent h264|h265\n", argv[0]);
    return 2;
  }
  int hevc = strcmp(argv[2], "h265") == 0;
  int w = atoi(argv[3]), h = atoi(argv[4]);
  FILE *f = fopen(argv[1], "rb");
  if (!f) {
    perror(argv[1]);
    return 2;
  }
  fseek(f, 0, SEEK_END);
  long len = ftell(f);
  fseek(f, 0, SEEK_SET);
  uint8_t *all = malloc(len + 8);
  if (fread(all, 1, len, f) != (size_t)len) return 2;
  fclose(f);

  // Access units split at AUD NAL units (H.264 type 9, HEVC type 35), like SelfTest.codec().
  static int units[MAX_UNITS][2];
  int n = 0, start = -1;
  for (long i = 0; i + 4 < len; i++) {
    int aud = hevc ? (all[i + 4] >> 1 & 0x3f) == 35 : (all[i + 4] & 0x1f) == 9;
    if (all[i] == 0 && all[i + 1] == 0 && all[i + 2] == 0 && all[i + 3] == 1 && aud) {
      if (start >= 0 && n < MAX_UNITS) { units[n][0] = start; units[n][1] = (int)i; n++; }
      start = (int)i;
    }
  }
  if (start >= 0 && n < MAX_UNITS) { units[n][0] = start; units[n][1] = (int)len; n++; }
  if (n == 0) {
    fprintf(stderr, "no access units in %s\n", argv[1]);
    return 2;
  }
  printf("%s: %d access units, %s\n", argv[1], n, hevc ? "HEVC" : "H.264");

  AvDec *d = avd_create(hevc);
  if (!d) {
    fprintf(stderr, "cannot create the decoder\n");
    return 2;
  }
  static int64_t pts[MAX_UNITS], out1[MAX_UNITS], out2[MAX_UNITS];
  for (int i = 0; i < n; i++) pts[i] = (int64_t)i * 66666;  // decode order, so out of order on arrival with B-frames

  int got = decode(d, all, units, n, pts, out1, w, h, 0);
  printf("pass 1: %d pictures\n", got);
  CHECK(got == n, "%d pictures for %d units", got, n);
  int moved = 0;
  if (got == n) {
    for (int i = 0; i < n; i++) {
      int found = 0;
      for (int j = 0; j < n; j++) found += out1[j] == pts[i];
      CHECK(found == 1, "pts %lld came %d times", (long long)pts[i], found);
      moved += out1[i] != pts[i];
    }
    printf("pass 1: %d of %d pictures out of decode order\n", moved, n);
    if (!hevc) CHECK(moved > 0, "no reordering: the clip has no B-frames?");
  }

  // Presentation order is the order pictures came out; give each unit the pts of its place in it.
  avd_reset(d);
  if (got == n) {
    static int64_t place[MAX_UNITS];
    for (int i = 0; i < n; i++)
      for (int k = 0; k < n; k++)
        if (out1[k] == pts[i]) place[i] = (int64_t)k * STEP;
    memcpy(pts, place, n * sizeof *pts);
  }
  int got2 = decode(d, all, units, n, pts, out2, w, h, 1);
  printf("pass 2 (after reset): %d pictures\n", got2);
  CHECK(got2 == n, "%d pictures for %d units after reset", got2, n);
  for (int i = 1; i < got2 && i < MAX_UNITS; i++)
    CHECK(out2[i] > out2[i - 1], "pts %lld after %lld", (long long)out2[i], (long long)out2[i - 1]);

  // A seek in the middle: units from the middle, after a reset, must still decode (the first picture needs a
  // keyframe, so this only checks that reset leaves the decoder usable and holding nothing from before).
  for (int i = 0; i < n / 2; i++) avd_send(d, all + units[i][0], units[i][1] - units[i][0], pts[i]);
  avd_reset(d);
  int64_t t;
  CHECK(avd_receive(d, &t) == NULL, "a picture came out of a reset decoder");
  avd_release(d);
  mallopt(M_PERTURB, 0x5A);  // what a conversion reads of memory it never filled is then not a lucky zero
  check_widths();
  if (failures) {
    fprintf(stderr, "%d checks failed\n", failures);
    return 1;
  }
  printf("OK\n");
  return 0;
}
