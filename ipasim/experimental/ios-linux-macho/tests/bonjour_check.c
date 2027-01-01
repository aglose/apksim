// runtime/bonjour.c by itself, for tests/bonjour.py: one process publishes and rewrites its record without a pause while others look.
//   bonjour_check STATE READERS SECONDS
#include "../runtime/bonjour.h"
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static const char *state;
const char *apx_param(const char *name) { return strcmp(name, "stateDir") ? NULL : state; }
int apx_mkdirs(const char *path) { mkdir(path, 0700); return access(path, W_OK); }
static int lines(const char *type) {
  char *all = apx_bonjour_list(type);
  int n = 0;
  for (char *p = all; *p; p++) n += *p == '\n';
  free(all);
  return n;
}
int main(int argc, char **argv) {
  if (argc != 4) return 2;
  state = argv[1];
  int readers = atoi(argv[2]), seconds = atoi(argv[3]), failed = 0;
  char name[256], txt[64];
  int reserved = apx_bonjour_publish("Desk", "_a._tcp", 0, NULL, 0, 0, name);
  if (reserved <= 0 || lines(NULL) || apx_bonjour_publish("Desk", "_a._tcp", 80, NULL, 0, 0, name) != -1)
    return puts("placeholder did not reserve its name privately"), 1;
  apx_bonjour_unpublish(reserved);
  int handle = apx_bonjour_publish("Desk", "_a._tcp", 80, "0", 1, 0, name);
  if (handle <= 0) return puts("not published"), 1;
  pid_t all[64], owner = getpid();
  for (int i = 0; i < readers; i++) {
    if ((all[i] = fork())) continue;
    int missed = 0;
    for (long looks = 0; getppid() == owner; looks++) {
      int n = lines("_a._tcp");
      if (n != 1 && !missed++) printf("look %ld found %d services\n", looks, n), fflush(stdout);
    }
    _exit(0);
  }
  int turns = 0;
  for (time_t end = time(NULL) + seconds; time(NULL) < end; turns++) {
    int n = snprintf(txt, sizeof txt, "%d", turns);
    apx_bonjour_set_txt(handle, txt, n);
    if (turns % 16 == 0 && lines("_a._tcp") != 1) { printf("gone after %d records\n", turns); failed = 1; break; }
  }
  for (int i = 0; i < readers; i++) kill(all[i], SIGKILL), waitpid(all[i], NULL, 0);
  // Withdrawn, and one whose process ended without a word: both are gone, and the file of the latter too
  apx_bonjour_unpublish(handle);
  if (lines(NULL)) printf("still there after its withdrawal\n"), failed = 1;
  pid_t other = fork();
  if (!other) _exit(apx_bonjour_publish("Lamp", "_a._tcp", 81, NULL, 0, 0, name) <= 0);
  int status;
  waitpid(other, &status, 0);
  if (status || lines(NULL)) printf("still there after the end of its process\n"), failed = 1;
  if (!failed) printf("ok\n");
  return failed;
}
