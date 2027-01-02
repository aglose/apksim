// The wall clock that the app has: the machine's, or one that a test set, froze or moved on (`--clock`, the control command `clock`).
// Whatever tells an app the date asks apx_wall_ns(). Uptime is never touched: animations, waits, timeouts and `settle` count on it.
#include "host.h"

#include <ctype.h>
#include <errno.h>
#include <limits.h>
#include <time.h>

enum { REAL, RUNS, FROZEN };
typedef struct { int kind; int64_t ns; } State;  // RUNS: what the wall clock is ahead of uptime; FROZEN: the instant
static const State real = {REAL, 0};
static _Atomic(const State *) state = &real;  // an old one stays: another thread may be reading it. 16 bytes for each command
static void (*observer)(double by);

static int64_t ns_of(clockid_t c) {
  struct timespec t;
  clock_gettime(c, &t);
  return (int64_t)t.tv_sec * 1000000000 + t.tv_nsec;
}
int64_t apx_wall_ns(void) {
  const State *s = atomic_load_explicit(&state, memory_order_acquire);
  return s->kind == REAL ? ns_of(CLOCK_REALTIME) : s->kind == RUNS ? ns_of(CLOCK_MONOTONIC) + s->ns : s->ns;
}
struct timespec apx_wall(void) {
  int64_t ns = apx_wall_ns();
  return (struct timespec){ns / 1000000000, ns % 1000000000};
}
bool apx_clock_moved(void) { return atomic_load(&state)->kind != REAL; }
int apx_clock_stands(void) { return atomic_load(&state)->kind == FROZEN; }
double apx_real_time(void) { return (double)ns_of(CLOCK_REALTIME) / 1e9; }
void apx_clock_observe(void (*fn)(double by)) { observer = fn; }

// ---- The words ----
// From the second day of 1970 to 2100: outside of it dispatch_time_t (dispatch.c) and the certificates of a phone have no dates either.
enum { FIRST = 86400 };
static const int64_t LAST = 4102444800;
static bool in_range(int64_t ns) { return ns >= FIRST * 1000000000ll && ns <= LAST * 1000000000; }  // which nanoseconds can count until 2262
static bool digits(const char **p, int n, int *out) {
  for (*out = 0; n--; (*p)++) {
    if (!isdigit((unsigned char)**p)) return false;
    *out = *out * 10 + (**p - '0');
  }
  return true;
}
// 2026-01-01T09:41[:00[.5]]Z, or +01:00 for the Z; or milliseconds since 1970.
static bool instant(const char *p, int64_t *ns) {
  size_t n = strlen(p);
  if (n && strspn(p, "0123456789") == n) {
    if (n > 15) return false;
    *ns = atoll(p) <= INT64_MAX / 1000000 ? atoll(p) * 1000000 : -1;
    return in_range(*ns);
  }
  struct tm t = {0};
  int year, month, zone_h = 0, zone_m = 0, sign = 0;
  if (!digits(&p, 4, &year) || *p++ != '-' || !digits(&p, 2, &month) || *p++ != '-' || !digits(&p, 2, &t.tm_mday) || (*p != 'T' && *p != 't')) return false;
  p++;
  if (!digits(&p, 2, &t.tm_hour) || *p++ != ':' || !digits(&p, 2, &t.tm_min)) return false;
  int64_t part = 0;
  if (*p == ':') {
    p++;
    if (!digits(&p, 2, &t.tm_sec)) return false;
    if (*p == '.') {
      int64_t unit = 100000000;
      if (!isdigit((unsigned char)*++p)) return false;
      for (; isdigit((unsigned char)*p); p++, unit /= 10) part += (*p - '0') * unit;
    }
  }
  if (*p == 'Z' || *p == 'z') p++;
  else {
    if (*p != '+' && *p != '-') return false;  // whose nine o'clock would it be?
    sign = *p++ == '+' ? 1 : -1;
    if (!digits(&p, 2, &zone_h)) return false;
    if (*p == ':') p++;
    if (!digits(&p, 2, &zone_m) || zone_h > 18 || zone_m > 59) return false;
  }
  if (*p || month < 1 || month > 12 || t.tm_mday < 1 || t.tm_mday > 31 || t.tm_hour > 23 || t.tm_min > 59 || t.tm_sec > 59) return false;
  int day = t.tm_mday;
  t.tm_year = year - 1900;
  t.tm_mon = month - 1;
  int64_t s = timegm(&t) - sign * (zone_h * 3600 + zone_m * 60);
  if (t.tm_mday != day) return false;  // the 30th of February
  if (s < FIRST || s > LAST) return false;  // before there are more nanoseconds than fit
  *ns = s * 1000000000 + part;
  return in_range(*ns);
}
// 1d, 2h30m, 90s, 500ms; without a unit it is milliseconds.
static bool duration(const char *p, int64_t *ns) {
  static const struct { const char *unit; int64_t ns; } units[] = {{"ms", 1000000}, {"d", 86400000000000}, {"h", 3600000000000}, {"m", 60000000000}, {"s", 1000000000}};
  const char *start = p;
  if (!*p) return false;
  for (*ns = 0; *p;) {
    char *end;
    size_t u = 0;
    if (!isdigit((unsigned char)*p)) return false;
    errno = 0;
    int64_t n = strtoll(p, &end, 10), each = 1000000;
    if (errno) return false;
    if (*end || p != start) {
      while (u < 5 && strncmp(end, units[u].unit, strlen(units[u].unit))) u++;
      if (u == 5) return false;
      each = units[u].ns;
      end += strlen(units[u].unit);
    }
    if (n > LAST * 1000000000 / each || (*ns += n * each) > LAST * 1000000000) return false;
    p = end;
  }
  return true;
}
static char *report(void) {
  const State *s = atomic_load(&state);
  int64_t ns = apx_wall_ns();
  time_t seconds = ns / 1000000000;
  struct tm t;
  char date[40], part[8] = "", *out;
  strftime(date, sizeof date, "%Y-%m-%dT%H:%M:%S", gmtime_r(&seconds, &t));
  if (ns / 1000000 % 1000) snprintf(part, sizeof part, ".%03d", (int)(ns / 1000000 % 1000));
  if (asprintf(&out, "%s%sZ (%s)", date, part, s->kind == REAL ? "real" : s->kind == RUNS ? "set" : "frozen") < 0) abort();
  return out;
}

static void become(int kind, int64_t ns) {
  State *s = malloc(sizeof *s);
  *s = (State){kind, ns};
  atomic_store_explicit(&state, s, memory_order_release);
  char text[40];
  snprintf(text, sizeof text, "%s %lld", kind == RUNS ? "runs" : "frozen", (long long)ns);
  apx_set_param("clock", kind == REAL ? NULL : text);  // `restart` hands the parameters over
}
void apx_clock_resume(void) {  // what `become` kept
  const char *kept = apx_param("clock");
  if (kept) become(*kept == 'r' ? RUNS : FROZEN, atoll(strchr(kept, ' ') + 1));
}
static const char usage[] = "error: usage: clock [INSTANT|freeze [INSTANT]|run|advance DURATION|real], INSTANT as 2026-01-01T09:41:00Z "
                            "(with Z or an offset such as +01:00) or milliseconds since 1970, from 1970-01-02 to 2100-01-01, DURATION as 90s, 1h30m or 2d";
// A malloc'd answer, which begins with "error" and nothing has changed, or says what the clock is now. On the main thread, or before there is another.
char *apx_clock_command(int argc, char **argv) {
  if (argc < 2) return report();
  const char *verb = argv[1], *what = argc > 2 ? argv[2] : NULL;
  const State *s = atomic_load(&state);
  int64_t before = apx_wall_ns(), up = ns_of(CLOCK_MONOTONIC), to = before;
  int kind = s->kind;
  if (argc > 3) return strdup(usage);
  if (!strcmp(verb, "real") && !what) kind = REAL, to = ns_of(CLOCK_REALTIME);
  else if (!strcmp(verb, "run") && !what) kind = kind == FROZEN ? RUNS : kind;
  else if (!strcmp(verb, "freeze")) {
    kind = FROZEN;
    if (what && !instant(what, &to)) return strdup(usage);
  } else if (!strcmp(verb, "advance")) {
    int64_t by;
    if (!what || !duration(what, &by) || !in_range(before + by)) return strdup(usage);
    to = before + by;
    if (kind == REAL) kind = RUNS;
  } else if (what || !instant(verb, &to)) return strdup(usage);
  else kind = RUNS;
  if (kind != s->kind || (kind != REAL && to != before)) {
    become(kind, kind == RUNS ? to - up : kind == FROZEN ? to : 0);
    double by = (double)(to - before) / 1e9;
    apx_dispatch_clock_changed();
    apx_queues_clock_changed();
    if (observer) observer(by);
  }
  return report();
}
// --clock takes the words of the command: "2026-01-01T09:41:00Z", "freeze 2026-01-01T09:41:00Z". NULL, or what is wrong with them.
char *apx_clock_option(const char *words) {
  char *copy = strdup(words), *argv[8] = {(char *)"clock"}, *rest = NULL;
  int argc = 1;
  for (char *w = strtok_r(copy, " \t", &rest); w && argc < 8; w = strtok_r(NULL, " \t", &rest)) argv[argc++] = w;
  char *said = argc > 1 ? apx_clock_command(argc, argv) : strdup(usage);
  free(copy);
  if (!strncmp(said, "error", 5)) return said;
  free(said);
  return NULL;
}
