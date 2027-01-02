// Part of libloaderfixture.so: what a thread leaves behind as it ends, and its number for another one. NativeLoaderTest runs
// it. pthread_gettid_np is Android's, and so is what pthread_cleanup_push compiles to: a call.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <threads.h>
#include <unistd.h>

static char order[40];
static pthread_key_t key;
static void note(void *what) { strcat(order, what); }

__attribute__((noinline)) static void leave(void) {
  pthread_cleanup_push(note, "b");
  pthread_exit((void *)7);
  pthread_cleanup_pop(0);
}
static void *leaves(void *arg) {
  pthread_setspecific(key, "k");
  pthread_cleanup_push(note, "a");
  pthread_cleanup_push(note, "never");
  pthread_cleanup_pop(0);
  pthread_cleanup_push(note, "popped ");
  pthread_cleanup_pop(1);
  leave();
  pthread_cleanup_pop(0);
  return arg;
}
static int leaves_c11(void *arg) {
  pthread_cleanup_push(note, " c11");
  ((void (*)(int))dlsym(RTLD_DEFAULT, "thrd_exit"))(5);
  pthread_cleanup_pop(0);
  return arg != NULL;
}
static void *returns(void *arg) {
  pthread_exit(arg);
}

const char *check_thread_end(void) {
  static char err[100];
  pthread_t t;
  void *left = NULL, *plain = NULL;
  order[0] = 0;
  pthread_key_create(&key, note);
  pthread_create(&t, NULL, leaves, NULL);
  pthread_join(t, &left);
  pthread_create(&t, NULL, returns, &t);
  pthread_join(t, &plain);
  pthread_key_delete(key);
  int (*create)(thrd_t *, thrd_start_t, void *) = dlsym(RTLD_DEFAULT, "thrd_create");  // Android 11's; the Mac has none
  int (*join)(thrd_t, int *) = dlsym(RTLD_DEFAULT, "thrd_join"), c11 = create ? -1 : 5;
  if (create && join && (create(&t, leaves_c11, NULL) || join(t, &c11))) return "thrd_create";
  if (!strcmp(order, create ? "popped bak c11" : "popped bak") && left == (void *)7 && plain == &t && c11 == 5) return "ok";
  snprintf(err, sizeof err, "%s, left with %p, %d", order, left, c11);
  return err;
}

static atomic_int number, go_on;
static void *tells(void *arg) {
  atomic_store(&number, gettid());
  while (!atomic_load(&go_on)) usleep(1000);
  return arg;
}
const char *check_thread_number(void) {
  static char err[100];
  pthread_t t;
  number = 0, go_on = 0;
  pthread_create(&t, NULL, tells, NULL);
  while (!atomic_load(&number)) usleep(1000);
  int asked = pthread_gettid_np(t), own = pthread_gettid_np(pthread_self());
  atomic_store(&go_on, 1);
  pthread_join(t, NULL);
  if (asked == number && own == gettid()) return "ok";
  snprintf(err, sizeof err, "%d for %d, own %d for %d", asked, number, own, gettid());
  return err;
}
