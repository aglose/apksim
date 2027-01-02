/* Runs single AArch64 instructions on an arm64 Mac's own CPU, for ArmDiffTest to compare with. Each case on stdin
 * is one instruction word and a register state. The registers after it go to stdout. Code is made here from words
 * that ArmDiffTest filters: no branches, system instructions or addresses other than the buffer. */
#include <libkern/OSCacheControl.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include <setjmp.h>

struct state {
  uint64_t x[18];   /* x16 is the base of a memory operand, relative to mem. x17 is an index */
  uint64_t nzcv;
  uint64_t pad;
  uint64_t v[64];   /* low, high */
  uint8_t mem[512];
};
struct test { uint32_t insn, memory; struct state s; };

static sigjmp_buf escape;
static void illegal(int sig) { siglongjmp(escape, sig); }

/* x0 = state, x1 = the generated instruction followed by RET. */
__attribute__((naked)) static void execute(struct state *s, void *code) {
  __asm__(
      "sub sp, sp, #176\n"
      "stp x19, x20, [sp]\n stp x21, x22, [sp, #16]\n stp x29, x30, [sp, #32]\n"
      "stp d8, d9, [sp, #48]\n stp d10, d11, [sp, #64]\n stp d12, d13, [sp, #80]\n stp d14, d15, [sp, #96]\n"
      "mov x19, x0\n mov x20, x1\n"
      "ldr x2, [x19, #144]\n msr nzcv, x2\n"
      "add x2, x19, #160\n"
      "ld1 {v0.2d-v3.2d}, [x2], #64\n ld1 {v4.2d-v7.2d}, [x2], #64\n ld1 {v8.2d-v11.2d}, [x2], #64\n"
      "ld1 {v12.2d-v15.2d}, [x2], #64\n ld1 {v16.2d-v19.2d}, [x2], #64\n ld1 {v20.2d-v23.2d}, [x2], #64\n"
      "ld1 {v24.2d-v27.2d}, [x2], #64\n ld1 {v28.2d-v31.2d}, [x2], #64\n"
      "ldp x0, x1, [x19]\n ldp x2, x3, [x19, #16]\n ldp x4, x5, [x19, #32]\n ldp x6, x7, [x19, #48]\n"
      "ldp x8, x9, [x19, #64]\n ldp x10, x11, [x19, #80]\n ldp x12, x13, [x19, #96]\n ldp x14, x15, [x19, #112]\n"
      "ldp x16, x17, [x19, #128]\n"
      "blr x20\n"
      "stp x0, x1, [x19]\n stp x2, x3, [x19, #16]\n stp x4, x5, [x19, #32]\n stp x6, x7, [x19, #48]\n"
      "stp x8, x9, [x19, #64]\n stp x10, x11, [x19, #80]\n stp x12, x13, [x19, #96]\n stp x14, x15, [x19, #112]\n"
      "stp x16, x17, [x19, #128]\n"
      "mrs x2, nzcv\n str x2, [x19, #144]\n"
      "add x2, x19, #160\n"
      "st1 {v0.2d-v3.2d}, [x2], #64\n st1 {v4.2d-v7.2d}, [x2], #64\n st1 {v8.2d-v11.2d}, [x2], #64\n"
      "st1 {v12.2d-v15.2d}, [x2], #64\n st1 {v16.2d-v19.2d}, [x2], #64\n st1 {v20.2d-v23.2d}, [x2], #64\n"
      "st1 {v24.2d-v27.2d}, [x2], #64\n st1 {v28.2d-v31.2d}, [x2], #64\n"
      "ldp x19, x20, [sp]\n ldp x21, x22, [sp, #16]\n ldp x29, x30, [sp, #32]\n"
      "ldp d8, d9, [sp, #48]\n ldp d10, d11, [sp, #64]\n ldp d12, d13, [sp, #80]\n ldp d14, d15, [sp, #96]\n"
      "add sp, sp, #176\n ret\n");
}

int main(void) {
  uint32_t *code = mmap(0, 16384, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANON | MAP_JIT, -1, 0);
  if (code == MAP_FAILED) { perror("mmap"); return 1; }
  static char stack[65536];
  stack_t alt = {.ss_sp = stack, .ss_size = sizeof stack};
  sigaltstack(&alt, 0);
  struct sigaction act = {.sa_handler = illegal, .sa_flags = SA_ONSTACK | SA_NODEFER};
  sigaction(SIGILL, &act, 0);
  sigaction(SIGSEGV, &act, 0);
  sigaction(SIGBUS, &act, 0);
  static struct test t;
  while (fread(&t, sizeof t, 1, stdin) == 1) {
    pthread_jit_write_protect_np(0);
    code[0] = t.insn;
    code[1] = 0xd65f03c0;
    pthread_jit_write_protect_np(1);
    sys_icache_invalidate(code, 8);
    uint64_t base = (uint64_t) t.s.mem;
    if (t.memory) t.s.x[16] += base;
    t.memory = 1; /* now: whether it ran */
    if (sigsetjmp(escape, 1) == 0) execute(&t.s, code);
    else t.memory = 0;
    t.s.x[16] -= t.insn >> 25 & 1 ? 0 : (t.insn >> 27 & 1) ? base : 0; /* loads and stores are op0 x1x0 */
    fwrite(&t, sizeof t, 1, stdout);
  }
  return 0;
}
