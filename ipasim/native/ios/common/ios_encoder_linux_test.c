// Driver for scripts/ios-encoder-linux-check.py, which decodes what this encodes:
//   ios_encoder_linux_test jpeg W H STRIDE bgra|rgba QUALITY < pixels > out.jpg
//   ios_encoder_linux_test png W H STRIDE bgra|rgba opaque|alpha PREFIX_BYTE < pixels > out.png
//   ios_encoder_linux_test scale W H TW TH K < bgra > bgra
//   ios_encoder_linux_test serve W H < bgra     (the control server over these pixels, until `quit`)
#include "ios_encoder.h"
#include "ios_protocol.h"

#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
  ApksimServer *server;
  uint8_t *pixels;
  int w;
  int h;
} Screen;

static int handle_command(void *ctx, const char *raw_line, int argc, char **argv, char *reply, size_t cap, char **heap) {
  (void)raw_line;
  (void)heap;
  Screen *s = (Screen *)ctx;
  if (strcmp(argv[0], "quit") == 0) return 1;
  if (strcmp(argv[0], "shot") == 0 && argc == 2) {
    bool ok = apksim_write_png_file(argv[1], s->pixels, s->w, s->h, s->w * 4, true, true);
    snprintf(reply, cap, "%s", ok ? "ok" : "error: shot failed");
    return 0;
  }
  snprintf(reply, cap, "unknown command: %s", argv[0]);
  return 0;
}

static void request_redraw(void *ctx) {
  Screen *s = (Screen *)ctx;
  apksim_server_push_frame(s->server, s->pixels, s->w, s->h, s->w * 4, true);
}

static uint8_t *read_stdin(size_t n) {
  uint8_t *p = (uint8_t *)malloc(n);
  if (!p || fread(p, 1, n, stdin) != n) {
    fprintf(stderr, "expected %zu bytes of pixels\n", n);
    exit(2);
  }
  return p;
}

static int emit(bool ok, ApksimBuf *b) {
  if (!ok || fwrite(b->data, 1, b->len, stdout) != b->len) return 1;
  apksim_buf_free(b);
  return fflush(stdout) == 0 ? 0 : 1;
}

int main(int argc, char **argv) {
  signal(SIGPIPE, SIG_IGN);
  if (argc < 4) return 2;
  int w = atoi(argv[2]), h = atoi(argv[3]);
  ApksimBuf out = {NULL, 0};
  int rc = 2;
  uint8_t *pixels = NULL;
  if (strcmp(argv[1], "jpeg") == 0 && argc == 7) {
    int stride = atoi(argv[4]);
    pixels = read_stdin((size_t)stride * (size_t)h);
    rc = emit(apksim_encode_jpeg(pixels, w, h, stride, strcmp(argv[5], "bgra") == 0, atoi(argv[6]), &out), &out);
  } else if (strcmp(argv[1], "png") == 0 && argc == 8) {
    int stride = atoi(argv[4]);
    pixels = read_stdin((size_t)stride * (size_t)h);
    rc = emit(apksim_encode_png(pixels, w, h, stride, strcmp(argv[5], "bgra") == 0, strcmp(argv[6], "opaque") == 0,
                                atoi(argv[7]), &out), &out);
  } else if (strcmp(argv[1], "scale") == 0 && argc == 7) {
    int tw = atoi(argv[4]), th = atoi(argv[5]);
    pixels = read_stdin((size_t)w * (size_t)h * 4u);
    out.len = (size_t)tw * (size_t)th * 4u;
    out.data = (uint8_t *)calloc(1, out.len);
    apksim_scale_bgra(pixels, w, h, out.data, tw, th, atoi(argv[6]));
    rc = emit(out.data != NULL, &out);
  } else if (strcmp(argv[1], "serve") == 0) {
    pixels = read_stdin((size_t)w * (size_t)h * 4u);
    Screen screen = {NULL, pixels, w, h};
    ApksimControlConfig cfg;
    memset(&cfg, 0, sizeof(cfg));
    ApksimBackend backend = {&screen, handle_command, request_redraw, NULL, NULL};
    screen.server = apksim_server_start(&cfg, &backend);
    if (!screen.server) return 1;
    apksim_server_wait(screen.server);
    apksim_server_destroy(screen.server);
    rc = 0;
  }
  free(pixels);
  return rc;
}
