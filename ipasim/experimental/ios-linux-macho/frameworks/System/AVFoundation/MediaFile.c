// Reads the headers of MPEG-4 and QuickTime files, by the public descriptions of ISO/IEC 14496-12, -14 and -15 and of Apple's QuickTime
// File Format. The input is hostile: every length is held against what is there.
#include "MediaFile.h"
#include "MediaBox.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

#define MOST_HEADER (100 << 20)  // bytes of a moov box
#define MOST_BOXES 100000        // at the top of a file
#define MOST_TRACKS 200
#define MOST_TEXTS 500
#define MOST_NAME 1024           // bytes of a text's name: each text has a copy
#define MOST_SAMPLES (1 << 24)  // of one part of a fragment
#define MOST_TICKS ((int64_t)1 << 60)

static double fixed16(uint32_t v) { return (int32_t)v / 65536.0; }
static char *copyText(const uint8_t *p, size_t n) {
  char *s = malloc(n + 1);
  if (!s) return NULL;
  for (size_t i = 0; i < n; i++) s[i] = p[i];
  s[n] = 0;
  return s;
}

// ---- What a track's samples are ----
static size_t descriptor(Bytes b, size_t at, int *tag, size_t *length) {  // of MPEG-4: where its contents begin, 0: there is none
  if (at >= b.n) return 0;
  *tag = b.p[at++];
  *length = 0;
  for (int i = 0; i < 4 && at < b.n; i++) {
    uint8_t c = b.p[at++];
    *length = *length << 7 | (c & 0x7f);
    if (!(c & 0x80)) return at;
  }
  return 0;
}
static uint32_t objectType(Bytes esds) {
  int tag;
  size_t n, at = descriptor(esds, 4, &tag, &n);
  if (!at || tag != 3 || esds.n - at < 3) return 0;
  uint8_t flags = esds.p[at + 2];
  at += 3;
  if (flags & 0x80) at += 2;
  if (flags & 0x40) at += at < esds.n ? 1 + (size_t)esds.p[at] : 1;
  if (flags & 0x20) at += 2;
  at = descriptor(esds, at, &tag, &n);
  return at && at < esds.n && tag == 4 ? esds.p[at] : 0;
}
const uint8_t *ApxMediaDecoderConfig(const uint8_t *config, size_t size, size_t *length) {
  Bytes b = {config, size};
  int tag;
  size_t n, at = descriptor(b, 4, &tag, &n);
  *length = 0;
  if (!at || tag != 3 || b.n - at < 3) return NULL;
  uint8_t flags = b.p[at + 2];
  at += 3;
  if (flags & 0x80) at += 2;
  if (flags & 0x40) at += at < b.n ? 1 + (size_t)b.p[at] : 1;
  if (flags & 0x20) at += 2;
  at = descriptor(b, at, &tag, &n);
  if (!at || tag != 4) return NULL;
  at = descriptor(b, at + 13, &tag, &n);
  if (!at || tag != 5 || n > b.n - at) return NULL;
  *length = n;
  return b.p + at;
}
static void setConfig(ApxMediaTrack *t, uint32_t kind, Bytes b) {
  if (t->configKind || !b.p) return;
  t->configKind = kind;
  t->config = b.p;
  t->configSize = b.n;
  if (kind == 'esds') t->object = objectType(b);
}
static void entry(ApxMediaTrack *t, Bytes all, int listVersion) {  // the first sample entry of an stsd box
  uint32_t type;
  Bytes e, parts = {NULL, 0};
  if (!next(&all, &type, &e) || e.n < 8) return;
  t->entry = e.p - 8, t->entrySize = e.n + 8;
  t->codec = type;
  if (t->kind == 'vide') {
    if (e.n < 78) return;
    t->codedWidth = be16(e.p + 24);
    t->codedHeight = be16(e.p + 26);
    parts = (Bytes){e.p + 78, e.n - 78};
  } else if (t->kind == 'soun') {
    if (e.n < 28) return;
    int version = listVersion ? 0 : be16(e.p + 8);  // QuickTime's own; ISO's second one has nothing more in it
    size_t head = 28;
    t->channels = be16(e.p + 16);
    t->bits = be16(e.p + 18);
    t->rate = be32(e.p + 24) / 65536.0;
    t->bigEndian = 1;
    if (version == 1) head = 44;
    if (version == 2 && e.n >= 64) {
      union { uint64_t u; double d; } rate = {be64(e.p + 32)};
      t->rate = isfinite(rate.d) && rate.d > 0 && rate.d < 1e9 ? rate.d : 0;
      t->channels = be32(e.p + 40) & 0xffff;
      t->bits = be32(e.p + 48) & 0xffff;
      t->isFloat = be32(e.p + 52) & 1;
      t->bigEndian = be32(e.p + 52) >> 1 & 1;
      head = 64;
    }
    if (type == 'sowt') t->bigEndian = 0;
    if (type == 'fl32' || type == 'fl64') t->isFloat = 1;
    if (type == 'fl32' || type == 'in32') t->bits = 32;
    if (type == 'fl64') t->bits = 64;
    if (type == 'in24') t->bits = 24;
    if (e.n < head) return;
    parts = (Bytes){e.p + head, e.n - head};
  } else {
    if (t->kind == 'meta' && type == 'mebx') setConfig(t, type, (Bytes){e.p - 8, e.n + 8});  // all of it, as Core Media reads it
    return;
  }
  uint32_t kind;
  Bytes b;
  while (next(&parts, &kind, &b)) {
    if (kind == 'sinf') {
      Bytes was = find(b, 'frma');
      t->encrypted = 1;
      if (was.n >= 4) t->codec = be32(was.p);
    } else if (kind == 'avcC' || kind == 'hvcC' || kind == 'esds' || kind == 'alac' || kind == 'dfLa' || kind == 'vpcC' || kind == 'av1C') {
      setConfig(t, kind, b);
    } else if (kind == 'clap' && b.n >= 32) {
      double v[4];
      for (int i = 0; i < 4; i++) v[i] = be32(b.p + i * 8 + 4) ? (int32_t)be32(b.p + i * 8) / (double)be32(b.p + i * 8 + 4) : -1e9;
      double x = (t->codedWidth - v[0]) / 2 + v[2], y = (t->codedHeight - v[1]) / 2 + v[3];
      if (v[0] >= 1 && v[1] >= 1 && x >= 0 && y >= 0 && x + v[0] <= t->codedWidth && y + v[1] <= t->codedHeight) {
        t->clean[0] = (int)x, t->clean[1] = (int)y, t->clean[2] = (int)v[0], t->clean[3] = (int)v[1];
      }
    } else if (kind == 'colr' && b.n >= 10 && (be32(b.p) == 'nclx' || be32(b.p) == 'nclc')) {
      t->primaries = be16(b.p + 4), t->transfer = be16(b.p + 6), t->colours = be16(b.p + 8);
      t->fullRange = be32(b.p) == 'nclx' && b.n >= 11 && b.p[10] >> 7;
    } else if (kind == 'wave') {  // QuickTime puts them into one box more
      setConfig(t, 'esds', find(b, 'esds'));
      setConfig(t, 'alac', find(b, 'alac'));
    }
  }
  if (type == 'encv' || type == 'enca' || type == 'drmi' || type == 'drms') t->encrypted = 1;
}
static void table(ApxMediaTrack *t, Bytes stbl) {
  t->table = stbl.p;
  t->tableSize = stbl.n;
  Bytes b = find(stbl, 'stsd');
  if (b.n >= 8) entry(t, (Bytes){b.p + 8, b.n - 8}, b.p[0]);
  b = find(stbl, 'stts');
  if (b.n >= 8) {
    size_t n = be32(b.p + 4);
    if (n > (b.n - 8) / 8) n = (b.n - 8) / 8;
    for (size_t i = 0; i < n; i++) {
      uint32_t samples = be32(b.p + 8 + i * 8), length = be32(b.p + 12 + i * 8);
      t->samples += samples;
      if (samples && length && (!t->shortest || length < t->shortest)) t->shortest = length;
    }
  }
  b = find(stbl, 'stsz');
  if (b.n >= 12) {
    uint32_t one = be32(b.p + 4);
    size_t n = be32(b.p + 8);
    if (one) {
      t->bytes = (uint64_t)one * n;
    } else {
      if (n > (b.n - 12) / 4) n = (b.n - 12) / 4;
      for (size_t i = 0; i < n; i++) t->bytes += be32(b.p + 12 + i * 4);
    }
  }
  t->reorders = find(stbl, 'ctts').n >= 16;
}
static void edits(ApxMediaTrack *t, Bytes trak, uint32_t scale) {
  Bytes b = find(find(trak, 'edts'), 'elst');
  if (b.n < 8 || !scale) return;
  int wide = b.p[0] == 1;
  size_t one = wide ? 20 : 12, n = be32(b.p + 4);
  if (n > (b.n - 8) / one) n = (b.n - 8) / one;
  double empty = 0, all = 0, last = 0;
  int open = 0;  // a part has no length: it goes to the end
  t->edits = b.p, t->editsSize = b.n;
  for (size_t i = 0; i < n; i++) {
    const uint8_t *e = b.p + 8 + i * one;
    double length = wide ? (double)be64(e) : be32(e);
    if (wide ? be64(e + 8) != UINT64_MAX : be32(e + 4) != UINT32_MAX) {
      uint64_t from = wide ? be64(e + 8) : be32(e + 4);
      if (!t->parts++ && from < (uint64_t)MOST_TICKS) t->from = (int64_t)from;
      open |= length <= 0;
      last = all + length;
      uint32_t speed = be32(e + (wide ? 16 : 8));
      t->speeds |= speed != 0x10000 && speed;  // 0: the picture stands
    } else if (!t->parts) {
      empty += length;
    }
    all += length;
  }
  if (t->parts && !open) t->ends = last / scale;
  t->start = empty / scale;
}
static void track(ApxMedia *m, Bytes trak) {
  if (m->count >= MOST_TRACKS) return;
  ApxMediaTrack *more = realloc(m->tracks, (m->count + 1) * sizeof *more);
  if (!more) return;
  m->tracks = more;
  ApxMediaTrack *t = more + m->count;
  memset(t, 0, sizeof *t);
  Bytes head = find(trak, 'tkhd'), mdia = find(trak, 'mdia'), b = find(mdia, 'hdlr');
  if (!head.n || b.n < 12) return;
  t->kind = be32(b.p + 8);
  size_t w = head.p[0] == 1 ? 12 : 0;  // times of 64 bits
  if (head.n < 84 + w) return;
  t->enabled = head.p[3] & 1;
  t->id = be32(head.p + 12 + w * 2 / 3);
  double ticks = w ? (double)be64(head.p + 28) : be32(head.p + 20);
  if (m->timescale && ticks < (w ? 0x1p62 : 0xffffffffu)) t->seconds = ticks / m->timescale;
  t->group = be16(head.p + 34 + w);
  t->volume = (int16_t)be16(head.p + 36 + w) / 256.0;
  const uint8_t *x = head.p + 40 + w;  // a b u, c d v, tx ty w
  static const int places[6] = {0, 1, 3, 4, 6, 7};
  for (int i = 0; i < 6; i++) t->matrix[i] = fixed16(be32(x + places[i] * 4));
  t->width = be32(head.p + 76 + w) / 65536.0;
  t->height = be32(head.p + 80 + w) / 65536.0;
  b = find(mdia, 'mdhd');
  if (b.n >= 24) {
    int wide = b.p[0] == 1 && b.n >= 36;
    t->timescale = be32(b.p + (wide ? 20 : 12));
    uint64_t n = wide ? be64(b.p + 24) : be32(b.p + 16);
    if (n < (wide ? (uint64_t)1 << 62 : UINT32_MAX)) t->ticks = (int64_t)n;
    uint32_t code = be16(b.p + (wide ? 32 : 20));
    if (code >= 0x400 && code != 0x7fff) {  // below are QuickTime's old numbers
      for (int i = 0; i < 3; i++) t->language[i] = (char)((code >> (10 - i * 5) & 31) + 0x60);
      if (!strcmp(t->language, "und")) t->language[0] = 0;
    }
  }
  b = find(mdia, 'elng');
  if (b.n > 4) t->tag = copyText(b.p + 4, strnlen((const char *)b.p + 4, b.n - 4));
  edits(t, trak, m->timescale);
  Bytes all = find(trak, 'tref'), one;
  uint32_t as;
  while (next(&all, &as, &one))
    for (size_t i = 0; i + 4 <= one.n && t->refers < (int)(sizeof t->to / sizeof *t->to); i += 4) t->to[t->refers].type = as, t->to[t->refers++].id = be32(one.p + i);
  table(t, find(find(mdia, 'minf'), 'stbl'));
  b = find(find(find(mdia, 'minf'), 'dinf'), 'dref');
  Bytes files = b.n >= 8 ? (Bytes){b.p + 8, b.n - 8} : (Bytes){NULL, 0}, place;
  if (files.n && next(&files, &as, &place) && as == 'url ' && place.n > 4 && !(place.p[3] & 1)) t->elsewhere = copyText(place.p + 4, strnlen((const char *)place.p + 4, place.n - 4));
  Bytes sizes = find(trak, 'tapt');
  static const uint32_t KINDS[3] = {'clef', 'prof', 'enof'};
  for (int i = 0; i < 3; i++) {
    b = find(sizes, KINDS[i]);
    if (b.n >= 12) t->aperture[i * 2] = be32(b.p + 4) / 65536.0, t->aperture[i * 2 + 1] = be32(b.p + 8) / 65536.0;
  }
  // From 65536 Hz on the field for the rate is too small, and 0. Then it is the clock of the track that says it.
  if (t->kind == 'soun' && !(t->rate > 0)) t->rate = t->timescale;
  m->count++;
}

// ---- Texts ----
static void text(ApxMedia *m, uint32_t key, char *name, Bytes item) {  // takes the name
  uint32_t type;
  Bytes b;
  int any = 0;
  while (next(&item, &type, &b)) {
    if (type != 'data' || b.n < 8 || m->texts >= MOST_TEXTS) continue;
    ApxMediaText *more = realloc(m->text, (m->texts + 1) * sizeof *more);
    if (!more) break;
    m->text = more;
    more[m->texts++] = (ApxMediaText){key, name && any ? copyText((uint8_t *)name, strlen(name)) : name, be32(b.p) & 0xffffff, b.p + 8, b.n - 8};
    any = 1;
  }
  if (!any) free(name);
}
static void texts(ApxMedia *m, Bytes meta, int *items) {  // items: how many more are looked at
  // A full box in MPEG-4, a plain one in QuickTime.
  if (meta.n >= 8 && at32(meta, 4) != 'hdlr') meta = (Bytes){meta.p + 4, meta.n - 4};
  Bytes list = find(meta, 'ilst'), names = find(meta, 'keys'), item;
  uint32_t key;
  while (m->texts < MOST_TEXTS && *items > 0 && next(&list, &key, &item)) {
    --*items;
    if (key == '----') {
      Bytes mean = find(item, 'mean'), name = find(item, 'name');
      size_t a = mean.n > 4 ? mean.n - 4 : 0, b = name.n > 4 ? name.n - 4 : 0;
      if (a > MOST_NAME || b > MOST_NAME) continue;
      char *s = malloc(a + b + 2);
      if (!s) return;
      if (a) memcpy(s, mean.p + 4, a);
      s[a] = '/';
      if (b) memcpy(s + a + 1, name.p + 4, b);
      s[a + 1 + b] = 0;
      text(m, 0, s, item);
    } else if (names.n >= 8) {  // the key is a number: a place in the list of names, from 1 on
      Bytes left = {names.p + 8, names.n - 8}, name = {NULL, 0};
      uint32_t kind, n = key <= 10 * MOST_TEXTS ? key : 0;
      if (!n) continue;
      while (n && next(&left, &kind, &name)) n--;
      if (!n && name.p && name.n <= MOST_NAME) text(m, 0, copyText(name.p, name.n), item);
    } else {
      text(m, key, NULL, item);
    }
  }
}

// ---- Files in fragments, whose tables are spread over them ----
static ApxMediaTrack *trackOf(ApxMedia *m, uint32_t id) {
  for (int i = 0; i < m->count; i++) {
    if (m->tracks[i].id == id) return m->tracks + i;
  }
  return NULL;
}
static void usual(ApxMedia *m, Bytes mvex) {  // once for the file, which may have very many fragments and very many of these
  uint32_t kind;
  Bytes x;
  while (next(&mvex, &kind, &x)) {
    ApxMediaTrack *t = kind == 'trex' && x.n >= 20 ? trackOf(m, be32(x.p + 4)) : NULL;
    if (t) t->usualTicks = be32(x.p + 12), t->usualBytes = be32(x.p + 16), t->usualFlags = at32(x, 20);
  }
}
static void fragment(ApxMedia *m, Bytes moof) {
  uint32_t type;
  Bytes traf;
  while (next(&moof, &type, &traf)) {
    if (type != 'traf') continue;
    Bytes b = find(traf, 'tfhd');
    if (b.n < 8) continue;
    ApxMediaTrack *t = trackOf(m, be32(b.p + 4));
    if (!t) continue;
    uint32_t flags = be32(b.p) & 0xffffff, length = t->usualTicks, size = t->usualBytes, kind;
    Bytes left, x;
    size_t at = 8 + (flags & 1 ? 8 : 0) + (flags & 2 ? 4 : 0);
    if (flags & 8) length = at32(b, at), at += 4;
    if (flags & 16) size = at32(b, at);
    Bytes start = find(traf, 'tfdt');
    int64_t end = t->ticks;
    if (start.n >= 8) end = start.p[0] == 1 && start.n >= 12 ? (int64_t)(be64(start.p + 4) & INT64_MAX) : be32(start.p + 4);
    left = traf;
    while (next(&left, &kind, &x)) {
      if (end > MOST_TICKS) return;
      if (kind != 'trun' || x.n < 8) continue;
      uint32_t f = be32(x.p) & 0xffffff;
      size_t n = be32(x.p + 4), from = 8 + (f & 1 ? 4 : 0) + (f & 4 ? 4 : 0);
      size_t one = (f & 0x100 ? 4 : 0) + (f & 0x200 ? 4 : 0) + (f & 0x400 ? 4 : 0) + (f & 0x800 ? 4 : 0);
      if (from > x.n) continue;
      if (one && n > (x.n - from) / one) n = (x.n - from) / one;
      if (n > MOST_SAMPLES) n = MOST_SAMPLES;
      t->samples += n;
      if (f & 0x800) t->reorders = 1;
      if (!(f & 0x100)) end += (int64_t)length * n;
      if (!(f & 0x200)) t->bytes += (uint64_t)size * n;
      if (!(f & 0x100) && length && (!t->shortest || length < t->shortest)) t->shortest = length;
      for (size_t i = 0; i < n && f & 0x300; i++) {
        const uint8_t *s = x.p + from + i * one;
        uint32_t ticks = f & 0x100 ? be32(s) : 0;
        end += ticks;
        if (ticks && (!t->shortest || ticks < t->shortest)) t->shortest = ticks;
        if (f & 0x200) t->bytes += be32(s + (f & 0x100 ? 4 : 0));
      }
    }
    if (end > t->ticks && end < MOST_TICKS) t->ticks = end;
  }
}

static int head(ApxMedia *m, Bytes moov) {
  Bytes b = find(moov, 'mvhd');
  if (b.n < 24) return ApxMediaDamaged;
  int wide = b.p[0] == 1;
  if (wide && b.n < 36) return ApxMediaDamaged;
  m->timescale = be32(b.p + (wide ? 20 : 12));
  if (!m->timescale || m->timescale > INT32_MAX) return ApxMediaDamaged;
  m->created = wide ? (int64_t)(be64(b.p + 4) & INT64_MAX) : be32(b.p + 4);
  uint64_t n = wide ? be64(b.p + 24) : be32(b.p + 16);
  if (n < (wide ? (uint64_t)1 << 60 : UINT32_MAX)) m->ticks = (int64_t)n;
  const uint8_t *more = b.p + (wide ? 32 : 20);
  m->rate = m->volume = m->matrix[0] = m->matrix[3] = 1;
  if (b.n >= (wide ? 84 : 72)) {
    static const int places[6] = {0, 1, 3, 4, 6, 7};
    m->rate = fixed16(be32(more)), m->volume = (int16_t)be16(more + 4) / 256.0;
    for (int i = 0; i < 6; i++) m->matrix[i] = fixed16(be32(more + 16 + places[i] * 4));
  }
  Bytes left = moov, body;
  uint32_t type;
  int items = MOST_TEXTS * 2;
  while (next(&left, &type, &body)) {
    if (type == 'trak') track(m, body);
    if (type == 'meta') texts(m, body, &items);
    if (type == 'udta') texts(m, find(body, 'meta'), &items);
    if (type == 'mvex') m->fragmented = 1;
  }
  Bytes extends = find(moov, 'mvex'), whole = find(extends, 'mehd');  // this box may stand before the tracks
  usual(m, extends);
  // Samples in the header and in fragments: writers differ in whether the edit list counts the fragments.
  for (int i = 0; m->fragmented && i < m->count; i++) if (m->tracks[i].samples) m->tracks[i].ends = 0;
  if (whole.n >= 8 && !m->ticks) {
    uint64_t t = whole.p[0] == 1 && whole.n >= 12 ? be64(whole.p + 4) : be32(whole.p + 4);
    if (t < (uint64_t)1 << 60) m->ticks = (int64_t)t;
  }
  return ApxMediaFine;
}
static uint8_t *take(ApxMediaRead read, void *context, int64_t at, uint64_t n, int *result) {
  if (n > MOST_HEADER) {
    *result = ApxMediaDamaged;
    return NULL;
  }
  uint8_t *p = malloc(n + 1);
  if (!p) *result = ApxMediaNoMemory;
  int64_t got = p ? read(context, at, p, (size_t)n) : 0;
  if (p && got == (int64_t)n) return p;
  if (p) *result = got < 0 ? ApxMediaUnread : ApxMediaDamaged;
  free(p);
  return NULL;
}
static int isFirst(uint32_t type) {
  static const uint32_t known[] = {'ftyp', 'moov', 'mdat', 'wide', 'free', 'skip', 'pnot', 'styp'};
  for (size_t i = 0; i < sizeof known / sizeof *known; i++) {
    if (known[i] == type) return 1;
  }
  return 0;
}
int ApxMediaOpen(ApxMediaRead read, void *context, int64_t size, ApxMedia **out) {
  ApxMedia *m = calloc(1, sizeof *m);
  *out = NULL;
  if (!m) return ApxMediaNoMemory;
  Bytes moov = {NULL, 0};
  int result = ApxMediaFine;
  double listed = 0;  // seconds, by the index of a file in fragments
  uint32_t whose = 0;  // the track that the index is about
  int64_t at = 0;
  for (int i = 0; i < MOST_BOXES && size - at >= 8; i++) {
    uint8_t h[16];
    int64_t got = read(context, at, h, size - at < 16 ? 8 : 16);
    if (got < 8) {
      result = got < 0 ? ApxMediaUnread : ApxMediaDamaged;
      break;
    }
    uint64_t n = be32(h), start = 8, left = (uint64_t)(size - at);
    uint32_t type = be32(h + 4);
    if (n == 1 && got == 16) n = be64(h + 8), start = 16;
    if (n == 0) n = left;
    if (!i && !isFirst(type)) {
      result = ApxMediaUnknown;
      break;
    }
    if (n < start || (n > left && type != 'mdat')) {
      if (!moov.p) result = ApxMediaDamaged;  // else what follows the headers was cut off
      break;
    }
    if (type == 'moov' && !moov.p) {
      m->moov = take(read, context, at + (int64_t)start, n - start, &result);
      if (!m->moov) break;
      moov = (Bytes){m->moov, (size_t)(n - start)};
      result = head(m, moov);
      if (m->fragmented && m->ticks) m->pieces = 1;  // it says how long the fragments are
      if (result || !m->fragmented || m->ticks) break;
    } else if (type == 'sidx' && moov.p && !listed && n - start <= 1 << 20) {
      uint8_t *p = take(read, context, at + (int64_t)start, n - start, &result);
      if (!p) break;
      Bytes b = {p, (size_t)(n - start)};
      size_t from = b.n && b.p[0] == 1 ? 32 : 24;
      if (b.n >= from && be32(b.p + 8)) {
        size_t count = be16(b.p + from - 2);
        whose = be32(b.p + 4);
        for (size_t k = 0; k < count && from + k * 12 + 12 <= b.n; k++) listed += be32(b.p + from + k * 12 + 4) / (double)be32(b.p + 8);
      }
      free(p);
      if (listed > 0) m->pieces = 1;
      if (listed > 0) break;
    } else if (type == 'moof' && moov.p) {
      m->pieces = 1;
      uint8_t *p = take(read, context, at + (int64_t)start, n - start, &result);
      if (!p) break;
      fragment(m, (Bytes){p, (size_t)(n - start)});
      free(p);
    }
    if (n >= left) break;
    at += (int64_t)n;
  }
  if (!result && !moov.p) result = ApxMediaDamaged;
  if (moov.p && result != ApxMediaNoMemory && m->timescale) {
    // A download that broke off in the middle of the fragments shows what came. One that goes on when it is asked again is not that short.
    if (m->count && m->fragmented && result != ApxMediaUnread) result = ApxMediaFine;
    for (int i = 0; listed > 0 && i < m->count; i++) {
      if (m->tracks[i].id == whose) listed += m->tracks[i].start;  // it does not count what is left empty before it
    }
    double most = listed;
    for (int i = 0; i < m->count; i++) {
      ApxMediaTrack *t = m->tracks + i;
      // With an index, or the length in the header, the fragments were not looked at.
      double own = t->timescale && t->ticks > 0 ? t->start + t->ticks / (double)t->timescale : 0;
      if (m->fragmented && t->ends > 0 && own > t->ends) own = t->ends;
      if (t->seconds <= 0) t->seconds = own > 0 ? own : listed > 0 ? listed : m->ticks / (double)m->timescale;
      if (!listed && t->seconds > most) most = t->seconds;
    }
    if (!m->ticks && most < 0x1p60 / m->timescale) m->ticks = llround(most * m->timescale);
  }
  if (result) {
    ApxMediaClose(m);
    return result;
  }
  *out = m;
  return ApxMediaFine;
}
void ApxMediaClose(ApxMedia *m) {
  if (!m) return;
  for (int i = 0; i < m->count; i++) free(m->tracks[i].tag), free(m->tracks[i].elsewhere);
  for (int i = 0; i < m->texts; i++) free(m->text[i].name), free(m->text[i].info);
  free(m->tracks);
  free(m->text);
  free(m->moov);
  free(m);
}
