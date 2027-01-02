// The plugin "video": runtime/media_decoder.h over FFmpeg's libavcodec and libswscale, linked statically with their symbols private. Only the
// decoders that build.py was asked for are in it. The approach is that of native/linux/avdecoder_linux.c, apksim's for Android.
//
// What is decoded is other people's content: sizes are bounded here, and damaged input is an error of `send`, not of the process.
#include "media_decoder.h"

#include <errno.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

#include <libavcodec/avcodec.h>
#include <libavutil/channel_layout.h>
#include <libavutil/frame.h>
#include <libavutil/imgutils.h>
#include <libavutil/log.h>
#include <libavutil/opt.h>
#include <libavutil/pixdesc.h>
#include <libswscale/swscale.h>

enum {
  MOST_PIXELS = 4096 * 2304,  // as phones play: 14 MB a picture, and a decoder keeps up to 17
  MOST_BYTES = 32 << 20,      // of one picture's data
  MOST_CONFIG = 1 << 20,
  MOST_WAITING = 64,          // pictures that `send` had to take out to make room
  MOST_CHANNELS = 8,
  MOST_FRAMES = 1 << 16,      // of one packet of sound
  SCALERS = 4,
};
#define CODE(s) ((uint32_t)(s)[0] << 24 | (uint32_t)(s)[1] << 16 | (uint32_t)(s)[2] << 8 | (uint32_t)(s)[3])

struct ApxDecoder {
  AVCodecContext *ctx;
  AVPacket *packet;
  AVFrame *frame, *waiting[MOST_WAITING];
  int count, ended;
  float *samples;
};

static const AVCodec *codec_of(uint32_t code) {
  enum AVCodecID id = code == CODE("avc1") || code == CODE("avc3") ? AV_CODEC_ID_H264
      : code == CODE("hvc1") || code == CODE("hev1") || code == CODE("dvh1") || code == CODE("dvhe") ? AV_CODEC_ID_HEVC
      : code == CODE("vp09") ? AV_CODEC_ID_VP9
      : code == CODE("mp4a") ? AV_CODEC_ID_AAC
      : code == CODE(".mp3") ? AV_CODEC_ID_MP3 : AV_CODEC_ID_NONE;
  return id == AV_CODEC_ID_NONE ? NULL : avcodec_find_decoder(id);
}
static int can(uint32_t code) { return codec_of(code) != NULL; }

static void forget(ApxDecoder *d) {
  for (int i = 0; i < d->count; i++) av_frame_free(&d->waiting[i]);
  d->count = 0;
}
static void close_decoder(ApxDecoder *d) {
  if (!d) return;
  forget(d);
  avcodec_free_context(&d->ctx);
  av_packet_free(&d->packet);
  av_frame_free(&d->frame);
  free(d->samples);
  free(d);
}
static ApxDecoder *open_decoder(const ApxDecoderSetup *s) {
  const AVCodec *codec = s ? codec_of(s->codec) : NULL;
  if (!codec || s->configSize > MOST_CONFIG) return NULL;
  ApxDecoder *d = calloc(1, sizeof *d);
  if (!d) return NULL;
  d->ctx = avcodec_alloc_context3(codec);
  d->packet = av_packet_alloc();
  d->frame = av_frame_alloc();
  if (!d->ctx || !d->packet || !d->frame) goto fail;
  AVCodecContext *c = d->ctx;
  c->thread_count = 1;  // the caller has a thread for it, and under emulation more of them are slower
  c->flags |= AV_CODEC_FLAG_UNALIGNED;  // else what a stream cuts off on the left stays in part, or no picture comes: `convert` takes any place
  c->max_pixels = MOST_PIXELS;
  c->max_samples = MOST_FRAMES;
  if (s->reorder > 0 && s->reorder <= 16) c->has_b_frames = s->reorder;
  if (codec->type == AVMEDIA_TYPE_AUDIO && !s->config) {
    if (s->rate > 0) c->sample_rate = s->rate;
    if (s->channels > 0 && s->channels <= MOST_CHANNELS) av_channel_layout_default(&c->ch_layout, s->channels);
  }
  if (s->config && s->configSize) {
    c->extradata = av_mallocz(s->configSize + AV_INPUT_BUFFER_PADDING_SIZE);
    if (!c->extradata) goto fail;
    memcpy(c->extradata, s->config, s->configSize);
    c->extradata_size = (int)s->configSize;
  }
  if (avcodec_open2(c, codec, NULL) < 0) goto fail;
  return d;
fail:
  close_decoder(d);
  return NULL;
}
static void reset(ApxDecoder *d) {
  forget(d);
  avcodec_flush_buffers(d->ctx);
  d->ended = 0;
}
static int pull(ApxDecoder *d) {  // one that is finished, out of the decoder; 0: none
  if (d->count >= MOST_WAITING || avcodec_receive_frame(d->ctx, d->frame) < 0) return 0;
  AVFrame *f = av_frame_alloc();
  if (!f) return 0;
  av_frame_move_ref(f, d->frame);
  d->waiting[d->count++] = f;
  return 1;
}
static int give(ApxDecoder *d, const AVPacket *p) {
  int r = avcodec_send_packet(d->ctx, p);
  while (r == AVERROR(EAGAIN) && pull(d)) r = avcodec_send_packet(d->ctx, p);
  return r;
}
static int send_bytes(ApxDecoder *d, const uint8_t *bytes, size_t n, int64_t tag, int spare) {
  if (!n) {
    if (d->ended) return 0;
    d->ended = 1;
    int r = give(d, NULL);
    return r < 0 && r != AVERROR_EOF ? -1 : 0;
  }
  if (d->ended || !bytes || n > MOST_BYTES) return -1;
  if (av_new_packet(d->packet, (int)n) < 0) return -1;  // a copy with room behind it, as the decoders read past the end
  memcpy(d->packet->data, bytes, n);
  d->packet->pts = tag;
  // What HEVC calls a picture that no other needs may be needed by those of higher temporal layers: there none is left out.
  d->ctx->skip_frame = spare && d->ctx->codec_id != AV_CODEC_ID_HEVC ? AVDISCARD_NONREF : AVDISCARD_DEFAULT;
  int r = give(d, d->packet);
  av_packet_unref(d->packet);
  return r < 0 ? -1 : 0;
}
static AVFrame *next(ApxDecoder *d) {
  if (!d->count && !pull(d)) return NULL;
  AVFrame *f = d->waiting[0];
  memmove(d->waiting, d->waiting + 1, (size_t)--d->count * sizeof *d->waiting);
  return f;
}

// ---- Pictures ----
static int full_range(const AVFrame *f) {
  if (f->color_range == AVCOL_RANGE_JPEG || f->format == AV_PIX_FMT_YUVJ420P || f->format == AV_PIX_FMT_YUVJ422P || f->format == AV_PIX_FMT_YUVJ444P) return 1;
  return f->color_range == AVCOL_RANGE_MPEG ? 0 : -1;
}
static ApxPicture *picture(ApxDecoder *d, ApxPictureInfo *info) {
  AVFrame *f;
  while ((f = next(d))) {
    const AVPixFmtDescriptor *p = av_pix_fmt_desc_get(f->format);
    if (f->width > 0 && f->height > 0 && p) {
      *info = (ApxPictureInfo){f->pts, f->width, f->height, p->comp[0].depth, full_range(f), f->color_primaries, f->color_trc, f->colorspace};
      return (ApxPicture *)f;
    }
    av_frame_free(&f);
  }
  return NULL;
}
static void drop(ApxPicture *p) {
  AVFrame *f = (AVFrame *)p;
  av_frame_free(&f);
}

// A scaler takes long to make, and is for one thread at a time: whoever needs one takes it out, and puts it back.
typedef struct { int sw, sh, sf, dw, dh, df, matrix, full, to; } Key;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static struct { Key key; struct SwsContext *sws; } idle[SCALERS];  // the last one used first
static struct SwsContext *take(const Key *k) {
  struct SwsContext *s = NULL;
  pthread_mutex_lock(&lock);
  for (int i = 0; i < SCALERS && !s; i++) {
    if (!idle[i].sws || memcmp(&idle[i].key, k, sizeof *k)) continue;
    s = idle[i].sws;
    memmove(idle + i, idle + i + 1, (size_t)(SCALERS - 1 - i) * sizeof *idle);
    idle[SCALERS - 1].sws = NULL;
  }
  pthread_mutex_unlock(&lock);
  if (s) return s;
  // The ranges are there from the beginning: by them it is decided whether planes of one size are only copied.
  if (!(s = sws_alloc_context())) return NULL;
  if (av_opt_set_int(s, "srcw", k->sw, 0) < 0 || av_opt_set_int(s, "srch", k->sh, 0) < 0 || av_opt_set_int(s, "src_format", k->sf, 0) < 0 ||
      av_opt_set_int(s, "dstw", k->dw, 0) < 0 || av_opt_set_int(s, "dsth", k->dh, 0) < 0 || av_opt_set_int(s, "dst_format", k->df, 0) < 0 ||
      av_opt_set_int(s, "src_range", k->full, 0) < 0 || av_opt_set_int(s, "dst_range", k->to, 0) < 0 ||
      av_opt_set_int(s, "sws_flags", SWS_BILINEAR | SWS_ACCURATE_RND, 0) < 0 || sws_init_context(s, NULL, NULL) < 0) {
    sws_freeContext(s);
    return NULL;
  }
  const int *from = sws_getCoefficients(k->matrix);
  // Two planes keep the picture's own matrix, only the range may change.
  sws_setColorspaceDetails(s, from, k->full, k->df == AV_PIX_FMT_BGRA ? sws_getCoefficients(SWS_CS_DEFAULT) : from, k->to, 0, 1 << 16, 1 << 16);
  return s;
}
static void put(const Key *k, struct SwsContext *s) {
  pthread_mutex_lock(&lock);
  struct SwsContext *last = idle[SCALERS - 1].sws;
  memmove(idle + 1, idle, (SCALERS - 1) * sizeof *idle);
  idle[0].key = *k;
  idle[0].sws = s;
  pthread_mutex_unlock(&lock);
  sws_freeContext(last);
}
// Room for what the scaler writes: its fast loops write whole vectors, for which a line of the caller's may have no room.
#ifdef APX_TEST_GUARD  // for tests/video.py: each plane ends where nobody may write
#include <sys/mman.h>
#include <unistd.h>
static void unmap(void *mapped, uint8_t *data) { munmap(data, (size_t)(uintptr_t)mapped); }
static int room(AVFrame *f) {
  size_t page = (size_t)sysconf(_SC_PAGESIZE);
  for (int i = 0; i < av_pix_fmt_count_planes(f->format); i++) {
    f->linesize[i] = FFALIGN(av_image_get_linesize(f->format, f->width, i), 64);
    size_t n = (size_t)f->linesize[i] * (size_t)(i ? (f->height + 1) / 2 : f->height), size = (n + page - 1) / page * page;
    uint8_t *all = mmap(NULL, size + page, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (all == MAP_FAILED || mprotect(all + size, page, PROT_NONE)) abort();
    if (!(f->buf[i] = av_buffer_create(all, size, unmap, (void *)(uintptr_t)(size + page), 0))) abort();
    f->data[i] = all + size - n;
  }
  return 1;
}
#else
static int room(AVFrame *f) { return av_frame_get_buffer(f, 64) >= 0; }
#endif
static int convert(ApxPicture *p, const ApxPictureTarget *t) {
  if (!p || !t || t->width <= 0 || t->height <= 0 || t->width > 16384 || t->height > 16384 || (int64_t)t->width * t->height > 4 * (int64_t)MOST_PIXELS) return 0;
  int two = 1, bytes = 1, to = 0;
  enum AVPixelFormat format;
  if (t->format == CODE("BGRA")) format = AV_PIX_FMT_BGRA, two = 0, bytes = 4, to = 1;
  else if (t->format == CODE("420v")) format = AV_PIX_FMT_NV12;
  else if (t->format == CODE("420f")) format = AV_PIX_FMT_NV12, to = 1;
  else if (t->format == CODE("x420")) format = AV_PIX_FMT_P010LE, bytes = 2;
  else return 0;
  size_t line = (size_t)t->width * (size_t)bytes, second = (size_t)((t->width + 1) / 2 * 2 * bytes);
  if (!t->plane[0] || t->row[0] < line || t->row[0] > INT32_MAX || (two && (!t->plane[1] || t->row[1] < second || t->row[1] > INT32_MAX))) return 0;
  AVFrame *f = av_frame_clone((AVFrame *)p);
  if (!f) return 0;
  int ok = 0, all = f->width;
  if (t->w) {
    if (t->x < 0 || t->y < 0 || t->w < 0 || t->h <= 0 || t->x > f->width - t->w || t->y > f->height - t->h) goto done;
    // On whole pairs, where the colours have half the size.
    f->crop_left = (size_t)(t->x & ~1);
    f->crop_top = (size_t)(t->y & ~1);
    f->crop_right = (size_t)(f->width - (t->x & ~1) - t->w);
    f->crop_bottom = (size_t)(f->height - (t->y & ~1) - t->h);
    if (av_frame_apply_cropping(f, AV_FRAME_CROP_UNALIGNED) < 0) goto done;
  }
  int full = full_range(f), matrix = f->colorspace;
  if (full < 0) full = t->full > 0;
  if (matrix == AVCOL_SPC_UNSPECIFIED || matrix == AVCOL_SPC_RESERVED) matrix = t->matrix;
  if (matrix < 0 || matrix > AVCOL_SPC_BT2020_CL) matrix = AVCOL_SPC_SMPTE170M;
  // Of P010 the loops that only copy leave out the last colours of an odd line. They have a point more to do then, which the decoder's lines have.
  int wide = t->width;
  if (format == AV_PIX_FMT_P010LE && wide & 1 && wide == f->width && t->height == f->height &&
      ((t->w && (t->x & ~1) + wide < all) || f->linesize[0] >= (all + 1) * av_pix_fmt_desc_get(f->format)->comp[0].step)) f->width = ++wide;
  Key k;
  memset(&k, 0, sizeof k);  // it is compared byte by byte
  k = (Key){f->width, f->height, f->format, wide, t->height, format, matrix, full, to};
  AVFrame *whole = av_frame_alloc();
  struct SwsContext *s = whole ? take(&k) : NULL;
  if (s) {
    whole->format = format;
    whole->width = wide;
    whole->height = t->height;
    int there = room(whole);
    for (int i = 0; there && i < AV_NUM_DATA_POINTERS && whole->buf[i]; i++) memset(whole->buf[i]->data, 0, whole->buf[i]->size);  // no picture has what somebody else left in memory
    if (there && sws_scale(s, (const uint8_t *const *)f->data, f->linesize, 0, f->height, whole->data, whole->linesize) == t->height) {
      av_image_copy_plane(t->plane[0], (int)t->row[0], whole->data[0], whole->linesize[0], (int)line, t->height);
      if (two) av_image_copy_plane(t->plane[1], (int)t->row[1], whole->data[1], whole->linesize[1], (int)second, (t->height + 1) / 2);
      ok = 1;
    }
    put(&k, s);
  }
  av_frame_free(&whole);
done:
  av_frame_free(&f);
  return ok;
}

// ---- Sound ----
static float sample(const AVFrame *f, int channel, int i) {
  int apart = av_sample_fmt_is_planar(f->format), at = apart ? i : i * f->ch_layout.nb_channels + channel;
  const uint8_t *p = f->extended_data[apart ? channel : 0];
  switch (av_get_packed_sample_fmt(f->format)) {
    case AV_SAMPLE_FMT_FLT: return ((const float *)p)[at];
    case AV_SAMPLE_FMT_S16: return ((const int16_t *)p)[at] / 32768.0f;
    case AV_SAMPLE_FMT_S32: return (float)(((const int32_t *)p)[at] / 2147483648.0);
    default: return 0;
  }
}
static int sound(ApxDecoder *d, ApxSound *out) {
  AVFrame *f;
  while ((f = next(d))) {
    int channels = f->ch_layout.nb_channels, frames = f->nb_samples, fine = 0;
    if (channels > 0 && channels <= MOST_CHANNELS && frames > 0 && frames <= MOST_FRAMES && f->sample_rate > 0) {
      float *to = realloc(d->samples, (size_t)channels * (size_t)frames * sizeof *to);
      if (to) {
        d->samples = to;
        for (int i = 0; i < frames; i++)
          for (int c = 0; c < channels; c++) *to++ = sample(f, c, i);
        *out = (ApxSound){f->pts, f->sample_rate, channels, frames, d->samples};
        fine = 1;
      }
    }
    av_frame_free(&f);
    if (fine) return 1;
  }
  return 0;
}

#ifndef APX_DECODERS
#error "build.py says which decoders are in it"
#endif
static const ApxMediaDecoder table = {APX_MEDIA_DECODER_VERSION, "FFmpeg " APX_FFMPEG ": " APX_DECODERS, can, open_decoder, close_decoder, reset, send_bytes, picture, sound, drop, convert};
__attribute__((visibility("default"))) const ApxMediaDecoder *apx_media_decoder_table(int version);
const ApxMediaDecoder *apx_media_decoder_table(int version) {
  if (version != APX_MEDIA_DECODER_VERSION) return NULL;
  av_log_set_level(AV_LOG_QUIET);  // damaged streams would fill the app's log; the runner says once that something was wrong
  return &table;
}
