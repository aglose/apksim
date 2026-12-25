#include <asm/unistd.h>
static inline __attribute__((always_inline)) long pid(void) {
  register long nr __asm__("x8") = __NR_getpid;
  register long result __asm__("x0");
  __asm__ volatile("svc #0" : "=r"(result) : "r"(nr) : "memory", "cc");
  return result;
}
__attribute__((section(".early"))) long early(void) { return pid(); }
__attribute__((section(".late"))) long late(void) { return pid(); }
