// Measures apksim serve's Linux H.264 encoder (h264enc_linux.c, compiled in here) on a sequence of frames, driven as
// FrameStream drives it, and decodes each access unit with libavcodec to see what a viewer gets:
//   h264enc_bench SEQ WIDTH HEIGHT KBPS [--csv]
//   h264enc_bench --selftest      (the image's build runs this: synthetic frames, exit status says whether it passed)
// SEQ has a line per frame: `FILE TIME_MS KEY TAG`: FILE raw BGRA (WIDTH*HEIGHT*4 bytes), TIME_MS its present time,
// KEY 1 to ask for a keyframe, TAG a name the summary groups by (motion, refine1, refine2, key...). Prints, per tag,
// the BGRA->I420 time and the encode time (p50/p95 ms), bytes and the rate they make, PSNR of luma and of all three
// planes against the source's I420 (the codec's loss), and of RGB against the source (what a viewer sees, 4:2:0's own
// loss included: about 44 dB on a phone screen). Settings to compare come from the environment (benchTune below), so
// one build sweeps them. Exits non-zero when the stream is not what FrameStream needs: a KEY frame that is not an IDR
// with SPS and PPS in front, a keyframe nobody asked for, a frame that does not decode at once (reordering, skips), or
// with --selftest a conversion that differs from the reference, luma PSNR under H264ENC_MIN_PSNR (default 41) on a
// keyframe or a refined still frame, or an encoder that does not open, or gives no decodable keyframe, at the highest
// rates serve and beam use (20000 kbps, beam's default, and 100000, --bitrate's most) on a phone-size screen.
// Built as the image's build stage builds it (docker/Dockerfile), or against the distribution's packages:
//   gcc -O3 -I$JAVA_HOME/include -I$JAVA_HOME/include/linux -o h264enc_bench native/linux/h264enc_bench.c
//     -lavcodec -lavutil -ldl -lm -lpthread    (one line; libopenh264-dev and libavcodec-dev)
#define H264ENC_BENCH 1
#include <wels/codec_api.h>
static void benchTune(SEncParamExt *p);
#include "h264enc_linux.c"

#include <libavcodec/avcodec.h>
#include <math.h>
#include <stdio.h>
#include <time.h>

static int envInt(const char *name, int dflt) {
  const char *v = getenv(name);
  return v && *v ? atoi(v) : dflt;
}

static void benchTune(SEncParamExt *p) {
  SSpatialLayerConfig *l = &p->sSpatialLayers[0];
  int kbps = p->iTargetBitrate / 1000;
  p->iUsageType = (EUsageType)envInt("USAGE", p->iUsageType);
  p->iRCMode = (RC_MODES)envInt("RC", p->iRCMode);
  p->iComplexityMode = (ECOMPLEXITY_MODE)envInt("CPLX", p->iComplexityMode);
  p->bEnableAdaptiveQuant = envInt("AQ", p->bEnableAdaptiveQuant);
  p->bEnableBackgroundDetection = envInt("BGD", p->bEnableBackgroundDetection);
  p->bEnableLongTermReference = envInt("LTR", p->bEnableLongTermReference);
  p->bEnableSceneChangeDetect = envInt("SCD", p->bEnableSceneChangeDetect);
  p->iMinQp = envInt("MINQP", p->iMinQp);
  p->iMaxQp = envInt("MAXQP", p->iMaxQp);
  p->iNumRefFrame = envInt("REFS", p->iNumRefFrame);
  p->bFixRCOverShoot = envInt("OVERSHOOT", p->bFixRCOverShoot);
  p->iIdrBitrateRatio = envInt("IDRRATIO", p->iIdrBitrateRatio);
  p->iLoopFilterDisableIdc = envInt("DEBLOCK", p->iLoopFilterDisableIdc);
  int fps = envInt("FPS", 0);
  if (fps) p->fMaxFrameRate = l->fFrameRate = (float)fps;
  int maxbr = envInt("MAXBR", 0);  // the peak as a multiple of the average (x100)
  if (maxbr) l->iMaxSpatialBitrate = p->iMaxBitrate = kbps * 10 * maxbr;
  int threads = envInt("THREADS", 0);
  if (threads) p->iMultipleThreadIdc = (unsigned short)threads;
  int slices = envInt("SLICES", 0);
  if (slices) {
    l->sSliceArgument.uiSliceMode = SM_FIXEDSLCNUM_SLICE;
    l->sSliceArgument.uiSliceNum = (unsigned)slices;
  }
  if (envInt("SHOW", 0)) {
    fprintf(stderr,
            "rc %d cplx %d aq %d bgd %d ltr %d scd %d qp %d-%d refs %d fps %.0f/%.0f br %d max %d/%d threads %d "
            "slice %d/%u overshoot %d idr %d deblock %d usage %d\n",
            p->iRCMode, p->iComplexityMode, p->bEnableAdaptiveQuant, p->bEnableBackgroundDetection,
            p->bEnableLongTermReference, p->bEnableSceneChangeDetect, p->iMinQp, p->iMaxQp, p->iNumRefFrame,
            p->fMaxFrameRate, l->fFrameRate, p->iTargetBitrate, p->iMaxBitrate, l->iMaxSpatialBitrate,
            p->iMultipleThreadIdc, l->sSliceArgument.uiSliceMode, l->sSliceArgument.uiSliceNum, p->bFixRCOverShoot,
            p->iIdrBitrateRatio, p->iLoopFilterDisableIdc, p->iUsageType);
  }
}

static double now(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec * 1e3 + t.tv_nsec / 1e6;
}

static double psnr(double sse, double n) { return sse == 0 ? 99.0 : 10 * log10(255.0 * 255.0 * n / sse); }

static uint8_t clamp(int v) { return v < 0 ? 0 : v > 255 ? 255 : (uint8_t)v; }

// The conversion as it was written first, one 2x2 block at a time: toI420 must give exactly this.
static void refI420(uint8_t *yuv, const uint8_t *src, int w, int h, int stride, int bgra) {
  uint8_t *Y = yuv, *U = Y + (size_t)w * h, *V = U + (size_t)(w / 2) * (h / 2);
  int ri = bgra ? 2 : 0, bi = bgra ? 0 : 2;
  for (int y = 0; y < h; y += 2) {
    for (int x = 0; x < w; x += 2) {
      int rs = 0, gs = 0, bs = 0;
      for (int i = 0; i < 4; i++) {
        const uint8_t *px = src + (size_t)(y + i / 2) * stride + (x + i % 2) * 4;
        int r = px[ri], g = px[1], b = px[bi];
        Y[(size_t)(y + i / 2) * w + x + i % 2] = (uint8_t)(16 + ((47 * r + 157 * g + 16 * b + 128) >> 8));
        rs += r;
        gs += g;
        bs += b;
      }
      rs >>= 2;
      gs >>= 2;
      bs >>= 2;
      size_t ci = (size_t)(y / 2) * (w / 2) + x / 2;
      U[ci] = (uint8_t)(128 + ((-26 * rs - 87 * gs + 112 * bs + 128) >> 8));
      V[ci] = (uint8_t)(128 + ((112 * rs - 102 * gs - 10 * bs + 128) >> 8));
    }
  }
}

// A phone-like page for --selftest: rows of dark "text" (random 2-4 px strokes) on a light background, coloured
// buttons and a photo-like band, three screens tall, deterministic.
static uint8_t *page(int w, int h) {
  uint8_t *p = malloc((size_t)w * h * 4);
  uint32_t seed = 12345;
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      uint8_t *px = p + ((size_t)y * w + x) * 4;
      int band = (y / 48) % 6;
      seed = seed * 1103515245 + 12345;
      int r = 253, g = 247, b = 255;  // the background
      if (band == 2 && x > 16 && x < w / 2) r = 103, g = 80, b = 164;  // a button
      if (band == 4) r = (x * 3 + y) & 255, g = (x + y * 2) & 255, b = ((seed >> 16) & 63) + 96;  // a picture
      if ((band == 1 || band == 3) && (y % 48) > 14 && (y % 48) < 34 && x > 16 && x < w - 16 && ((x / 3 + y / 5) % 5)
          && ((seed >> 20) & 1))
        r = g = b = 30;  // text
      px[0] = (uint8_t)b, px[1] = (uint8_t)g, px[2] = (uint8_t)r, px[3] = 255;
    }
  }
  return p;
}

// The decoder's picture against the source's own I420 (luma, and both chroma planes: the codec's loss), and back to
// RGB (BT.709 limited range, each chroma sample over its 2x2 block) against the source (what a viewer sees, 4:2:0's loss
// included, which a smoother chroma can even lower): summed squared errors.
static void compare(const AVFrame *f, const uint8_t *bgra, const uint8_t *y420, int w, int h, double *sseY,
                    double *sseC, double *sseRgb) {
  double sy = 0, sc = 0, srgb = 0;
  const uint8_t *u420 = y420 + (size_t)w * h, *v420 = u420 + (size_t)(w / 2) * (h / 2);
  for (int y = 0; y < h / 2; y++) {
    for (int x = 0; x < w / 2; x++) {
      int du = f->data[1][(size_t)y * f->linesize[1] + x] - u420[(size_t)y * (w / 2) + x];
      int dv = f->data[2][(size_t)y * f->linesize[2] + x] - v420[(size_t)y * (w / 2) + x];
      sc += du * du + dv * dv;
    }
  }
  *sseC = sc;
  for (int y = 0; y < h; y++) {
    const uint8_t *Y = f->data[0] + (size_t)y * f->linesize[0];
    const uint8_t *U = f->data[1] + (size_t)(y / 2) * f->linesize[1];
    const uint8_t *V = f->data[2] + (size_t)(y / 2) * f->linesize[2];
    for (int x = 0; x < w; x++) {
      int d = Y[x] - y420[(size_t)y * w + x];
      sy += d * d;
      int c = (Y[x] - 16) * 298, u = U[x / 2] - 128, v = V[x / 2] - 128;  // 255/219 and 255/224 in 8.8
      int r = clamp((c + 459 * v + 128) >> 8), g = clamp((c - 55 * u - 136 * v + 128) >> 8),
          b = clamp((c + 541 * u + 128) >> 8);
      const uint8_t *s = bgra + ((size_t)y * w + x) * 4;
      int dr = r - s[2], dg = g - s[1], db = b - s[0];
      srgb += dr * dr + dg * dg + db * db;
    }
  }
  *sseY = sy;
  *sseRgb = srgb;
}

typedef struct {
  char tag[32];
  int n;
  double conv[4096], enc[4096], firstMs, lastMs, bytes, sseY, sseYuv, sseRgb, psnrYMin, psnrRgbMin;
  int keys;
} Stat;

static int cmpd(const void *a, const void *b) {
  double x = *(const double *)a, y = *(const double *)b;
  return x < y ? -1 : x > y;
}

static double pct(double *v, int n, double p) {
  if (!n) return 0;
  double s[4096];
  memcpy(s, v, n * sizeof *v);
  qsort(s, n, sizeof *s, cmpd);
  int i = (int)(p * (n - 1) + 0.5);
  return s[i];
}

// Whether an Annex B unit has an SPS (7), a PPS (8) and an IDR slice (5), in that order.
static int idrWithParams(const uint8_t *p, size_t n) {
  int seen = 0;
  for (size_t i = 0; i + 3 < n; i++) {
    if (p[i] == 0 && p[i + 1] == 0 && p[i + 2] == 1) {
      int t = p[i + 3] & 31;
      if (t == 7 && seen == 0) seen = 1;
      else if (t == 8 && seen == 1) seen = 2;
      else if (t == 5 && seen == 2) return 1;
    }
  }
  return 0;
}

int main(int argc, char **argv) {
  int self = argc > 1 && !strcmp(argv[1], "--selftest");
  if (argc < 5 && !self) {
    fprintf(stderr, "usage: h264enc_bench SEQ WIDTH HEIGHT KBPS [--csv] | --selftest\n");
    return 2;
  }
  int w = self ? 368 : atoi(argv[2]), h = self ? 640 : atoi(argv[3]), kbps = self ? 2000 : atoi(argv[4]), csv = 0;
  for (int i = 5; i < argc; i++) {
    if (!strcmp(argv[i], "--csv")) csv = 1;
  }
  double minPsnr = envInt("H264ENC_MIN_PSNR", 41);  // without oh264SetRate a refined still frame has 39.6
  FILE *seq = NULL;
  uint8_t *tall = NULL;
  int fails = 0;
  if (self) {
    tall = page(w, h * 3);
    // the conversion against the reference, both pixel orders, rows with padding
    int stride = w * 4 + 64;
    uint8_t *src = malloc((size_t)stride * h), *a = malloc((size_t)w * h * 3 / 2);
    Encoder probe = {.w = w, .h = h, .yuv = malloc((size_t)w * h * 3 / 2), .sums = malloc((size_t)w * 6)};
    uint32_t seed = 7;
    for (size_t i = 0; i < (size_t)stride * h; i++) src[i] = (uint8_t)((seed = seed * 1103515245 + 12345) >> 16);
    for (int bgra = 0; bgra < 2; bgra++) {
      refI420(a, src, w, h, stride, bgra);
      toI420(&probe, src, stride, bgra);
      if (memcmp(a, probe.yuv, (size_t)w * h * 3 / 2)) {
        fprintf(stderr, "toI420 (%s) differs from the reference\n", bgra ? "BGRA" : "RGBA");
        fails++;
      }
    }
    free(src), free(a), free(probe.yuv), free(probe.sums);
    // the peak nativeOpen sets is 6x the rate: it must still open, with a keyframe that decodes, at the top rates
    const int pw = 822, ph = 1782, rates[] = {20000, 100000};
    uint8_t *phone = page(pw, ph);
    for (int r = 0; r < 2; r++) {
      Encoder *t = (Encoder *)Java_dev_apksim_video_H264Encoder_nativeOpen(NULL, NULL, pw, ph, rates[r]);
      if (!t) {
        fprintf(stderr, "no encoder at %dx%d, %d kbps\n", pw, ph, rates[r]);
        fails++;
        continue;
      }
      toI420(t, phone, pw * 4, 1);
      size_t n = encodeFrame(t, 0, 1);
      const AVCodec *c = avcodec_find_decoder(AV_CODEC_ID_H264);
      AVCodecContext *d = c ? avcodec_alloc_context3(c) : NULL;
      AVPacket *k = av_packet_alloc();
      AVFrame *f = av_frame_alloc();
      int ok = n > 1 && t->out[0] == 1 && idrWithParams(t->out + 1, n - 1) && d && k && f
               && avcodec_open2(d, c, NULL) >= 0;
      if (ok) {
        k->data = t->out + 1;
        k->size = (int)(n - 1);
        ok = avcodec_send_packet(d, k) >= 0 && avcodec_send_packet(d, NULL) >= 0 && avcodec_receive_frame(d, f) >= 0
             && f->width == pw && f->height == ph;
      }
      if (!ok) {
        fprintf(stderr, "%dx%d at %d kbps: no keyframe that decodes\n", pw, ph, rates[r]);
        fails++;
      }
      av_frame_free(&f), av_packet_free(&k), avcodec_free_context(&d);
      Java_dev_apksim_video_H264Encoder_nativeClose(NULL, NULL, (jlong)t);
    }
    // Live adaptive bitrate: 4000 -> 16000 -> 1000 -> 16000 in place without reopening or forcing a keyframe.
    Encoder *ad = (Encoder *)Java_dev_apksim_video_H264Encoder_nativeOpen(NULL, NULL, pw, ph, 4000);
    if (!ad) {
      fprintf(stderr, "no encoder for adaptive bitrate selftest\n");
      fails++;
    } else {
      toI420(ad, phone, pw * 4, 1);
      size_t n0 = encodeFrame(ad, 0, 1);
      const int steps[] = {16000, 1000, 16000};
      int ok = n0 > 1 && ad->out[0] == 1;
      for (int s = 0; s < 3 && ok; s++) {
        jboolean set = Java_dev_apksim_video_H264Encoder_nativeSetBitrate(NULL, NULL, (jlong)ad, steps[s]);
        size_t n = encodeFrame(ad, (long long)(s + 1) * 100000, 0);
        if (!set || n <= 1 || ad->out[0] != 0) ok = 0;
      }
      if (!ok) {
        fprintf(stderr, "live nativeSetBitrate 4000->16000->1000->16000 failed\n");
        fails++;
      }
      Java_dev_apksim_video_H264Encoder_nativeClose(NULL, NULL, (jlong)ad);
    }
    free(phone);
  } else if (!(seq = fopen(argv[1], "r"))) {
    return perror(argv[1]), 2;
  }
  Encoder *e = (Encoder *)Java_dev_apksim_video_H264Encoder_nativeOpen(NULL, NULL, w, h, kbps);
  if (!e) return fprintf(stderr, "no encoder\n"), 1;
  const AVCodec *codec = avcodec_find_decoder(AV_CODEC_ID_H264);
  AVCodecContext *dec = codec ? avcodec_alloc_context3(codec) : NULL;
  if (!dec) return fprintf(stderr, "no decoder\n"), 1;
  dec->thread_count = 1;
  dec->flags |= AV_CODEC_FLAG_LOW_DELAY;
  if (avcodec_open2(dec, codec, NULL) < 0) return fprintf(stderr, "no decoder\n"), 1;
  AVPacket *pkt = av_packet_alloc();
  AVFrame *frame = av_frame_alloc();
  size_t size = (size_t)w * h * 4;
  uint8_t *bgra = malloc(size), *y420 = malloc((size_t)w * h * 3 / 2);
  char path[4096], lastPath[4096] = "", tag[32];
  double ms;
  int key, count = 0;
  static Stat stats[16];
  int nstats = 0;
  if (csv) printf("i,tag,ms,key,idr,conv_ms,enc_ms,bytes,psnr_y,psnr_yuv,psnr_rgb\n");
  while (1) {
    if (self) {
      // a keyframe and two refinements of the first screen; a scroll of 8 px a frame at 120 fps; two refinements of
      // where it stops; a keyframe asked for on that still screen
      static const double t0 = 1.7658e12;
      int i = count, motion = 60, off;
      if (i == 0) ms = t0, key = 1, off = 0, strcpy(tag, "first");
      else if (i <= 2) ms = t0 + 120 * i, key = 0, off = 0, strcpy(tag, i == 1 ? "refine1" : "refine2");
      else if (i < 3 + motion) ms = t0 + 1000 + (i - 3) * 1000.0 / 120, key = 0, off = (i - 2) * 8, strcpy(tag, "motion");
      else if (i < 5 + motion) {
        ms = t0 + 1000 + (motion - 1) * 1000.0 / 120 + 120 * (i - 2 - motion), key = 0, off = motion * 8;
        strcpy(tag, i == 3 + motion ? "refine1" : "refine2");
      } else if (i == 5 + motion) ms = t0 + 3000 + motion * 10, key = 1, off = motion * 8, strcpy(tag, "key");
      else break;
      memcpy(bgra, tall + (size_t)off * w * 4, size);
    } else {
      if (fscanf(seq, "%4095s %lf %d %31s", path, &ms, &key, tag) != 4) break;
      if (strcmp(path, lastPath)) {
        FILE *f = fopen(path, "rb");
        if (!f || fread(bgra, 1, size, f) != size) return fprintf(stderr, "%s: not %zu bytes\n", path, size), 2;
        fclose(f);
        strcpy(lastPath, path);
      }
    }
    double t0 = now();
    toI420(e, bgra, w * 4, 1);
    double t1 = now();
    size_t n = encodeFrame(e, (long long)(ms * 1000), key);
    double t2 = now();
    memcpy(y420, e->yuv, (size_t)w * h * 3 / 2);
    if (!n) {
      fprintf(stderr, "frame %d (%s): no output\n", count, tag);
      fails++;
      count++;
      continue;
    }
    int idr = e->out[0] == 1;
    if (key && !(idr && idrWithParams(e->out + 1, n - 1))) {
      fprintf(stderr, "frame %d (%s): asked for a keyframe, got no IDR with SPS and PPS\n", count, tag);
      fails++;
    }
    if (idr && !key) {
      fprintf(stderr, "frame %d (%s): a keyframe nobody asked for\n", count, tag);
      fails++;
    }
    pkt->data = e->out + 1;
    pkt->size = (int)(n - 1);
    pkt->pts = count;
    double py = 0, pyuv = 0, prgb = 0;
    if (avcodec_send_packet(dec, pkt) < 0 || avcodec_receive_frame(dec, frame) < 0 || frame->pts != count
        || frame->width != w || frame->height != h) {
      fprintf(stderr, "frame %d (%s): did not decode at once\n", count, tag);
      fails++;
    } else {
      double sy, sc, srgb;
      compare(frame, bgra, y420, w, h, &sy, &sc, &srgb);
      py = psnr(sy, (double)w * h);
      pyuv = psnr(sy + sc, (double)w * h * 3 / 2);
      prgb = psnr(srgb, 3.0 * w * h);
      av_frame_unref(frame);
    }
    if (self && (idr || !strcmp(tag, "refine2")) && py < minPsnr) {
      fprintf(stderr, "frame %d (%s): PSNR %.1f dB, under %.0f\n", count, tag, py, minPsnr);
      fails++;
    }
    if (csv) {
      printf("%d,%s,%.0f,%d,%d,%.3f,%.3f,%zu,%.2f,%.2f,%.2f\n", count, tag, ms, key, idr, t1 - t0, t2 - t1, n - 1, py,
             pyuv, prgb);
    }
    Stat *s = NULL;
    for (int i = 0; i < nstats; i++) if (!strcmp(stats[i].tag, tag)) s = &stats[i];
    if (!s && nstats < 16) {
      s = &stats[nstats++];
      strcpy(s->tag, tag);
      s->psnrYMin = s->psnrRgbMin = 99;
      s->firstMs = ms;
    }
    if (s && s->n < 4096) {
      s->conv[s->n] = t1 - t0;
      s->enc[s->n] = t2 - t1;
      s->n++;
      s->bytes += n - 1;
      s->lastMs = ms;
      s->keys += idr;
      // averaged as mean squared error, so one bad frame shows
      s->sseY += py >= 99 ? 0 : 255.0 * 255.0 / pow(10, py / 10);
      s->sseYuv += pyuv >= 99 ? 0 : 255.0 * 255.0 / pow(10, pyuv / 10);
      s->sseRgb += prgb >= 99 ? 0 : 255.0 * 255.0 / pow(10, prgb / 10);
      if (py < s->psnrYMin) s->psnrYMin = py;
      if (prgb < s->psnrRgbMin) s->psnrRgbMin = prgb;
    }
    count++;
  }
  for (int i = 0; i < nstats; i++) {
    Stat *s = &stats[i];
    double my = s->sseY / s->n, myuv = s->sseYuv / s->n, mr = s->sseRgb / s->n;
    double rate = s->n > 1 ? s->bytes * 8 / ((s->lastMs - s->firstMs) / (s->n - 1) * s->n) / 1000 : 0;
    fprintf(csv ? stderr : stdout,
            "%-8s n %3d idr %2d  rate %5.2f Mbps  conv p50 %.2f p95 %.2f  enc p50 %.2f p95 %.2f ms  bytes avg %7.0f  "
            "psnr-y %.2f (min %.2f)  psnr-yuv %.2f  psnr-rgb %.2f (min %.2f)\n",
            s->tag, s->n, s->keys, rate, pct(s->conv, s->n, .5), pct(s->conv, s->n, .95), pct(s->enc, s->n, .5),
            pct(s->enc, s->n, .95), s->bytes / s->n, my ? 10 * log10(255.0 * 255.0 / my) : 99, s->psnrYMin,
            myuv ? 10 * log10(255.0 * 255.0 / myuv) : 99, mr ? 10 * log10(255.0 * 255.0 / mr) : 99, s->psnrRgbMin);
  }
  Java_dev_apksim_video_H264Encoder_nativeClose(NULL, NULL, (jlong)e);
  if (self) printf("h264enc selftest: %s\n", fails ? "FAILED" : "ok");
  return fails ? 1 : 0;
}
