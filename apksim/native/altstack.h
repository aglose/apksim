// The alternate signal stack of a thread that runs ELF code: part of jnibridge.c and artbridge.c.
#pragma once
#include <pthread.h>
#include <signal.h>
#include <sys/mman.h>

// ---------------------------------------------------------------- stack overflows in ELF code (issue 876)
// ELF code called from Java runs on the calling thread's own stack: HotSpot's Java thread stack (2 MB, the launcher's
// -Xss2m, unless the app's Thread asked for another size), whose lowest pages HotSpot keeps unreadable as its
// guard zones. Native code that runs past them faults with its stack pointer inside the guard, and the kernel then has
// nowhere to put the signal frame for HotSpot's handler: it ends the process with SIGILL (132), no crash report and no
// "[apksim] exit" line. A thread that runs ELF code gets an alternate signal stack, and HotSpot's SIGSEGV and SIGBUS
// handlers run on it (SA_ONSTACK; a thread without one still takes them on its own stack). HotSpot then does what
// it does for a JNI library on a device's JVM: the yellow zone lets native code go on, the red zone is a fatal
// error with a report, which the launcher's --crash-summary words as "native crash: stack overflow".
// Set lazily on a thread's first call into ELF code (jt_common below) and at the start of threads ELF code creates
// (bionic.c), so threads that never run ELF code take no extra memory.
#define ALT_GUARD 16384
#define ALT_SIZE (256 * 1024)  // HotSpot writes the crash report on it: symbol lookups and printing need room
__thread int jt_alt_ready;     // this thread has been through jt_alt_install
static pthread_key_t alt_key;
static pthread_once_t alt_once = PTHREAD_ONCE_INIT;
static int alt_key_ok;  // pthread_key_create succeeded: without the key a stack could not be freed with its thread

static void alt_free(void *p) {
  stack_t off = {.ss_flags = SS_DISABLE};
  sigaltstack(&off, NULL);
  munmap(p, ALT_GUARD + ALT_SIZE);
}

static void alt_init(void) {
  alt_key_ok = pthread_key_create(&alt_key, alt_free) == 0;
  if (!alt_key_ok) return;
  int sigs[] = {SIGSEGV, SIGBUS};
  for (int i = 0; i < 2; i++) {
    struct sigaction sa;
    if (sigaction(sigs[i], NULL, &sa) || !(sa.sa_flags & SA_SIGINFO) || (sa.sa_flags & SA_ONSTACK)) continue;
    sa.sa_flags |= SA_ONSTACK;
    sigaction(sigs[i], &sa, NULL);
  }
}

// Gives the calling thread an alternate signal stack (once; never replacing one it has), with an unreadable page below.
void jt_alt_install(void) {
  jt_alt_ready = 1;
  pthread_once(&alt_once, alt_init);
  if (!alt_key_ok) return;
  stack_t cur;
  if (sigaltstack(NULL, &cur) || !(cur.ss_flags & SS_DISABLE)) return;
  char *p = mmap(NULL, ALT_GUARD + ALT_SIZE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
  if (p == MAP_FAILED) return;
  mprotect(p, ALT_GUARD, PROT_NONE);
  stack_t ss = {.ss_sp = p + ALT_GUARD, .ss_size = ALT_SIZE, .ss_flags = 0};
  if (sigaltstack(&ss, NULL) || pthread_setspecific(alt_key, p)) {
    stack_t off = {.ss_flags = SS_DISABLE};
    sigaltstack(&off, NULL);
    munmap(p, ALT_GUARD + ALT_SIZE);
  }
}
