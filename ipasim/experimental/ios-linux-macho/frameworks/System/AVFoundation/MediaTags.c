// The texts and pictures that sounds carry: ID3 tags, versions 2.2 to 2.4 (id3.org's descriptions), and the blocks of FLAC (RFC 9639) with
// Vorbis comments. The input is hostile: every length is held against what is there.
#include "MediaFile.h"
#include <stdlib.h>
#include <string.h>
#pragma clang diagnostic ignored "-Wmultichar"  // 'TT2'

enum { MOST_TEXTS = 500, MOST_BYTES = 64 << 20 };

typedef struct { const uint8_t *p; size_t n; } Bytes;
typedef struct { ApxMedia *m; uint8_t *to; size_t room; } Out;  // m->moov holds what the texts point to
static uint32_t be24(const uint8_t *p) { return (uint32_t)p[0] << 16 | p[1] << 8 | p[2]; }
static uint32_t be32(const uint8_t *p) { return (uint32_t)p[0] << 24 | be24(p + 1); }
static uint32_t le32(const uint8_t *p) { return (uint32_t)p[3] << 24 | p[2] << 16 | p[1] << 8 | p[0]; }
static uint32_t safe32(const uint8_t *p) { return (uint32_t)(p[0] & 127) << 21 | (p[1] & 127) << 14 | (p[2] & 127) << 7 | (p[3] & 127); }
static Bytes from(Bytes b, size_t at) { return at < b.n ? (Bytes){b.p + at, b.n - at} : (Bytes){b.p, 0}; }

static int put(Out *o, uint32_t key, char *name, uint32_t type, size_t n) {  // what was written at o->to; takes the name
  ApxMediaText *all = o->m->texts < MOST_TEXTS ? realloc(o->m->text, (o->m->texts + 1) * sizeof *all) : NULL;
  if (!all) return free(name), 0;
  o->m->text = all;
  all[o->m->texts++] = (ApxMediaText){key, name, type, o->to, n, NULL};
  o->to += n;
  o->room -= n;
  return 1;
}
static size_t utf8(uint8_t *to, uint32_t c) {  // up to 4 bytes
  if (c < 0x80) return to[0] = c, 1;
  if (c < 0x800) return to[0] = 0xc0 | c >> 6, to[1] = 0x80 | (c & 63), 2;
  if (c < 0x10000) return to[0] = 0xe0 | c >> 12, to[1] = 0x80 | (c >> 6 & 63), to[2] = 0x80 | (c & 63), 3;
  return to[0] = 0xf0 | c >> 18, to[1] = 0x80 | (c >> 12 & 63), to[2] = 0x80 | (c >> 6 & 63), to[3] = 0x80 | (c & 63), 4;
}
// One text up to its zero, in one of ID3's four encodings; `used`: its bytes with the zero. 0 bytes when there is no room.
static size_t words(Bytes b, int encoding, uint8_t *to, size_t room, size_t *used) {
  size_t at = 0, n = 0;
  if (encoding == 0 || encoding == 3) {
    while (at < b.n && b.p[at]) {
      if (room - n < 4) return *used = b.n, 0;
      if (encoding == 3) to[n++] = b.p[at++];
      else n += utf8(to + n, b.p[at++]);
    }
    *used = at < b.n ? at + 1 : at;
    return n;
  }
  int little = 0;
  if (encoding == 1 && b.n >= 2 && ((b.p[0] == 0xff && b.p[1] == 0xfe) || (b.p[0] == 0xfe && b.p[1] == 0xff))) little = b.p[0] == 0xff, at = 2;
  while (b.n - at >= 2) {
    uint32_t c = little ? b.p[at] | b.p[at + 1] << 8 : b.p[at] << 8 | b.p[at + 1];
    at += 2;
    if (!c) return *used = at, n;
    if (c >= 0xd800 && c < 0xdc00 && b.n - at >= 2) {
      uint32_t low = little ? b.p[at] | b.p[at + 1] << 8 : b.p[at] << 8 | b.p[at + 1];
      if (low >= 0xdc00 && low < 0xe000) c = 0x10000 + ((c - 0xd800) << 10) + (low - 0xdc00), at += 2;
    }
    if (c >= 0xd800 && c < 0xe000) c = 0xfffd;
    if (room - n < 4) return *used = b.n, 0;
    n += utf8(to + n, c);
  }
  *used = b.n;
  return n;
}
static void picture(Out *o, uint32_t key, Bytes b) {
  uint32_t type = b.n > 3 && !memcmp(b.p, "\xff\xd8\xff", 3) ? 13 : b.n > 8 && !memcmp(b.p, "\x89PNG", 4) ? 14 : 0;
  if (!type || b.n > o->room) return;
  memcpy(o->to, b.p, b.n);
  put(o, key, NULL, type, b.n);
}

// Something with a description or an owner in front of it, which is what tells two of them apart.
static void described(Out *o, uint32_t id, Bytes b) {
  size_t used = 0, n;
  int encoding = 0;
  if (id != 'PRIV') encoding = b.p[0], b = from(b, 1);
  if (id == 'GEOB') {  // its kind and its file's name
    words(b, 0, o->to, o->room, &used);
    b = from(b, used);
    words(b, encoding, o->to, o->room, &used);
    b = from(b, used);
  }
  n = words(b, encoding, o->to, o->room, &used);
  char *info = malloc(n + 1);
  if (!info) return;
  memcpy(info, o->to, n);
  info[n] = 0;
  b = from(b, used);
  int text = id == 'TXXX' || id == 'WXXX';
  if (text) {
    n = words(b, id == 'WXXX' ? 0 : encoding, o->to, o->room, &used);
  } else {
    n = b.n <= o->room ? b.n : 0;
    memcpy(o->to, b.p, n);
  }
  if (put(o, id, NULL, text, n)) o->m->text[o->m->texts - 1].info = info;
  else free(info);
}

static uint32_t newer(uint32_t id) {  // the names of version 2.2 in the later ones
  static const uint32_t names[][2] = {{'TT2', 'TIT2'}, {'TP1', 'TPE1'}, {'TP2', 'TPE2'}, {'TAL', 'TALB'}, {'TCM', 'TCOM'}, {'TCO', 'TCON'}, {'TYE', 'TYER'},
                                      {'TRK', 'TRCK'}, {'TCR', 'TCOP'}, {'TEN', 'TENC'}, {'TPB', 'TPUB'}, {'COM', 'COMM'}, {'ULT', 'USLT'}, {'PIC', 'APIC'}, {'TXX', 'TXXX'}, {'WXX', 'WXXX'}, {'GEO', 'GEOB'}};
  for (size_t i = 0; i < sizeof names / sizeof *names; i++) if (names[i][0] == id) return names[i][1];
  return 0;
}
static void frame(Out *o, uint32_t id, Bytes b, int old) {
  if (b.n < 2) return;
  int encoding = b.p[0];
  size_t used, n;
  if (id == 'PRIV') {
    described(o, id, b);
    return;
  }
  if (id >> 24 == 'W' && id != 'WXXX') {  // an address
    n = words(b, 0, o->to, o->room, &used);
    if (n) put(o, id, NULL, 1, n);
    return;
  }
  if (encoding > 3) return;
  if (id == 'TXXX' || id == 'WXXX' || id == 'GEOB') {
    described(o, id, b);
    return;
  }
  if (id == 'APIC') {
    size_t at = 1;
    if (old) at += 3;
    else while (at < b.n && b.p[at++]) {}
    b = from(b, at + 1);  // and what kind of picture it is
    words(b, encoding, o->to, o->room, &used);
    picture(o, id, from(b, used));
    return;
  }
  if (id == 'COMM' || id == 'USLT') {
    b = from(b, 4);  // language
    words(b, encoding, o->to, o->room, &used);
    b = from(b, used);
  } else if (id >> 24 != 'T') {
    return;
  } else {
    b = from(b, 1);
  }
  n = words(b, encoding, o->to, o->room, &used);
  if (n) put(o, id, NULL, 1, n);
}
static size_t undo(uint8_t *p, size_t n) {  // of "unsynchronisation": a zero behind each 0xff
  size_t to = 0;
  for (size_t i = 0; i < n; i++) {
    p[to++] = p[i];
    if (p[i] == 0xff && i + 1 < n && !p[i + 1]) i++;
  }
  return to;
}
static void id3(Out *o, const uint8_t *file, size_t size, uint8_t *tag) {  // tag: room for a copy
  int version = file[3], flags = file[5];
  size_t n = safe32(file + 6);
  if (version < 2 || version > 4) return;
  if (n > size - 10) n = size - 10;
  memcpy(tag, file + 10, n);
  if ((flags & 0x80) && version < 4) n = undo(tag, n);
  Bytes b = {tag, n};
  if ((flags & 0x40) && version > 2 && n >= 4) b = from(b, version == 3 ? (size_t)be32(tag) + 4 : safe32(tag));
  size_t head = version == 2 ? 6 : 10;
  while (b.n > head && b.p[0]) {
    uint32_t id = version == 2 ? newer(be24(b.p)) : be32(b.p);
    size_t length = version == 2 ? be24(b.p + 3) : version == 3 ? be32(b.p + 4) : safe32(b.p + 4);
    int how = version == 2 ? 0 : b.p[9];
    if (length > b.n - head) return;
    Bytes body = {b.p + head, length};
    if (version == 4 && ((how & 2) || (flags & 0x80))) body.n = undo((uint8_t *)(uintptr_t)body.p, length);
    if (version == 4 && (how & 1)) body = from(body, 4);
    if (version == 3 ? !(how & 0xc0) : !(how & 0x0c)) frame(o, id, body, version == 2);
    b = from(b, head + length);
  }
}
static void comments(Out *o, Bytes b) {
  if (b.n < 8 || le32(b.p) > b.n - 8) return;
  b = from(b, 4 + (size_t)le32(b.p));
  uint32_t count = b.n >= 4 ? le32(b.p) : 0;
  b = from(b, 4);
  for (uint32_t i = 0; i < count && b.n >= 4; i++) {
    size_t n = le32(b.p);
    b = from(b, 4);
    if (n > b.n) return;
    const uint8_t *is = memchr(b.p, '=', n);
    size_t key = is ? (size_t)(is - b.p) : 0, left = n - key - 1;
    if (key && key < 64 && left <= o->room) {
      char *name = malloc(key + 1);
      if (!name) return;
      for (size_t k = 0; k < key; k++) name[k] = (char)(b.p[k] >= 'a' && b.p[k] <= 'z' ? b.p[k] - 32 : b.p[k]);
      name[key] = 0;
      memcpy(o->to, is + 1, left);
      put(o, 0, name, 1, left);
    }
    b = from(b, n);
  }
}
static void flac(Out *o, Bytes b) {
  int last = 0;
  while (!last && b.n >= 4) {
    int kind = b.p[0] & 127;
    size_t n = be24(b.p + 1);
    last = b.p[0] >> 7;
    b = from(b, 4);
    if (n > b.n) return;
    Bytes body = {b.p, n};
    if (kind == 4) comments(o, body);
    if (kind == 6) {  // kind, type, description, four numbers, length
      for (int i = 0; i < 2; i++) {
        size_t at = i ? 0 : 4;
        if (body.n < at + 4) return;
        body = from(body, at + 4 + (size_t)be32(body.p + at));
      }
      if (body.n > 20) picture(o, 'APIC', from(body, 20));
    }
    b = from(b, n);
  }
}

int ApxMediaTags(const uint8_t *p, size_t n, ApxMedia **out) {
  *out = NULL;
  int is_id3 = n >= 10 && !memcmp(p, "ID3", 3);
  size_t tag = is_id3 ? 10 + (size_t)safe32(p + 6) : 0;
  if (is_id3 && p[3] == 4 && (p[5] & 0x10)) tag += 10;  // a footer, which the size leaves out
  int is_flac = n >= 8 && tag <= n - 8 && !memcmp(p + tag, "fLaC", 4);
  if (!is_id3 && !is_flac) return ApxMediaUnknown;
  size_t size = n > MOST_BYTES ? MOST_BYTES : n;
  if (is_id3 && !is_flac && size > tag) size = tag;
  if (size < 10) return ApxMediaDamaged;
  ApxMedia *m = calloc(1, sizeof *m);
  // No text takes more than twice its bytes in UTF-8. The first part is the copy that `undo` works on.
  size_t copy = is_id3 ? size : 0, room = size * 2 + 8;
  if (m) m->moov = malloc(copy + room);
  if (!m || !m->moov) return ApxMediaClose(m), ApxMediaNoMemory;
  m->timescale = 1;
  Out o = {m, m->moov + copy, room};
  if (is_id3) id3(&o, p, size, m->moov);
  if (is_flac && tag + 4 < size) flac(&o, (Bytes){p + tag + 4, size - tag - 4});
  *out = m;
  return ApxMediaFine;
}
