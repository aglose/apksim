// runtime/websocket.c by itself, for tests/websocket.py.
//   websocket_fuzz rounds SEED COUNT     messages in random fragments and pieces come out as they went in; damaged, they are refused or not, but nothing breaks
//   websocket_fuzz feed SERVER MAX       prints the events of the stream on stdin
//   websocket_fuzz accept KEY | upgrade HEAD | header HEAD NAME
#include "../runtime/websocket.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static uint64_t state;
static uint32_t rnd(uint32_t n) { state = state * 6364136223846793005u + 1442695040888963407u; return (uint32_t)(state >> 33) % n; }
static void round_trip(void) {
  int server = rnd(2), limit = rnd(3) ? 0 : 1 << 20;
  static uint8_t text[100000], stream[2000000];
  size_t lens[12], n = 0;
  int kinds[12], count = 1 + rnd(12);
  uint32_t first = rnd(100);
  for (size_t i = 0; i < sizeof text; i++) text[i] = 'a' + (i * 7 + first) % 26;
  for (int i = 0; i < count; i++) {
    lens[i] = rnd(4) ? rnd(200) : rnd(70000);
    kinds[i] = rnd(4) ? 1 + rnd(2) : 9 + rnd(2);
    if (kinds[i] > 2) {
      n += apx_ws_frame(kinds[i], 1, server, text, lens[i] %= 126, stream + n);
      continue;
    }
    size_t at = 0;
    int parts = 1 + rnd(4);
    for (int p = 0; p < parts; p++) {
      size_t part = p == parts - 1 ? lens[i] - at : rnd((uint32_t)(lens[i] - at + 1));
      n += apx_ws_frame(p ? 0 : kinds[i], p == parts - 1, server, text + at, part, stream + n);
      at += part;
    }
  }
  int damaged = rnd(2);
  if (damaged) for (int i = 1 + rnd(4); i--;) stream[rnd((uint32_t)n)] ^= 1 << rnd(8);
  ApxWs *ws = apx_ws_new(server, limit);
  int got = 0, r = 0;
  for (size_t at = 0; at < n && r >= 0;) {
    size_t piece = 1 + rnd(rnd(3) ? 5000 : 5);
    if (piece > n - at) piece = n - at;
    uint8_t *own = malloc(piece);  // of just that size, for the sanitizer
    memcpy(own, stream + at, piece);
    assert(!apx_ws_feed(ws, own, piece));
    free(own);
    at += piece;
    ApxWsEvent e;
    while ((r = apx_ws_next(ws, &e)) > 0) {
      unsigned sum = 0;
      for (size_t i = 0; i < e.len; i++) sum += e.data[i];
      if (damaged) { if (sum == 1) putchar(0); continue; }
      assert(got < count && e.opcode == kinds[got] && e.len == lens[got] && (!e.len || !memcmp(e.data, text, e.len)));
      got++;
    }
    assert(damaged ? r == 0 || r == -1002 || r == -1007 || r == -1009 : r == 0);
  }
  ApxWsEvent e;
  if (r < 0) assert(apx_ws_next(ws, &e) == r);
  if (!damaged) assert(got == count);
  apx_ws_free(ws);
}
int main(int argc, char **argv) {
  char out[4096];
  if (argc == 4 && !strcmp(argv[1], "rounds")) {
    state = strtoull(argv[2], NULL, 10);
    for (int i = atoi(argv[3]); i--;) round_trip();
    return 0;
  }
  if (argc == 4 && !strcmp(argv[1], "feed")) {
    static char block[100000];
    size_t n = fread(block, 1, sizeof block, stdin);
    uint8_t *bytes = malloc(n);  // of just that size, for the sanitizer
    memcpy(bytes, block, n);
    ApxWs *ws = apx_ws_new(atoi(argv[2]), strtoul(argv[3], NULL, 10));
    apx_ws_feed(ws, bytes, n);
    free(bytes);
    ApxWsEvent e;
    int r;
    while ((r = apx_ws_next(ws, &e)) > 0) printf("%d:%d:%.*s ", e.opcode, e.code, (int)e.len, (const char *)e.data);
    printf("%d\n", r);
    apx_ws_free(ws);
    return 0;
  }
  if (argc == 3 && !strcmp(argv[1], "accept")) return apx_ws_accept(argv[2], out), puts(out), 0;
  if (argc == 3 && !strcmp(argv[1], "upgrade")) return printf("%d\n", apx_ws_is_upgrade(argv[2])), 0;
  if (argc == 4 && !strcmp(argv[1], "header")) { size_t n = apx_ws_header(argv[2], argv[3], out, sizeof out); return printf("%zu %s\n", n, n ? out : ""), 0; }
  return 2;
}
