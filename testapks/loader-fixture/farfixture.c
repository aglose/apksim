#include <asm/unistd.h>
static inline __attribute__((always_inline)) long pid(void) {
  register long nr __asm__("x8") = __NR_getpid;
  register long result __asm__("x0");
  __asm__ volatile("svc #0" : "=r"(result) : "r"(nr) : "memory", "cc");
  return result;
}
__attribute__((section(".early"))) long early(void) { return pid(); }
__attribute__((section(".late"))) long late(void) { return pid(); }

// Registration must find this module through the return address in the front thunk bank.
__attribute__((section(".early"))) long install(void *handler) {
  unsigned long action[] = {(unsigned long)handler, 0, 0, 0};
  register long nr __asm__("x8") = __NR_rt_sigaction;
  register long sig __asm__("x0") = 11;
  register void *act __asm__("x1") = action;
  register long old __asm__("x2") = 0;
  register long size __asm__("x3") = 8;
  __asm__ volatile("svc #0" : "+r"(sig) : "r"(nr), "r"(act), "r"(old), "r"(size) : "memory", "cc");
  return sig;
}
