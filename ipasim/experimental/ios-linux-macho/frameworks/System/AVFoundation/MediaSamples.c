// Where the samples of a track lie, how long they are and when they are shown, by ISO/IEC 14496-12: the tables of a file, or its fragments.
// The input is hostile, as in MediaFile.c. A table may claim billions of samples in a few bytes, so what counts is what fits in the file.
#include "MediaFile.h"
#include "MediaBox.h"
#include <stdlib.h>
#include <string.h>

#define MOST_KEPT (2 << 20)      // samples: some nine hours of 60 pictures a second. 44 bytes each
#define MOST_ONE (64 << 20)      // bytes of one
#define MOST_FRAGMENT (16 << 20)
#define MOST_BOXES 200000
#define MOST_TICKS ((int64_t)1 << 60)

static ApxSample *more(ApxSamples *s, uint32_t *room) {
  if (s->count >= MOST_KEPT) {
    s->whole = 0;
    return NULL;
  }
  if (s->count == *room) {
    uint32_t n = *room ? *room * 2 : 256;
    ApxSample *p = realloc(s->sample, n * sizeof *p);
    if (!p) {
      s->whole = 0;
      return NULL;
    }
    s->sample = p;
    *room = n;
  }
  ApxSample *one = s->sample + s->count;
  memset(one, 0, sizeof *one);
  one->count = 1;
  return one;
}

// A list of runs, (how many, what), read on and on.
typedef struct { Bytes b; size_t at; uint32_t left, value; } Runs;
static Runs runs(Bytes stbl, uint32_t kind) {
  Bytes b = find(stbl, kind);
  Runs r = {{NULL, 0}, 0, 0, 0};
  if (b.n < 8) return r;
  size_t n = be32(b.p + 4);
  if (n > (b.n - 8) / 8) n = (b.n - 8) / 8;
  r.b = (Bytes){b.p + 8, n * 8};
  return r;
}
static uint32_t run(Runs *r) {  // the value for one more; the last one goes on when there are no more
  while (!r->left && r->at + 8 <= r->b.n) {
    r->left = be32(r->b.p + r->at);
    r->value = be32(r->b.p + r->at + 4);
    r->at += 8;
  }
  if (r->left) r->left--;
  return r->value;
}
static int fits(int64_t at, uint64_t n, int64_t size) { return at >= 0 && n <= (uint64_t)size && at <= size - (int64_t)n; }

static void tables(ApxSamples *s, const ApxMediaTrack *t, int64_t size) {
  Bytes stbl = {t->table, t->tableSize}, sizes = find(stbl, 'stsz'), chunks = find(stbl, 'stsc'), places = find(stbl, 'stco'), keys = find(stbl, 'stss');
  int wide = !places.p;
  if (wide) places = find(stbl, 'co64');
  if (sizes.n < 12 || chunks.n < 8 || places.n < 8) return;
  uint32_t one = be32(sizes.p + 4), samples = be32(sizes.p + 8), room = 0;
  size_t listed = (sizes.n - 12) / 4, groups = be32(chunks.p + 4), count = be32(places.p + 4), marks = keys.n >= 8 ? be32(keys.p + 4) : 0;
  if (!one && samples > listed) samples = (uint32_t)listed;
  if (groups > (chunks.n - 8) / 12) groups = (chunks.n - 8) / 12;
  if (count > (places.n - 8) / (wide ? 8 : 4)) count = (places.n - 8) / (wide ? 8 : 4);
  if (marks > (keys.n ? (keys.n - 8) / 4 : 0)) marks = (keys.n - 8) / 4;
  if (!groups) return;
  Runs lengths = runs(stbl, 'stts'), shifts = runs(stbl, 'ctts');
  // PCM has a sample for each frame: there a chunk is one of ours.
  int pcm = t->kind == 'soun' && one && lengths.b.n == 8 && !shifts.b.n;
  uint32_t number = 0, per = 0;
  size_t group = 0, mark = 0;
  int64_t ticks = 0;
  for (size_t c = 0; c < count && number < samples; c++) {
    while (group < groups && be32(chunks.p + 8 + group * 12) <= c + 1) per = be32(chunks.p + 8 + group++ * 12 + 4);
    uint64_t place = wide ? be64(places.p + 8 + c * 8) : be32(places.p + 8 + c * 4);
    if (place > INT64_MAX) return;
    int64_t at = (int64_t)place;
    if (pcm) {
      uint32_t frames = per < samples - number ? per : samples - number, length = run(&lengths);
      uint64_t bytes = (uint64_t)frames * one, long_ = (uint64_t)frames * length;
      number += frames;
      if (!frames) continue;
      if (!fits(at, bytes, size) || bytes > MOST_ONE || long_ > UINT32_MAX) return;
      ApxSample *x = more(s, &room);
      if (!x) return;
      *x = (ApxSample){.at = at, .ticks = ticks, .size = (uint32_t)bytes, .length = (uint32_t)long_, .count = frames, .key = 1};
      s->count++;
      ticks += (int64_t)long_;
      if (ticks > MOST_TICKS) return;
      continue;
    }
    for (uint32_t i = 0; i < per && number < samples; i++, number++) {
      uint32_t n = one ? one : be32(sizes.p + 12 + number * 4), length = run(&lengths);
      if (!fits(at, n, size) || n > MOST_ONE) return;  // what follows lies behind it
      ApxSample *x = more(s, &room);
      if (!x) return;
      while (mark < marks && be32(keys.p + 8 + mark * 4) < number + 1) mark++;
      *x = (ApxSample){.at = at, .ticks = ticks, .shift = shifts.b.n ? (int32_t)run(&shifts) : 0, .size = n, .length = length, .count = 1};
      x->key = !keys.p || (mark < marks && be32(keys.p + 8 + mark * 4) == number + 1);
      s->count++;
      at += n;
      ticks += length;
      if (ticks > MOST_TICKS) return;
    }
  }
}

static int fragment(ApxSamples *s, uint32_t *room, int *listed, const ApxMediaTrack *t, Bytes moof, int64_t start, int64_t size, int64_t *ticks) {  // 0: that is enough
  uint32_t type;
  Bytes traf;
  int64_t behind = start;  // the end of the data of the track before
  for (int first = 1; next(&moof, &type, &traf);) {
    if (type != 'traf') continue;
    Bytes b = find(traf, 'tfhd'), left = traf, x;
    if (b.n < 8) continue;
    uint32_t flags = be32(b.p) & 0xffffff, length = t->usualTicks, bytes = t->usualBytes, how = t->usualFlags, kind;
    int ours = be32(b.p + 4) == t->id;
    int64_t base = first || flags & 0x20000 ? start : behind;
    size_t p = 8;
    first = 0;
    if (flags & 1) {
      if (b.n < 16) continue;
      base = (int64_t)(be64(b.p + 8) & INT64_MAX);
      p += 8;
    }
    if (flags & 2) p += 4;
    if (flags & 8) length = at32(b, p), p += 4;
    if (flags & 16) bytes = at32(b, p), p += 4;
    if (flags & 32) how = at32(b, p);
    Bytes when = find(traf, 'tfdt');
    if (ours && when.n >= 8) *ticks = when.p[0] == 1 && when.n >= 12 ? (int64_t)(be64(when.p + 4) & INT64_MAX) : be32(when.p + 4);
    if (base > size) continue;
    int64_t at = base;
    while (next(&left, &kind, &x)) {
      if (kind != 'trun' || x.n < 8) continue;
      uint32_t f = be32(x.p) & 0xffffff, n = be32(x.p + 4), firstHow = how;
      size_t from = 8, one = (f & 0x100 ? 4 : 0) + (f & 0x200 ? 4 : 0) + (f & 0x400 ? 4 : 0) + (f & 0x800 ? 4 : 0);
      if (f & 1) at = base + (int32_t)at32(x, from), from += 4;
      if (f & 4) firstHow = at32(x, from), from += 4;
      if (from > x.n) continue;
      *listed |= ours && n;
      if (one && n > (x.n - from) / one) n = (uint32_t)((x.n - from) / one);
      if (!one && !bytes) continue;
      if (!ours && !(f & 0x200)) {  // all of one size: not one by one, as there may be billions in a few bytes
        if (!fits(at, (uint64_t)n * bytes, size)) return 0;
        at += (int64_t)n * bytes;
        continue;
      }
      for (uint32_t i = 0; i < n; i++) {
        const uint8_t *e = x.p + from + i * one;
        ApxSample v = {.ticks = *ticks, .length = length, .size = bytes, .count = 1};
        uint32_t its = i || !(f & 4) ? how : firstHow;
        if (f & 0x100) v.length = be32(e), e += 4;
        if (f & 0x200) v.size = be32(e), e += 4;
        if (f & 0x400) its = be32(e), e += 4;
        if (f & 0x800) v.shift = (int32_t)be32(e);
        v.key = !(its & 0x10000);
        v.at = at;
        if (!fits(at, v.size, size) || v.size > MOST_ONE) return 0;
        at += v.size;
        if (!ours) continue;
        ApxSample *to = *ticks >= 0 && *ticks <= MOST_TICKS ? more(s, room) : NULL;
        if (!to) return 0;
        *to = v;
        s->count++;
        *ticks += v.length;
      }
    }
    behind = at;
  }
  return 1;
}
static int fragments(ApxSamples *s, ApxMediaRead read, void *context, int64_t size, const ApxMediaTrack *t, int *listed) {
  int64_t at = 0, ticks = 0;
  uint32_t room = s->count;
  if (s->count) ticks = s->sample[s->count - 1].ticks + s->sample[s->count - 1].length;
  for (int i = 0; i < MOST_BOXES && size - at >= 8; i++) {
    uint8_t h[16];
    int64_t got = read(context, at, h, size - at < 16 ? 8 : 16);
    if (got < 8) return got < 0 ? ApxMediaUnread : ApxMediaFine;
    uint64_t n = be32(h), start = 8, left = (uint64_t)(size - at);
    if (n == 1 && got == 16) n = be64(h + 8), start = 16;
    if (n < start || n > left) break;  // 0 as well: it goes to the end
    if (be32(h + 4) == 'moof' && n - start <= MOST_FRAGMENT) {
      size_t length = (size_t)(n - start);
      uint8_t *p = malloc(length + 1);
      if (!p) return ApxMediaNoMemory;
      got = read(context, at + (int64_t)start, p, length);
      int go = got == (int64_t)length && fragment(s, &room, listed, t, (Bytes){p, length}, at, size, &ticks);
      free(p);
      if (got < 0) return ApxMediaUnread;
      if (!go) break;
    }
    at += (int64_t)n;
  }
  return ApxMediaFine;
}

typedef struct { int64_t shown; uint32_t number; } Place;
static int earlier(const void *a, const void *b) {
  const Place *x = a, *y = b;
  if (x->shown != y->shown) return x->shown < y->shown ? -1 : 1;
  return x->number < y->number ? -1 : x->number > y->number;
}
static int order(ApxSamples *s) {  // fills `shown`
  Place *places = malloc(s->count * sizeof *places);
  s->shown = malloc(s->count * sizeof *s->shown);
  if (!places || !s->shown) {
    free(places);
    return 0;
  }
  int sorted = 1;
  for (uint32_t i = 0; i < s->count; i++) {
    places[i] = (Place){ApxSampleShown(s->sample + i), i};
    if (i && places[i].shown < places[i - 1].shown) sorted = 0;
  }
  if (!sorted) qsort(places, s->count, sizeof *places, earlier);
  for (uint32_t i = 0; i < s->count; i++) s->shown[i] = places[i].number;
  free(places);
  return 1;
}

// ---- Edit lists ----
static uint32_t before(const ApxSamples *s, int64_t ticks) {  // how many are shown before that
  uint32_t low = 0, high = s->count;
  while (low < high) {
    uint32_t middle = low + (high - low) / 2;
    if (ApxSampleShown(s->sample + s->shown[middle]) < ticks) low = middle + 1;
    else high = middle;
  }
  return low;
}
static int64_t scaled(uint64_t length, uint32_t to, uint32_t from) {
  __extension__ typedef unsigned __int128 Wide;
  Wide x = ((Wide)length * to + from / 2) / from;
  return x > (Wide)MOST_TICKS ? MOST_TICKS : (int64_t)x;
}
// The samples of the parts, one part after the other. Sounds are cut between two packets, PCM exactly. UNDOCUMENTED: a packet belongs to the part
// that its middle is in; in a gap between two parts the last picture stays.
static int edited(ApxSamples **all, const ApxMediaTrack *t, uint32_t scale) {
  const ApxSamples *s = *all;
  int wide = t->edits[0] == 1;
  size_t one = wide ? 20 : 12, n = be32(t->edits + 4);
  if (n > (t->editsSize - 8) / one) n = (t->editsSize - 8) / one;
  ApxSamples *out = calloc(1, sizeof *out);
  if (!out) return ApxMediaNoMemory;
  out->whole = s->whole;
  out->reorder = s->reorder;
  out->edited = 1;
  uint32_t room = 0;
  uint64_t film = 0;  // where the part begins, in the film's timescale
  int64_t begin = 0;
  int started = 0, full = 0;
  uint64_t looked = 0;  // at samples: of overlapping ones a part may leave out all, and be there again and again
  for (size_t i = 0; i < n && !full; i++) {
    const uint8_t *e = t->edits + 8 + i * one;
    uint64_t length = wide ? be64(e) : be32(e), from = wide ? be64(e + 8) : be32(e + 4);
    if (length > (uint64_t)MOST_TICKS) length = 0;
    int64_t place = scaled(film, t->timescale, scale), ticks = length ? scaled(film + length, t->timescale, scale) - place : MOST_TICKS;
    film += length;
    if (film > (uint64_t)MOST_TICKS) break;
    if (from == (wide ? UINT64_MAX : UINT32_MAX) || from >= (uint64_t)MOST_TICKS || ticks <= 0) continue;
    if (!started++) begin = place;
    int64_t start = (int64_t)from, end = start + ticks, move = t->from + place - begin - start;  // from a sample's own time to the one it gets
    uint32_t low = before(s, start + 1), high = before(s, end);
    if (low) low--;  // the one that is still to be seen when the part begins
    int stands = !be32(e + (wide ? 16 : 8));
    if (stands) high = low + 1;
    if (high <= low) continue;
    if ((looked += high - low) > 2 * MOST_KEPT) {
      out->whole = 0;
      break;
    }
    if (t->kind == 'soun') {
      for (uint32_t r = low; r < high; r++) {
        ApxSample x = s->sample[s->shown[r]];
        int64_t its = ApxSampleShown(&x), frame = x.count > 1 ? x.length / x.count : 0;
        if (frame > 0) {
          int64_t skip = its < start ? (start - its + frame / 2) / frame : 0, stop = its + (int64_t)x.length > end ? (end - its + frame / 2) / frame : x.count;
          if (stop <= skip) continue;
          uint32_t bytes = x.size / x.count;
          x.at += skip * bytes, x.ticks += skip * frame, x.count = (uint32_t)(stop - skip), x.size = x.count * bytes, x.length = (uint32_t)(x.count * frame);
        } else if (its + x.length / 2 < start || its + x.length / 2 >= end) {
          continue;
        }
        ApxSample *to = more(out, &room);
        if (!to) { full = 1; break; }
        *to = x;
        to->ticks += move;
        out->count++;
      }
      continue;
    }
    uint32_t first = s->shown[low], last = first;
    for (uint32_t r = low; r < high; r++) {
      if (s->shown[r] < first) first = s->shown[r];
      if (s->shown[r] > last) last = s->shown[r];
    }
    int64_t earliest = ApxSampleShown(s->sample + s->shown[low]), latest = ApxSampleShown(s->sample + s->shown[high - 1]);
    while (first && !s->sample[first].key) first--;
    if (first && earliest < ApxSampleShown(s->sample + first))  // shown before the key picture that it comes behind
      for (first--; first && !s->sample[first].key;) first--;
    for (uint32_t k = first; k <= last; k++) {
      ApxSample x = s->sample[k];
      int64_t its = ApxSampleShown(&x), shows = its < start ? start : its, stops = stands || its + (int64_t)x.length > end ? end : its + (int64_t)x.length;
      if (its < earliest || its > latest) {
        x.ticks = t->from - 1 - (its < start ? start - its : 0), x.shift = 0;
      } else {
        int64_t shift = x.shift + (shows - its);
        x.ticks += move, x.shift = (int32_t)shift;
        if (shift != x.shift) x.ticks += shift, x.shift = 0;
        x.length = stops - shows > (int64_t)UINT32_MAX ? UINT32_MAX : stops > shows ? (uint32_t)(stops - shows) : 0;
      }
      ApxSample *to = more(out, &room);
      if (!to) { full = 1; break; }
      *to = x;
      out->count++;
    }
  }
  int result = !out->count ? ApxMediaEmpty : order(out) ? ApxMediaFine : ApxMediaNoMemory;
  if (result == ApxMediaEmpty) {  // the parts are of nothing: as if there were no list
    ApxMediaSamplesClose(out);
    return ApxMediaFine;
  }
  ApxMediaSamplesClose(*all);
  *all = out;
  return result;
}

int ApxMediaSamples(ApxMediaRead read, void *context, int64_t size, const ApxMedia *m, int track, ApxSamples **out) {
  *out = NULL;
  if (track < 0 || track >= m->count || !m->tracks[track].timescale) return ApxMediaDamaged;
  const ApxMediaTrack *t = m->tracks + track;
  ApxSamples *s = calloc(1, sizeof *s);
  if (!s) return ApxMediaNoMemory;
  s->whole = 1;
  Bytes sizes = t->table ? find((Bytes){t->table, t->tableSize}, 'stsz') : (Bytes){NULL, 0};
  int listed = sizes.p && (sizes.n < 12 || be32(sizes.p + 8));  // whether the file claims to have some
  if (t->table) tables(s, t, size);
  int result = ApxMediaFine;
  if (m->fragmented) {
    ApxSample *exact = s->count ? realloc(s->sample, s->count * sizeof *exact) : NULL;  // `room` begins at the count
    if (exact) s->sample = exact;
    result = fragments(s, read, context, size, t, &listed);
  }
  if (!result && !s->count) result = listed ? ApxMediaDamaged : ApxMediaEmpty;
  if (result) {
    ApxMediaSamplesClose(s);
    return result;
  }
  uint32_t most = 0;
  if (!order(s)) result = ApxMediaNoMemory;
  for (uint32_t i = 0; !result && i < s->count; i++) if (s->shown[i] > i && s->shown[i] - i > most) most = s->shown[i] - i;
  s->reorder = most > 16 ? 16 : (int)most;
  if (!result && t->parts > 1 && !m->fragmented) result = edited(&s, t, m->timescale);
  if (result) {
    ApxMediaSamplesClose(s);
    return result;
  }
  *out = s;
  return ApxMediaFine;
}
void ApxMediaSamplesClose(ApxSamples *s) {
  if (!s) return;
  free(s->sample);
  free(s->shown);
  free(s);
}
