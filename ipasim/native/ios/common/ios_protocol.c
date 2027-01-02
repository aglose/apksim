// Shared loopback --control TCP server and binary FrameStream engine for iOS runners.
// Matches runtime/src/main/java/dev/apksim/Control.java and FrameStream.java byte-for-byte.
#include "ios_protocol.h"
#include "ios_encoder.h"

#include <arpa/inet.h>
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

#define APKSIM_MAX_QUEUED 30
#define APKSIM_REFINE_MS 120
#define APKSIM_REFINES 2
#define APKSIM_MAX_FAILURES 5
#define APKSIM_RETRY_MS 200
#define APKSIM_MAX_LINE_LEN (256 * 1024)
#define APKSIM_CTRL_BUF_SZ 4096
#define APKSIM_DESTROY_WAIT_MS 4000  // under the 5 s Session gives a runner to quit

// ---- Clocks & Helpers ----

int64_t apksim_epoch_micros(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_REALTIME, &ts) == 0) {
    return (int64_t)ts.tv_sec * 1000000LL + (int64_t)(ts.tv_nsec / 1000);
  }
  struct timeval tv;
  gettimeofday(&tv, NULL);
  return (int64_t)tv.tv_sec * 1000000LL + (int64_t)tv.tv_usec;
}

int64_t apksim_mono_nanos(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (int64_t)ts.tv_sec * 1000000000LL + (int64_t)ts.tv_nsec;
}

static struct timespec realtime_after_ms(int64_t ms) {
  struct timespec ts;
  clock_gettime(CLOCK_REALTIME, &ts);
  if (ms < 1) ms = 1;
  ts.tv_sec += (time_t)(ms / 1000);
  ts.tv_nsec += (long)((ms % 1000) * 1000000LL);
  if (ts.tv_nsec >= 1000000000L) {
    ts.tv_sec += 1;
    ts.tv_nsec -= 1000000000L;
  }
  return ts;
}

static inline void write_be32(uint8_t *p, uint32_t v) {
  p[0] = (uint8_t)((v >> 24) & 0xffu);
  p[1] = (uint8_t)((v >> 16) & 0xffu);
  p[2] = (uint8_t)((v >> 8) & 0xffu);
  p[3] = (uint8_t)(v & 0xffu);
}

static inline void write_be64(uint8_t *p, uint64_t v) {
  write_be32(p, (uint32_t)(v >> 32));
  write_be32(p + 4, (uint32_t)(v & 0xffffffffu));
}

// For a non-blocking fd (accept_loop). Gives up once the server stops, so a client that no longer reads its replies does
// not hold apksim_server_destroy() up forever.
static int send_all(int fd, const _Atomic bool *running_flag, const void *buf, size_t len) {
  const uint8_t *p = (const uint8_t *)buf;
  size_t off = 0;
  while (off < len) {
#ifdef MSG_NOSIGNAL
    ssize_t n = send(fd, p + off, len - off, MSG_NOSIGNAL);
#else
    ssize_t n = send(fd, p + off, len - off, 0);
#endif
    if (n < 0) {
      if (errno == EINTR) continue;
      if (errno == EAGAIN || errno == EWOULDBLOCK) {
        if (!atomic_load(running_flag)) return -1;
        struct pollfd pfd = {fd, POLLOUT, 0};
        if (poll(&pfd, 1, 100) < 0 && errno != EINTR) return -1;
        continue;
      }
      return -1;
    }
    if (n == 0) return -1;
    off += (size_t)n;
  }
  return 0;
}

static int mkdir_p(const char *path, mode_t mode) {
  char tmp[1024];
  size_t len = strlen(path);
  if (len == 0 || len >= sizeof(tmp)) return -1;
  memcpy(tmp, path, len + 1);
  for (char *p = tmp + 1; *p; p++) {
    if (*p == '/') {
      *p = '\0';
      if (mkdir(tmp, mode) != 0 && errno != EEXIST) return -1;
      *p = '/';
    }
  }
  if (mkdir(tmp, mode) != 0 && errno != EEXIST) return -1;
  return 0;
}

static bool write_text_file(const char *path, const char *text) {
  int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
  if (fd < 0) return false;
  size_t len = strlen(text);
  size_t off = 0;
  bool ok = true;
  while (off < len) {
    ssize_t w = write(fd, text + off, len - off);
    if (w < 0) {
      if (errno == EINTR) continue;
      ok = false;
      break;
    }
    off += (size_t)w;
  }
  if (close(fd) != 0) ok = false;
  return ok;
}

// Not isspace(): in macOS UTF-8 locales (an app may call setlocale) that is true for 0x85 and 0xA0, the last bytes of
// characters such as U+00E0, so `type` text lost half a character.
static bool is_space(char c) {
  return c == ' ' || (c >= '\t' && c <= '\r');
}

// Constant-time byte comparison for --control-token-file authentication.
static bool const_time_eq(const char *a, size_t alen, const char *b, size_t blen) {
  if (alen != blen) return false;
  unsigned char diff = 0;
  for (size_t i = 0; i < alen; i++) {
    diff |= (unsigned char)a[i] ^ (unsigned char)b[i];
  }
  return diff == 0;
}

// Matches Control.looksLikeHttp: ^\s*\S+\s+\S+\s+HTTP/\d.*
static bool looks_like_http(const char *line) {
  const char *p = line;
  while (*p && is_space(*p)) p++;
  if (!*p) return false;
  while (*p && !is_space(*p)) p++;  // method
  if (!*p || !is_space(*p)) return false;
  while (*p && is_space(*p)) p++;
  if (!*p) return false;
  while (*p && !is_space(*p)) p++;  // path
  if (!*p || !is_space(*p)) return false;
  while (*p && is_space(*p)) p++;
  return strncmp(p, "HTTP/", 5) == 0 && isdigit((unsigned char)p[5]);
}

char *apksim_sanitize_one_line(const char *src) {
  if (!src) return strdup("null");
  size_t len = strlen(src);
  // Strip leading/trailing whitespace matching Java strip() when line breaks exist.
  bool has_br = false;
  for (size_t i = 0; i < len; i++) {
    if (src[i] == '\n' || src[i] == '\r') {
      has_br = true;
      break;
    }
  }
  if (!has_br) return strdup(src);

  size_t start = 0;
  while (start < len && is_space(src[start])) start++;
  size_t end = len;
  while (end > start && is_space(src[end - 1])) end--;

  // Worst case: every '\n' expands to "; " (2 bytes).
  char *out = (char *)malloc((end - start) * 2 + 1);
  if (!out) return NULL;
  size_t o = 0;
  size_t i = start;
  while (i < end) {
    if (src[i] == '\r' || src[i] == '\n') {
      // Trim whitespace immediately preceding line break.
      while (o > 0 && (out[o - 1] == ' ' || out[o - 1] == '\t')) o--;
      // Consume contiguous whitespace + line breaks.
      while (i < end && (src[i] == '\r' || src[i] == '\n' || src[i] == ' ' || src[i] == '\t')) i++;
      if (i < end) {
        out[o++] = ';';
        out[o++] = ' ';
      }
    } else {
      out[o++] = src[i++];
    }
  }
  out[o] = '\0';
  return out;
}

static char *read_token_file(const char *path) {
  FILE *f = fopen(path, "rb");
  if (!f) {
    fprintf(stderr, "[apksim] cannot open control token file: %s\n", path);
    return NULL;
  }
  char buf[4096];
  size_t n = fread(buf, 1, sizeof(buf) - 1, f);
  fclose(f);
  buf[n] = '\0';

  size_t start = 0;
  while (start < n && is_space(buf[start])) start++;
  size_t end = n;
  while (end > start && is_space(buf[end - 1])) end--;

  size_t tlen = end - start;
  if (tlen < 16) {
    fprintf(stderr, "[apksim] control token in %s must be at least 16 characters\n", path);
    return NULL;
  }
  for (size_t i = start; i < end; i++) {
    if (is_space(buf[i])) {
      fprintf(stderr, "[apksim] control token in %s must not contain whitespace\n", path);
      return NULL;
    }
  }
  char *tok = (char *)malloc(tlen + 1);
  if (!tok) return NULL;
  memcpy(tok, buf + start, tlen);
  tok[tlen] = '\0';
  return tok;
}

// ---- Buffered socket line reader (handles pipelined lines and stream handoff) ----

typedef struct {
  int fd;
  const _Atomic bool *running_flag;
  const _Atomic bool *park_flag;  // set by a handover: stop reading at the end of a line, with nothing lost
  bool drain;                     // park only once everything received has been read
  bool parked;
  uint8_t buf[APKSIM_CTRL_BUF_SZ];
  size_t pos;
  size_t len;
} CtrlReader;

static void ctrl_reader_init(CtrlReader *r, int fd, const _Atomic bool *running_flag, const _Atomic bool *park_flag) {
  r->fd = fd;
  r->running_flag = running_flag;
  r->park_flag = park_flag;
  r->drain = false;
  r->parked = false;
  r->pos = 0;
  r->len = 0;
}

// Reads one '\n'-terminated line (stripping trailing '\r'), returning malloc'd string or NULL on EOF/error/shutdown.
// A longer line is read to its end, but only its first max_len bytes are returned and *truncated is set.
static char *ctrl_reader_readline(CtrlReader *r, size_t max_len, bool *truncated) {
  *truncated = false;
  size_t cap = 256;
  size_t out_len = 0;
  char *out = (char *)malloc(cap);
  if (!out) return NULL;

  for (;;) {
    if (out_len == 0 && !*truncated && r->park_flag && atomic_load(r->park_flag) && (!r->drain || r->pos == r->len)) {
      r->parked = true;
      free(out);
      return NULL;
    }
    while (r->pos < r->len) {
      uint8_t c = r->buf[r->pos++];
      if (c == '\n') {
        if (out_len > 0 && out[out_len - 1] == '\r') out_len--;
        out[out_len] = '\0';
        return out;
      }
      if (out_len < max_len) {
        if (out_len + 1 >= cap) {
          size_t ncap = cap * 2;
          if (ncap > max_len + 1) ncap = max_len + 1;
          char *grown = (char *)realloc(out, ncap);
          if (!grown) {
            free(out);
            return NULL;
          }
          out = grown;
          cap = ncap;
        }
        out[out_len++] = (char)c;
      } else {
        *truncated = true;
      }
    }
    for (;;) {
      if (r->running_flag && !atomic_load(r->running_flag)) {
        free(out);
        return NULL;
      }
      if (out_len == 0 && !*truncated && r->park_flag && atomic_load(r->park_flag)) {
        r->parked = true;
        free(out);
        return NULL;
      }
      struct pollfd pfd;
      pfd.fd = r->fd;
      pfd.events = POLLIN;
      pfd.revents = 0;
      int pr = poll(&pfd, 1, 100);
      if (pr < 0) {
        if (errno == EINTR) continue;
        free(out);
        return NULL;
      }
      if (pr == 0) continue;
      break;
    }
    ssize_t n = recv(r->fd, r->buf, sizeof(r->buf), 0);
    if (n < 0) {
      if (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK) continue;
      free(out);
      return NULL;
    }
    if (n == 0) {
      if (out_len > 0) {
        if (out[out_len - 1] == '\r') out_len--;
        out[out_len] = '\0';
        return out;
      }
      free(out);
      return NULL;
    }
    r->pos = 0;
    r->len = (size_t)n;
  }
}

// ---- Refcounted Encoded Frame & Subscriber ----

typedef struct {
  _Atomic int refcount;
  uint8_t *data;
  size_t len;
  int32_t header_w;
  int32_t header_h;
  int64_t present_micros;
  int32_t encode_micros;
  bool is_key;
} EncodedFrame;

static EncodedFrame *frame_create(uint8_t *owned_data,
                                  size_t len,
                                  int32_t header_w,
                                  int32_t header_h,
                                  int64_t present_micros,
                                  int32_t encode_micros,
                                  bool is_key) {
  EncodedFrame *f = (EncodedFrame *)calloc(1, sizeof(EncodedFrame));
  if (!f) {
    free(owned_data);
    return NULL;
  }
  atomic_init(&f->refcount, 1);
  f->data = owned_data;
  f->len = len;
  f->header_w = header_w;
  f->header_h = header_h;
  f->present_micros = present_micros;
  f->encode_micros = encode_micros;
  f->is_key = is_key;
  return f;
}

static EncodedFrame *frame_retain(EncodedFrame *f) {
  if (f) atomic_fetch_add(&f->refcount, 1);
  return f;
}

static void frame_release(EncodedFrame *f) {
  if (!f) return;
  if (atomic_fetch_sub(&f->refcount, 1) == 1) {
    free(f->data);
    free(f);
  }
}

typedef struct StreamSub {
  _Atomic int refcount;
  struct StreamSub *next;
  ApksimServer *srv;
  int fd;                // owned: closed with the last reference, as the reader thread and sub_close still use it
  bool is_video;         // true for h264, false for jpeg
  char codec[16];        // "h264" or "jpeg"
  bool bars;
  bool still;            // video only: asked for flag-2 PNG stills
  int initial_kbps;

  // Guarded by srv->lock:
  int64_t pace_ns;
  int bitrate_kbps;
  int needs_frame;       // 0: has the current screen, 1: wants it, 2: the encode in progress is for it (a `viewport`
                         // that arrives during that encode sets 1 again, so its frame is not taken for the new size's)
  int view_w;
  int view_h;

  // Guarded by this->lock:
  pthread_mutex_t lock;
  pthread_cond_t cond;
  EncodedFrame *queue[APKSIM_MAX_QUEUED + 2];
  int q_head;
  int q_count;
  EncodedFrame *waiting_still;  // a still frame, sent once the queue is empty
  bool wait_key;
  bool closed;
  bool moved;  // its connection goes on in the process that replaces this one
} StreamSub;

static StreamSub *sub_retain(StreamSub *s) {
  if (s) atomic_fetch_add(&s->refcount, 1);
  return s;
}

static void sub_release(StreamSub *s) {
  if (!s) return;
  if (atomic_fetch_sub(&s->refcount, 1) == 1) {
    for (int i = 0; i < s->q_count; i++) {
      int idx = (s->q_head + i) % (APKSIM_MAX_QUEUED + 2);
      frame_release(s->queue[idx]);
    }
    frame_release(s->waiting_still);
    pthread_cond_destroy(&s->cond);
    pthread_mutex_destroy(&s->lock);
    if (!s->moved) close(s->fd);
    free(s);
  }
}

static void sub_clear_queue_locked(StreamSub *s) {
  for (int i = 0; i < s->q_count; i++) {
    int idx = (s->q_head + i) % (APKSIM_MAX_QUEUED + 2);
    frame_release(s->queue[idx]);
    s->queue[idx] = NULL;
  }
  s->q_head = 0;
  s->q_count = 0;
}

static void sub_push_locked(StreamSub *s, EncodedFrame *f) {
  int idx = (s->q_head + s->q_count) % (APKSIM_MAX_QUEUED + 2);
  s->queue[idx] = frame_retain(f);
  s->q_count++;
}

static EncodedFrame *sub_pop_locked(StreamSub *s) {
  if (s->q_count == 0) return NULL;
  EncodedFrame *f = s->queue[s->q_head];
  s->queue[s->q_head] = NULL;
  s->q_head = (s->q_head + 1) % (APKSIM_MAX_QUEUED + 2);
  s->q_count--;
  return f;
}

// The still that waits for the queue to empty becomes `f` (NULL: none).
static void sub_set_still_locked(StreamSub *s, EncodedFrame *f) {
  EncodedFrame *old = s->waiting_still;
  s->waiting_still = f ? frame_retain(f) : NULL;
  frame_release(old);
}

// What the writer sends next: the queued frames in order, then the waiting still. The caller releases it.
static EncodedFrame *sub_next_locked(StreamSub *s) {
  if (s->q_count > 0) return sub_pop_locked(s);
  EncodedFrame *f = s->waiting_still;
  s->waiting_still = NULL;
  return f;
}

static void sub_close(StreamSub *s) {
  pthread_mutex_lock(&s->lock);
  s->closed = true;
  bool moved = s->moved;
  pthread_cond_broadcast(&s->cond);
  pthread_mutex_unlock(&s->lock);
  if (!moved) shutdown(s->fd, SHUT_RDWR);
}

// ---- Still Frame Job State ----

typedef struct {
  uint8_t *pix;
  int w;
  int h;
  int32_t header_w;
  int32_t header_h;
  int64_t micros;
  uint64_t seq;
} StillJob;

// ---- Server State ----

struct ApksimServer {
  int listen_fd;
  int port;
  char *token;
  ApksimBackend backend;

  char discovery_dir[1024];

  pthread_mutex_t state_lock;
  pthread_cond_t stop_cond;
  bool running;
  _Atomic bool running_flag;
  bool stopped;
  int active_conns;

  _Atomic bool handing_over;
  char *handover;      // guarded by state_lock: the connections given up so far, one line each
  size_t handover_len;

  int api_calls;  // threads inside apksim_server_wait() / apksim_server_stop(), which destroy must outlast

  pthread_t accept_thread;
  bool accept_started;

  pthread_mutex_t active_lock;  // serializes backend.on_stream_active calls
  bool active_reported;

  // FrameStream encoder state (guarded by lock)
  pthread_mutex_t lock;
  pthread_cond_t cond;
  StreamSub *subs;
  int sub_count;

  uint8_t *latest;
  size_t latest_cap;
  int latest_w;
  int latest_h;
  int64_t latest_micros;
  bool fresh;
  bool key_wanted;
  bool wake;
  bool force_repeat;

  uint8_t *last_encoded;
  size_t last_encoded_cap;
  int last_w;
  int last_h;

  int quality;
  int kbps;
  int64_t pace_ns;
  int64_t last_new_ns;
  _Atomic uint64_t video_seq;

  pthread_t encoder_thread;
  bool encoder_started;

  // Settled PNG still thread state (guarded by still_lock)
  pthread_mutex_t still_lock;
  pthread_cond_t still_cond;
  StillJob *still_pending;
  uint8_t *still_last_pix;
  size_t still_last_pix_len;
  int still_last_w;
  int still_last_h;
  uint8_t *still_last_img;
  size_t still_last_img_len;
  int32_t still_last_encode_us;
  pthread_t still_thread;
  bool still_started;
};

// ---- Server Helpers (must be called with srv->lock held) ----

static void recompute_pace_locked(ApksimServer *srv) {
  int64_t pace = 0;
  for (StreamSub *s = srv->subs; s; s = s->next) {
    if (!s->is_video) {
      pace = 0;
      break;
    }
    if (s->pace_ns > pace) pace = s->pace_ns;
  }
  srv->pace_ns = pace;
}

static void recompute_bitrate_locked(ApksimServer *srv) {
  int min_kbps = 0;
  for (StreamSub *s = srv->subs; s; s = s->next) {
    if (s->is_video && s->bitrate_kbps > 0) {
      if (min_kbps == 0 || s->bitrate_kbps < min_kbps) min_kbps = s->bitrate_kbps;
    }
  }
  if (min_kbps > 0) srv->kbps = min_kbps;
}

static bool has_codec_locked(const ApksimServer *srv, bool video) {
  for (const StreamSub *s = srv->subs; s; s = s->next) {
    if (s->is_video == video) return true;
  }
  return false;
}

static bool wants_still_locked(const ApksimServer *srv) {
  for (const StreamSub *s = srv->subs; s; s = s->next) {
    if (s->still) return true;
  }
  return false;
}

static bool any_needs_frame_locked(const ApksimServer *srv) {
  for (const StreamSub *s = srv->subs; s; s = s->next) {
    if (s->needs_frame) return true;
  }
  return false;
}

static bool any_needs_frame_kind_locked(const ApksimServer *srv, bool video) {
  for (const StreamSub *s = srv->subs; s; s = s->next) {
    if (s->is_video == video && s->needs_frame) return true;
  }
  return false;
}

static const char *active_video_codec_locked(const ApksimServer *srv) {
  for (const StreamSub *s = srv->subs; s; s = s->next) {
    if (s->is_video) return s->codec;
  }
  return NULL;
}

static void compute_target_locked(const ApksimServer *srv, int w, int h, int *ew, int *eh, int *ek) {
  int vw = 0, vh = 0;
  for (const StreamSub *s = srv->subs; s; s = s->next) {
    if (s->view_w <= 0 || s->view_h <= 0) {
      *ew = w;
      *eh = h;
      *ek = 1;
      return;
    }
    if (s->view_w > vw) vw = s->view_w;
    if (s->view_h > vh) vh = s->view_h;
  }
  if (vw <= 0 || vh <= 0 || w <= 0 || h <= 0) {
    *ew = w;
    *eh = h;
    *ek = 1;
    return;
  }
  double fx = (double)vw / (double)w;
  double fy = (double)vh / (double)h;
  double f = fx < fy ? fx : fy;
  if (f <= 0.0) {
    *ew = w;
    *eh = h;
    *ek = 1;
    return;
  }
  int k = (int)floor(1.05 / f);
  if (k > 16) k = 16;
  if (k < 2 || w / k < 2 || h / k < 2) {
    *ew = w;
    *eh = h;
    *ek = 1;
    return;
  }
  *ew = (w / k) & ~1;
  *eh = (h / k) & ~1;
  *ek = k;
}

static inline int32_t pack_sized(int frame_dim, int device_dim, bool scaled) {
  return scaled ? (int32_t)((frame_dim & 0xffff) | ((device_dim & 0xffff) << 16)) : (int32_t)frame_dim;
}

static void want_key(ApksimServer *srv) {
  pthread_mutex_lock(&srv->lock);
  srv->key_wanted = true;
  pthread_cond_broadcast(&srv->cond);
  pthread_mutex_unlock(&srv->lock);
}

// Reports the subscriber count's 0 <-> >0 transitions. The count is read under active_lock, so a viewer that leaves as
// another joins cannot deliver its `false` after the other's `true`.
static void report_stream_active(ApksimServer *srv) {
  if (!srv->backend.on_stream_active) return;
  pthread_mutex_lock(&srv->active_lock);
  pthread_mutex_lock(&srv->lock);
  bool active = srv->sub_count > 0;
  pthread_mutex_unlock(&srv->lock);
  if (active != srv->active_reported) {
    srv->active_reported = active;
    srv->backend.on_stream_active(srv->backend.ctx, active);
  }
  pthread_mutex_unlock(&srv->active_lock);
}

// Snapshot current subscribers (incrementing refcount on each). Caller releases each.
static int snapshot_subs(ApksimServer *srv, StreamSub ***out_arr) {
  pthread_mutex_lock(&srv->lock);
  int count = srv->sub_count;
  if (count <= 0) {
    pthread_mutex_unlock(&srv->lock);
    *out_arr = NULL;
    return 0;
  }
  StreamSub **arr = (StreamSub **)malloc((size_t)count * sizeof(StreamSub *));
  int n = 0;
  if (arr) {
    for (StreamSub *s = srv->subs; s && n < count; s = s->next) {
      arr[n++] = sub_retain(s);
    }
  }
  pthread_mutex_unlock(&srv->lock);
  *out_arr = arr;
  return n;
}

// Offers a frame to one subscriber. Returns true if the subscriber overflowed and wants a keyframe.
static bool sub_offer(StreamSub *s, EncodedFrame *f) {
  bool ask_key = false;
  bool accepted = false;
  pthread_mutex_lock(&s->lock);
  sub_set_still_locked(s, NULL);  // older pixels than this frame's
  if (!s->closed) {
    if (!s->is_video) {
      sub_clear_queue_locked(s);
      sub_push_locked(s, f);
      accepted = true;
    } else if (f->is_key) {
      sub_clear_queue_locked(s);
      s->wait_key = false;
      sub_push_locked(s, f);
      accepted = true;
    } else if (!s->wait_key) {
      if (s->q_count >= APKSIM_MAX_QUEUED) {
        sub_clear_queue_locked(s);
        s->wait_key = true;
        ask_key = true;
      } else {
        sub_push_locked(s, f);
        accepted = true;
      }
    }
    if (accepted) pthread_cond_signal(&s->cond);
  }
  pthread_mutex_unlock(&s->lock);

  if (accepted) {
    pthread_mutex_lock(&s->srv->lock);
    if (s->needs_frame == 2) s->needs_frame = 0;
    pthread_mutex_unlock(&s->srv->lock);
  }
  return ask_key;
}

// As FrameStream.Subscriber.offerStill: a still of the newest video frame's pixels waits until the frames before it have
// gone. Dropped while the last refinement was still queued, none followed it on a still screen.
static void sub_offer_still(StreamSub *s, EncodedFrame *f, uint64_t seq) {
  pthread_mutex_lock(&s->lock);
  if (!s->closed && !s->wait_key && seq == atomic_load(&s->srv->video_seq)) {
    sub_set_still_locked(s, f);
    pthread_cond_signal(&s->cond);
  }
  pthread_mutex_unlock(&s->lock);
}

// ---- Settled PNG Still Thread ----

static void still_job_free(StillJob *j) {
  if (!j) return;
  free(j->pix);
  free(j);
}

// The last subscriber that asked for stills has gone: their memory goes too. Not when another has come since: the
// pending job may be its settled screen's, and a still screen sends no other.
static void still_release_cache(ApksimServer *srv) {
  pthread_mutex_lock(&srv->still_lock);
  pthread_mutex_lock(&srv->lock);
  bool wanted = wants_still_locked(srv);
  pthread_mutex_unlock(&srv->lock);
  if (wanted) {
    pthread_mutex_unlock(&srv->still_lock);
    return;
  }
  still_job_free(srv->still_pending);
  srv->still_pending = NULL;
  free(srv->still_last_pix);
  srv->still_last_pix = NULL;
  srv->still_last_pix_len = 0;
  srv->still_last_w = 0;
  srv->still_last_h = 0;
  free(srv->still_last_img);
  srv->still_last_img = NULL;
  srv->still_last_img_len = 0;
  srv->still_last_encode_us = 0;
  pthread_cond_broadcast(&srv->still_cond);
  pthread_mutex_unlock(&srv->still_lock);
}

static void still_post(ApksimServer *srv,
                       const uint8_t *pix,
                       int w,
                       int h,
                       int32_t header_w,
                       int32_t header_h,
                       int64_t micros,
                       uint64_t seq) {
  int cw = w & ~1;
  int ch = h & ~1;
  if (cw < 2 || ch < 2) return;
  size_t len = (size_t)cw * (size_t)ch * 4u;
  uint8_t *copy = (uint8_t *)malloc(len);
  if (!copy) return;
  if (cw == w) {
    memcpy(copy, pix, len);
  } else {
    for (int y = 0; y < ch; y++) {
      memcpy(copy + (size_t)y * (size_t)cw * 4u, pix + (size_t)y * (size_t)w * 4u, (size_t)cw * 4u);
    }
  }
  StillJob *job = (StillJob *)calloc(1, sizeof(StillJob));
  if (!job) {
    free(copy);
    return;
  }
  job->pix = copy;
  job->w = cw;
  job->h = ch;
  job->header_w = header_w;
  job->header_h = header_h;
  job->micros = micros;
  job->seq = seq;

  pthread_mutex_lock(&srv->still_lock);
  still_job_free(srv->still_pending);
  srv->still_pending = job;
  pthread_cond_signal(&srv->still_cond);
  pthread_mutex_unlock(&srv->still_lock);
}

static void *still_loop(void *arg) {
  ApksimServer *srv = (ApksimServer *)arg;
  for (;;) {
    pthread_mutex_lock(&srv->still_lock);
    while (!srv->still_pending) {
      pthread_mutex_lock(&srv->state_lock);
      bool keep_running = srv->running;
      pthread_mutex_unlock(&srv->state_lock);
      if (!keep_running) {
        pthread_mutex_unlock(&srv->still_lock);
        return NULL;
      }
      pthread_cond_wait(&srv->still_cond, &srv->still_lock);
    }
    StillJob *j = srv->still_pending;
    srv->still_pending = NULL;
    pthread_mutex_unlock(&srv->still_lock);

    if (j->seq != atomic_load(&srv->video_seq)) {
      still_job_free(j);
      continue;
    }

    size_t pix_len = (size_t)j->w * (size_t)j->h * 4u;
    uint8_t *img_copy = NULL;
    size_t img_len = 0;
    int32_t enc_us = 0;

    pthread_mutex_lock(&srv->still_lock);
    if (srv->still_last_pix && srv->still_last_img &&
        srv->still_last_w == j->w && srv->still_last_h == j->h &&
        srv->still_last_pix_len == pix_len &&
        memcmp(srv->still_last_pix, j->pix, pix_len) == 0) {
      img_copy = (uint8_t *)malloc(srv->still_last_img_len);
      if (img_copy) {
        memcpy(img_copy, srv->still_last_img, srv->still_last_img_len);
        img_len = srv->still_last_img_len;
        enc_us = srv->still_last_encode_us;
      }
    }
    pthread_mutex_unlock(&srv->still_lock);

    if (!img_copy) {
      int64_t t0 = apksim_mono_nanos();
      ApksimBuf png = {NULL, 0};
      // Flag byte 2 + opaque RGB PNG matching FrameStream.Stills.
      if (apksim_encode_png(j->pix, j->w, j->h, j->w * 4, true, true, 2, &png)) {
        enc_us = (int32_t)((apksim_mono_nanos() - t0) / 1000LL);
        img_copy = png.data;
        img_len = png.len;

        pthread_mutex_lock(&srv->still_lock);
        pthread_mutex_lock(&srv->lock);
        bool wanted = wants_still_locked(srv);  // released meanwhile (still_release_cache): nothing kept
        pthread_mutex_unlock(&srv->lock);
        uint8_t *cached_pix = wanted ? (uint8_t *)malloc(pix_len) : NULL;
        uint8_t *cached_img = wanted ? (uint8_t *)malloc(img_len) : NULL;
        if (cached_pix && cached_img) {
          memcpy(cached_pix, j->pix, pix_len);
          memcpy(cached_img, img_copy, img_len);
          free(srv->still_last_pix);
          free(srv->still_last_img);
          srv->still_last_pix = cached_pix;
          srv->still_last_pix_len = pix_len;
          srv->still_last_w = j->w;
          srv->still_last_h = j->h;
          srv->still_last_img = cached_img;
          srv->still_last_img_len = img_len;
          srv->still_last_encode_us = enc_us;
        } else {
          free(cached_pix);
          free(cached_img);
        }
        pthread_mutex_unlock(&srv->still_lock);
      }
    }

    if (img_copy && j->seq == atomic_load(&srv->video_seq)) {
      EncodedFrame *f = frame_create(img_copy, img_len, j->header_w, j->header_h, j->micros, enc_us, false);
      if (f) {
        StreamSub **arr = NULL;
        int n = snapshot_subs(srv, &arr);
        for (int i = 0; i < n; i++) {
          if (arr[i]->still) sub_offer_still(arr[i], f, j->seq);
          sub_release(arr[i]);
        }
        free(arr);
        frame_release(f);
      }
    } else {
      free(img_copy);
    }

    still_job_free(j);
  }
}

// ---- Main FrameStream Encoder Thread ----

static void *encoder_loop(void *arg) {
  ApksimServer *srv = (ApksimServer *)arg;
  ApksimH264Encoder *video = NULL;
  int video_kbps = 0;
  uint8_t *raw = NULL;
  size_t raw_cap = 0;
  uint8_t *scaled = NULL;
  size_t scaled_cap = 0;
  int refines = APKSIM_REFINES;
  int failures = 0;
  int64_t refine_at = 0;
  int64_t retry_at = 0;

  for (;;) {
    int w = 0, h = 0, ew = 0, eh = 0, ek = 1;
    int q = 80, rate = 4000;
    int64_t micros = 0;
    bool key = false;
    bool refine = false;
    bool retry = false;
    bool repeat = false;
    bool needy = false;
    bool forced = false;
    bool has_jpeg = false;
    bool has_video = false;
    bool want_still = false;

    pthread_mutex_lock(&srv->lock);
    for (;;) {
      pthread_mutex_lock(&srv->state_lock);
      bool keep_running = srv->running;
      pthread_mutex_unlock(&srv->state_lock);
      if (!keep_running) {
        pthread_mutex_unlock(&srv->lock);
        apksim_h264_close(video);
        free(raw);
        free(scaled);
        return NULL;
      }

      // Duplicate frame suppression: identical bytes do not defer a pending refine/retry.
      if (srv->fresh && !srv->key_wanted && !srv->wake && !srv->force_repeat &&
          srv->latest && srv->last_encoded &&
          srv->latest_w == srv->last_w && srv->latest_h == srv->last_h &&
          !any_needs_frame_locked(srv)) {
        size_t sz = (size_t)srv->latest_w * (size_t)srv->latest_h * 4u;
        if (memcmp(srv->last_encoded, srv->latest, sz) == 0) {
          srv->fresh = false;
        }
      }

      int64_t now_ns = apksim_mono_nanos();
      int64_t pace_due = (srv->fresh && !srv->key_wanted && !srv->wake && !srv->force_repeat && srv->pace_ns > 0)
                             ? (srv->last_new_ns + srv->pace_ns)
                             : 0;
      bool paced = pace_due > now_ns;
      if ((srv->fresh || srv->key_wanted || srv->wake || srv->force_repeat) && !paced) break;

      // Release VideoToolbox session promptly once all video subscribers disconnect.
      if (video && !has_codec_locked(srv, true)) {
        apksim_h264_close(video);
        video = NULL;
      }

      bool can_retry = (failures > 0 && srv->last_encoded != NULL && has_codec_locked(srv, true));
      bool can_refine = (!srv->fresh && video != NULL && refines < APKSIM_REFINES &&
                         srv->last_encoded != NULL && has_codec_locked(srv, true));
      if (can_retry && now_ns >= retry_at) {
        retry = true;
        break;
      }
      if (!can_retry && can_refine && now_ns >= refine_at) {
        refine = true;
        break;
      }

      int64_t until = can_retry ? retry_at : (can_refine ? refine_at : 0);
      if (paced && (until == 0 || pace_due < until)) until = pace_due;
      if (until == 0) {
        pthread_cond_wait(&srv->cond, &srv->lock);
      } else {
        int64_t wait_ms = (until - now_ns) / 1000000LL;
        if (wait_ms < 1) wait_ms = 1;
        struct timespec ts = realtime_after_ms(wait_ms);
        pthread_cond_timedwait(&srv->cond, &srv->lock, &ts);
      }
    }

    srv->wake = false;
    needy = any_needs_frame_locked(srv);
    forced = srv->force_repeat;
    srv->force_repeat = false;
    key = srv->key_wanted || retry;
    bool source = srv->fresh && srv->latest != NULL;
    srv->fresh = false;
    srv->key_wanted = false;

    repeat = refine || (!source && (key || needy || forced));
    if (!repeat) srv->last_new_ns = apksim_mono_nanos();

    if (repeat) {
      if (!srv->last_encoded || srv->last_w <= 0 || srv->last_h <= 0) {
        pthread_mutex_unlock(&srv->lock);
        continue;
      }
      size_t sz = (size_t)srv->last_w * (size_t)srv->last_h * 4u;
      if (raw_cap < sz) {
        uint8_t *nr = (uint8_t *)realloc(raw, sz);
        if (!nr) {
          pthread_mutex_unlock(&srv->lock);
          continue;
        }
        raw = nr;
        raw_cap = sz;
      }
      memcpy(raw, srv->last_encoded, sz);
      w = srv->last_w;
      h = srv->last_h;
      micros = apksim_epoch_micros();
    } else {
      if (!srv->latest || srv->latest_w <= 0 || srv->latest_h <= 0) {
        pthread_mutex_unlock(&srv->lock);
        continue;
      }
      size_t sz = (size_t)srv->latest_w * (size_t)srv->latest_h * 4u;
      if (!key && !needy && !forced && srv->last_encoded &&
          srv->latest_w == srv->last_w && srv->latest_h == srv->last_h &&
          memcmp(srv->last_encoded, srv->latest, sz) == 0) {
        pthread_mutex_unlock(&srv->lock);
        continue;
      }
      if (raw_cap < sz) {
        uint8_t *nr = (uint8_t *)realloc(raw, sz);
        if (!nr) {
          pthread_mutex_unlock(&srv->lock);
          continue;
        }
        raw = nr;
        raw_cap = sz;
      }
      memcpy(raw, srv->latest, sz);
      w = srv->latest_w;
      h = srv->latest_h;
      micros = srv->latest_micros;
    }

    if (srv->sub_count == 0) {
      pthread_mutex_unlock(&srv->lock);
      continue;
    }

    compute_target_locked(srv, w, h, &ew, &eh, &ek);
    q = srv->quality;
    rate = srv->kbps;
    has_jpeg = has_codec_locked(srv, false);
    has_video = has_codec_locked(srv, true);
    bool needy_jpeg = any_needs_frame_kind_locked(srv, false);
    bool needy_video = any_needs_frame_kind_locked(srv, true);
    want_still = wants_still_locked(srv);
    for (StreamSub *s = srv->subs; s; s = s->next) {
      if (s->needs_frame) s->needs_frame = 2;
    }
    pthread_mutex_unlock(&srv->lock);

    const uint8_t *pix = raw;
    if (ek > 1) {
      size_t ssz = (size_t)ew * (size_t)eh * 4u;
      if (scaled_cap < ssz) {
        uint8_t *ns = (uint8_t *)realloc(scaled, ssz);
        if (ns) {
          scaled = ns;
          scaled_cap = ssz;
        }
      }
      if (scaled && scaled_cap >= ssz) {
        apksim_scale_bgra(raw, w, h, scaled, ew, eh, ek);
        pix = scaled;
      } else {
        ew = w;
        eh = h;
        ek = 1;
      }
    }

    refines = refine ? (refines + 1) : 0;

    // 1. JPEG subscribers
    if (has_jpeg && (!repeat || (!refine && (forced || needy_jpeg)))) {
      int64_t t0 = apksim_mono_nanos();
      ApksimBuf jpg = {NULL, 0};
      if (apksim_encode_jpeg(pix, ew, eh, ew * 4, true, q, &jpg)) {
        int32_t enc_us = (int32_t)((apksim_mono_nanos() - t0) / 1000LL);
        EncodedFrame *f = frame_create(jpg.data, jpg.len,
                                       pack_sized(ew, w, ek > 1),
                                       pack_sized(eh, h, ek > 1),
                                       micros, enc_us, true);
        if (f) {
          StreamSub **arr = NULL;
          int n = snapshot_subs(srv, &arr);
          for (int i = 0; i < n; i++) {
            if (!arr[i]->is_video) (void)sub_offer(arr[i], f);
            sub_release(arr[i]);
          }
          free(arr);
          frame_release(f);
        }
      }
    }

    // 2. H.264 subscribers
    if (has_video) {
      int64_t t0 = apksim_mono_nanos();
      if (video && (apksim_h264_width(video) != (ew & ~1) || apksim_h264_height(video) != (eh & ~1))) {
        apksim_h264_close(video);
        video = NULL;
      } else if (video && video_kbps != rate) {
        if (apksim_h264_set_bitrate(video, rate)) {
          video_kbps = rate;
        } else {
          apksim_h264_close(video);
          video = NULL;
        }
      }
      if (!video) {
        video = apksim_h264_open(ew, eh, rate);
        video_kbps = rate;
        key = true;
      }
      if (needy_video) key = true;

      ApksimBuf unit = {NULL, 0};
      bool encoded_ok = video && apksim_h264_encode(video, pix, ew * 4, true, micros, key, &unit);
      if (!encoded_ok) {
        apksim_h264_close(video);
        video = NULL;
        retry_at = apksim_mono_nanos() + (int64_t)APKSIM_RETRY_MS * 1000000LL;
        if (++failures > APKSIM_MAX_FAILURES) {
          fprintf(stderr, "[apksim] h264 encoding failed %d times at %dx%d: ending video streams\n",
                  failures, w, h);
          fflush(stderr);
          failures = 0;
          StreamSub **arr = NULL;
          int n = snapshot_subs(srv, &arr);
          for (int i = 0; i < n; i++) {
            if (arr[i]->is_video) sub_close(arr[i]);
            sub_release(arr[i]);
          }
          free(arr);
        }
      } else {
        failures = 0;
        refine_at = apksim_mono_nanos() + (int64_t)APKSIM_REFINE_MS * 1000000LL;
        int32_t enc_us = (int32_t)((apksim_mono_nanos() - t0) / 1000LL);
        bool is_key = (unit.len > 0 && unit.data[0] == 1);
        int32_t hdr_w = pack_sized(apksim_h264_width(video), w, ek > 1);
        int32_t hdr_h = pack_sized(apksim_h264_height(video), h, ek > 1);
        EncodedFrame *f = frame_create(unit.data, unit.len, hdr_w, hdr_h, micros, enc_us, is_key);
        if (f) {
          uint64_t seq = atomic_fetch_add(&srv->video_seq, 1) + 1;
          bool overflowed = false;
          StreamSub **arr = NULL;
          int n = snapshot_subs(srv, &arr);
          for (int i = 0; i < n; i++) {
            if (arr[i]->is_video) {
              if (sub_offer(arr[i], f)) overflowed = true;
            }
            sub_release(arr[i]);
          }
          free(arr);
          frame_release(f);
          if (overflowed) want_key(srv);

          if (refines == APKSIM_REFINES && want_still) {
            still_post(srv, pix, ew, eh, hdr_w, hdr_h, micros, seq);
          }
        }
      }
    } else if (video) {
      apksim_h264_close(video);
      video = NULL;
    }

    // Store raw as last_encoded by pointer swap (zero copy).
    pthread_mutex_lock(&srv->lock);
    uint8_t *prev = srv->last_encoded;
    size_t prev_cap = srv->last_encoded_cap;
    srv->last_encoded = raw;
    srv->last_encoded_cap = raw_cap;
    srv->last_w = w;
    srv->last_h = h;
    raw = prev;
    raw_cap = prev_cap;
    pthread_mutex_unlock(&srv->lock);
  }
}

// ---- Handover: the process replaces itself (`restart`), and its connections go on in the next one ----

static void to_hex(const uint8_t *in, size_t n, char *out) {
  for (size_t i = 0; i < n; i++) snprintf(out + 2 * i, 3, "%02x", in[i]);
  out[2 * n] = '\0';
}

static size_t from_hex(const char *in, uint8_t *out, size_t cap) {
  size_t n = 0;
  unsigned byte;
  while (n < cap && sscanf(in + 2 * n, "%2x", &byte) == 1) out[n++] = (uint8_t)byte;
  return n;
}

// Writes down one connection for the next process. `text` is what it still has to read, or the `stream` line.
static void handover_add(ApksimServer *srv, const char *kind, int fd, int a, int b, const uint8_t *text, size_t n) {
  char *hex = (char *)malloc(2 * n + 1);
  if (!hex) return;
  to_hex(text, n, hex);
  pthread_mutex_lock(&srv->state_lock);
  size_t cap = srv->handover_len + 2 * n + 80;
  char *grown = (char *)realloc(srv->handover, cap);
  if (grown) {
    srv->handover = grown;
    srv->handover_len += (size_t)snprintf(grown + srv->handover_len, cap - srv->handover_len, "%s %d %d %d x%s\n", kind, fd, a, b, hex);
    (void)fcntl(fd, F_SETFD, 0);
  }
  pthread_mutex_unlock(&srv->state_lock);
  free(hex);
}

char *apksim_server_handover(ApksimServer *srv, int timeout_ms) {
  atomic_store(&srv->handing_over, true);
  if (srv->accept_started) {
    pthread_join(srv->accept_thread, NULL);
    srv->accept_started = false;
  }
  pthread_mutex_lock(&srv->lock);
  for (StreamSub *s = srv->subs; s; s = s->next) {
    pthread_mutex_lock(&s->lock);
    pthread_cond_broadcast(&s->cond);
    pthread_mutex_unlock(&s->lock);
  }
  pthread_mutex_unlock(&srv->lock);
  struct timespec until = realtime_after_ms(timeout_ms);
  pthread_mutex_lock(&srv->state_lock);
  while (srv->active_conns > 0 && pthread_cond_timedwait(&srv->stop_cond, &srv->state_lock, &until) == 0) {}
  // A connection still in the middle of a line or a long command is dropped: its descriptor closes with this process.
  size_t cap = srv->handover_len + 40;
  char *out = (char *)malloc(cap);
  if (out) snprintf(out, cap, "listen %d\n%s", srv->listen_fd, srv->handover ? srv->handover : "");
  (void)fcntl(srv->listen_fd, F_SETFD, 0);
  pthread_mutex_unlock(&srv->state_lock);
  return out;
}

// ---- Stream Subscriber Reader & Writer ----

typedef struct {
  StreamSub *sub;
  CtrlReader reader;  // Carries any pipelined bytes read past the `stream ...` line
} StreamReadCtx;

static void *stream_eof_thread(void *arg) {
  StreamReadCtx *ctx = (StreamReadCtx *)arg;
  StreamSub *s = ctx->sub;
  ApksimServer *srv = s->srv;

  for (;;) {
    bool truncated = false;
    char *line = ctrl_reader_readline(&ctx->reader, 128, &truncated);
    if (!line) break;
    // Trim leading/trailing spaces
    char *p = line;
    while (*p && is_space(*p)) p++;
    size_t len = strlen(p);
    while (len > 0 && is_space(p[len - 1])) p[--len] = '\0';

    if (s->is_video && strcmp(p, "key") == 0) {
      want_key(srv);
    } else if (s->is_video && strncmp(p, "pace ", 5) == 0) {
      char *endp = NULL;
      long v = strtol(p + 5, &endp, 10);
      if (endp && endp != p + 5) {
        if (v < 0) v = 0;
        if (v > 1000) v = 1000;
        pthread_mutex_lock(&srv->lock);
        s->pace_ns = (int64_t)v * 1000000LL;
        recompute_pace_locked(srv);
        pthread_cond_broadcast(&srv->cond);
        pthread_mutex_unlock(&srv->lock);
      }
    } else if (s->is_video && strncmp(p, "bitrate ", 8) == 0) {
      char *endp = NULL;
      long v = strtol(p + 8, &endp, 10);
      if (endp && endp != p + 8) {
        int clamped = (v <= 0) ? s->initial_kbps : (v < 100 ? 100 : (v > 100000 ? 100000 : (int)v));
        pthread_mutex_lock(&srv->lock);
        s->bitrate_kbps = clamped;
        recompute_bitrate_locked(srv);
        pthread_mutex_unlock(&srv->lock);
      }
    } else if (strncmp(p, "viewport ", 9) == 0) {
      int vw = 0, vh = 0;
      if (sscanf(p + 9, "%d %d", &vw, &vh) == 2) {
        if (vw < 0) vw = 0;
        if (vw > 16384) vw = 16384;
        if (vh < 0) vh = 0;
        if (vh > 16384) vh = 16384;
        pthread_mutex_lock(&srv->lock);
        if (s->view_w != vw || s->view_h != vh) {
          s->view_w = vw;
          s->view_h = vh;
          s->needs_frame = 1;
          srv->wake = true;
          pthread_cond_broadcast(&srv->cond);
        }
        pthread_mutex_unlock(&srv->lock);
      }
    }
    free(line);
  }

  if (!ctx->reader.parked) sub_close(s);  // parked: the writer hands the connection over
  sub_release(s);
  free(ctx);
  pthread_mutex_lock(&srv->state_lock);
  if (srv->active_conns > 0) srv->active_conns--;
  if (srv->active_conns == 0) pthread_cond_broadcast(&srv->stop_cond);
  pthread_mutex_unlock(&srv->state_lock);
  return NULL;
}

// A `stream` argument that is no number means the default, not 0 (which clamps to the worst quality).
static int stream_arg(int argc, char **argv, int i, int def, int lo, int hi) {
  if (argc <= i) return def;
  char *endp = NULL;
  long v = strtol(argv[i], &endp, 10);
  if (endp == argv[i] || *endp) return def;
  return v < lo ? lo : (v > hi ? hi : (int)v);
}

static const char *pick_codec(ApksimServer *srv, const char *requested) {
  if (!requested || !*requested) return "jpeg";
  pthread_mutex_lock(&srv->lock);
  const char *active = active_video_codec_locked(srv);
  char active_copy[16] = {0};
  if (active) snprintf(active_copy, sizeof(active_copy), "%s", active);
  pthread_mutex_unlock(&srv->lock);

  bool h264_ok = apksim_h264_available();
  char buf[128];
  snprintf(buf, sizeof(buf), "%s", requested);

  char *saveptr = NULL;
  for (char *tok = strtok_r(buf, ",", &saveptr); tok; tok = strtok_r(NULL, ",", &saveptr)) {
    while (*tok && is_space(*tok)) tok++;
    size_t l = strlen(tok);
    while (l > 0 && is_space(tok[l - 1])) tok[--l] = '\0';
    if (active_copy[0]) {
      if (strcmp(tok, active_copy) == 0) return "h264";
    } else {
      if (strcmp(tok, "h264") == 0 && h264_ok) return "h264";
    }
  }
  return "jpeg";
}

// Takes over reader->fd and closes it. `resumed`: the previous process answered this `stream` line already.
static void serve_stream(ApksimServer *srv,
                         CtrlReader *reader,
                         const char *line,
                         int argc,
                         char **argv,
                         bool resumed,
                         int view_w,
                         int view_h) {
  // stream [QUALITY] [CODEC [KBPS] [still]] [bars]
  bool bars = false;
  if (argc > 1 && strcmp(argv[argc - 1], "bars") == 0) {
    bars = true;
    argc--;
  }
  bool still = false;
  if (argc > 4 && strcmp(argv[argc - 1], "still") == 0) {
    still = true;
    argc--;
  }
  int quality = stream_arg(argc, argv, 1, 80, 10, 100);

  const char *asked = (argc > 2) ? argv[2] : NULL;
  const char *chosen = asked ? pick_codec(srv, asked) : "jpeg";
  bool is_video = (strcmp(chosen, "jpeg") != 0);

  int kbps = stream_arg(argc, argv, 3, 4000, 100, 100000);

  char handshake[64];
  int hn = asked ? snprintf(handshake, sizeof(handshake), "ok stream %s\n", chosen)
                 : snprintf(handshake, sizeof(handshake), "ok stream\n");
  StreamSub *s = (StreamSub *)calloc(1, sizeof(StreamSub));
  if (!s) {
    close(reader->fd);
    return;
  }
  atomic_init(&s->refcount, 1);
  s->srv = srv;
  s->fd = reader->fd;
  s->is_video = is_video;
  snprintf(s->codec, sizeof(s->codec), "%s", chosen);
  s->bars = bars;
  s->still = is_video && still;
  s->initial_kbps = is_video ? kbps : 0;
  s->bitrate_kbps = s->initial_kbps;
  s->needs_frame = 1;
  s->wait_key = true;
  s->view_w = view_w;
  s->view_h = view_h;
  pthread_mutex_init(&s->lock, NULL);
  pthread_cond_init(&s->cond, NULL);

  // Register subscriber BEFORE flushing handshake so frames pushed immediately
  // after the client sees `ok stream` are already queued for this subscriber.
  pthread_mutex_lock(&srv->lock);
  srv->quality = quality;
  s->next = srv->subs;
  srv->subs = sub_retain(s);
  srv->sub_count++;
  recompute_pace_locked(srv);
  recompute_bitrate_locked(srv);
  srv->wake = true;
  pthread_cond_broadcast(&srv->cond);
  pthread_mutex_unlock(&srv->lock);

  bool setup_ok = resumed || (send_all(reader->fd, &srv->running_flag, handshake, (size_t)hn) == 0);
  if (setup_ok) {
    // Start reader thread for `key`, `pace`, `bitrate`, `viewport`, and EOF detection.
    StreamReadCtx *rctx = (StreamReadCtx *)malloc(sizeof(StreamReadCtx));
    if (!rctx) {
      setup_ok = false;
    } else {
      rctx->sub = sub_retain(s);
      rctx->reader = *reader;
      rctx->reader.drain = true;

      pthread_mutex_lock(&srv->state_lock);
      srv->active_conns++;
      pthread_mutex_unlock(&srv->state_lock);

      pthread_t eof_tid;
      if (pthread_create(&eof_tid, NULL, stream_eof_thread, rctx) != 0) {
        pthread_mutex_lock(&srv->state_lock);
        if (srv->active_conns > 0) srv->active_conns--;
        pthread_mutex_unlock(&srv->state_lock);
        sub_release(rctx->sub);
        free(rctx);
        setup_ok = false;
      } else {
        pthread_detach(eof_tid);
      }
    }
  }

  if (setup_ok) {
    report_stream_active(srv);
    if (srv->backend.request_redraw) {
      srv->backend.request_redraw(srv->backend.ctx);
    }
  }

  // Writer loop: send exact FrameStream big-endian packets.
  while (setup_ok) {
    pthread_mutex_lock(&s->lock);
    while (s->q_count == 0 && !s->waiting_still && !s->closed && !atomic_load(&srv->handing_over)) {
      pthread_cond_wait(&s->cond, &s->lock);
    }
    if (!s->closed && atomic_load(&srv->handing_over)) {
      s->moved = true;
      pthread_mutex_unlock(&s->lock);
      pthread_mutex_lock(&srv->lock);
      int vw = s->view_w, vh = s->view_h;
      pthread_mutex_unlock(&srv->lock);
      handover_add(srv, "stream", s->fd, vw, vh, (const uint8_t *)line, strlen(line));
      break;
    }
    if (s->closed) {
      pthread_mutex_unlock(&s->lock);
      break;
    }
    EncodedFrame *f = sub_next_locked(s);
    pthread_mutex_unlock(&s->lock);
    if (!f) continue;

    // Wire format: int32 length (= 20 + data_len), int32 headerW, int32 headerH,
    // int64 presentMicros, int32 encodeMicros, bytes payload.
    uint8_t hdr[24];
    uint32_t total_len = (uint32_t)(20u + f->len);
    write_be32(hdr + 0, total_len);
    write_be32(hdr + 4, (uint32_t)f->header_w);
    write_be32(hdr + 8, (uint32_t)f->header_h);
    write_be64(hdr + 12, (uint64_t)f->present_micros);
    write_be32(hdr + 20, (uint32_t)f->encode_micros);

    int rc = send_all(s->fd, &srv->running_flag, hdr, sizeof(hdr));
    if (rc == 0 && f->len > 0) {
      rc = send_all(s->fd, &srv->running_flag, f->data, f->len);
    }
    frame_release(f);
    if (rc != 0) break;
  }

  sub_close(s);

  // Unlink subscriber from server list.
  bool release_stills = false;
  pthread_mutex_lock(&srv->lock);
  int before_w = 0, before_h = 0, before_k = 1;
  if (srv->last_w > 0 && srv->last_h > 0) {
    compute_target_locked(srv, srv->last_w, srv->last_h, &before_w, &before_h, &before_k);
  }
  StreamSub **pp = &srv->subs;
  while (*pp) {
    if (*pp == s) {
      *pp = s->next;
      s->next = NULL;
      srv->sub_count--;
      sub_release(s);  // list's reference
      break;
    }
    pp = &(*pp)->next;
  }
  if (srv->last_w > 0 && srv->last_h > 0) {
    int after_w = 0, after_h = 0, after_k = 1;
    compute_target_locked(srv, srv->last_w, srv->last_h, &after_w, &after_h, &after_k);
    if (before_w != after_w || before_h != after_h || before_k != after_k) {
      for (StreamSub *o = srv->subs; o; o = o->next) o->needs_frame = 1;
    }
  }
  recompute_pace_locked(srv);
  recompute_bitrate_locked(srv);
  if (s->still && !wants_still_locked(srv)) release_stills = true;
  srv->wake = true;
  pthread_cond_broadcast(&srv->cond);
  pthread_mutex_unlock(&srv->lock);

  if (release_stills) still_release_cache(srv);
  report_stream_active(srv);

  sub_release(s);  // local reference
}

// ---- Control Connection Thread ----

typedef struct {
  ApksimServer *srv;
  int fd;
  // From the process before this one (apksim_server_handover):
  bool resumed;
  bool first;  // it has not sent its first line yet
  int view_w;
  int view_h;
  char *stream;  // its `stream` line, or NULL for a connection that sends commands
  uint8_t *pending;
  size_t npending;
} ConnCtx;

static int split_tokens(char *buf, char **argv, int max_args) {
  int argc = 0;
  char *p = buf;
  while (*p && argc < max_args) {
    while (*p && is_space(*p)) p++;
    if (!*p) break;
    argv[argc++] = p;
    while (*p && !is_space(*p)) p++;
    if (*p) *p++ = '\0';
  }
  return argc;
}

static void *conn_thread(void *arg) {
  ConnCtx *cc = (ConnCtx *)arg;
  ApksimServer *srv = cc->srv;
  int fd = cc->fd;

  int one = 1;
  setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
#ifdef SO_NOSIGPIPE
  setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
#endif

  CtrlReader reader;
  ctrl_reader_init(&reader, fd, &srv->running_flag, &srv->handing_over);

  bool first = !cc->resumed || cc->first;
  if (cc->npending) memcpy(reader.buf, cc->pending, reader.len = cc->npending);
  if (cc->stream) {
    char *argv[64], *copy = strdup(cc->stream);
    int argc = copy ? split_tokens(copy, argv, 64) : 0;
    if (argc) {
      serve_stream(srv, &reader, cc->stream, argc, argv, true, cc->view_w, cc->view_h);
      fd = -1;
    }
    free(copy);
  }
  bool resumed_stream = cc->stream != NULL;
  free(cc->stream);
  free(cc->pending);
  free(cc);
  while (!resumed_stream) {
    bool truncated = false;
    char *line = ctrl_reader_readline(&reader, APKSIM_MAX_LINE_LEN, &truncated);
    if (!line) break;
    if (!atomic_load(&srv->running_flag)) {  // lines already buffered must not run once destroy may have given up on us
      free(line);
      break;
    }

    if (first) {
      first = false;
      // A cut-off first line may be an HTTP request whose `HTTP/1.1` came after a very long URL.
      if (truncated || looks_like_http(line)) {
        free(line);
        break;  // Refuse HTTP silently (CSRF protection)
      }
      char *trimmed = line;
      while (*trimmed && is_space(*trimmed)) trimmed++;
      size_t tlen = strlen(trimmed);
      while (tlen > 0 && is_space(trimmed[tlen - 1])) trimmed[--tlen] = '\0';

      bool is_auth = (strcmp(trimmed, "auth") == 0 || strncmp(trimmed, "auth ", 5) == 0);
      if (srv->token) {
        if (!is_auth) {
          static const char kErr[] =
              "error: this control channel wants `auth TOKEN` first (--control-token-file)\n";
          (void)send_all(fd, &srv->running_flag, kErr, sizeof(kErr) - 1);
          free(line);
          break;
        }
        const char *given = (tlen > 4) ? (trimmed + 4) : "";
        while (*given && is_space(*given)) given++;
        if (!const_time_eq(given, strlen(given), srv->token, strlen(srv->token))) {
          static const char kErr[] =
              "error: this control channel wants `auth TOKEN` first (--control-token-file)\n";
          (void)send_all(fd, &srv->running_flag, kErr, sizeof(kErr) - 1);
          free(line);
          break;
        }
        (void)send_all(fd, &srv->running_flag, "ok\n", 3);
        free(line);
        continue;
      } else if (is_auth) {
        (void)send_all(fd, &srv->running_flag, "ok\n", 3);
        free(line);
        continue;
      }
    }

    if (truncated) {
      free(line);
      char err[80];
      int en = snprintf(err, sizeof(err), "error: command line longer than %d bytes\n", APKSIM_MAX_LINE_LEN);
      if (send_all(fd, &srv->running_flag, err, (size_t)en) != 0) break;
      continue;
    }

    // Trim raw line
    char *raw = line;
    while (*raw && is_space(*raw)) raw++;
    size_t rlen = strlen(raw);
    while (rlen > 0 && is_space(raw[rlen - 1])) raw[--rlen] = '\0';

    if (rlen == 0) {
      free(line);
      (void)send_all(fd, &srv->running_flag, "unknown command: \n", 18);
      continue;
    }

    char *tok_copy = strdup(raw);
    if (!tok_copy) {
      free(line);
      break;
    }
    char *argv[64];
    int argc = split_tokens(tok_copy, argv, 64);
    if (argc == 0) {
      free(tok_copy);
      free(line);
      continue;
    }

    if (strcmp(argv[0], "stream") == 0) {
      serve_stream(srv, &reader, raw, argc, argv, false, 0, 0);
      fd = -1;
      free(tok_copy);
      free(line);
      break;
    }

    char reply_buf[4096];
    reply_buf[0] = '\0';
    char *heap_reply = NULL;
    int shutdown_req = 0;

    if (strcmp(argv[0], "ping") == 0 && !srv->backend.handle_command) {
      snprintf(reply_buf, sizeof(reply_buf), "pong");
    } else if (srv->backend.handle_command) {
      shutdown_req = srv->backend.handle_command(
          srv->backend.ctx, raw, argc, argv, reply_buf, sizeof(reply_buf), &heap_reply);
    } else {
      snprintf(reply_buf, sizeof(reply_buf), "unknown command: %s", argv[0]);
    }

    if (shutdown_req == APKSIM_REPLACE_PROCESS) {  // the next process answers this line
      free(heap_reply);
      free(tok_copy);
      free(line);
      uint8_t rest[sizeof(reply_buf) + APKSIM_CTRL_BUF_SZ];
      size_t n = strlen(reply_buf);
      memcpy(rest, reply_buf, n);
      memcpy(rest + n, reader.buf + reader.pos, reader.len - reader.pos);
      handover_add(srv, "conn", fd, 0, 0, rest, n + reader.len - reader.pos);
      fd = -1;
      if (srv->backend.replace_process) srv->backend.replace_process(srv->backend.ctx);
      break;
    }

    const char *raw_reply = heap_reply ? heap_reply : (reply_buf[0] ? reply_buf : "ok");
    char *sanitized = apksim_sanitize_one_line(raw_reply);
    free(heap_reply);
    free(tok_copy);
    free(line);

    bool ok_send = false;
    if (sanitized) {
      size_t slen = strlen(sanitized);
      ok_send = (send_all(fd, &srv->running_flag, sanitized, slen) == 0 && send_all(fd, &srv->running_flag, "\n", 1) == 0);
      free(sanitized);
    }

    if (shutdown_req) {
      apksim_server_stop(srv);
      break;
    }
    if (!ok_send) break;
  }

  if (fd >= 0 && reader.parked) {
    handover_add(srv, "conn", fd, first, 0, reader.buf + reader.pos, reader.len - reader.pos);
  } else if (fd >= 0) {
    close(fd);
  }
  pthread_mutex_lock(&srv->state_lock);
  if (srv->active_conns > 0) srv->active_conns--;
  if (srv->active_conns == 0) pthread_cond_broadcast(&srv->stop_cond);
  pthread_mutex_unlock(&srv->state_lock);
  return NULL;
}

// Takes over cc and its connection.
static void start_conn(ConnCtx *cc) {
  ApksimServer *srv = cc->srv;
  int fd = cc->fd;
  pthread_mutex_lock(&srv->state_lock);
  srv->active_conns++;
  pthread_mutex_unlock(&srv->state_lock);
  pthread_t tid;
  if (pthread_create(&tid, NULL, conn_thread, cc) == 0) {
    pthread_detach(tid);
    return;
  }
  pthread_mutex_lock(&srv->state_lock);
  if (srv->active_conns > 0) srv->active_conns--;
  pthread_mutex_unlock(&srv->state_lock);
  free(cc->stream);
  free(cc->pending);
  free(cc);
  close(fd);
}

static void resume_conns(ApksimServer *srv, const char *handover) {
  for (const char *p = handover; p && *p; p = strchr(p, '\n') ? strchr(p, '\n') + 1 : NULL) {
    char kind[8];
    int fd = -1, vw = 0, vh = 0, at = 0;
    if (sscanf(p, "%7s %d %d %d x%n", kind, &fd, &vw, &vh, &at) < 4 || !at || fcntl(fd, F_SETFD, FD_CLOEXEC)) continue;
    size_t n = strcspn(p + at, "\n") / 2;
    bool stream = !strcmp(kind, "stream");
    ConnCtx *cc = (ConnCtx *)calloc(1, sizeof(ConnCtx));
    uint8_t *text = (uint8_t *)calloc(1, n + 1);
    if (!cc || !text || (!stream && n > APKSIM_CTRL_BUF_SZ)) {
      free(cc);
      free(text);
      close(fd);
      continue;
    }
    from_hex(p + at, text, n);
    *cc = (ConnCtx){.srv = srv, .fd = fd, .resumed = true, .first = !stream && vw, .view_w = vw, .view_h = vh};
    if (stream) cc->stream = (char *)text;
    else {
      cc->pending = text;
      cc->npending = n;
    }
    start_conn(cc);
  }
}

// ---- Accept Thread ----

static void *accept_loop(void *arg) {
  ApksimServer *srv = (ApksimServer *)arg;
  for (;;) {
    if (!atomic_load(&srv->running_flag) || atomic_load(&srv->handing_over)) break;
    struct pollfd pfd;
    pfd.fd = srv->listen_fd;
    pfd.events = POLLIN;
    pfd.revents = 0;
    int pr = poll(&pfd, 1, 100);
    if (pr < 0) {
      if (errno == EINTR) continue;
      if (!atomic_load(&srv->running_flag)) break;
      continue;
    }
    if (pr == 0) continue;
    if (!atomic_load(&srv->running_flag)) break;

    struct sockaddr_in peer;
    socklen_t peer_len = sizeof(peer);
    int cfd = accept(srv->listen_fd, (struct sockaddr *)&peer, &peer_len);
    if (cfd < 0) {
      if (errno == EINTR) continue;
      if (!atomic_load(&srv->running_flag)) break;
      usleep(20000);  // out of file descriptors: the connection stays pending, so poll() returns at once
      continue;
    }
    (void)fcntl(cfd, F_SETFD, FD_CLOEXEC);
    (void)fcntl(cfd, F_SETFL, fcntl(cfd, F_GETFL, 0) | O_NONBLOCK);
    ConnCtx *cc = (ConnCtx *)calloc(1, sizeof(ConnCtx));
    if (!cc) {
      close(cfd);
      continue;
    }
    cc->srv = srv;
    cc->fd = cfd;
    start_conn(cc);
  }
  return NULL;
}

// ---- Public API ----

ApksimServer *apksim_server_start(const ApksimControlConfig *cfg, const ApksimBackend *backend) {
  if (!cfg || !backend) return NULL;

  char *tok = NULL;
  if (cfg->token_file) {  // also an empty path, as of a variable that is not set: no port without the token that was asked for
    tok = read_token_file(cfg->token_file);
    if (!tok) return NULL;
  }

  if (cfg->port < 0 || cfg->port > 65535) {
    fprintf(stderr, "[apksim] invalid control port: %d\n", cfg->port);
    free(tok);
    return NULL;
  }

  int inherited = -1;
  if (cfg->handover && sscanf(cfg->handover, "listen %d", &inherited) != 1) inherited = -1;
  int sfd = inherited >= 0 ? inherited : socket(AF_INET, SOCK_STREAM, 0);
  if (sfd < 0) {
    fprintf(stderr, "[apksim] socket() failed: %s\n", strerror(errno));
    free(tok);
    return NULL;
  }

  // The runner's children (simctl, a log stream) must not keep the port or a client's connection open.
  (void)fcntl(sfd, F_SETFD, FD_CLOEXEC);

  int one = 1;
  setsockopt(sfd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));

  struct sockaddr_in addr;
  memset(&addr, 0, sizeof(addr));
  addr.sin_family = AF_INET;
  addr.sin_port = htons((uint16_t)(cfg->port > 0 ? cfg->port : 0));
  const char *bind_ip = (cfg->bind_addr && cfg->bind_addr[0]) ? cfg->bind_addr : "127.0.0.1";
  if (inet_pton(AF_INET, bind_ip, &addr.sin_addr) != 1) {
    fprintf(stderr, "[apksim] invalid control bind address: %s\n", bind_ip);
    close(sfd);
    free(tok);
    return NULL;
  }

  if (inherited < 0 && bind(sfd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
    fprintf(stderr, "[apksim] bind(%s:%d) failed: %s\n", bind_ip, cfg->port, strerror(errno));
    close(sfd);
    free(tok);
    return NULL;
  }

  if (listen(sfd, 32) != 0) {
    fprintf(stderr, "[apksim] listen() failed: %s\n", strerror(errno));
    close(sfd);
    free(tok);
    return NULL;
  }

  struct sockaddr_in bound;
  socklen_t bound_len = sizeof(bound);
  if (getsockname(sfd, (struct sockaddr *)&bound, &bound_len) != 0) {
    close(sfd);
    free(tok);
    return NULL;
  }
  int bound_port = (int)ntohs(bound.sin_port);

  ApksimServer *srv = (ApksimServer *)calloc(1, sizeof(ApksimServer));
  if (!srv) {
    close(sfd);
    free(tok);
    return NULL;
  }
  srv->listen_fd = sfd;
  srv->port = bound_port;
  srv->token = tok;
  srv->backend = *backend;
  srv->running = true;
  atomic_init(&srv->running_flag, true);
  srv->quality = 80;
  srv->kbps = 4000;
  atomic_init(&srv->video_seq, 0);

  pthread_mutex_init(&srv->state_lock, NULL);
  pthread_cond_init(&srv->stop_cond, NULL);
  pthread_mutex_init(&srv->active_lock, NULL);
  pthread_mutex_init(&srv->lock, NULL);
  pthread_cond_init(&srv->cond, NULL);
  pthread_mutex_init(&srv->still_lock, NULL);
  pthread_cond_init(&srv->still_cond, NULL);

  // Write instance discovery files for ctl.py if state_dir provided.
  if (cfg->state_dir && cfg->state_dir[0]) {
    int n = snprintf(srv->discovery_dir, sizeof(srv->discovery_dir),
                     "%s/tmp/%ld", cfg->state_dir, (long)getpid());
    if (n > 0 && (size_t)n < sizeof(srv->discovery_dir) && mkdir_p(srv->discovery_dir, 0700) == 0) {
      char pfile[1100];
      snprintf(pfile, sizeof(pfile), "%s/control.port", srv->discovery_dir);
      char ptext[32];
      snprintf(ptext, sizeof(ptext), "%d\n", bound_port);
      (void)write_text_file(pfile, ptext);

      char ifile[1100];
      snprintf(ifile, sizeof(ifile), "%s/launch.info", srv->discovery_dir);
      char itext[2048];
      snprintf(itext, sizeof(itext),
               "apk=%s\ndevice=%s\nowner=%s\nplatform=ios\nbackend=%s\nbundleId=%s\n",
               cfg->app_path ? cfg->app_path : "",
               cfg->device_name ? cfg->device_name : "iPhone",
               cfg->owner_name ? cfg->owner_name : "",
               cfg->backend_name ? cfg->backend_name : "coresim",
               cfg->bundle_id ? cfg->bundle_id : "");
      (void)write_text_file(ifile, itext);
    } else {
      srv->discovery_dir[0] = '\0';
    }
  }

  if (pthread_create(&srv->still_thread, NULL, still_loop, srv) == 0) {
    srv->still_started = true;
  }
  if (pthread_create(&srv->encoder_thread, NULL, encoder_loop, srv) == 0) {
    srv->encoder_started = true;
  }
  if (pthread_create(&srv->accept_thread, NULL, accept_loop, srv) != 0) {
    apksim_server_destroy(srv);
    return NULL;
  }
  srv->accept_started = true;
  if (inherited >= 0) {
    resume_conns(srv, cfg->handover);
    return srv;
  }

  if (cfg->port == 0 || cfg->announce_port) {
    fprintf(stderr, "[apksim] control port %d\n", bound_port);
    fflush(stderr);
  }
  return srv;
}

int apksim_server_port(const ApksimServer *srv) {
  return srv ? srv->port : 0;
}

bool apksim_server_has_subscribers(const ApksimServer *srv) {
  if (!srv) return false;
  ApksimServer *mut = (ApksimServer *)srv;
  pthread_mutex_lock(&mut->lock);
  bool has = mut->sub_count > 0;
  pthread_mutex_unlock(&mut->lock);
  return has;
}

void apksim_server_push_frame(ApksimServer *srv,
                              const uint8_t *pixels,
                              int width,
                              int height,
                              int stride,
                              bool bgra) {
  if (!srv || !pixels || width <= 0 || height <= 0 || stride < width * 4) return;
  int64_t micros = apksim_epoch_micros();

  pthread_mutex_lock(&srv->lock);
  if (srv->sub_count == 0) {
    pthread_mutex_unlock(&srv->lock);
    return;
  }
  size_t needed = (size_t)width * (size_t)height * 4u;
  if (srv->latest_cap < needed) {
    uint8_t *nl = (uint8_t *)realloc(srv->latest, needed);
    if (!nl) {
      pthread_mutex_unlock(&srv->lock);
      return;
    }
    srv->latest = nl;
    srv->latest_cap = needed;
  }
  if (bgra && stride == width * 4) {
    memcpy(srv->latest, pixels, needed);
  } else {
    for (int y = 0; y < height; y++) {
      uint8_t *d = srv->latest + (size_t)y * (size_t)width * 4u;
      const uint8_t *s = pixels + (size_t)y * (size_t)stride;
      if (bgra) {
        memcpy(d, s, (size_t)width * 4u);
      } else {
        for (int x = 0; x < width; x++, d += 4, s += 4) {
          d[0] = s[2];
          d[1] = s[1];
          d[2] = s[0];
          d[3] = s[3];
        }
      }
    }
  }
  srv->latest_w = width;
  srv->latest_h = height;
  srv->latest_micros = micros;
  srv->fresh = true;
  pthread_cond_broadcast(&srv->cond);
  pthread_mutex_unlock(&srv->lock);
}

void apksim_server_force_redraw(ApksimServer *srv) {
  if (!srv) return;
  pthread_mutex_lock(&srv->lock);
  srv->force_repeat = true;
  srv->wake = true;
  pthread_cond_broadcast(&srv->cond);
  pthread_mutex_unlock(&srv->lock);
}

void apksim_server_wait(ApksimServer *srv) {
  if (!srv) return;
  pthread_mutex_lock(&srv->state_lock);
  srv->api_calls++;
  while (srv->running) {
    pthread_cond_wait(&srv->stop_cond, &srv->state_lock);
  }
  srv->api_calls--;
  pthread_cond_broadcast(&srv->stop_cond);
  pthread_mutex_unlock(&srv->state_lock);
}

void apksim_server_stop(ApksimServer *srv) {
  if (!srv) return;
  pthread_mutex_lock(&srv->state_lock);
  if (!srv->running) {
    pthread_mutex_unlock(&srv->state_lock);
    return;
  }
  // Before anything wakes: a runner may leave with _exit() as soon as apksim_server_wait() returns.
  if (srv->discovery_dir[0]) {
    char f1[1100], f2[1100];
    snprintf(f1, sizeof(f1), "%s/control.port", srv->discovery_dir);
    snprintf(f2, sizeof(f2), "%s/launch.info", srv->discovery_dir);
    unlink(f1);
    unlink(f2);
    rmdir(srv->discovery_dir);
  }
  srv->api_calls++;
  srv->running = false;
  atomic_store(&srv->running_flag, false);
  pthread_cond_broadcast(&srv->stop_cond);
  pthread_mutex_unlock(&srv->state_lock);

  // Wake all active stream subscribers so their threads exit promptly.
  StreamSub **arr = NULL;
  int n = snapshot_subs(srv, &arr);
  for (int i = 0; i < n; i++) {
    sub_close(arr[i]);
    sub_release(arr[i]);
  }
  free(arr);

  pthread_mutex_lock(&srv->lock);
  srv->wake = true;
  pthread_cond_broadcast(&srv->cond);
  pthread_mutex_unlock(&srv->lock);

  pthread_mutex_lock(&srv->still_lock);
  pthread_cond_broadcast(&srv->still_cond);
  pthread_mutex_unlock(&srv->still_lock);

  pthread_mutex_lock(&srv->state_lock);
  srv->api_calls--;
  pthread_cond_broadcast(&srv->stop_cond);
  pthread_mutex_unlock(&srv->state_lock);
}

bool apksim_server_destroy(ApksimServer *srv) {
  if (!srv) return true;
  apksim_server_stop(srv);

  if (srv->accept_started) pthread_join(srv->accept_thread, NULL);
  if (srv->listen_fd >= 0) {
    close(srv->listen_fd);
    srv->listen_fd = -1;
  }
  if (srv->encoder_started) pthread_join(srv->encoder_thread, NULL);
  if (srv->still_started) pthread_join(srv->still_thread, NULL);

  int64_t give_up = apksim_mono_nanos() + (int64_t)APKSIM_DESTROY_WAIT_MS * 1000000LL;
  pthread_mutex_lock(&srv->state_lock);
  while (srv->active_conns > 0 || srv->api_calls > 0) {
    if (apksim_mono_nanos() >= give_up) {
      pthread_mutex_unlock(&srv->state_lock);
      fprintf(stderr, "[apksim] a control command is still running after %d ms: stopping without it\n",
              APKSIM_DESTROY_WAIT_MS);
      fflush(stderr);
      return false;
    }
    struct timespec dl = realtime_after_ms(200);
    (void)pthread_cond_timedwait(&srv->stop_cond, &srv->state_lock, &dl);
  }
  pthread_mutex_unlock(&srv->state_lock);

  still_release_cache(srv);
  free(srv->latest);
  free(srv->last_encoded);
  free(srv->token);
  free(srv->handover);

  pthread_cond_destroy(&srv->still_cond);
  pthread_mutex_destroy(&srv->still_lock);
  pthread_cond_destroy(&srv->cond);
  pthread_mutex_destroy(&srv->lock);
  pthread_mutex_destroy(&srv->active_lock);
  pthread_cond_destroy(&srv->stop_cond);
  pthread_mutex_destroy(&srv->state_lock);
  free(srv);
  return true;
}
