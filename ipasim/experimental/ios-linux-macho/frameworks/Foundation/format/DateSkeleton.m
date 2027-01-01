// Patterns from templates ("yMMMdjmm"), by the matching rules of UTS 35 "Matching skeletons": the closest of the
// locale's available formats, its field widths adjusted to those asked for; a date and a time half are matched apart
// when no format has both.
#import "DateSkeleton.h"

enum {
  ERA,
  YEAR,
  QUARTER,
  MONTH,
  WEEK,
  WEEK_OF_MONTH,
  WEEKDAY,
  DAY,
  DAY_OF_YEAR,
  ORDINAL,
  PERIOD,
  HOUR,
  MINUTE,
  SECOND,
  FRACTION,
  ZONE
};
#define DATE_FIELDS ((1 << PERIOD) - 1)
#define MISSING 0x1000
#define EXTRA 0x10000

static int field_of(char c) {
  switch (c) {
    case 'G': return ERA;
    case 'y': case 'Y': case 'u': case 'U': case 'r': return YEAR;
    case 'Q': case 'q': return QUARTER;
    case 'M': case 'L': return MONTH;
    case 'w': return WEEK;
    case 'W': return WEEK_OF_MONTH;
    case 'E': case 'c': case 'e': return WEEKDAY;
    case 'd': case 'g': return DAY;
    case 'D': return DAY_OF_YEAR;
    case 'F': return ORDINAL;
    case 'a': case 'b': case 'B': return PERIOD;
    case 'h': case 'H': case 'k': case 'K': return HOUR;
    case 'm': return MINUTE;
    case 's': return SECOND;
    case 'S': case 'A': return FRACTION;
    case 'z': case 'Z': case 'O': case 'v': case 'V': case 'X': case 'x': return ZONE;
    default: return -1;
  }
}

// Comparable kinds: numeric widths are 0x101, 0x102; short, long and narrow names -0x103, -0x104, -0x101.
static int kind_of(char c, int n) {
  int names = n >= 5 ? -0x101 : n == 4 ? -0x104 : -0x103;
  switch (c) {
    case 'M': case 'Q': return n <= 2 ? 0x100 + n : names;
    case 'L': case 'q': return n <= 2 ? 0x110 + n : names - 0x10;
    case 'E': return names;
    case 'c': return n <= 2 ? 0x120 + n : names - 0x20;
    case 'e': return n <= 2 ? 0x110 + n : names - 0x10;
    case 'G': case 'v': case 'z': return names;
    case 'a': return names;
    case 'b': return names - 0x10;
    case 'B': return names - 0x30;
    case 'V': return names - 0x20;
    case 'O': return names - 0x30;
    case 'Z': case 'X': case 'x': return names - 0x40;
    case 'Y': return 0x110 + n;
    case 'u': return 0x120 + n;
    case 'H': return 0x120 + n;
    case 'k': return 0x130 + n;
    case 'K': return 0x110 + n;
    default: return 0x100 + n;
  }
}

typedef struct { char c[16]; uint8_t n[16]; } Skeleton;

static int fields_in(const Skeleton *s) {
  int mask = 0;
  for (int f = 0; f < 16; f++)
    if (s->c[f]) mask |= 1 << f;
  return mask;
}
// The fields of a pattern or template, quoted text apart.
static Skeleton read_skeleton(const char *p) {
  Skeleton s = {{0}, {0}};
  BOOL quoted = NO;
  for (; *p; p++) {
    if (*p == '\'') quoted = !quoted;
    int f = quoted ? -1 : field_of(*p);
    if (f < 0) continue;
    if (s.c[f] != *p) s.c[f] = *p, s.n[f] = 0;
    s.n[f]++;
  }
  // "a" is implied by a 12-hour clock.
  if ((s.c[HOUR] == 'h' || s.c[HOUR] == 'K') && s.c[PERIOD] == 'a') s.c[PERIOD] = 0;
  if ((s.c[HOUR] == 'H' || s.c[HOUR] == 'k')) s.c[PERIOD] = 0;
  return s;
}

static int distance(const Skeleton *want, const Skeleton *have, int mask, int *missing) {
  int d = 0;
  *missing = 0;
  for (int f = 0; f < 16; f++) {
    BOOL a = want->c[f] && mask >> f & 1, b = have->c[f] != 0;
    if (!a && !b) continue;
    if (!a) d += EXTRA;
    else if (!b) d += MISSING, *missing |= 1 << f;
    else d += abs(kind_of(want->c[f], want->n[f]) - kind_of(have->c[f], have->n[f]));
  }
  return d;
}

typedef struct { const char *pattern; Skeleton skeleton; BOOL listed; } Candidate;

// The same fields, each a number in both or a name of the same width.
static BOOL same_base(const Skeleton *a, const Skeleton *b) {
  for (int f = 0; f < 16; f++) {
    int ka = a->c[f] ? kind_of(a->c[f], a->n[f]) : 0, kb = b->c[f] ? kind_of(b->c[f], b->n[f]) : 0;
    if (ka != kb && (ka <= 0 || kb <= 0)) return NO;
  }
  return YES;
}
// The locale's formats: the available ones, then the styles' own patterns where there is no other for the same fields.
static NSData *candidates(int loc) {
  static NSMutableDictionary *cache;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
  @synchronized(cache) {
    NSMutableData *d = cache[@(loc)];
    if (d) return d;
    d = [NSMutableData data];
    int lo = 0, hi = apx_loc_key_count;
    while (lo < hi) {
      int mid = (lo + hi) / 2;
      if (strcmp(apx_loc_pool + apx_loc_keys[mid], "s.") < 0) lo = mid + 1;
      else hi = mid;
    }
    for (; lo < apx_loc_key_count && !strncmp(apx_loc_pool + apx_loc_keys[lo], "s.", 2); lo++) {
      const char *key = apx_loc_pool + apx_loc_keys[lo], *p = APXLoc(loc, key);
      if (!p) continue;
      Candidate c = {p, read_skeleton(key + 2), YES};
      [d appendBytes:&c length:sizeof c];
    }
    for (const char *k = "dFdLdMdStFtLtMtS"; *k; k += 2) {
      Candidate c = {APXLocF(loc, "%c.%c", k[0], k[1]), {{0}, {0}}, NO};
      c.skeleton = read_skeleton(c.pattern);
      BOOL known = NO;
      for (NSUInteger i = 0; i < d.length / sizeof c && !known; i++)
        known = same_base(&c.skeleton, &((const Candidate *)d.bytes)[i].skeleton);
      if (!known) [d appendBytes:&c length:sizeof c];
    }
    cache[@(loc)] = d;
    return d;
  }
}

static Candidate best_match(int loc, const Skeleton *want, int mask, int *missing, int *best) {
  static const char *const single[] = {"G", "y", "Q", "M", "w", "W", "E", "d", "D", "F", "a", "H", "m", "s", "S", "v"};
  NSData *all = candidates(loc);
  const Candidate *c = all.bytes;
  Candidate found = {0};
  *best = INT_MAX;
  for (NSUInteger i = 0; i < all.length / sizeof(Candidate); i++) {
    int m, d = distance(want, &c[i].skeleton, mask, &m);
    if (d < *best) *best = d, *missing = m, found = c[i];
    if (!d) return found;
  }
  for (int f = 0; f < 16; f++) {
    if (!(mask >> f & 1) || !want->c[f]) continue;
    Candidate one = {single[f], read_skeleton(single[f]), YES};
    if (f == PERIOD) one.skeleton.c[f] = 'a', one.skeleton.n[f] = 1;
    int m, d = distance(want, &one.skeleton, mask, &m);
    if (d < *best) *best = d, *missing = m, found = one;
  }
  return found;
}

// The found pattern with the widths of the wanted skeleton; hours, minutes and seconds keep the locale's.
static NSString *adjust(int loc, const Candidate *found, const Skeleton *want, int mask, BOOL fraction,
                        BOOL twoDigits) {
  APXBuf b = {0};
  const char *p = found->pattern;
  BOOL quoted = NO;
  while (*p) {
    if (*p == '\'') quoted = !quoted;
    int f = quoted ? -1 : field_of(*p);
    if (f < 0) {
      int n = 1;
      while ((p[n] & 0xc0) == 0x80) n++;
      APXBufUTF8(&b, p, n);
      p += n;
      continue;
    }
    char c = *p;
    int n = 0;
    while (p[n] == c) n++;
    p += n;
    int width = n;
    if (want->c[f] && mask >> f & 1) {
      char asked = want->c[f];
      int size = asked == 'E' && want->n[f] < 3 ? 3 : want->n[f];
      width = size;
      if (f == MINUTE || f == SECOND || f == HOUR) {
        width = f == HOUR && twoDigits ? MAX(n, 2) : n;
      } else if (asked != 'c' && asked != 'e' && found->listed) {
        const Skeleton *s = &found->skeleton;
        BOOL names = kind_of(c, n) < 0, listedNames = s->c[f] && kind_of(s->c[f], s->n[f]) < 0;
        if (!s->c[f] || s->n[f] == size || names != listedNames) width = n;
      }
      if (f != HOUR && f != MONTH && f != WEEKDAY && (f != YEAR || asked == 'Y')) c = asked;
      if (f == HOUR && (asked == 'K' || asked == 'k')) c = asked;
    }
    for (int i = 0; i < width; i++) APXBufAscii(&b, &c, 1);
    if (f == SECOND && fraction) {
      const char *point = APXLoc(loc, "n.dec");
      APXBufUTF8(&b, point, strlen(point));
      for (int i = 0; i < want->n[FRACTION]; i++) APXBufAscii(&b, "S", 1);
    }
  }
  return APXBufString(&b);
}

static NSString *half(int loc, const Skeleton *want, int mask, BOOL twoDigits) {
  mask &= fields_in(want);
  if (!mask) return nil;
  int missing, d;
  BOOL fraction = mask >> FRACTION & 1 && mask >> SECOND & 1;
  if (fraction) mask &= ~(1 << FRACTION);
  Candidate found = best_match(loc, want, mask, &missing, &d);
  NSString *out = adjust(loc, &found, want, mask, fraction, twoDigits);
  // What the closest format lacks is appended.
  static const char *const names[] = {"Era",         "Year",   "Quarter", "Month",       "Week", "Week",
                                      "Day-Of-Week", "Day",    "Day",     "Day-Of-Week", NULL,   "Hour",
                                      "Minute",      "Second", NULL,      "Timezone"};
  static const char *const units[] = {NULL,  "year", "quarter", "month", "week",   "week",   "day", "day",
                                      "day", "day",  NULL,      "hour",  "minute", "second", NULL,  NULL};
  while (missing) {
    int now;
    Candidate more = best_match(loc, want, missing, &now, &d);
    if (now == missing) break;
    int f = __builtin_ctz(missing & ~now);
    const char *append = names[f] ? APXLocF(loc, "a.%s", names[f]) : NULL;
    if (!append) append = "{0} {1}";
    NSString *extra = adjust(loc, &more, want, missing & ~now, NO, twoDigits);
    const char *name = strstr(append, "{2}") && units[f] ? APXLocF(loc, "r.%s.l", units[f]) : NULL;
    NSString *text = [NSString stringWithUTF8String:append];
    if (name)
      text = [text stringByReplacingOccurrencesOfString:@"{2}" withString:[NSString stringWithFormat:@"'%s'", name]];
    out = APXPattern(text.UTF8String, out, extra);
    missing = now;
  }
  return out;
}

char APXPreferredHour(NSLocale *locale) {
  NSString *hours = [NSLocale componentsFromLocaleIdentifier:locale.localeIdentifier ?: @""][@"hours"];
  if (hours)
    return [hours isEqualToString:@"h12"]   ? 'h'
           : [hours isEqualToString:@"h11"] ? 'K'
           : [hours isEqualToString:@"h24"] ? 'k'
                                            : 'H';
  const char *region = APXLocaleRegion(locale);
  const char *v = APXLocF(0, "hc.%s_%s", APXLocaleLanguage(locale), region);
  if (!v) v = APXRootData("hc", region) ?: APXRootData("hc", "001");
  return v ? *v : 'H';
}

NSString *APXPatternForTemplate(NSString *template, NSLocale *locale) {
  static NSMutableDictionary *cache;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
  if (!locale) locale = NSLocale.currentLocale;
  NSString *key = [NSString stringWithFormat:@"%@|%@", locale.localeIdentifier, template];
  @synchronized(cache) {
    NSString *known = cache[key];
    if (known) return known;
  }
  // j: the region's hour, jj: in two digits; J: the same without am and pm; C: with the region's day periods.
  char text[128];
  int n = 0, loc = APXLocaleIndex(locale);
  BOOL bare = NO, twoDigits = strstr(template.UTF8String, "jj") || strstr(template.UTF8String, "JJ");
  for (const char *p = template.UTF8String; *p && n < 120; p++) {
    if (*p == 'j' || *p == 'J' || *p == 'C') {
      bare |= *p == 'J';
      text[n++] = APXPreferredHour(locale);
    } else {
      text[n++] = *p;
    }
  }
  text[n] = 0;
  Skeleton want = read_skeleton(text);
  int missing = 0, d;
  NSString *out;
  Candidate all = best_match(loc, &want, 0xffff, &missing, &d);
  if (!fields_in(&want)) {
    out = @"";
  } else if (!missing && d < MISSING) {
    out = adjust(loc, &all, &want, 0xffff, NO, twoDigits);
  } else {
    NSString *date = half(loc, &want, DATE_FIELDS, twoDigits),
             *time = half(loc, &want, 0xffff & ~DATE_FIELDS, twoDigits);
    if (date && time) {
      int month = want.c[MONTH] ? want.n[MONTH] : 0;
      const char *glue = APXLocF(loc, "g.%c", month == 4 ? (want.c[WEEKDAY] ? 'F' : 'L') : month == 3 ? 'M' : 'S');
      out = APXPattern(glue, time, date);
    } else {
      out = date ?: time;
    }
  }
  if (bare) {
    out = [out stringByReplacingOccurrencesOfString:@"a" withString:@""];
    out = [out stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  }
  @synchronized(cache) {
    cache[key] = out;
  }
  return out;
}
