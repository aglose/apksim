// tests/results.py: tests that end while another thread writes the report, as --timeout does. What the report says has to be whole.
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>
#include "host.h"

// The writer asks the clock for the suite time between counting the tests and writing them.
// Deliver late issues at exactly that point, without relying on the speed of either thread.
static ApxCase *skipped, *failed, *outer, *fixture;
static int late;
double apx_now(void) {
  if (late) {
    late = 0;
    apx_report_issue(skipped, 0, "<failure/>");
    apx_report_issue(failed, 1, "<error/>");
    apx_report_issue(outer, 0, "<failure/>");
    apx_report_issue(fixture, 1, "<error/>");
  }
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}
void apx_fail(int code, const char *format, ...) { (void)format; _exit(code); }
static void interrupted(int sig) { (void)sig; _exit(!apx_report_write("before discovery")); }
static void *write_it(void *why) { apx_report_write(why); return NULL; }
static void *run_tests(void *arg) {
  (void)arg;
  ApxCase *class = apx_report_begin("Class", "class fixtures");
  apx_report_issue(class, 0, "<failure message=\"in the class\"/>");
  for (int i = 0; i < 20000; i++) {
    char name[20];
    snprintf(name, sizeof name, "%d", i);
    ApxCase *c = apx_report_begin("Class", name);
    if (i % 3 == 0) apx_report_issue(c, 0, "<failure message=\"no\"/>");
    apx_report_end(c, 0, NULL, 1);
  }
  for (;;) pause();
}
int main(int argc, char **argv) {
  if (argc != 3 || apx_report_to(argv[1], "All")) return 1;
  if (!strcmp(argv[2], "early")) {
    if (!access(argv[1], F_OK)) return 1;  // no previous report should still be visible
    signal(SIGUSR1, interrupted);
    raise(SIGUSR1);
    return 1;
  }
  if (!strcmp(argv[2], "late")) {
    outer = apx_report_begin("Suite", "outer");
    fixture = apx_report_begin("Class", "fixture");
    apx_report_issue(fixture, 0, "<failure/>");
    skipped = apx_report_begin("Class", "skip");
    apx_report_end(skipped, 0, "skip", 1);
    failed = apx_report_begin("Class", "fail");
    apx_report_issue(failed, 0, "<failure/>");
    apx_report_end(failed, 1.2345678, NULL, 1);
    ApxCase *mixed = apx_report_begin("Class", "mixed");
    apx_report_issue(mixed, 0, "<failure/>");
    apx_report_issue(mixed, 1, "<error/>");
    apx_report_end(mixed, 0, NULL, 1);
    apx_report_begin("Class", "active");
    late = 1;
    return !apx_report_write("timeout") || late;
  }
  pthread_t t, w;
  if (pthread_create(&t, NULL, run_tests, NULL) || pthread_detach(t)) return 1;
  usleep((useconds_t)atoi(argv[2]));
  if (pthread_create(&w, NULL, write_it, "first") || pthread_detach(w)) return 1;
  usleep(50);
  apx_report_write("second");  // as a second thread that crashes: the process ends as soon as this returns
  _exit(0);
}
