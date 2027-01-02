// Playlists of HTTP Live Streaming, after RFC 8216: what a player needs of them to find the segments. Tags that it does not know are left out,
// as the RFC wants it.
#include "Playlist.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

enum { MOST_LINES = 1 << 18 };  // segments, variants, maps and keys

typedef struct {
  void *p;
  int count, room;
} List;
static void *more(List *l, size_t size) {  // one more, all zero; NULL: there is no room
  if (l->count >= MOST_LINES) return NULL;
  if (l->count == l->room) {
    int room = l->room ? l->room * 2 : 16;
    void *p = realloc(l->p, (size_t)room * size);
    if (!p) return NULL;
    l->p = p;
    l->room = room;
  }
  return memset((char *)l->p + (size_t)l->count++ * size, 0, size);
}
static double number(const char *s) {  // decimal digits and a point, as the RFC has them: strtod would take more, and by the locale
  double v = 0, part = 1;
  int less = *s == '-';
  if (*s == '-' || *s == '+') s++;
  for (; *s >= '0' && *s <= '9'; s++) v = v * 10 + (*s - '0');
  if (*s == '.')
    for (s++; *s >= '0' && *s <= '9'; s++) v += (*s - '0') * (part /= 10);
  if (!(v < 1e12)) v = 1e12;
  return less ? -v : v;
}
static int64_t whole(const char *s) { return (int64_t)number(s); }

// The next attribute of a list, NAME=value or NAME="value": both end up as strings of their own in the text. 0: there is none.
static int attributeAs(char **at, char **name, char **value, int *quoted) {
  char *s = *at;
  *quoted = 0;
  while (*s == ' ' || *s == ',') s++;
  if (!*s) return 0;
  *name = s;
  while (*s && *s != '=' && *s != ',') s++;
  if (*s != '=') return 0;
  *s++ = 0;
  if (*s == '"') {
    *value = ++s;
    *quoted = 1;
    while (*s && *s != '"') s++;
    if (*s) *s++ = 0;
    while (*s && *s != ',') s++;
  } else {
    *value = s;
    while (*s && *s != ',') s++;
  }
  if (*s) *s++ = 0;
  *at = s;
  return 1;
}
static int attribute(char **at, char **name, char **value) {
  int quoted;
  return attributeAs(at, name, value, &quoted);
}
static int range(const char *s, int64_t *at, int64_t *length) {  // "n[@o]"; 1: with o
  *length = whole(s);
  if (*length < 0) *length = 0;
  const char *o = strchr(s, '@');
  if (o) *at = whole(o + 1) < 0 ? 0 : whole(o + 1);
  return o != NULL;
}
static int hex(char c) { return c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : c >= 'A' && c <= 'F' ? c - 'A' + 10 : -1; }
static void readIV(const char *s, ApxPlaylistKey *k) {
  if (s[0] != '0' || (s[1] != 'x' && s[1] != 'X')) return;
  s += 2;
  size_t n = strspn(s, "0123456789abcdefABCDEF");
  if (!n || n > 32) return;
  for (size_t i = 0; i < n; i++) k->iv[15 - i / 2] |= (uint8_t)(hex(s[n - 1 - i]) << (i % 2 * 4));
  k->hasIV = 1;
}
static char *after(char *line, const char *tag) {
  size_t n = strlen(tag);
  return strncmp(line, tag, n) ? NULL : line + n;
}

// ---- Dates: 2010-02-19T14:54:23.031+08:00 ----
static int digits(const char **s, int most) {  // -1: there are none
  int v = 0, n = 0;
  for (; n < most && **s >= '0' && **s <= '9'; n++) v = v * 10 + *(*s)++ - '0';
  return n ? v : -1;
}
static int64_t days(int y, int m, int d) {  // since 1970, in the Gregorian calendar
  y -= m <= 2;
  int64_t era = (y >= 0 ? y : y - 399) / 400;
  int of = (int)(y - era * 400), day = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
  return era * 146097 + of * 365 + of / 4 - of / 100 + day - 719468;
}
double ApxPlaylistDate(const char *s) {
  int y = digits(&s, 4), dash = *s == '-' ? s++, 1 : 0, m = digits(&s, 2), d;
  if (dash && *s++ != '-') return NAN;
  d = digits(&s, 2);
  if (y < 0 || m < 1 || m > 12 || d < 1 || d > 31 || (*s != 'T' && *s != 't' && *s != ' ')) return NAN;
  s++;
  int part[3] = {0};
  for (int i = 0; i < 3; i++) {
    if (i && *s == ':') s++;
    if ((part[i] = digits(&s, 2)) >= 0) continue;
    if (!i) return NAN;
    part[i] = 0;
    break;
  }
  if (part[0] > 24 || part[1] > 59 || part[2] > 60) return NAN;
  double v = (double)days(y, m, d) * 86400 + part[0] * 3600 + part[1] * 60 + part[2], unit = 1;
  if (*s == '.' || *s == ',') for (s++; *s >= '0' && *s <= '9'; s++) v += (*s - '0') * (unit /= 10);
  if (*s == '+' || *s == '-') {  // without a zone it is taken for UTC
    int before = *s++ == '+' ? -1 : 1, hours = digits(&s, 2);
    if (*s == ':') s++;
    int minutes = digits(&s, 2);
    v += before * ((hours > 0 ? hours : 0) * 3600 + (minutes > 0 ? minutes : 0) * 60);
  }
  return v;
}

// ---- EXT-X-DEFINE: {$name} stands for what was defined above it (RFC 8216bis, 4.3) ----
enum { MOST_NAMES = 256, MOST_NAME = 256, MOST_VALUE = 1 << 16, MOST_TEXT = 128 << 20 };
static char *copy(const char *s, size_t n) {
  char *c = malloc(n + 1);
  if (c) memcpy(c, s, n), c[n] = 0;
  return c;
}
static int define(ApxPlaylist *p, const char *name, const char *value, size_t n) {  // -1: it cannot be
  if (!name || !*name || !value || n > MOST_VALUE || p->nameCount >= MOST_NAMES) return -1;
  size_t length = strlen(name);
  if (length > MOST_NAME) return -1;
  for (int i = 0; i < p->nameCount; i++) if (!strcmp(p->names[i].name, name)) return -1;  // only once
  if (!p->names && !(p->names = calloc(MOST_NAMES, sizeof *p->names))) return -1;
  ApxPlaylistName one = {copy(name, length), copy(value, n), length};
  if (!one.name || !one.value) {
    free((void *)one.name);
    free((void *)one.value);
    return -1;
  }
  p->names[p->nameCount++] = one;
  return 0;
}
static int definition(ApxPlaylist *p, char *list, const ApxPlaylistName *given, int count, const char *query) {
  char *name, *value, *own = NULL, *says = NULL;
  while (attribute(&list, &name, &value)) {
    if (!strcmp(name, "NAME")) own = value;
    if (!strcmp(name, "VALUE")) says = value;
    if (!strcmp(name, "IMPORT")) {
      for (int i = 0; i < count; i++) if (!strcmp(given[i].name, value)) return define(p, value, given[i].value, strlen(given[i].value));
      return -1;
    }
    if (!strcmp(name, "QUERYPARAM")) {
      size_t n = strlen(value);
      for (const char *q = query; q && *q; q = strchr(q, '&') ? strchr(q, '&') + 1 : NULL)
        if (!strncmp(q, value, n) && q[n] == '=') return define(p, value, q + n + 1, strcspn(q + n + 1, "&#"));
      return -1;
    }
  }
  return define(p, own, says, says ? strlen(says) : 0);
}
// The text anew with what the names stand for. A name that is not defined makes it no playlist, as the RFC wants it.
static int substitute(ApxPlaylist *p, size_t *size, const ApxPlaylistName *given, int count, const char *query) {
  size_t room = *size + 4096, n = 0;
  char *out = malloc(room);
  if (!out) return -1;
  for (char *at = p->text, *end = at + *size; at < end;) {
    size_t line = strcspn(at, "\r\n");
    if (!strncmp(at, "#EXT-X-DEFINE:", 14)) {
      char *list = copy(at + 14, line - 14);
      int wrong = !list || definition(p, list, given, count, query);
      free(list);
      if (wrong) goto fail;
      at += line + (at + line < end);
      continue;
    }
    for (size_t i = 0, end = 0; i <= line;) {  // with the end of the line
      const char *more = at + i;
      size_t length = 1, used = 1;
      if (at[i] == '{' && at[i + 1] == '$') {
        if (end < i + 2) end = i + 2 + strcspn(at + i + 2, "}\r\n");  // looked for once, as a line may be full of beginnings
        size_t name = end - i - 2;
        if (at[i + 2 + name] == '}') {
          more = NULL;
          for (int k = 0; k < p->nameCount; k++) if (p->names[k].length == name && !memcmp(p->names[k].name, at + i + 2, name)) more = p->names[k].value;
          if (!more) goto fail;
          length = strlen(more);
          used = name + 3;
        }
      }
      if (n + length + 2 > room) {
        if (room > MOST_TEXT) goto fail;
        room = (room + length) * 2;
        char *grown = realloc(out, room);
        if (!grown) goto fail;
        out = grown;
      }
      memcpy(out + n, more, length);
      n += length;
      i += used;
    }
    at += line + 1;
  }
  out[n] = 0;
  free(p->text);
  p->text = out;
  *size = n;
  return 0;
fail:
  free(out);
  return -1;
}

void ApxPlaylistFree(ApxPlaylist *p) {
  if (!p) return;
  for (int i = 0; i < p->nameCount; i++) {
    free((void *)p->names[i].name);
    free((void *)p->names[i].value);
  }
  free(p->names);
  free(p->ranges);
  free(p->attributes);
  free(p->choices);
  free(p->variants);
  free(p->segments);
  free(p->maps);
  free(p->keys);
  free(p->text);
  free(p);
}
int ApxPlaylistRead(const char *bytes, size_t size, ApxPlaylist **out) { return ApxPlaylistReadWith(bytes, size, NULL, 0, NULL, out); }
int ApxPlaylistReadWith(const char *bytes, size_t size, const ApxPlaylistName *names, int count, const char *query, ApxPlaylist **out) {
  *out = NULL;
  if (size >= 3 && !memcmp(bytes, "\xef\xbb\xbf", 3)) bytes += 3, size -= 3;
  if (size < 7 || memcmp(bytes, "#EXTM3U", 7)) return -1;
  ApxPlaylist *p = calloc(1, sizeof *p);
  if (!p || !(p->text = malloc(size + 1))) goto fail;
  memcpy(p->text, bytes, size);
  p->text[size] = 0;
  if (strstr(p->text, "\n#EXT-X-DEFINE:") && substitute(p, &size, names, count, query)) goto fail;
  p->begin = NAN;
  List variants = {0}, segments = {0}, maps = {0}, keys = {0}, choices = {0}, ranges = {0}, attributes = {0};
  int64_t sequence = 0, turn = 0, partAt = 0, partLength = 0;
  int map = -1, key = -1, missing = 0, partSays = 0, wantsVariant = 0, inside = 0, full = 0, dated = 0;
  double seconds = 0, start = 0, date = NAN;  // date: of the next segment
  char *end = p->text + size;
  for (char *line = p->text, *next; line < end && !full; line = next) {
    size_t n = strcspn(line, "\r\n");
    next = line + n + 1;
    line[n] = 0;  // the text has one more byte
    while (n && (line[n - 1] == ' ' || line[n - 1] == '\t')) line[--n] = 0;
    char *v, *name, *value;
    if (!n) continue;
    if (line[0] != '#') {
      if (wantsVariant) {
        ((ApxVariant *)variants.p)[variants.count - 1].uri = line;
        wantsVariant = 0;
      } else if (inside) {
        ApxSegment *last = segments.count ? (ApxSegment *)segments.p + segments.count - 1 : NULL;
        // A part that does not say where it begins goes on behind the one before, of the same file.
        if (partLength && !partSays) partAt = last && last->place.length && !strcmp(last->place.uri, line) ? last->place.at + last->place.length : 0;
        int64_t before = segments.count;
        ApxSegment *s = more(&segments, sizeof *s);
        if (!s) {
          full = 1;
          break;
        }
        *s = (ApxSegment){{line, partLength ? partAt : 0, partLength}, seconds, start, sequence + before, turn, map, key, missing, date};
        start += seconds;
        date += seconds;
        inside = missing = partSays = 0;
        partLength = seconds = 0;
      }
    } else if ((v = after(line, "#EXTINF:"))) {
      seconds = fmax(0, number(v));
      if (seconds > 86400) seconds = 86400;
      inside = 1;
    } else if ((v = after(line, "#EXT-X-PROGRAM-DATE-TIME:"))) {
      double says = ApxPlaylistDate(v);
      if (!isnan(says)) date = says;
      for (int i = segments.count; !isnan(says) && !dated && i-- > 0;) {  // those before the first one that says it
        ApxSegment *s = (ApxSegment *)segments.p + i;
        s->date = says - (start - s->start);
      }
      dated |= !isnan(says);
    } else if ((v = after(line, "#EXT-X-DATERANGE:"))) {
      ApxDateRange one = {.from = NAN, .until = NAN, .planned = NAN, .first = attributes.count};
      double seconds = NAN;
      int quoted;
      while (attributeAs(&v, &name, &value, &quoted)) {
        ApxPlaylistAttribute *a = one.count < MOST_NAMES ? more(&attributes, sizeof *a) : NULL;
        if (!a) break;
        *a = (ApxPlaylistAttribute){name, value, quoted};
        one.count++;
        if (!strcmp(name, "ID")) one.id = value;
        if (!strcmp(name, "CLASS")) one.label = value;
        if (!strcmp(name, "START-DATE")) one.from = ApxPlaylistDate(value);
        if (!strcmp(name, "END-DATE")) one.until = ApxPlaylistDate(value);
        if (!strcmp(name, "DURATION")) seconds = number(value);
        if (!strcmp(name, "PLANNED-DURATION")) one.planned = number(value);
        if (!strcmp(name, "END-ON-NEXT")) one.onNext = !strcmp(value, "YES");
      }
      if (isnan(one.until) && seconds >= 0) one.until = one.from + seconds;
      ApxDateRange *r = one.id ? more(&ranges, sizeof *r) : NULL;  // without an ID it is not one
      if (r) *r = one;
    } else if ((v = after(line, "#EXT-X-BYTERANGE:"))) {
      partSays = range(v, &partAt, &partLength);
    } else if ((v = after(line, "#EXT-X-TARGETDURATION:"))) {
      p->target = fmin(86400, fmax(0, number(v)));
    } else if ((v = after(line, "#EXT-X-MEDIA-SEQUENCE:"))) {
      if (!segments.count) sequence = whole(v);
    } else if ((v = after(line, "#EXT-X-DISCONTINUITY-SEQUENCE:"))) {
      if (!segments.count) turn = whole(v);
    } else if (!strcmp(line, "#EXT-X-DISCONTINUITY")) {
      turn++;
    } else if (!strcmp(line, "#EXT-X-ENDLIST")) {
      p->ended = 1;
    } else if (!strcmp(line, "#EXT-X-GAP")) {
      missing = 1;
    } else if (!strcmp(line, "#EXT-X-INDEPENDENT-SEGMENTS")) {
      p->independent = 1;
    } else if ((v = after(line, "#EXT-X-PLAYLIST-TYPE:"))) {
      p->event = !strcmp(v, "EVENT");
    } else if ((v = after(line, "#EXT-X-START:"))) {
      while (attribute(&v, &name, &value)) if (!strcmp(name, "TIME-OFFSET")) p->begin = number(value);
    } else if ((v = after(line, "#EXT-X-MAP:"))) {
      ApxPlaylistMap *m = more(&maps, sizeof *m);
      if (!m) {
        full = 1;
        break;
      }
      while (attribute(&v, &name, &value)) {
        if (!strcmp(name, "URI")) m->place.uri = value;
        if (!strcmp(name, "BYTERANGE")) range(value, &m->place.at, &m->place.length);
      }
      m->key = key;  // 4.3.2.4: a key is for the maps behind it, too
      map = m->place.uri ? maps.count - 1 : -1;
    } else if ((v = after(line, "#EXT-X-KEY:"))) {
      ApxPlaylistKey *k = more(&keys, sizeof *k);
      if (!k) {
        full = 1;
        break;
      }
      k->method = ApxKeyOther;
      const char *format = "identity";
      while (attribute(&v, &name, &value)) {
        if (!strcmp(name, "METHOD")) k->method = !strcmp(value, "NONE") ? ApxKeyNone : !strcmp(value, "AES-128") ? ApxKeyWhole : ApxKeyOther;
        if (!strcmp(name, "URI")) k->uri = value;
        if (!strcmp(name, "IV")) readIV(value, k);
        if (!strcmp(name, "KEYFORMAT")) format = value;
      }
      if (k->method == ApxKeyWhole && (!k->uri || strcmp(format, "identity"))) k->method = ApxKeyOther;
      key = k->method == ApxKeyNone ? -1 : keys.count - 1;
    } else if ((v = after(line, "#EXT-X-STREAM-INF:"))) {
      ApxVariant *a = wantsVariant ? (ApxVariant *)variants.p + variants.count - 1 : more(&variants, sizeof *a);
      if (!a) {
        full = 1;
        break;
      }
      *a = (ApxVariant){.peak = -1, .average = -1};
      while (attribute(&v, &name, &value)) {
        if (!strcmp(name, "BANDWIDTH")) a->peak = number(value);
        if (!strcmp(name, "AVERAGE-BANDWIDTH")) a->average = number(value);
        if (!strcmp(name, "FRAME-RATE")) a->rate = fmax(0, number(value));
        if (!strcmp(name, "CODECS")) a->codecs = value;
        if (!strcmp(name, "AUDIO")) a->audio = value;
        if (!strcmp(name, "SUBTITLES")) a->subtitles = value;
        if (!strcmp(name, "CLOSED-CAPTIONS") && strcmp(value, "NONE")) a->captions = value;
        if (!strcmp(name, "RESOLUTION")) {
          const char *x = strchr(value, 'x');
          a->width = (int)fmin(65536, fmax(0, number(value)));
          a->height = x ? (int)fmin(65536, fmax(0, number(x + 1))) : 0;
        }
      }
      wantsVariant = 1;
    } else if ((v = after(line, "#EXT-X-MEDIA:"))) {
      ApxMediaChoice *c = more(&choices, sizeof *c);
      if (!c) {
        full = 1;
        break;
      }
      while (attribute(&v, &name, &value)) {
        int yes = !strcmp(value, "YES");
        if (!strcmp(name, "TYPE")) c->kind = !strcmp(value, "AUDIO") ? 'soun' : !strcmp(value, "SUBTITLES") ? 'sbtl' : !strcmp(value, "CLOSED-CAPTIONS") ? 'clcp' : 0;
        if (!strcmp(name, "URI")) c->uri = value;
        if (!strcmp(name, "GROUP-ID")) c->group = value;
        if (!strcmp(name, "NAME")) c->name = value;
        if (!strcmp(name, "LANGUAGE")) c->language = value;
        if (!strcmp(name, "CHARACTERISTICS")) c->characteristics = value;
        if (!strcmp(name, "DEFAULT")) c->preferred = yes;
        if (!strcmp(name, "AUTOSELECT")) c->automatic = yes;
        if (!strcmp(name, "FORCED")) c->forced = yes;
      }
    }
  }
  if (wantsVariant) variants.count--;  // without a place
  p->variants = variants.p, p->variantCount = variants.count;
  p->segments = segments.p, p->segmentCount = segments.count;
  p->maps = maps.p, p->mapCount = maps.count;
  p->keys = keys.p, p->keyCount = keys.count;
  p->choices = choices.p, p->choiceCount = choices.count;
  p->ranges = ranges.p, p->rangeCount = ranges.count;
  p->attributes = attributes.p, p->attributeCount = attributes.count;
  p->master = variants.count > 0;
  p->seconds = start;
  *out = p;
  return 0;
fail:
  ApxPlaylistFree(p);
  return -1;
}
