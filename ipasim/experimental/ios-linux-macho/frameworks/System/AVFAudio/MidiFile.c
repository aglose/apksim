#include "MidiFile.h"
#include <stdlib.h>
#include <string.h>

static uint32_t big(const uint8_t *p, int n) {
  uint32_t v = 0;
  while (n--) v = v << 8 | *p++;
  return v;
}
typedef struct { const uint8_t *at, *end; } Bytes;
static int variable(Bytes *b, uint32_t *v) {  // seven bits a byte, four bytes at most
  *v = 0;
  for (int i = 0; i < 4; i++) {
    if (b->at >= b->end) return 0;
    uint8_t c = *b->at++;
    *v = *v << 7 | (c & 0x7f);
    if (!(c & 0x80)) return 1;
  }
  return 0;
}
static int add(ApxMidiFile *f, size_t *room, const ApxMidiEvent *e) {
  if (f->count == *room) {
    size_t more = *room ? *room * 2 : 256;
    ApxMidiEvent *all = more > SIZE_MAX / sizeof *all ? NULL : realloc(f->events, more * sizeof *all);
    if (!all) return 0;
    f->events = all;
    *room = more;
  }
  f->events[f->count++] = *e;
  return 1;
}
// Reads until the end of the track or the first thing that makes no sense: what is before it is kept, as players do.
static int track(ApxMidiFile *f, size_t *room, Bytes b, uint32_t number) {
  uint32_t tick = 0, step;
  uint8_t running = 0;
  while (b.at < b.end) {
    if (!variable(&b, &step) || step > UINT32_MAX - tick || b.at >= b.end) return 1;
    ApxMidiEvent e = {.tick = tick += step, .track = number};
    uint8_t c = *b.at;
    if (c >= 0x80) b.at++;
    if (c >= 0xf0) {
      running = 0;
      e.status = c;
      if (c == 0xff) {
        if (b.at >= b.end) return 1;
        e.a = *b.at++;
      } else if (c != 0xf0 && c != 0xf7) {
        return 1;  // the others have no place in a file
      }
      if (!variable(&b, &e.size) || e.size > (size_t)(b.end - b.at)) return 1;
      e.data = b.at;
      b.at += e.size;
      if (!add(f, room, &e)) return 0;
      if (c == 0xff && e.a == 0x2f) return 1;
      continue;
    }
    if (c >= 0x80) running = c;
    if (!running) return 1;
    e.status = running;
    int n = (running & 0xe0) == 0xc0 ? 1 : 2;
    if (b.end - b.at < n) return 1;
    e.a = b.at[0];
    if (n > 1) e.b = b.at[1];
    if ((e.a | e.b) & 0x80) return 1;
    b.at += n;
    if (!add(f, room, &e)) return 0;
  }
  return 1;
}
int ApxMidiRead(const uint8_t *p, size_t size, ApxMidiFile *f) {
  memset(f, 0, sizeof *f);
  const uint8_t *end = p + size;
  if (size >= 20 && !memcmp(p, "RIFF", 4) && !memcmp(p + 8, "RMID", 4) && !memcmp(p + 12, "data", 4)) p += 20;  // the same in a RIFF file
  if (end - p < 14 || memcmp(p, "MThd", 4)) return 1;
  uint32_t head = big(p + 4, 4);
  if (head < 6 || head > (size_t)(end - p) - 8) return 1;
  f->format = (int)big(p + 8, 2);
  uint32_t division = big(p + 12, 2);
  if (division & 0x8000) {
    int frames = 256 - (int)(division >> 8);  // 24, 25, 29 (30000/1001) or 30 a second
    f->ticks = (frames == 29 ? 30000.0 / 1001 : frames) * (division & 0xff);
  } else {
    f->division = (int)division;
  }
  if ((!f->division && !(f->ticks > 0)) || f->format > 2) return 1;
  size_t room = 0;
  for (p += 8 + head; end - p >= 8;) {
    uint32_t n = big(p + 4, 4);
    size_t there = (size_t)(end - p) - 8;
    if (n > there) n = (uint32_t)there;
    if (!memcmp(p, "MTrk", 4)) {
      if (f->tracks >= 0xffff) break;
      if (!track(f, &room, (Bytes){p + 8, p + 8 + n}, (uint32_t)f->tracks++)) {
        ApxMidiEnd(f);
        return 2;
      }
    }
    p += 8 + n;
  }
  if (f->tracks) return 0;
  ApxMidiEnd(f);
  return 1;
}
void ApxMidiEnd(ApxMidiFile *f) {
  free(f->events);
  f->events = NULL;
  f->count = 0;
}
