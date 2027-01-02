// WebSocket frames and handshakes, for NSURLSessionWebSocketTask and Network's NWProtocolWebSocket. Everything that arrives may be hostile:
// a length is compared with the limit before anything is kept for it, and tests/websocket.py feeds this file damaged streams.
#include "websocket.h"
#include <openssl/evp.h>
#include <openssl/rand.h>
#include <openssl/sha.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

enum { PROTOCOL = -1002, NOT_TEXT = -1007, TOO_BIG = -1009 };
typedef struct { uint8_t *p; size_t len, cap; } Buffer;
struct ApxWs {
  int server, opcode, failed;  // opcode: of the message whose fragments are arriving
  size_t max, at;              // at: what of `in` was read
  Buffer in, message;
};

static int append(Buffer *b, const void *bytes, size_t n) {
  if (b->len + n > b->cap) {
    size_t cap = b->cap ? b->cap : 512;
    while (cap < b->len + n) cap *= 2;
    uint8_t *p = realloc(b->p, cap);
    if (!p) return -1;
    b->p = p;
    b->cap = cap;
  }
  if (n) memcpy(b->p + b->len, bytes, n);
  b->len += n;
  return 0;
}
static void reset(Buffer *b) {
  if (b->cap > 1 << 16) {
    free(b->p);
    *b = (Buffer){0};
  }
  b->len = 0;
}

ApxWs *apx_ws_new(int server, size_t max) {
  ApxWs *w = calloc(1, sizeof *w);
  if (w) w->server = server, apx_ws_limit(w, max);
  return w;
}
void apx_ws_limit(ApxWs *w, size_t max) { w->max = max && max < 1u << 30 ? max : 1u << 30; }
void apx_ws_free(ApxWs *w) {
  if (!w) return;
  free(w->in.p);
  free(w->message.p);
  free(w);
}
int apx_ws_feed(ApxWs *w, const void *bytes, size_t n) {
  if (w->failed) return 0;
  if (w->at == w->in.len) reset(&w->in), w->at = 0;
  else if (w->at > w->in.cap / 2) {
    memmove(w->in.p, w->in.p + w->at, w->in.len -= w->at);
    w->at = 0;
  }
  return append(&w->in, bytes, n);
}

static int is_utf8(const uint8_t *p, size_t n) {  // without surrogates and forms that are too long: RFC 3629
  if (!n) return 1;  // p may be NULL
  const uint8_t *end = p + n;
  while (p < end) {
    uint8_t c = *p++;
    if (c < 0x80) continue;
    int more = c >= 0xc2 && c <= 0xdf ? 1 : (c & 0xf0) == 0xe0 ? 2 : c >= 0xf0 && c <= 0xf4 ? 3 : 0;
    if (!more || end - p < more) return 0;
    if ((c == 0xe0 && *p < 0xa0) || (c == 0xed && *p > 0x9f) || (c == 0xf0 && *p < 0x90) || (c == 0xf4 && *p > 0x8f)) return 0;
    while (more--) if ((*p++ & 0xc0) != 0x80) return 0;
  }
  return 1;
}

static int next(ApxWs *w, ApxWsEvent *e) {
  for (;;) {
    uint8_t *p = w->in.p + w->at;
    size_t have = w->in.len - w->at, head = 2;
    if (have < 2) return 0;
    int final = p[0] >> 7, opcode = p[0] & 15, masked = p[1] >> 7;
    uint64_t n = p[1] & 127;
    if (p[0] & 0x70 || masked != w->server || (opcode > 2 && opcode < 8) || opcode > 10) return PROTOCOL;  // no extension was agreed on
    if (opcode >= 8 && (!final || n > 125)) return PROTOCOL;
    if (opcode < 8 && !opcode != !!w->opcode) return PROTOCOL;  // a fragment of nothing, or a message within another
    if (n > 125) {
      int bytes = n == 126 ? 2 : 8;
      head += bytes;
      if (have < head) return 0;
      n = 0;
      for (int i = 0; i < bytes; i++) n = n << 8 | p[2 + i];
      if (n >> 63 || n < (bytes == 2 ? 126 : 65536)) return PROTOCOL;  // the shortest form has to be used
    }
    if (opcode < 8 && n > w->max - (w->message.len < w->max ? w->message.len : w->max)) return TOO_BIG;
    uint8_t *mask = p + head;
    head += masked ? 4 : 0;
    if (have < head || have - head < n) return 0;
    uint8_t *data = p + head;
    if (masked) for (uint64_t i = 0; i < n; i++) data[i] ^= mask[i & 3];
    w->at += head + n;
    *e = (ApxWsEvent){opcode, 0, data, n};
    if (opcode == APX_WS_CLOSE) {
      e->code = n ? n < 2 ? 0 : data[0] << 8 | data[1] : 1005;
      int known = (e->code >= 1000 && e->code <= 1003) || (e->code >= 1007 && e->code <= 1014) || (e->code >= 3000 && e->code <= 4999);
      if (!n) return 1;
      if (!known) return PROTOCOL;
      e->data += 2;
      e->len -= 2;
      return is_utf8(e->data, e->len) ? 1 : NOT_TEXT;
    }
    if (opcode > 8) return 1;
    if (opcode) w->opcode = opcode, reset(&w->message);
    if (!final || !opcode) {  // the usual message of one frame is not copied
      if (append(&w->message, data, n)) return TOO_BIG;
      if (!final) continue;
      e->data = w->message.p;
      e->len = w->message.len;
    }
    e->opcode = w->opcode;
    w->opcode = 0;
    w->message.len = 0;
    return e->opcode != APX_WS_TEXT || is_utf8(e->data, e->len) ? 1 : NOT_TEXT;
  }
}
int apx_ws_next(ApxWs *w, ApxWsEvent *e) {
  if (w->failed) return w->failed;
  int r = next(w, e);
  if (r < 0) w->failed = r;
  return r;
}

size_t apx_ws_frame(int opcode, int final, int mask, const void *bytes, size_t len, void *out) {
  uint8_t *o = out;
  *o++ = (final ? 0x80 : 0) | opcode;
  if (len < 126) *o++ = len;
  else {
    int count = len < 65536 ? 2 : 8;
    *o++ = count == 2 ? 126 : 127;
    for (int i = count - 1; i >= 0; i--) *o++ = (uint64_t)len >> (8 * i);
  }
  if (mask) {
    ((uint8_t *)out)[1] |= 0x80;
    RAND_bytes(o, 4);
    o += 4;
  }
  if (len) memcpy(o, bytes, len);
  if (mask) for (size_t i = 0; i < len; i++) o[i] ^= o[(ptrdiff_t)(i & 3) - 4];
  return o + len - (uint8_t *)out;
}
size_t apx_ws_close_frame(int code, int mask, const void *reason, size_t len, void *out) {
  uint8_t body[125] = {code >> 8, code};
  if (len > 123) for (len = 123; len && (((const uint8_t *)reason)[len] & 0xc0) == 0x80;) len--;  // not within a character
  if (code && len) memcpy(body + 2, reason, len);
  return apx_ws_frame(APX_WS_CLOSE, 1, mask, body, code ? 2 + len : 0, out);
}

void apx_ws_key(char out[25]) {
  uint8_t key[16];
  RAND_bytes(key, sizeof key);
  EVP_EncodeBlock((uint8_t *)out, key, sizeof key);
}
void apx_ws_accept(const char *key, char out[29]) {
  static const char *const ours = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11";
  uint8_t sum[SHA_DIGEST_LENGTH];
  EVP_MD_CTX *c = EVP_MD_CTX_new();
  EVP_DigestInit_ex(c, EVP_sha1(), NULL);
  EVP_DigestUpdate(c, key, strlen(key));
  EVP_DigestUpdate(c, ours, strlen(ours));
  EVP_DigestFinal_ex(c, sum, NULL);
  EVP_MD_CTX_free(c);
  EVP_EncodeBlock((uint8_t *)out, sum, sizeof sum);
}
size_t apx_ws_header(const char *head, const char *name, char *out, size_t cap) {
  size_t length = strlen(name), used = 0;
  int found = 0;
  for (const char *line = strchr(head, '\n'); line && *++line; line = strchr(line, '\n')) {
    size_t n = strcspn(line, "\r\n");
    if (!n) break;  // behind it is the body
    if (n <= length || line[length] != ':' || strncasecmp(line, name, length)) continue;
    const char *from = line + length + 1, *to = line + n;
    while (from < to && (*from == ' ' || *from == '\t')) from++;
    while (to > from && (to[-1] == ' ' || to[-1] == '\t')) to--;
    // Several of a name are one list.
    for (const char *p = found ? ", " : ""; *p; p++) if (used + 1 < cap) out[used++] = *p;
    for (; from < to; from++) if (used + 1 < cap) out[used++] = *from;
    found = 1;
  }
  if (cap) out[used] = 0;
  return found ? used + 1 : 0;
}
static int lists(const char *head, const char *name, const char *word) {
  char all[512];
  size_t n = strlen(word);
  if (!apx_ws_header(head, name, all, sizeof all)) return 0;
  for (char *p = all; *p;) {
    p += strspn(p, " \t,");
    size_t length = strcspn(p, " \t,");
    if (length == n && !strncasecmp(p, word, n)) return 1;
    p += length;
  }
  return 0;
}
int apx_ws_is_upgrade(const char *head) { return lists(head, "Upgrade", "websocket") && lists(head, "Connection", "Upgrade"); }
