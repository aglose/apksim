// sim_install.c against a scripted simctl and a clock that only it moves: no simulator, no waiting.
#include "sim_install.h"

#include <stdio.h>
#include <string.h>

typedef struct {
  SimAnswer answer;
  int takes_ms;  // capped at the limit it was given, as a killed call is
  const char *why;
} Step;

typedef struct {
  const Step *steps;
  int count;  // the last step repeats
  int calls;
  int64_t now;
  int max_limit;
  char verb[32];
  char log[8192];
} Fake;

static int failures;

static void check(bool ok, const char *what, const Fake *f, const char *err) {
  printf("%s %s\n", ok ? "ok  " : "FAIL", what);
  if (!ok) printf("     %d calls, %.1f s, error '%s', log:\n%s", f->calls, (double)f->now / 1000.0, err, f->log);
  failures += !ok;
}

static SimAnswer fake_simctl(void *ctx, const char *const *args, int timeout_ms, char *why, size_t cap) {
  Fake *f = (Fake *)ctx;
  const Step *s = &f->steps[f->calls < f->count ? f->calls : f->count - 1];
  f->calls++;
  f->now += s->takes_ms < timeout_ms ? s->takes_ms : timeout_ms;
  if (timeout_ms > f->max_limit) f->max_limit = timeout_ms;
  snprintf(f->verb, sizeof(f->verb), "%s", args[0]);
  snprintf(why, cap, "%s", s->why);
  return s->answer;
}
static void fake_pause(void *ctx, int ms) { ((Fake *)ctx)->now += ms; }
static int64_t fake_now(void *ctx) { return ((Fake *)ctx)->now; }
static void fake_log(void *ctx, const char *line) {
  Fake *f = (Fake *)ctx;
  size_t at = strlen(f->log);
  snprintf(f->log + at, sizeof(f->log) - at, "%s\n", line);
}

static int count(const char *text, const char *what) {
  int n = 0;
  for (const char *p = text; (p = strstr(p, what)); p += strlen(what)) n++;
  return n;
}

#define HOST(f) {fake_simctl, fake_pause, fake_now, fake_log, &(f)}
#define SCRIPT(...) {.steps = (const Step[]){__VA_ARGS__}, .count = (int)(sizeof((const Step[]){__VA_ARGS__}) / sizeof(Step))}
#define SILENT {SIM_ANSWER_NONE, 1 << 30, "no answer in 120 s, and it said nothing"}

int main(void) {
  char err[512] = "";
  {
    Fake f = SCRIPT({SIM_ANSWER_OK, 3000, ""});
    SimInstallHost h = HOST(f);
    bool ok = sim_install_bundle(&h, "U", "/a.app", err, sizeof(err));
    check(ok && f.calls == 1 && !strcmp(f.verb, "install") && !f.log[0], "an install that works is one call and logs nothing", &f, err);
  }
  {
    Fake f = SCRIPT({SIM_ANSWER_REFUSED, 800, "exit status 22: Missing bundle ID."});
    SimInstallHost h = HOST(f);
    bool ok = sim_install_bundle(&h, "U", "/a.app", err, sizeof(err));
    check(!ok && f.calls == 1 && f.now == 800, "a refused bundle fails at once, without a second attempt", &f, err);
    check(!strcmp(err, "simctl install failed: exit status 22: Missing bundle ID."), "and the error is simctl's own", &f, err);
  }
  {
    Fake f = SCRIPT(SILENT, {SIM_ANSWER_OK, 5000, ""});
    SimInstallHost h = HOST(f);
    bool ok = sim_install_bundle(&h, "U", "/a.app", err, sizeof(err));
    check(ok && f.calls == 2, "an install without an answer is made again", &f, err);
    check(strstr(f.log, "attempt 1 of 3 got no verdict after 120.0 s: no answer in 120 s") && strstr(f.log, "attempt 2 of 3 worked"),
          "and the log has both attempts", &f, err);
  }
  {
    Fake f = SCRIPT(SILENT, {SIM_ANSWER_REFUSED, 100, "exit status 1: bad signature"});
    SimInstallHost h = HOST(f);
    bool ok = sim_install_bundle(&h, "U", "/a.app", err, sizeof(err));
    check(!ok && f.calls == 2 && strstr(err, "bad signature"), "a refusal ends the attempts", &f, err);
  }
  {
    Fake f = SCRIPT(SILENT);
    SimInstallHost h = HOST(f);
    bool ok = sim_install_bundle(&h, "U", "/a.app", err, sizeof(err));
    check(!ok && f.calls == SIM_INSTALL_ATTEMPTS && count(f.log, "got no verdict") == SIM_INSTALL_ATTEMPTS, "the attempts are bounded", &f, err);
    check(strstr(err, "no verdict in 3 attempts; last: no answer in 120 s, and it said nothing") != NULL,
          "and the error says how the last one ended", &f, err);
  }
  {
    Fake f = SCRIPT({SIM_ANSWER_NONE, 1 << 30, "no answer"}, {SIM_ANSWER_REFUSED, 50, "exit status 149"}, {SIM_ANSWER_OK, 400, ""});
    SimInstallHost h = HOST(f);
    bool ok = sim_install_wait_ready(&h, "U");
    check(ok && f.calls == 3 && !strcmp(f.verb, "listapps") && strstr(f.log, "asked 3 times"),
          "a booted simulator is asked until it answers", &f, err);
  }
  {
    Fake f = SCRIPT(SILENT);
    SimInstallHost h = HOST(f);
    bool ok = sim_install_wait_ready(&h, "U");
    check(!ok && f.now <= SIM_READY_LIMIT_MS + 1000 && f.max_limit == SIM_READY_CALL_MS && strstr(f.log, "warning"),
          "the wait has a limit", &f, err);
  }
  {
    Fake f = SCRIPT({SIM_ANSWER_REFUSED, 0, "exit status 1"});
    SimInstallHost h = HOST(f);
    bool ok = sim_install_wait_ready(&h, "U");
    check(!ok && f.calls <= SIM_READY_LIMIT_MS / 1000, "and refusals do not make it spin", &f, err);
  }
  printf("sim_install_test: %s\n", failures ? "FAILED" : "all passed");
  return failures != 0;
}
