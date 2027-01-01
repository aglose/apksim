// Repeatable C unit & stress test suite for native/ios/common/ios_protocol.c.
// Compiles and runs on both Linux and macOS (with stubbed ios_encoder.h hooks):
//   clang -O2 -Wall -Wextra -Werror -pthread native/ios/common/ios_protocol.c native/ios/common/ios_protocol_test.c -lm -o /tmp/ios_protocol_test && /tmp/ios_protocol_test
//   gcc -O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer -Wall -Wextra -Werror -pthread native/ios/common/ios_protocol.c native/ios/common/ios_protocol_test.c -lm -o /tmp/ios_protocol_test_asan && /tmp/ios_protocol_test_asan

#include "ios_encoder.h"
#include "ios_protocol.h"

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

#define CHECK(cond)                                                                      \
  do {                                                                                   \
    if (!(cond)) {                                                                       \
      fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);                    \
      exit(1);                                                                           \
    }                                                                                    \
  } while (0)

#define CHECK_EQ_INT(a, b)                                                               \
  do {                                                                                   \
    long long _a = (long long)(a);                                                       \
    long long _b = (long long)(b);                                                       \
    if (_a != _b) {                                                                      \
      fprintf(stderr, "FAIL %s:%d: %s (%lld) != %s (%lld)\n",                            \
              __FILE__, __LINE__, #a, _a, #b, _b);                                       \
      exit(1);                                                                           \
    }                                                                                    \
  } while (0)

#define CHECK_STREQ(a, b)                                                                \
  do {                                                                                   \
    const char *_a = (a);                                                                \
    const char *_b = (b);                                                                \
    if (!_a || !_b || strcmp(_a, _b) != 0) {                                             \
      fprintf(stderr, "FAIL %s:%d: '%s' != '%s'\n",                                      \
              __FILE__, __LINE__, _a ? _a : "(null)", _b ? _b : "(null)");               \
      exit(1);                                                                           \
    }                                                                                    \
  } while (0)

// ---------------------------------------------------------------------------
// Deterministic ios_encoder.h stubs (observable by tests)
// ---------------------------------------------------------------------------

struct ApksimH264Encoder {
  int w;
  int h;
  int kbps;
};

static _Atomic int g_h264_opens = 0;
static _Atomic int g_h264_closes = 0;
static _Atomic int g_h264_bitrate_calls = 0;
static _Atomic int g_h264_last_bitrate = 0;
static _Atomic int g_scale_calls = 0;
static _Atomic int g_scale_last_k = 0;
static _Atomic int g_scale_last_tw = 0;
static _Atomic int g_scale_last_th = 0;
static _Atomic int g_jpeg_last_quality = 0;
static _Atomic uint32_t g_jpeg_last_first_px = 0;
static _Atomic bool g_h264_works = true;   // false: a host without a video encoder
static _Atomic int g_jpeg_delay_ms = 0;
static _Atomic int g_h264_key_padding = 0;  // bytes added to a keyframe: enough of them hold the writer in send()
static _Atomic int g_h264_last_px = -1;  // the first byte of the last frame encoded
static _Atomic int g_h264_px_encodes = 0;  // how many in a row had it
static _Atomic int g_png_encodes = 0;
static _Atomic int g_png_last_px = -1;

static void reset_encoder_stats(void) {
  atomic_store(&g_h264_opens, 0);
  atomic_store(&g_h264_closes, 0);
  atomic_store(&g_h264_bitrate_calls, 0);
  atomic_store(&g_h264_last_bitrate, 0);
  atomic_store(&g_scale_calls, 0);
  atomic_store(&g_scale_last_k, 0);
  atomic_store(&g_scale_last_tw, 0);
  atomic_store(&g_scale_last_th, 0);
  atomic_store(&g_jpeg_last_quality, 0);
  atomic_store(&g_jpeg_last_first_px, 0);
}

void apksim_buf_free(ApksimBuf *buf) {
  if (!buf) return;
  free(buf->data);
  buf->data = NULL;
  buf->len = 0;
}

bool apksim_h264_available(void) {
  return atomic_load(&g_h264_works);
}

ApksimH264Encoder *apksim_h264_open(int width, int height, int bitrate_kbps) {
  int ew = width & ~1;
  int eh = height & ~1;
  if (ew < 2 || eh < 2) return NULL;
  ApksimH264Encoder *enc = (ApksimH264Encoder *)calloc(1, sizeof(ApksimH264Encoder));
  if (!enc) return NULL;
  enc->w = ew;
  enc->h = eh;
  enc->kbps = bitrate_kbps;
  atomic_fetch_add(&g_h264_opens, 1);
  atomic_store(&g_h264_last_bitrate, bitrate_kbps);
  return enc;
}

int apksim_h264_width(const ApksimH264Encoder *enc) {
  return enc ? enc->w : 0;
}

int apksim_h264_height(const ApksimH264Encoder *enc) {
  return enc ? enc->h : 0;
}

bool apksim_h264_set_bitrate(ApksimH264Encoder *enc, int bitrate_kbps) {
  if (!enc || bitrate_kbps < 100 || bitrate_kbps > 100000) return false;
  enc->kbps = bitrate_kbps;
  atomic_fetch_add(&g_h264_bitrate_calls, 1);
  atomic_store(&g_h264_last_bitrate, bitrate_kbps);
  return true;
}

bool apksim_h264_encode(ApksimH264Encoder *enc,
                        const uint8_t *pixels,
                        int stride,
                        bool bgra,
                        int64_t pts_micros,
                        bool force_keyframe,
                        ApksimBuf *out_buf) {
  (void)bgra;
  (void)pts_micros;
  if (!enc || !pixels || !out_buf || stride < enc->w * 4) return false;
  // Format: [flag(1)] [00 00 00 01] [nal_type(1)] [kbps_hi kbps_lo] [px0..3]
  size_t len = 12 + (force_keyframe ? (size_t)atomic_load(&g_h264_key_padding) : 0);
  uint8_t *buf = (uint8_t *)calloc(1, len);
  if (!buf) return false;
  if (atomic_load(&g_h264_last_px) != pixels[0]) atomic_store(&g_h264_px_encodes, 0);
  atomic_fetch_add(&g_h264_px_encodes, 1);
  atomic_store(&g_h264_last_px, pixels[0]);
  buf[0] = force_keyframe ? 1 : 0;
  buf[1] = 0x00;
  buf[2] = 0x00;
  buf[3] = 0x00;
  buf[4] = 0x01;
  buf[5] = force_keyframe ? 0x65 : 0x41;
  buf[6] = (uint8_t)((enc->kbps >> 8) & 0xff);
  buf[7] = (uint8_t)(enc->kbps & 0xff);
  memcpy(buf + 8, pixels, 4);
  out_buf->data = buf;
  out_buf->len = len;
  return true;
}

void apksim_h264_close(ApksimH264Encoder *enc) {
  if (!enc) return;
  atomic_fetch_add(&g_h264_closes, 1);
  free(enc);
}

bool apksim_encode_jpeg(const uint8_t *pixels,
                        int width,
                        int height,
                        int stride,
                        bool bgra,
                        int quality,
                        ApksimBuf *out_buf) {
  (void)bgra;
  if (!pixels || !out_buf || width <= 0 || height <= 0 || stride < width * 4) return false;
  atomic_store(&g_jpeg_last_quality, quality);
  uint32_t px = ((uint32_t)pixels[0] << 24) | ((uint32_t)pixels[1] << 16) |
                ((uint32_t)pixels[2] << 8) | (uint32_t)pixels[3];
  atomic_store(&g_jpeg_last_first_px, px);
  if (atomic_load(&g_jpeg_delay_ms) > 0) usleep((useconds_t)atomic_load(&g_jpeg_delay_ms) * 1000u);
  // Minimal synthetic JPEG marker envelope carrying pixel tag & quality
  uint8_t *buf = (uint8_t *)malloc(12);
  if (!buf) return false;
  buf[0] = 0xff;
  buf[1] = 0xd8;
  buf[2] = (uint8_t)(quality & 0xff);
  buf[3] = (uint8_t)(width & 0xff);
  buf[4] = (uint8_t)(height & 0xff);
  buf[5] = 0x00;
  memcpy(buf + 6, pixels, 4);
  buf[10] = 0xff;
  buf[11] = 0xd9;
  out_buf->data = buf;
  out_buf->len = 12;
  return true;
}

bool apksim_encode_png(const uint8_t *pixels,
                       int width,
                       int height,
                       int stride,
                       bool bgra,
                       bool opaque,
                       int prefix_byte,
                       ApksimBuf *out_buf) {
  (void)bgra;
  (void)opaque;
  if (!pixels || !out_buf || width <= 0 || height <= 0 || stride < width * 4) return false;
  atomic_store(&g_png_last_px, pixels[0]);
  atomic_fetch_add(&g_png_encodes, 1);
  static const uint8_t kPngSig[8] = {0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n'};
  size_t pre = (prefix_byte >= 0) ? 1u : 0u;
  size_t len = pre + sizeof(kPngSig) + 4u;
  uint8_t *buf = (uint8_t *)malloc(len);
  if (!buf) return false;
  if (pre) buf[0] = (uint8_t)(prefix_byte & 0xff);
  memcpy(buf + pre, kPngSig, sizeof(kPngSig));
  memcpy(buf + pre + sizeof(kPngSig), pixels, 4);
  out_buf->data = buf;
  out_buf->len = len;
  return true;
}

bool apksim_write_png_file(const char *path,
                           const uint8_t *pixels,
                           int width,
                           int height,
                           int stride,
                           bool bgra,
                           bool opaque) {
  (void)path;
  (void)pixels;
  (void)width;
  (void)height;
  (void)stride;
  (void)bgra;
  (void)opaque;
  return true;
}

void apksim_scale_bgra(const uint8_t *src,
                       int w,
                       int h,
                       uint8_t *dst,
                       int tw,
                       int th,
                       int k) {
  if (!src || !dst || w <= 0 || h <= 0 || tw <= 0 || th <= 0 || k < 2 || k > 16) return;
  atomic_fetch_add(&g_scale_calls, 1);
  atomic_store(&g_scale_last_k, k);
  atomic_store(&g_scale_last_tw, tw);
  atomic_store(&g_scale_last_th, th);
  for (int y = 0; y < th; y++) {
    for (int x = 0; x < tw; x++) {
      const uint8_t *s = src + ((size_t)(y * k) * (size_t)w + (size_t)(x * k)) * 4u;
      uint8_t *d = dst + ((size_t)y * (size_t)tw + (size_t)x) * 4u;
      memcpy(d, s, 4);
    }
  }
}

// ---------------------------------------------------------------------------
// Socket & wire helpers
// ---------------------------------------------------------------------------

static int connect_loopback(int port) {
  int fd = socket(AF_INET, SOCK_STREAM, 0);
  CHECK(fd >= 0);
  struct sockaddr_in addr;
  memset(&addr, 0, sizeof(addr));
  addr.sin_family = AF_INET;
  addr.sin_port = htons((uint16_t)port);
  CHECK_EQ_INT(inet_pton(AF_INET, "127.0.0.1", &addr.sin_addr), 1);
  CHECK_EQ_INT(connect(fd, (struct sockaddr *)&addr, sizeof(addr)), 0);
  return fd;
}

static void send_str(int fd, const char *s) {
  size_t len = strlen(s);
  size_t off = 0;
  while (off < len) {
    ssize_t n = send(fd, s + off, len - off, 0);
    CHECK(n > 0);
    off += (size_t)n;
  }
}

static bool recv_exact_timeout(int fd, uint8_t *buf, size_t n, int timeout_ms) {
  size_t off = 0;
  int64_t deadline = apksim_mono_nanos() + (int64_t)timeout_ms * 1000000LL;
  while (off < n) {
    int64_t rem_ms = (deadline - apksim_mono_nanos()) / 1000000LL;
    if (rem_ms <= 0) return false;
    struct pollfd pfd = {fd, POLLIN, 0};
    int pr = poll(&pfd, 1, (int)rem_ms);
    if (pr <= 0) {
      if (pr < 0 && errno == EINTR) continue;
      return false;
    }
    ssize_t r = recv(fd, buf + off, n - off, 0);
    if (r < 0) {
      if (errno == EINTR) continue;
      return false;
    }
    if (r == 0) return false;
    off += (size_t)r;
  }
  return true;
}

// Reads one '\n'-terminated line into buf (without '\n'). Returns length or -1 on EOF/timeout.
static ssize_t recv_line_timeout(int fd, char *buf, size_t cap, int timeout_ms) {
  size_t len = 0;
  int64_t deadline = apksim_mono_nanos() + (int64_t)timeout_ms * 1000000LL;
  while (len + 1 < cap) {
    int64_t rem_ms = (deadline - apksim_mono_nanos()) / 1000000LL;
    if (rem_ms <= 0) return -1;
    struct pollfd pfd = {fd, POLLIN, 0};
    int pr = poll(&pfd, 1, (int)rem_ms);
    if (pr <= 0) {
      if (pr < 0 && errno == EINTR) continue;
      return -1;
    }
    char c = 0;
    ssize_t r = recv(fd, &c, 1, 0);
    if (r < 0) {
      if (errno == EINTR) continue;
      return -1;
    }
    if (r == 0) return (len > 0) ? (ssize_t)len : -1;
    if (c == '\n') {
      buf[len] = '\0';
      return (ssize_t)len;
    }
    buf[len++] = c;
  }
  buf[len] = '\0';
  return (ssize_t)len;
}

static uint32_t read_be32(const uint8_t *p) {
  return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
         ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

static int64_t read_be64(const uint8_t *p) {
  uint64_t hi = read_be32(p);
  uint64_t lo = read_be32(p + 4);
  return (int64_t)((hi << 32) | lo);
}

typedef struct {
  int32_t header_w;
  int32_t header_h;
  int64_t present_micros;
  int32_t encode_micros;
  uint8_t *payload;
  size_t payload_len;
} WireFrame;

static bool recv_wire_frame(int fd, WireFrame *out, int timeout_ms) {
  memset(out, 0, sizeof(*out));
  uint8_t hdr[24];
  if (!recv_exact_timeout(fd, hdr, sizeof(hdr), timeout_ms)) return false;
  uint32_t total_len = read_be32(hdr + 0);
  CHECK(total_len >= 20 && total_len <= 67108864u);
  out->header_w = (int32_t)read_be32(hdr + 4);
  out->header_h = (int32_t)read_be32(hdr + 8);
  out->present_micros = read_be64(hdr + 12);
  out->encode_micros = (int32_t)read_be32(hdr + 20);
  out->payload_len = total_len - 20u;
  if (out->payload_len > 0) {
    out->payload = (uint8_t *)malloc(out->payload_len);
    CHECK(out->payload != NULL);
    if (!recv_exact_timeout(fd, out->payload, out->payload_len, timeout_ms)) {
      free(out->payload);
      out->payload = NULL;
      return false;
    }
  }
  return true;
}

static void free_wire_frame(WireFrame *f) {
  free(f->payload);
  f->payload = NULL;
  f->payload_len = 0;
}

static void fill_solid(uint8_t *pix, int w, int h, uint8_t c0, uint8_t c1, uint8_t c2, uint8_t c3) {
  size_t n = (size_t)w * (size_t)h;
  for (size_t i = 0; i < n; i++) {
    pix[i * 4 + 0] = c0;
    pix[i * 4 + 1] = c1;
    pix[i * 4 + 2] = c2;
    pix[i * 4 + 3] = c3;
  }
}

// ---------------------------------------------------------------------------
// Mock Backend
// ---------------------------------------------------------------------------

typedef struct {
  _Atomic int redraw_count;
  _Atomic int active_on_count;
  _Atomic int active_off_count;
  _Atomic int cmd_count;
  _Atomic int active_now;
  _Atomic int inactive_delay_ms;  // on_stream_active(false) takes this long to act
  _Atomic int hang_state;         // the `hang` command: 1 while it runs, until set to 2; 3 once it has returned
} TestBackendCtx;

static int test_handle_command(void *ctx,
                               const char *raw_line,
                               int argc,
                               char **argv,
                               char *reply_buf,
                               size_t reply_cap,
                               char **heap_reply) {
  TestBackendCtx *b = (TestBackendCtx *)ctx;
  if (b) atomic_fetch_add(&b->cmd_count, 1);

  if (argc >= 1 && strcmp(argv[0], "ping") == 0) {
    snprintf(reply_buf, reply_cap, "pong");
    return 0;
  }
  if (argc >= 1 && strcmp(argv[0], "echo") == 0) {
    const char *rest = strlen(raw_line) > 5 ? raw_line + 5 : "";
    snprintf(reply_buf, reply_cap, "echo: %s", rest);
    return 0;
  }
  if (argc >= 1 && strcmp(argv[0], "multiline") == 0) {
    snprintf(reply_buf, reply_cap, "  first \r\n\tsecond\n\nthird  ");
    return 0;
  }
  if (argc >= 1 && strcmp(argv[0], "heapmulti") == 0) {
    *heap_reply = strdup("alpha\r\nbeta\ngamma");
    return 0;
  }
  if (argc >= 1 && strcmp(argv[0], "big") == 0) {
    size_t n = 1u << 20;
    char *big = (char *)malloc(n + 1);
    CHECK(big != NULL);
    memset(big, 'x', n);
    big[n] = '\0';
    *heap_reply = big;
    return 0;
  }
  if (argc >= 1 && strcmp(argv[0], "hang") == 0) {
    atomic_store(&b->hang_state, 1);
    while (atomic_load(&b->hang_state) != 2) usleep(5000);
    snprintf(reply_buf, reply_cap, "ok");
    atomic_store(&b->hang_state, 3);
    return 0;
  }
  if (argc >= 1 && strcmp(argv[0], "quit") == 0) {
    snprintf(reply_buf, reply_cap, "ok");
    return 1;
  }
  snprintf(reply_buf, reply_cap, "unknown command: %s", argc > 0 ? argv[0] : "");
  return 0;
}

static void test_request_redraw(void *ctx) {
  TestBackendCtx *b = (TestBackendCtx *)ctx;
  if (b) atomic_fetch_add(&b->redraw_count, 1);
}

static void test_on_stream_active(void *ctx, bool active) {
  TestBackendCtx *b = (TestBackendCtx *)ctx;
  if (!b) return;
  if (!active) usleep((useconds_t)atomic_load(&b->inactive_delay_ms) * 1000u);
  atomic_store(&b->active_now, active ? 1 : 0);
  if (active) atomic_fetch_add(&b->active_on_count, 1);
  else atomic_fetch_add(&b->active_off_count, 1);
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

static void test_sanitize_one_line(void) {
  char *s = apksim_sanitize_one_line(NULL);
  CHECK_STREQ(s, "null");
  free(s);

  s = apksim_sanitize_one_line("already clean");
  CHECK_STREQ(s, "already clean");
  free(s);

  s = apksim_sanitize_one_line("  line1 \r\n  line2\n\n\tline3  ");
  CHECK_STREQ(s, "line1; line2; line3");
  free(s);

  s = apksim_sanitize_one_line("\r\n\n");
  CHECK_STREQ(s, "");
  free(s);

  printf("PASS test_sanitize_one_line\n");
}

static void write_file_str(const char *path, const char *s) {
  FILE *f = fopen(path, "wb");
  CHECK(f != NULL);
  CHECK_EQ_INT(fwrite(s, 1, strlen(s), f), strlen(s));
  CHECK_EQ_INT(fclose(f), 0);
}

static void test_invalid_token_files(void) {
  TestBackendCtx bctx = {0};
  ApksimBackend backend = {&bctx, test_handle_command, test_request_redraw, test_on_stream_active, NULL};

  // Missing token file
  ApksimControlConfig cfg;
  memset(&cfg, 0, sizeof(cfg));
  cfg.token_file = "/tmp/apksim-nonexistent-token-file-99999";
  CHECK(apksim_server_start(&cfg, &backend) == NULL);

  // An empty path is no wish for a port without a token
  cfg.token_file = "";
  CHECK(apksim_server_start(&cfg, &backend) == NULL);

  // Too short (< 16 bytes)
  char tmp1[] = "/tmp/apksim-tok-short-XXXXXX";
  int fd1 = mkstemp(tmp1);
  CHECK(fd1 >= 0);
  close(fd1);
  write_file_str(tmp1, "short_token\n");
  cfg.token_file = tmp1;
  CHECK(apksim_server_start(&cfg, &backend) == NULL);
  unlink(tmp1);

  // Contains internal whitespace
  char tmp2[] = "/tmp/apksim-tok-ws-XXXXXX";
  int fd2 = mkstemp(tmp2);
  CHECK(fd2 >= 0);
  close(fd2);
  write_file_str(tmp2, "12345678 901234567890\n");
  cfg.token_file = tmp2;
  CHECK(apksim_server_start(&cfg, &backend) == NULL);
  unlink(tmp2);

  printf("PASS test_invalid_token_files\n");
}

static void test_loopback_announce_discovery_and_pipelining(void) {
  char state_dir[] = "/tmp/apksim-proto-state-XXXXXX";
  CHECK(mkdtemp(state_dir) != NULL);

  TestBackendCtx bctx = {0};
  ApksimBackend backend = {&bctx, test_handle_command, test_request_redraw, test_on_stream_active, NULL};

  ApksimControlConfig cfg;
  memset(&cfg, 0, sizeof(cfg));
  cfg.port = 0;
  cfg.bind_addr = "127.0.0.1";
  cfg.announce_port = true;
  cfg.state_dir = state_dir;
  cfg.app_path = "/tmp/Fake.app";
  cfg.device_name = "iPhone 16 Pro";
  cfg.owner_name = "test";
  cfg.backend_name = "coresim";
  cfg.bundle_id = "com.example.proto";

  // Capture stderr to assert `[apksim] control port <N>`
  int pipefd[2];
  CHECK_EQ_INT(pipe(pipefd), 0);
  fflush(stderr);
  int saved_stderr = dup(STDERR_FILENO);
  CHECK(saved_stderr >= 0);
  CHECK(dup2(pipefd[1], STDERR_FILENO) >= 0);
  close(pipefd[1]);

  ApksimServer *srv = apksim_server_start(&cfg, &backend);

  fflush(stderr);
  CHECK(dup2(saved_stderr, STDERR_FILENO) >= 0);
  close(saved_stderr);

  char err_buf[512];
  memset(err_buf, 0, sizeof(err_buf));
  ssize_t nr = read(pipefd[0], err_buf, sizeof(err_buf) - 1);
  close(pipefd[0]);
  CHECK(srv != NULL);
  int port = apksim_server_port(srv);
  CHECK(port > 0);
  CHECK(nr > 0);

  char expected_announce[128];
  snprintf(expected_announce, sizeof(expected_announce), "[apksim] control port %d\n", port);
  CHECK(strstr(err_buf, expected_announce) != NULL);

  // Verify discovery files
  char disc_dir[256], pfile[300], ifile[300];
  snprintf(disc_dir, sizeof(disc_dir), "%s/tmp/%ld", state_dir, (long)getpid());
  snprintf(pfile, sizeof(pfile), "%s/control.port", disc_dir);
  snprintf(ifile, sizeof(ifile), "%s/launch.info", disc_dir);
  FILE *pf = fopen(pfile, "rb");
  CHECK(pf != NULL);
  int disc_port = 0;
  CHECK_EQ_INT(fscanf(pf, "%d", &disc_port), 1);
  fclose(pf);
  CHECK_EQ_INT(disc_port, port);

  FILE *inf = fopen(ifile, "rb");
  CHECK(inf != NULL);
  char info_txt[1024];
  size_t ilen = fread(info_txt, 1, sizeof(info_txt) - 1, inf);
  info_txt[ilen] = '\0';
  fclose(inf);
  CHECK(strstr(info_txt, "platform=ios\n") != NULL);
  CHECK(strstr(info_txt, "backend=coresim\n") != NULL);
  CHECK(strstr(info_txt, "bundleId=com.example.proto\n") != NULL);

  // Pipelined commands + auth no-op when token is unset + multiline sanitization
  int fd = connect_loopback(port);
  send_str(fd,
           "auth ignored\n"
           "ping\r\n"
           "echo hello   world\n"
           "multiline\n"
           "heapmulti\n"
           "boguscmd 1 2\n");

  char line[512];
  CHECK(recv_line_timeout(fd, line, sizeof(line), 2000) > 0);
  CHECK_STREQ(line, "ok");
  CHECK(recv_line_timeout(fd, line, sizeof(line), 2000) > 0);
  CHECK_STREQ(line, "pong");
  CHECK(recv_line_timeout(fd, line, sizeof(line), 2000) > 0);
  CHECK_STREQ(line, "echo: hello   world");
  CHECK(recv_line_timeout(fd, line, sizeof(line), 2000) > 0);
  CHECK_STREQ(line, "first; second; third");
  CHECK(recv_line_timeout(fd, line, sizeof(line), 2000) > 0);
  CHECK_STREQ(line, "alpha; beta; gamma");
  CHECK(recv_line_timeout(fd, line, sizeof(line), 2000) > 0);
  CHECK_STREQ(line, "unknown command: boguscmd");
  close(fd);

  // Discovery files must be gone once the server stops: a runner may _exit() without waiting for destroy
  apksim_server_stop(srv);
  struct stat st;
  CHECK(stat(pfile, &st) != 0);
  CHECK(stat(ifile, &st) != 0);
  CHECK(stat(disc_dir, &st) != 0);
  apksim_server_destroy(srv);

  char tmp_sub[300];
  snprintf(tmp_sub, sizeof(tmp_sub), "%s/tmp", state_dir);
  rmdir(tmp_sub);
  rmdir(state_dir);

  printf("PASS test_loopback_announce_discovery_and_pipelining\n");
}

static void test_http_csrf_guard(void) {
  TestBackendCtx bctx = {0};
  ApksimBackend backend = {&bctx, test_handle_command, NULL, NULL, NULL};
  ApksimControlConfig cfg;
  memset(&cfg, 0, sizeof(cfg));
  cfg.port = 0;

  ApksimServer *srv = apksim_server_start(&cfg, &backend);
  CHECK(srv != NULL);
  int port = apksim_server_port(srv);

  const char *http_reqs[] = {
      "GET / HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n",
      "  POST /control HTTP/1.0\r\n\r\n",
  };
  for (size_t i = 0; i < 2; i++) {
    int fd = connect_loopback(port);
    send_str(fd, http_reqs[i]);
    uint8_t b = 0;
    struct pollfd pfd = {fd, POLLIN, 0};
    int pr = poll(&pfd, 1, 2000);
    CHECK(pr == 1);
    ssize_t r = recv(fd, &b, 1, 0);
    // Must close silently with 0 bytes sent
    CHECK_EQ_INT(r, 0);
    close(fd);
  }
  CHECK_EQ_INT(atomic_load(&bctx.cmd_count), 0);

  apksim_server_destroy(srv);
  printf("PASS test_http_csrf_guard\n");
}

static void test_token_auth(void) {
  char tok_path[] = "/tmp/apksim-tok-ok-XXXXXX";
  int tfd = mkstemp(tok_path);
  CHECK(tfd >= 0);
  close(tfd);
  const char *secret = "0123456789abcdef_super_secret";
  char file_body[128];
  snprintf(file_body, sizeof(file_body), "  %s \n", secret);
  write_file_str(tok_path, file_body);

  TestBackendCtx bctx = {0};
  ApksimBackend backend = {&bctx, test_handle_command, NULL, NULL, NULL};
  ApksimControlConfig cfg;
  memset(&cfg, 0, sizeof(cfg));
  cfg.port = 0;
  cfg.token_file = tok_path;

  ApksimServer *srv = apksim_server_start(&cfg, &backend);
  CHECK(srv != NULL);
  int port = apksim_server_port(srv);
  const char *expected_err =
      "error: this control channel wants `auth TOKEN` first (--control-token-file)";

  // 1. Missing auth
  {
    int fd = connect_loopback(port);
    send_str(fd, "ping\n");
    char line[256];
    CHECK(recv_line_timeout(fd, line, sizeof(line), 2000) > 0);
    CHECK_STREQ(line, expected_err);
    uint8_t b = 0;
    CHECK_EQ_INT(recv(fd, &b, 1, 0), 0);
    close(fd);
  }

  // 2. Wrong token (same length)
  {
    int fd = connect_loopback(port);
    send_str(fd, "auth 0123456789abcdef_wrong_secret\n");
    char line[256];
    CHECK(recv_line_timeout(fd, line, sizeof(line), 2000) > 0);
    CHECK_STREQ(line, expected_err);
    uint8_t b = 0;
    CHECK_EQ_INT(recv(fd, &b, 1, 0), 0);
    close(fd);
  }

  // 3. Bare `auth` without token
  {
    int fd = connect_loopback(port);
    send_str(fd, "auth\n");
    char line[256];
    CHECK(recv_line_timeout(fd, line, sizeof(line), 2000) > 0);
    CHECK_STREQ(line, expected_err);
    close(fd);
  }

  // 4. HTTP still rejected silently even with token configured
  {
    int fd = connect_loopback(port);
    send_str(fd, "GET / HTTP/1.1\r\n\r\n");
    uint8_t b = 0;
    struct pollfd pfd = {fd, POLLIN, 0};
    CHECK_EQ_INT(poll(&pfd, 1, 2000), 1);
    CHECK_EQ_INT(recv(fd, &b, 1, 0), 0);
    close(fd);
  }

  // 5. Correct token + pipelined command
  {
    int fd = connect_loopback(port);
    char req[256];
    snprintf(req, sizeof(req), "auth %s\nping\n", secret);
    send_str(fd, req);
    char line[256];
    CHECK(recv_line_timeout(fd, line, sizeof(line), 2000) > 0);
    CHECK_STREQ(line, "ok");
    CHECK(recv_line_timeout(fd, line, sizeof(line), 2000) > 0);
    CHECK_STREQ(line, "pong");
    close(fd);
  }

  apksim_server_destroy(srv);
  unlink(tok_path);
  printf("PASS test_token_auth\n");
}

static void test_jpeg_stream_and_dedup(void) {
  reset_encoder_stats();
  TestBackendCtx bctx = {0};
  ApksimBackend backend = {&bctx, test_handle_command, test_request_redraw, test_on_stream_active, NULL};
  ApksimControlConfig cfg;
  memset(&cfg, 0, sizeof(cfg));
  cfg.port = 0;

  ApksimServer *srv = apksim_server_start(&cfg, &backend);
  CHECK(srv != NULL);
  CHECK(!apksim_server_has_subscribers(srv));
  int port = apksim_server_port(srv);

  int fd = connect_loopback(port);
  send_str(fd, "stream 75\n");
  char line[128];
  CHECK(recv_line_timeout(fd, line, sizeof(line), 2000) > 0);
  CHECK_STREQ(line, "ok stream");
  CHECK(apksim_server_has_subscribers(srv));
  for (int i = 0; i < 50 && (atomic_load(&bctx.active_on_count) < 1 || atomic_load(&bctx.redraw_count) < 1); i++) {
    usleep(10000);
  }
  CHECK(atomic_load(&bctx.active_on_count) >= 1);
  CHECK(atomic_load(&bctx.redraw_count) >= 1);

  int w = 64, h = 48;
  uint8_t *pix = (uint8_t *)malloc((size_t)w * (size_t)h * 4u);
  CHECK(pix != NULL);
  fill_solid(pix, w, h, 0x11, 0x22, 0x33, 0xff);  // BGRA
  apksim_server_push_frame(srv, pix, w, h, w * 4, true);

  WireFrame f1;
  CHECK(recv_wire_frame(fd, &f1, 2000));
  CHECK_EQ_INT(f1.header_w, w);
  CHECK_EQ_INT(f1.header_h, h);
  CHECK(f1.present_micros > 0);
  CHECK(f1.encode_micros >= 0);
  CHECK_EQ_INT(f1.payload_len, 12);
  CHECK_EQ_INT(f1.payload[0], 0xff);
  CHECK_EQ_INT(f1.payload[1], 0xd8);
  CHECK_EQ_INT(f1.payload[2], 75);
  CHECK_EQ_INT(f1.payload[6], 0x11);
  CHECK_EQ_INT(f1.payload[7], 0x22);
  CHECK_EQ_INT(f1.payload[8], 0x33);
  CHECK_EQ_INT(f1.payload[10], 0xff);
  CHECK_EQ_INT(f1.payload[11], 0xd9);
  free_wire_frame(&f1);

  // Duplicate suppression: same bytes -> no frame within 120ms
  apksim_server_push_frame(srv, pix, w, h, w * 4, true);
  struct pollfd pfd = {fd, POLLIN, 0};
  CHECK_EQ_INT(poll(&pfd, 1, 120), 0);

  // Force redraw -> re-emits frame even with identical bytes
  apksim_server_force_redraw(srv);
  WireFrame f2;
  CHECK(recv_wire_frame(fd, &f2, 2000));
  CHECK_EQ_INT(f2.header_w, w);
  CHECK_EQ_INT(f2.header_h, h);
  free_wire_frame(&f2);

  // RGBA input (bgra=false): R=0xAA, G=0xBB, B=0xCC, A=0xFF -> stored as BGRA (0xCC, 0xBB, 0xAA, 0xFF)
  fill_solid(pix, w, h, 0xAA, 0xBB, 0xCC, 0xFF);
  apksim_server_push_frame(srv, pix, w, h, w * 4, false);
  WireFrame f3;
  CHECK(recv_wire_frame(fd, &f3, 2000));
  CHECK_EQ_INT(f3.payload[6], 0xCC);
  CHECK_EQ_INT(f3.payload[7], 0xBB);
  CHECK_EQ_INT(f3.payload[8], 0xAA);
  CHECK_EQ_INT(f3.payload[9], 0xFF);
  free_wire_frame(&f3);

  // Explicit codec handshake with `bars`
  int fd2 = connect_loopback(port);
  send_str(fd2, "stream 85 jpeg bars\n");
  CHECK(recv_line_timeout(fd2, line, sizeof(line), 2000) > 0);
  CHECK_STREQ(line, "ok stream jpeg");

  atomic_store(&bctx.inactive_delay_ms, 100);  // the subscriber is gone before the callback says so
  close(fd);
  close(fd2);
  // Wait for the server to notice the disconnects, and then to report them: the callback comes after the count is 0.
  for (int i = 0; i < 80 && (apksim_server_has_subscribers(srv) || atomic_load(&bctx.active_off_count) < 1); i++) {
    usleep(25000);
  }
  CHECK(!apksim_server_has_subscribers(srv));
  CHECK(atomic_load(&bctx.active_off_count) >= 1);

  free(pix);
  apksim_server_destroy(srv);
  printf("PASS test_jpeg_stream_and_dedup\n");
}

static void test_h264_refinements_still_viewport_pace_bitrate_key(void) {
  reset_encoder_stats();
  TestBackendCtx bctx = {0};
  ApksimBackend backend = {&bctx, test_handle_command, test_request_redraw, test_on_stream_active, NULL};
  ApksimControlConfig cfg;
  memset(&cfg, 0, sizeof(cfg));
  cfg.port = 0;

  ApksimServer *srv = apksim_server_start(&cfg, &backend);
  CHECK(srv != NULL);
  int port = apksim_server_port(srv);

  int fd = connect_loopback(port);
  send_str(fd, "stream 80 h264 3000 still bars\n");
  char line[128];
  CHECK(recv_line_timeout(fd, line, sizeof(line), 2000) > 0);
  CHECK_STREQ(line, "ok stream h264");

  int w = 100, h = 200;
  uint8_t *pix = (uint8_t *)malloc((size_t)w * (size_t)h * 4u);
  CHECK(pix != NULL);
  fill_solid(pix, w, h, 0x10, 0x20, 0x30, 0xff);
  apksim_server_push_frame(srv, pix, w, h, w * 4, true);

  // 1. Initial IDR keyframe (flag 1)
  WireFrame f0;
  CHECK(recv_wire_frame(fd, &f0, 2000));
  CHECK_EQ_INT(f0.header_w, w);
  CHECK_EQ_INT(f0.header_h, h);
  CHECK(f0.payload_len >= 8);
  CHECK_EQ_INT(f0.payload[0], 1);  // keyframe
  CHECK_EQ_INT(f0.payload[1], 0x00);
  CHECK_EQ_INT(f0.payload[2], 0x00);
  CHECK_EQ_INT(f0.payload[3], 0x00);
  CHECK_EQ_INT(f0.payload[4], 0x01);
  CHECK_EQ_INT(((int)f0.payload[6] << 8) | f0.payload[7], 3000);
  free_wire_frame(&f0);

  // 2. Two refinement delta frames (flag 0) at ~120ms intervals
  for (int r = 0; r < 2; r++) {
    WireFrame rf;
    CHECK(recv_wire_frame(fd, &rf, 2000));
    CHECK_EQ_INT(rf.header_w, w);
    CHECK_EQ_INT(rf.header_h, h);
    CHECK_EQ_INT(rf.payload[0], 0);  // delta refinement
    CHECK_EQ_INT(rf.payload[4], 0x01);
    free_wire_frame(&rf);
  }

  // 3. Settled lossless PNG still (flag 2 + PNG magic)
  WireFrame sf;
  CHECK(recv_wire_frame(fd, &sf, 2000));
  CHECK_EQ_INT(sf.header_w, w);
  CHECK_EQ_INT(sf.header_h, h);
  CHECK(sf.payload_len >= 9);
  CHECK_EQ_INT(sf.payload[0], 2);  // still flag
  CHECK_EQ_INT(sf.payload[1], 0x89);
  CHECK_EQ_INT(sf.payload[2], 'P');
  CHECK_EQ_INT(sf.payload[3], 'N');
  CHECK_EQ_INT(sf.payload[4], 'G');
  free_wire_frame(&sf);

  // 4. `key` command forces an immediate flag-1 keyframe without pushing new pixels
  send_str(fd, "key\n");
  WireFrame kf;
  CHECK(recv_wire_frame(fd, &kf, 2000));
  CHECK_EQ_INT(kf.payload[0], 1);
  free_wire_frame(&kf);

  // 5. `bitrate 1500` updates encoder bitrate in-place without reopening session
  int opens_before = atomic_load(&g_h264_opens);
  send_str(fd, "bitrate 1500\n");
  usleep(40000);
  fill_solid(pix, w, h, 0x40, 0x50, 0x60, 0xff);
  apksim_server_push_frame(srv, pix, w, h, w * 4, true);

  WireFrame bf;
  bool saw_new_bitrate = false;
  for (int tries = 0; tries < 6; tries++) {
    CHECK(recv_wire_frame(fd, &bf, 2000));
    if (bf.payload[0] != 2 && bf.payload_len >= 8) {
      int br = ((int)bf.payload[6] << 8) | bf.payload[7];
      if (br == 1500) {
        saw_new_bitrate = true;
        free_wire_frame(&bf);
        break;
      }
    }
    free_wire_frame(&bf);
  }
  CHECK(saw_new_bitrate);
  CHECK(atomic_load(&g_h264_bitrate_calls) >= 1);
  CHECK_EQ_INT(atomic_load(&g_h264_last_bitrate), 1500);
  CHECK_EQ_INT(atomic_load(&g_h264_opens), opens_before);

  // 6. `viewport 50 100` -> k=2, encoded 50x100, packed headerW/headerH
  send_str(fd, "viewport 50 100\n");
  int32_t expect_hw = (50 & 0xffff) | ((w & 0xffff) << 16);
  int32_t expect_hh = (100 & 0xffff) | ((h & 0xffff) << 16);
  bool saw_scaled = false;
  for (int tries = 0; tries < 8; tries++) {
    WireFrame vf;
    CHECK(recv_wire_frame(fd, &vf, 2000));
    if (vf.header_w == expect_hw && vf.header_h == expect_hh && vf.payload[0] == 1) {
      saw_scaled = true;
      free_wire_frame(&vf);
      break;
    }
    free_wire_frame(&vf);
  }
  CHECK(saw_scaled);
  CHECK(atomic_load(&g_scale_calls) >= 1);
  CHECK_EQ_INT(atomic_load(&g_scale_last_k), 2);
  CHECK_EQ_INT(atomic_load(&g_scale_last_tw), 50);
  CHECK_EQ_INT(atomic_load(&g_scale_last_th), 100);

  // 7. `viewport 0 0` resets to full resolution (upper 16 bits == 0)
  send_str(fd, "viewport 0 0\n");
  bool saw_full = false;
  for (int tries = 0; tries < 8; tries++) {
    WireFrame vf;
    CHECK(recv_wire_frame(fd, &vf, 2000));
    if (vf.header_w == w && vf.header_h == h && vf.payload[0] == 1) {
      saw_full = true;
      free_wire_frame(&vf);
      break;
    }
    free_wire_frame(&vf);
  }
  CHECK(saw_full);

  // 8. `pace 180` throttles consecutive distinct frames
  send_str(fd, "pace 180\n");
  usleep(50000);
  fill_solid(pix, w, h, 0x71, 0x72, 0x73, 0xff);
  apksim_server_push_frame(srv, pix, w, h, w * 4, true);

  int64_t t_first = 0;
  for (int tries = 0; tries < 8; tries++) {
    WireFrame pf;
    CHECK(recv_wire_frame(fd, &pf, 2000));
    if (pf.payload[0] != 2 && pf.payload_len >= 12 && pf.payload[8] == 0x71) {
      t_first = apksim_mono_nanos();
      free_wire_frame(&pf);
      break;
    }
    free_wire_frame(&pf);
  }
  CHECK(t_first > 0);

  // Push next distinct frame right away; pacing must delay it ~180ms
  usleep(10000);
  fill_solid(pix, w, h, 0x81, 0x82, 0x83, 0xff);
  apksim_server_push_frame(srv, pix, w, h, w * 4, true);

  int64_t t_second = 0;
  for (int tries = 0; tries < 8; tries++) {
    WireFrame pf;
    CHECK(recv_wire_frame(fd, &pf, 2000));
    if (pf.payload[0] != 2 && pf.payload_len >= 12 && pf.payload[8] == 0x81) {
      t_second = apksim_mono_nanos();
      free_wire_frame(&pf);
      break;
    }
    free_wire_frame(&pf);
  }
  CHECK(t_second > 0);
  int64_t delta_ms = (t_second - t_first) / 1000000LL;
  CHECK(delta_ms >= 100);

  close(fd);
  free(pix);
  apksim_server_destroy(srv);
  CHECK_EQ_INT(atomic_load(&g_h264_opens), atomic_load(&g_h264_closes));
  printf("PASS test_h264_refinements_still_viewport_pace_bitrate_key (pace delta=%lldms)\n",
         (long long)delta_ms);
}

static void *wait_thread_fn(void *arg) {
  ApksimServer *srv = (ApksimServer *)arg;
  apksim_server_wait(srv);
  return NULL;
}

static void test_idle_clients_and_quit_shutdown(void) {
  TestBackendCtx bctx = {0};
  ApksimBackend backend = {&bctx, test_handle_command, test_request_redraw, test_on_stream_active, NULL};
  ApksimControlConfig cfg;
  memset(&cfg, 0, sizeof(cfg));
  cfg.port = 0;

  ApksimServer *srv = apksim_server_start(&cfg, &backend);
  CHECK(srv != NULL);
  int port = apksim_server_port(srv);

  pthread_t waiter;
  CHECK_EQ_INT(pthread_create(&waiter, NULL, wait_thread_fn, srv), 0);

  // Open 4 completely idle control connections (never send anything)
  int idle_fds[4];
  for (int i = 0; i < 4; i++) {
    idle_fds[i] = connect_loopback(port);
  }

  // Open 1 pinged-then-idle control connection
  int used_fd = connect_loopback(port);
  send_str(used_fd, "ping\n");
  char line[128];
  CHECK(recv_line_timeout(used_fd, line, sizeof(line), 2000) > 0);
  CHECK_STREQ(line, "pong");

  // Open 1 active stream connection (kept open while quitting)
  int stream_fd = connect_loopback(port);
  send_str(stream_fd, "stream 80 h264 2000 still\n");
  CHECK(recv_line_timeout(stream_fd, line, sizeof(line), 2000) > 0);
  CHECK_STREQ(line, "ok stream h264");

  // Send `quit` on a separate connection
  int quit_fd = connect_loopback(port);
  int64_t t0 = apksim_mono_nanos();
  send_str(quit_fd, "quit\n");
  CHECK(recv_line_timeout(quit_fd, line, sizeof(line), 2000) > 0);
  CHECK_STREQ(line, "ok");

  // apksim_server_wait() must unblock promptly, and destroy must NOT hang or UAF
  // even while idle_fds, used_fd, and stream_fd are still held open by the client!
  CHECK_EQ_INT(pthread_join(waiter, NULL), 0);
  apksim_server_destroy(srv);
  int64_t elapsed_ms = (apksim_mono_nanos() - t0) / 1000000LL;
  CHECK(elapsed_ms < 2000);

  close(quit_fd);
  close(stream_fd);
  close(used_fd);
  for (int i = 0; i < 4; i++) close(idle_fds[i]);

  printf("PASS test_idle_clients_and_quit_shutdown (shutdown=%lldms)\n", (long long)elapsed_ms);
}

// ---------------------------------------------------------------------------
// Regressions: except for test_jpeg_without_h264, each failed before the fix its comment describes
// ---------------------------------------------------------------------------

static ApksimServer *start_test_server(TestBackendCtx *bctx, int port) {
  ApksimBackend backend = {bctx, test_handle_command, test_request_redraw, test_on_stream_active, NULL};
  ApksimControlConfig cfg;
  memset(&cfg, 0, sizeof(cfg));
  cfg.port = port;
  return apksim_server_start(&cfg, &backend);
}

typedef struct {
  int port;
  bool streams;
  _Atomic bool *stop;
  _Atomic int *done;
  _Atomic int *broken;
} ChurnArg;

static void *churn_thread(void *arg) {
  ChurnArg *a = (ChurnArg *)arg;
  const char *cmd = a->streams ? "stream 80 h264,jpeg 4000 still\n" : "ping\n";
  const char *want = a->streams ? "ok stream h264" : "pong";
  for (int n = 0; !atomic_load(a->stop); n++) {
    int fd = connect_loopback(a->port);
    char line[128] = {0};
    size_t len = strlen(cmd);
    if (send(fd, cmd, len, 0) != (ssize_t)len || recv_line_timeout(fd, line, sizeof(line), 2000) < 0 ||
        strcmp(line, want) != 0) {
      atomic_fetch_add(a->broken, 1);
    }
    atomic_fetch_add(a->done, 1);
    struct linger lg = {1, 0};  // every other one leaves with a reset rather than an orderly close
    if (n & 1) setsockopt(fd, SOL_SOCKET, SO_LINGER, &lg, sizeof(lg));
    close(fd);
    usleep(2000);  // so as not to use up macOS's 16,000 ephemeral ports
  }
  return NULL;
}

// A stream's reader thread used the socket after its writer had closed it: by then the number was another client's
// connection, whose bytes it read and which it shut down.
static void test_stream_churn_spares_other_connections(void) {
  TestBackendCtx bctx = {0};
  ApksimServer *srv = start_test_server(&bctx, 0);
  CHECK(srv != NULL);

  _Atomic bool stop = false;
  _Atomic int done = 0, broken = 0;
  pthread_t th[8];
  ChurnArg args[8];
  for (int i = 0; i < 8; i++) {
    args[i] = (ChurnArg){apksim_server_port(srv), i % 2 == 0, &stop, &done, &broken};
    CHECK_EQ_INT(pthread_create(&th[i], NULL, churn_thread, &args[i]), 0);
  }
  uint8_t pix[32 * 32 * 4];
  for (int n = 0; n < 2000; n++) {
    memset(pix, n, sizeof(pix));
    apksim_server_push_frame(srv, pix, (n & 32) ? 32 : 16, 32, 32 * 4, true);
    usleep(1000);
  }
  atomic_store(&stop, true);
  for (int i = 0; i < 8; i++) pthread_join(th[i], NULL);
  CHECK(atomic_load(&done) > 100);
  CHECK_EQ_INT(atomic_load(&broken), 0);

  for (int i = 0; i < 100 && apksim_server_has_subscribers(srv); i++) usleep(20000);
  CHECK(!apksim_server_has_subscribers(srv));
  apksim_server_destroy(srv);
  CHECK_EQ_INT(atomic_load(&bctx.active_on_count), atomic_load(&bctx.active_off_count));
  printf("PASS test_stream_churn_spares_other_connections (%d connections)\n", atomic_load(&done));
}

// A page reload: the old stream's on_stream_active(false) arrived after the new one's `true`, so the runner stopped
// capturing with a viewer attached.
static void test_stream_active_after_reconnect(void) {
  TestBackendCtx bctx = {0};
  atomic_store(&bctx.inactive_delay_ms, 150);
  ApksimServer *srv = start_test_server(&bctx, 0);
  CHECK(srv != NULL);
  char line[64];

  int old_fd = connect_loopback(apksim_server_port(srv));
  send_str(old_fd, "stream 80\n");
  CHECK(recv_line_timeout(old_fd, line, sizeof(line), 2000) > 0);
  for (int i = 0; i < 100 && !atomic_load(&bctx.active_now); i++) usleep(10000);
  CHECK_EQ_INT(atomic_load(&bctx.active_now), 1);
  close(old_fd);
  for (int i = 0; i < 200 && apksim_server_has_subscribers(srv); i++) usleep(1000);

  int new_fd = connect_loopback(apksim_server_port(srv));
  send_str(new_fd, "stream 80\n");
  CHECK(recv_line_timeout(new_fd, line, sizeof(line), 2000) > 0);
  for (int i = 0; i < 300 && (atomic_load(&bctx.active_on_count) < 2 || atomic_load(&bctx.active_off_count) < 1); i++) {
    usleep(10000);
  }
  CHECK(apksim_server_has_subscribers(srv));
  CHECK_EQ_INT(atomic_load(&bctx.active_now), 1);

  close(new_fd);
  apksim_server_destroy(srv);
  printf("PASS test_stream_active_after_reconnect\n");
}

// `viewport` sent while the first frame was being encoded: that frame, still at the old size, counted as the answer, and
// a screen that did not change was never sent at the new one.
static void test_viewport_during_encode(void) {
  TestBackendCtx bctx = {0};
  ApksimServer *srv = start_test_server(&bctx, 0);
  CHECK(srv != NULL);
  atomic_store(&g_jpeg_delay_ms, 150);
  int w = 64, h = 128;
  uint8_t *pix = (uint8_t *)malloc((size_t)w * (size_t)h * 4u);
  CHECK(pix != NULL);
  fill_solid(pix, w, h, 1, 2, 3, 0xff);

  int fd = connect_loopback(apksim_server_port(srv));
  char line[64];
  send_str(fd, "stream 80\n");
  CHECK(recv_line_timeout(fd, line, sizeof(line), 2000) > 0);
  apksim_server_push_frame(srv, pix, w, h, w * 4, true);
  usleep(50000);
  send_str(fd, "viewport 32 64\n");

  WireFrame f;
  CHECK(recv_wire_frame(fd, &f, 2000));
  CHECK_EQ_INT(f.header_w, w);
  free_wire_frame(&f);
  CHECK(recv_wire_frame(fd, &f, 2000));
  CHECK_EQ_INT(f.header_w, 32 | (w << 16));
  CHECK_EQ_INT(f.header_h, 64 | (h << 16));
  free_wire_frame(&f);

  atomic_store(&g_jpeg_delay_ms, 0);
  struct pollfd pfd = {fd, POLLIN, 0};
  CHECK_EQ_INT(poll(&pfd, 1, 300), 0);  // and nothing more
  close(fd);
  free(pix);
  apksim_server_destroy(srv);
  printf("PASS test_viewport_during_encode\n");
}

// A client that sends commands and reads no replies blocked its connection's thread in send(), and `quit` from another
// connection then never finished.
static void test_destroy_with_unread_replies(void) {
  TestBackendCtx bctx = {0};
  ApksimServer *srv = start_test_server(&bctx, 0);
  CHECK(srv != NULL);
  int stuck = connect_loopback(apksim_server_port(srv));
  for (int i = 0; i < 64; i++) send_str(stuck, "big\n");
  int before = -1;
  for (int i = 0; i < 100 && atomic_load(&bctx.cmd_count) != before; i++) {
    before = atomic_load(&bctx.cmd_count);
    usleep(100000);
  }
  CHECK(before > 0 && before < 64);  // it is blocked on a full socket, not done

  int64_t t0 = apksim_mono_nanos();
  CHECK(apksim_server_destroy(srv));
  CHECK((apksim_mono_nanos() - t0) / 1000000LL < 2000);
  close(stuck);
  printf("PASS test_destroy_with_unread_replies\n");
}

// A command that never returns (uikitmac: a dispatch_sync to a main thread that hangs) kept destroy waiting forever, so
// neither `quit` nor --timeout ended the process. It now gives up, and leaves the server to the command's thread.
static void test_destroy_with_hung_command(void) {
  static TestBackendCtx bctx;  // outlives the test, as the connection's thread does
  static ApksimServer *srv;
  srv = start_test_server(&bctx, 0);
  CHECK(srv != NULL);
  int viewer = connect_loopback(apksim_server_port(srv));
  char line[64];
  send_str(viewer, "stream 80 h264 4000 still\n");
  CHECK(recv_line_timeout(viewer, line, sizeof(line), 2000) > 0);
  int hung = connect_loopback(apksim_server_port(srv));
  send_str(hung, "hang\nping\n");
  for (int i = 0; i < 200 && atomic_load(&bctx.hang_state) != 1; i++) usleep(10000);
  CHECK_EQ_INT(atomic_load(&bctx.hang_state), 1);

  int64_t t0 = apksim_mono_nanos();
  CHECK(!apksim_server_destroy(srv));
  int64_t ms = (apksim_mono_nanos() - t0) / 1000000LL;
  CHECK(ms >= 3000 && ms < 5000);  // under the 5 s apksim serve gives a runner to quit

  // The command returns after all: its thread still has a server to finish on, and runs nothing more.
  int before = atomic_load(&bctx.cmd_count);
  atomic_store(&bctx.hang_state, 2);
  CHECK(recv_line_timeout(hung, line, sizeof(line), 2000) > 0);
  CHECK_STREQ(line, "ok");
  uint8_t b = 0;
  CHECK(recv(hung, &b, 1, 0) <= 0);
  CHECK_EQ_INT(atomic_load(&bctx.cmd_count), before);
  close(hung);
  close(viewer);
  printf("PASS test_destroy_with_hung_command (gave up after %lldms)\n", (long long)ms);
}

// Lines were cut at 256 KB and the rest dropped: a browser's `POST /<long path> HTTP/1.1` lost its HTTP/1.1 and passed
// the CSRF guard, so its headers and body ran as commands; and a long `type` typed part of its text and answered ok.
static void test_overlong_lines(void) {
  TestBackendCtx bctx = {0};
  ApksimServer *srv = start_test_server(&bctx, 0);
  CHECK(srv != NULL);
  size_t n = 300u * 1024u;
  char *path = (char *)malloc(n + 1);
  CHECK(path != NULL);
  memset(path, 'a', n);
  path[n] = '\0';

  int fd = connect_loopback(apksim_server_port(srv));
  send_str(fd, "POST /");
  send_str(fd, path);
  // The server may already have closed when this goes out.
  static const char kRest[] = " HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\nquit\n";
  (void)!send(fd, kRest, sizeof(kRest) - 1, 0);
  uint8_t b = 0;
  struct pollfd pfd = {fd, POLLIN, 0};
  CHECK_EQ_INT(poll(&pfd, 1, 2000), 1);
  CHECK(recv(fd, &b, 1, 0) <= 0);
  close(fd);
  CHECK_EQ_INT(atomic_load(&bctx.cmd_count), 0);

  fd = connect_loopback(apksim_server_port(srv));
  send_str(fd, "ping\necho ");
  send_str(fd, path);
  send_str(fd, "\nping\n");
  char line[256];
  CHECK(recv_line_timeout(fd, line, sizeof(line), 2000) > 0);
  CHECK_STREQ(line, "pong");
  CHECK(recv_line_timeout(fd, line, sizeof(line), 2000) > 0);
  CHECK_STREQ(line, "error: command line longer than 262144 bytes");
  CHECK(recv_line_timeout(fd, line, sizeof(line), 2000) > 0);
  CHECK_STREQ(line, "pong");
  CHECK_EQ_INT(atomic_load(&bctx.cmd_count), 2);
  close(fd);
  free(path);
  apksim_server_destroy(srv);
  printf("PASS test_overlong_lines\n");
}

// A host with no video encoder (Linux): every codec list ends in JPEG, without flag bytes, refinements or stills.
static void test_jpeg_without_h264(void) {
  atomic_store(&g_h264_works, false);
  reset_encoder_stats();
  TestBackendCtx bctx = {0};
  ApksimServer *srv = start_test_server(&bctx, 0);
  CHECK(srv != NULL);
  int w = 40, h = 20;
  uint8_t pix[40 * 20 * 4];
  fill_solid(pix, w, h, 9, 8, 7, 0xff);
  const char *asks[] = {"stream 80 h264,jpeg\n", "stream 80 h264,jpeg 4000 still\n", "stream 80 h264 4000 still bars\n",
                        "stream 80 vp9,h264\n", "stream 80 jpeg\n"};
  for (size_t i = 0; i < sizeof(asks) / sizeof(asks[0]); i++) {
    int fd = connect_loopback(apksim_server_port(srv));
    send_str(fd, asks[i]);
    char line[64];
    CHECK(recv_line_timeout(fd, line, sizeof(line), 2000) > 0);
    CHECK_STREQ(line, "ok stream jpeg");
    pix[0] = (uint8_t)i;
    apksim_server_push_frame(srv, pix, w, h, w * 4, true);
    WireFrame f;
    int b_payload = -1;
    do {  // the screen before this push may come first
      CHECK(recv_wire_frame(fd, &f, 2000));
      CHECK_EQ_INT(f.header_w, w);
      CHECK_EQ_INT(f.header_h, h);
      CHECK_EQ_INT(f.payload[0], 0xff);
      CHECK_EQ_INT(f.payload[1], 0xd8);
      b_payload = f.payload[6];
      free_wire_frame(&f);
    } while (b_payload != (int)i);
    send_str(fd, "key\npace 10\nbitrate 500\n");
    struct pollfd pfd = {fd, POLLIN, 0};
    CHECK_EQ_INT(poll(&pfd, 1, 400), 0);  // past both refinements and the still
    close(fd);
  }
  CHECK_EQ_INT(atomic_load(&g_h264_opens), 0);
  apksim_server_destroy(srv);
  atomic_store(&g_h264_works, true);
  printf("PASS test_jpeg_without_h264\n");
}

// `stream 80 h264 still` (no KBPS) read `still` as 0 and streamed at the lowest bit rate there is.
static void test_stream_defaults(void) {
  TestBackendCtx bctx = {0};
  ApksimServer *srv = start_test_server(&bctx, 0);
  CHECK(srv != NULL);
  uint8_t pix[8 * 8 * 4];
  fill_solid(pix, 8, 8, 1, 1, 1, 0xff);
  int fd = connect_loopback(apksim_server_port(srv));
  char line[64];
  send_str(fd, "stream high h264 still\n");
  CHECK(recv_line_timeout(fd, line, sizeof(line), 2000) > 0);
  CHECK_STREQ(line, "ok stream h264");
  apksim_server_push_frame(srv, pix, 8, 8, 32, true);
  WireFrame f;
  CHECK(recv_wire_frame(fd, &f, 2000));
  CHECK_EQ_INT(((int)f.payload[6] << 8) | f.payload[7], 4000);
  free_wire_frame(&f);
  close(fd);
  apksim_server_destroy(srv);

  CHECK(start_test_server(&bctx, 70000) == NULL);  // was bound as 70000 - 65536
  printf("PASS test_stream_defaults\n");
}

// Children of the runner inherited its sockets: one that outlived it kept the port in use.
static void test_sockets_not_inherited(void) {
  TestBackendCtx bctx = {0};
  ApksimServer *srv = start_test_server(&bctx, 0);
  CHECK(srv != NULL);
  int port = apksim_server_port(srv);
  int fd = connect_loopback(port);
  char line[64];
  send_str(fd, "ping\n");
  CHECK(recv_line_timeout(fd, line, sizeof(line), 2000) > 0);

  pid_t child = 0;
  char *const argv[] = {(char *)"sleep", (char *)"30", NULL};
  char *const envp[] = {NULL};
  CHECK_EQ_INT(posix_spawn(&child, "/bin/sleep", NULL, NULL, argv, envp), 0);
  apksim_server_destroy(srv);
  struct pollfd pfd = {fd, POLLIN, 0};
  int closed = poll(&pfd, 1, 1000);
  close(fd);
  srv = start_test_server(&bctx, port);
  kill(child, SIGKILL);
  waitpid(child, NULL, 0);
  CHECK_EQ_INT(closed, 1);
  CHECK(srv != NULL);
  apksim_server_destroy(srv);
  printf("PASS test_sockets_not_inherited\n");
}

// Pushes a screen of pixel byte `px`, another than the last one's, and waits until it is encoded. The encoder thread offers a frame before it encodes
// the next, so `offered` waits for the refinement after it.
static void push_px(ApksimServer *srv, uint8_t *pix, int w, int h, uint8_t px, bool offered) {
  fill_solid(pix, w, h, px, 0, 0, 0xff);
  apksim_server_push_frame(srv, pix, w, h, w * 4, true);
  for (int i = 0; i < 10000 && atomic_load(&g_h264_last_px) != px; i++) usleep(1000);
  CHECK_EQ_INT(atomic_load(&g_h264_last_px), px);
  if (!offered) return;
  for (int i = 0; i < 10000 && atomic_load(&g_h264_px_encodes) < 2; i++) usleep(1000);
  CHECK(atomic_load(&g_h264_px_encodes) >= 2);
}

// A settled screen's still came while the writer had not yet taken the last refinement: it was dropped, and a still
// screen sends no other. The writer is held in send() by a keyframe larger than the socket's buffers, so everything
// after it is still queued when the still is offered.
static int stream_held_at_still(ApksimServer *srv, uint8_t *pix, int w, int h) {
  int pngs = atomic_load(&g_png_encodes);
  int fd = connect_loopback(apksim_server_port(srv));
  char line[64];
  send_str(fd, "stream 80 h264 3000 still\n");
  CHECK(recv_line_timeout(fd, line, sizeof(line), 2000) > 0);
  CHECK_STREQ(line, "ok stream h264");
  push_px(srv, pix, w, h, 0x10, false);
  struct pollfd pfd = {fd, POLLIN, 0};
  CHECK_EQ_INT(poll(&pfd, 1, 10000), 1);  // the writer has the keyframe
  // The screen before this one may have settled first, where the push came late.
  for (int i = 0; i < 1000 && (atomic_load(&g_png_encodes) == pngs || atomic_load(&g_png_last_px) != 0x10); i++) usleep(10000);
  CHECK(atomic_load(&g_png_encodes) > pngs);
  CHECK_EQ_INT(atomic_load(&g_png_last_px), 0x10);
  usleep(100000);  // it is offered just after it is encoded
  return fd;
}

// Closes a stream and waits until the server has let go of its stills as well, which is after it is no longer counted:
// the callback comes last. A viewer that came before would be sent the still kept, and none would be encoded for it.
static void close_stream(TestBackendCtx *bctx, int fd) {
  int off = atomic_load(&bctx->active_off_count);
  close(fd);
  for (int i = 0; i < 1000 && atomic_load(&bctx->active_off_count) == off; i++) usleep(10000);
  CHECK_EQ_INT(atomic_load(&bctx->active_off_count), off + 1);
}

// Reads one frame and returns its flag, its first pixel byte in *px.
static int recv_flag(int fd, int *px) {
  WireFrame f;
  CHECK(recv_wire_frame(fd, &f, 5000));
  int flag = f.payload[0];
  *px = f.payload[flag == 2 ? 9 : 8];
  free_wire_frame(&f);
  return flag;
}

static void test_still_waits_for_video(void) {
  enum { W = 16, H = 16 };
  uint8_t pix[W * H * 4];
  TestBackendCtx bctx = {0};
  ApksimServer *srv = start_test_server(&bctx, 0);
  CHECK(srv != NULL);
  atomic_store(&g_h264_key_padding, 24 << 20);
  int px = 0;

  // 1. It is sent once the frames before it have gone, and once only.
  int fd = stream_held_at_still(srv, pix, W, H);
  CHECK_EQ_INT(recv_flag(fd, &px), 1);
  CHECK_EQ_INT(recv_flag(fd, &px), 0);
  CHECK_EQ_INT(recv_flag(fd, &px), 0);
  struct pollfd pfd = {fd, POLLIN, 0};
  CHECK_EQ_INT(poll(&pfd, 1, 2000), 1);  // the still: dropped before
  CHECK_EQ_INT(recv_flag(fd, &px), 2);
  CHECK_EQ_INT(px, 0x10);
  CHECK_EQ_INT(poll(&pfd, 1, 300), 0);
  close_stream(&bctx, fd);

  // 2. A newer frame voids it: the only still that comes is the new screen's.
  fd = stream_held_at_still(srv, pix, W, H);
  push_px(srv, pix, W, H, 0x20, true);  // before the client reads the keyframe: the writer is held until then
  int flag, videos = 0;
  while ((flag = recv_flag(fd, &px)) != 2) videos++;
  CHECK_EQ_INT(px, 0x20);
  CHECK_EQ_INT(videos, 6);  // the keyframe, two refinements, the new frame, its two
  close_stream(&bctx, fd);

  // 3. So does a queue that overflowed (the chain is lost until the next keyframe): the old still is not sent between.
  fd = stream_held_at_still(srv, pix, W, H);
  for (int n = 0; n < 40; n++) push_px(srv, pix, W, H, (uint8_t)(0x40 + n), n == 39);
  CHECK_EQ_INT(recv_flag(fd, &px), 1);
  CHECK_EQ_INT(recv_flag(fd, &px), 1);  // what was queued went with the overflow
  while ((flag = recv_flag(fd, &px)) != 2) {}
  CHECK_EQ_INT(px, 0x40 + 39);
  close_stream(&bctx, fd);

  // 4. A viewer that leaves, and a server that ends, with a still waiting (freed once: ASan, and LSan on Linux).
  close_stream(&bctx, stream_held_at_still(srv, pix, W, H));
  CHECK(!apksim_server_has_subscribers(srv));
  fd = stream_held_at_still(srv, pix, W, H);
  apksim_server_destroy(srv);
  close(fd);
  atomic_store(&g_h264_key_padding, 0);
  printf("PASS test_still_waits_for_video\n");
}

int main(void) {
  signal(SIGPIPE, SIG_IGN);
  alarm(120);  // a hang is a failure
  test_sanitize_one_line();
  test_invalid_token_files();
  test_loopback_announce_discovery_and_pipelining();
  test_http_csrf_guard();
  test_token_auth();
  test_jpeg_stream_and_dedup();
  test_h264_refinements_still_viewport_pace_bitrate_key();
  test_idle_clients_and_quit_shutdown();
  test_stream_churn_spares_other_connections();
  test_stream_active_after_reconnect();
  test_viewport_during_encode();
  test_destroy_with_unread_replies();
  test_destroy_with_hung_command();
  test_overlong_lines();
  test_jpeg_without_h264();
  test_stream_defaults();
  test_sockets_not_inherited();
  test_still_waits_for_video();
  printf("ALL ios_protocol_test CHECKS PASSED!\n");
  return 0;
}
