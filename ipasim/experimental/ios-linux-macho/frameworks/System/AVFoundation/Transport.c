// MPEG transport streams, after ISO/IEC 13818-1 (ITU-T H.222.0): the pictures and the first sound of the first program, and what kinds of
// streams there are.
#include "Playlist.h"

#include <stdlib.h>
#include <string.h>

enum { PACKET = 188, SECTION = 1024 };

int ApxIsTransport(const uint8_t *p, size_t n) { return n >= PACKET && p[0] == 0x47 && (n < 2 * PACKET || p[PACKET] == 0x47); }

// ---- H.264's sequence parameter set (ITU-T H.264, 7.3.2.1.1), for the size of the pictures ----
typedef struct {
  const uint8_t *p;
  size_t n, bit;
  int wrong;
} Bits;
static uint32_t bits(Bits *b, int n) {
  uint32_t v = 0;
  while (n--) {
    if (b->bit >= b->n * 8) {
      b->wrong = 1;
      return 0;
    }
    v = v << 1 | (b->p[b->bit / 8] >> (7 - b->bit % 8) & 1);
    b->bit++;
  }
  return v;
}
static uint32_t ue(Bits *b) {
  int zeros = 0;
  while (!bits(b, 1) && !b->wrong && zeros < 32) zeros++;
  if (b->wrong || zeros >= 32) {
    b->wrong = 1;
    return 0;
  }
  return (1u << zeros) - 1 + bits(b, zeros);
}
static int32_t se(Bits *b) {
  uint32_t v = ue(b);
  return v & 1 ? (int32_t)(v / 2 + 1) : -(int32_t)(v / 2);
}
static void readSize(const uint8_t *p, size_t n, ApxTransportStream *s) {  // behind the byte with the type
  uint8_t plain[256];  // more than all that comes before the size
  size_t have = 0;
  for (size_t i = 0; i < n && have < sizeof plain; i++) {
    if (i >= 2 && p[i] == 3 && !p[i - 1] && !p[i - 2]) continue;  // there so that no start code comes about
    plain[have++] = p[i];
  }
  Bits b = {plain, have, 0, 0};
  uint32_t profile = bits(&b, 8), chroma = 1;
  bits(&b, 16);
  ue(&b);
  switch (profile) {
    case 100: case 110: case 122: case 244: case 44: case 83: case 86: case 118: case 128: case 138: case 139: case 134: case 135:
      chroma = ue(&b);
      if (chroma == 3 && bits(&b, 1)) chroma = 0;  // planes of their own
      ue(&b), ue(&b), bits(&b, 1);
      if (bits(&b, 1)) {
        for (int i = 0; i < (chroma != 3 ? 8 : 12) && !b.wrong; i++) {
          if (!bits(&b, 1)) continue;
          int last = 8, next = 8;
          for (int j = 0; j < (i < 6 ? 16 : 64) && !b.wrong; j++) {
            if (next) next = (int)(((uint32_t)last + (uint32_t)se(&b)) & 255);
            if (next) last = next;
          }
        }
      }
  }
  ue(&b);
  uint32_t order = ue(&b);
  if (order == 0) {
    ue(&b);
  } else if (order == 1) {
    bits(&b, 1), se(&b), se(&b);
    uint32_t count = ue(&b);
    for (uint32_t i = 0; i < count && i < 256 && !b.wrong; i++) se(&b);
  }
  ue(&b), bits(&b, 1);
  uint32_t w = ue(&b), h = ue(&b), frames = bits(&b, 1), cut[4] = {0};
  if (!frames) bits(&b, 1);
  bits(&b, 1);
  if (bits(&b, 1)) for (int i = 0; i < 4; i++) cut[i] = ue(&b);
  if (b.wrong || w >= 1024 || h >= 1024 || cut[0] > 16384 || cut[1] > 16384 || cut[2] > 16384 || cut[3] > 16384) return;
  int width = (int)(w + 1) * 16, height = (int)(h + 1) * 16 * (frames ? 1 : 2);
  width -= (int)(cut[0] + cut[1]) * (chroma == 1 || chroma == 2 ? 2 : 1);
  height -= (int)(cut[2] + cut[3]) * (chroma == 1 ? 2 : 1) * (frames ? 1 : 2);
  if (width > 0 && height > 0) s->width = width, s->height = height;
}
// What of a picture's bytes matters here: whether a decoder can begin with it, and the size.
static void lookAt(const uint8_t *p, size_t n, ApxTransportStream *s, ApxTransportUnit *u) {
  int own = 0, sets = 0;
  size_t at = 0;
  while (at + 3 < n) {
    if (p[at] || p[at + 1] || p[at + 2] != 1) {
      at++;
      continue;
    }
    const uint8_t *unit = p + (at += 3);
    if (s->codec == 'hvc1') {
      int type = unit[0] >> 1 & 63;
      own |= type >= 16 && type <= 23;
      if (type < 32) break;  // the picture itself: what else counts came before
      continue;
    }
    int type = unit[0] & 31;
    own |= type == 5;
    if (type == 7) {
      sets = 1;
      if (!s->width) {
        size_t end = at + 1;
        while (end + 2 < n && (p[end] || p[end + 1] || p[end + 2] > 1)) end++;
        readSize(unit + 1, (end + 2 < n ? end : n) - at - 1, s);
      }
    }
    if (type >= 1 && type <= 5) break;
  }
  u->key = own || sets;  // a stream without IDR pictures has the parameters where one can begin
}

typedef struct {
  uint8_t bytes[SECTION];
  size_t have, whole;
} Section;
// Adds what a packet has of a table; 1: it is complete.
static int section(Section *s, const uint8_t *p, size_t n, int begins) {
  if (begins) {
    if (!n || p[0] >= n) return 0;
    n -= 1u + p[0];
    p += 1 + p[0];
    s->have = s->whole = 0;
  } else if (!s->have) {
    return 0;
  }
  size_t room = SECTION - s->have, part = n < room ? n : room;
  memcpy(s->bytes + s->have, p, part);
  s->have += part;
  if (s->have < 3) return 0;
  s->whole = 3 + ((s->bytes[1] & 15u) << 8 | s->bytes[2]);
  if (s->whole > SECTION || s->have < s->whole) return 0;
  s->have = 0;
  return s->whole >= 12;  // the head of eight bytes and the sum
}
static uint32_t codecOf(int type) {
  switch (type) {
    case 0x1b: case 0xdb: return 'avc1';
    case 0x24: return 'hvc1';
    case 0x0f: case 0xcf: return 'mp4a';
    case 0x03: case 0x04: return '.mp3';
    case 0x81: case 0xc1: return 'ac-3';
    case 0x87: case 0xc2: return 'ec-3';
    default: return 0;
  }
}
static int64_t timeAt(const uint8_t *p) { return (int64_t)(p[0] >> 1 & 7) << 30 | (int64_t)p[1] << 22 | (int64_t)(p[2] >> 1) << 15 | (int64_t)p[3] << 7 | p[4] >> 1; }

typedef struct {
  ApxTransport *t;
  uint32_t room;
  int open;  // the last unit goes on
  int hears;  // the sound's packet began as it should
  uint32_t noteRoom;
} Reader;
static void finish(Reader *r) {
  ApxTransport *t = r->t;
  if (r->open) {
    ApxTransportUnit *u = t->units + t->unitCount - 1;
    lookAt(t->bytes + u->at, u->size, t->stream + t->picture, u);
  }
  r->open = 0;
}
// Timed metadata: a packet with a time begins a new note, one without goes on with the last. 0: no memory
static int note(Reader *r, const uint8_t *p, size_t n, int begins) {
  ApxTransport *t = r->t;
  if (begins && n >= 9 && !p[0] && !p[1] && p[2] == 1) {
    size_t head = 9 + (size_t)p[8];
    int64_t shown = p[7] & 0x80 && p[8] >= 5 && n >= 14 ? timeAt(p + 9) : -1;
    if (head > n) head = n;
    p += head, n -= head;
    if (shown >= 0) {
      if (t->noteCount == r->noteRoom) {
        uint32_t room = r->noteRoom ? r->noteRoom * 2 : 16;
        ApxTransportUnit *u = realloc(t->notes, room * sizeof *u);
        if (!u) return 0;
        t->notes = u;
        r->noteRoom = room;
      }
      t->notes[t->noteCount++] = (ApxTransportUnit){shown, shown, t->notedSize, 0, 1};
    }
  }
  if (!t->noteCount) return 1;
  memcpy(t->noted + t->notedSize, p, n);
  t->notedSize += n;
  t->notes[t->noteCount - 1].size += n;
  return 1;
}
// A packet's part of an elementary stream. 0: no memory
static int elementary(Reader *r, int which, const uint8_t *p, size_t n, int begins) {
  ApxTransport *t = r->t;
  ApxTransportStream *s = t->stream + which;
  if (which == t->says) return note(r, p, n, begins);
  if (begins) {
    if (n < 9 || p[0] || p[1] || p[2] != 1) {
      if (which == t->picture) finish(r);
      if (which == t->sound) r->hears = 0;
      return 1;
    }
    if (which == t->sound) r->hears = 1;
    size_t head = 9 + (size_t)p[8];
    int64_t shown = -1, decoded = -1;
    if (p[7] & 0x80 && p[8] >= 5 && n >= 14) shown = decoded = timeAt(p + 9);
    if ((p[7] & 0xc0) == 0xc0 && p[8] >= 10 && n >= 19) decoded = timeAt(p + 14);
    if (head > n) head = n;
    p += head;
    n -= head;
    if (shown >= 0) {
      s->packets++;
      if (s->first < 0 || shown < s->first) s->first = shown;
      if (s->codec == 'mp4a' && !s->rate && s->type == 0x0f && n >= 4 && p[0] == 0xff && (p[1] & 0xf6) == 0xf0) {  // ADTS
        static const int rates[] = {96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350, 0, 0, 0};
        s->rate = rates[p[2] >> 2 & 15];
        s->channels = (p[2] & 1) << 2 | p[3] >> 6;
      }
    }
    if (which == t->picture && shown >= 0) {  // without a time it belongs to the one before
      finish(r);
      if (t->unitCount == r->room) {
        uint32_t room = r->room ? r->room * 2 : 256;
        ApxTransportUnit *u = realloc(t->units, room * sizeof *u);
        if (!u) return 0;
        t->units = u;
        r->room = room;
      }
      t->units[t->unitCount++] = (ApxTransportUnit){shown, decoded, t->size, 0, 0};
      r->open = 1;
    }
  }
  if (which == t->sound && r->hears) {
    memcpy(t->heard + t->heardSize, p, n);  // as below
    t->heardSize += n;
  }
  if (which != t->picture || !r->open) return 1;
  memcpy(t->bytes + t->size, p, n);  // it is never more than there was to read
  t->size += n;
  t->units[t->unitCount - 1].size += n;
  return 1;
}

void ApxTransportFree(ApxTransport *t) {
  if (!t) return;
  free(t->units);
  free(t->bytes);
  free(t->heard);
  free(t->notes);
  free(t->noted);
  free(t);
}
int ApxTransportRead(const uint8_t *p, size_t n, ApxTransport **out) {
  *out = NULL;
  ApxTransport *t = calloc(1, sizeof *t);
  Section *tables = calloc(2, sizeof *tables);
  int8_t *streams = malloc(8192);   // the number of a PID's stream; -1: none
  int8_t *counters = malloc(8192);  // of its last packet; -1: none so far
  Reader r = {t, 0, 0, 0, 0};
  int mapPID = -1, fine = t && tables && streams && counters && (t->bytes = malloc(n ? n : 1));
  if (fine) {
    memset(streams, -1, 8192);
    memset(counters, -1, 8192);
    t->picture = t->sound = t->says = -1;
  }
  for (size_t at = 0; fine && at + PACKET <= n;) {
    const uint8_t *q = p + at;
    if (q[0] != 0x47) {  // out of step: on to where packets are again
      at++;
      continue;
    }
    at += PACKET;
    int pid = (q[1] & 31) << 8 | q[2], begins = q[1] >> 6 & 1, count = q[3] & 15;
    size_t head = 4;
    if (q[1] & 0x80 || !(q[3] & 0x10)) continue;  // damaged, or without content
    if (q[3] & 0x20) head += 1u + q[4];
    if (head >= PACKET) continue;
    if (counters[pid] == count && !begins) continue;  // sent twice
    counters[pid] = (int8_t)count;
    const uint8_t *body = q + head;
    size_t size = PACKET - head;
    if (pid == 0 && mapPID < 0) {
      Section *s = tables;
      if (!section(s, body, size, begins) || s->bytes[0] != 0) continue;
      for (size_t i = 8; i + 4 <= s->whole - 4 && mapPID < 0; i += 4)
        if (s->bytes[i] || s->bytes[i + 1]) mapPID = (s->bytes[i + 2] & 31) << 8 | s->bytes[i + 3];
    } else if (pid == mapPID && !t->count) {
      Section *s = tables + 1;
      if (!section(s, body, size, begins) || s->bytes[0] != 2) continue;
      size_t i = 12 + ((s->bytes[10] & 15u) << 8 | s->bytes[11]);
      for (; i + 5 <= s->whole - 4 && t->count < ApxTransportStreams; i += 5 + ((s->bytes[i + 3] & 15u) << 8 | s->bytes[i + 4])) {
        ApxTransportStream one = {.pid = (s->bytes[i + 1] & 31) << 8 | s->bytes[i + 2], .type = s->bytes[i], .first = -1};
        one.codec = codecOf(one.type);
        one.encrypted = one.type == 0xdb || one.type == 0xcf || one.type == 0xc1 || one.type == 0xc2;
        if (streams[one.pid] >= 0) continue;
        streams[one.pid] = (int8_t)t->count;
        if (t->picture < 0 && (one.codec == 'avc1' || one.codec == 'hvc1')) t->picture = t->count;
        if (t->sound < 0 && !one.encrypted && (one.codec == 'mp4a' || one.codec == '.mp3') && (t->heard = malloc(n))) t->sound = t->count;
        if (t->says < 0 && one.type == 0x15 && (t->noted = malloc(n))) t->says = t->count;
        t->stream[t->count++] = one;
      }
    } else if (streams[pid] >= 0) {
      fine = elementary(&r, streams[pid], body, size, begins);
    }
  }
  if (fine) finish(&r);
  free(tables);
  free(streams);
  free(counters);
  if (!fine || !t->count) {
    ApxTransportFree(t);
    return -1;
  }
  *out = t;
  return 0;
}
