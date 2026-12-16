// Build-time selftest for native/linux/vp9enc_linux.c: opens VP9 at phone size (822x1782), encodes keyframes,
// scrolling delta frames, live nativeSetBitrate (4000 -> 16000 -> 1000 -> 16000), and top bitrates (20000, 100000),
// verifying keyframe flags and non-empty output.
#include "vp9enc_linux.c"
#include <stdio.h>

static uint8_t *makePage(int w, int h) {
  uint8_t *p = malloc((size_t)w * h * 4);
  uint32_t seed = 12345;
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      uint8_t *px = p + ((size_t)y * w + x) * 4;
      int band = (y / 48) % 6;
      seed = seed * 1103515245 + 12345;
      int r = 253, g = 247, b = 255;
      if (band == 2 && x > 16 && x < w / 2) r = 103, g = 80, b = 164;
      if (band == 4) r = (x * 3 + y) & 255, g = (x + y * 2) & 255, b = ((seed >> 16) & 63) + 96;
      if ((band == 1 || band == 3) && (y % 48) > 14 && (y % 48) < 34 && x > 16 && x < w - 16 && ((x / 3 + y / 5) % 5)
          && ((seed >> 20) & 1))
        r = g = b = 30;
      px[0] = (uint8_t)b;
      px[1] = (uint8_t)g;
      px[2] = (uint8_t)r;
      px[3] = 255;
    }
  }
  return p;
}

int main(void) {
  if (!Java_dev_apksim_video_Vp9Encoder_nativeAvailable(NULL, NULL)) {
    fprintf(stderr, "vp9enc_check: libvpx not available\n");
    return 1;
  }
  const int w = 822, h = 1782;
  uint8_t *pg = makePage(w, h * 2);
  if (!pg) return 1;
  Vp9Encoder *e = (Vp9Encoder *)Java_dev_apksim_video_Vp9Encoder_nativeOpen(NULL, NULL, w, h, 4000);
  if (!e) {
    fprintf(stderr, "vp9enc_check: open failed at 4000 kbps\n");
    free(pg);
    return 1;
  }
  int fails = 0;
  for (int i = 0; i < 15; i++) {
    toI420(e, pg + (size_t)(i * 24) * w * 4, w * 4, 1);
    int wantKey = (i == 0 || i == 10);
    size_t n = encodeFrame(e, wantKey);
    if (n <= 1 || e->out[0] != wantKey) {
      fprintf(stderr, "vp9enc_check: frame %d wantKey=%d got len=%zu key=%d\n", i, wantKey, n, n > 0 ? e->out[0] : -1);
      fails++;
    }
  }
  const int steps[] = {16000, 1000, 16000};
  for (int s = 0; s < 3; s++) {
    if (!Java_dev_apksim_video_Vp9Encoder_nativeSetBitrate(NULL, NULL, (jlong)e, steps[s])) {
      fprintf(stderr, "vp9enc_check: nativeSetBitrate(%d) failed\n", steps[s]);
      fails++;
    }
    toI420(e, pg + (size_t)((15 + s) * 24) * w * 4, w * 4, 1);
    size_t n = encodeFrame(e, 0);
    if (n <= 1 || e->out[0] != 0) {
      fprintf(stderr, "vp9enc_check: post-setBitrate(%d) frame failed (len=%zu key=%d)\n", steps[s], n,
              n > 0 ? e->out[0] : -1);
      fails++;
    }
  }
  Java_dev_apksim_video_Vp9Encoder_nativeClose(NULL, NULL, (jlong)e);
  const int rates[] = {20000, 100000};
  for (int r = 0; r < 2; r++) {
    Vp9Encoder *t = (Vp9Encoder *)Java_dev_apksim_video_Vp9Encoder_nativeOpen(NULL, NULL, w, h, rates[r]);
    if (!t) {
      fprintf(stderr, "vp9enc_check: open failed at %d kbps\n", rates[r]);
      fails++;
      continue;
    }
    toI420(t, pg, w * 4, 1);
    size_t n = encodeFrame(t, 1);
    if (n <= 1 || t->out[0] != 1) {
      fprintf(stderr, "vp9enc_check: keyframe failed at %d kbps\n", rates[r]);
      fails++;
    }
    Java_dev_apksim_video_Vp9Encoder_nativeClose(NULL, NULL, (jlong)t);
  }
  free(pg);
  if (fails) return 1;
  printf("vp9enc selftest: ok\n");
  return 0;
}
