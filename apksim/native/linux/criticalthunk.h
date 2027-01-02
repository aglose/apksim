// Code for a @CriticalNative method (../criticalnative.h): takes a call as HotSpot makes it, with JNIEnv* and the class
// first, and makes it as ART does, without them. The other whole-number arguments move two registers down, those
// on the stack move into the registers that leaves and close the gap; floating-point ones stay where they are.
// Included by jnibridge_linux.c, and by scripts/critical-thunk-check.c, which calls both architectures' through every shape.
#pragma once
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>

#include "../criticalnative.h"

#ifdef __x86_64__
enum { CRITICAL_REGS = 6 };
#else
enum { CRITICAL_REGS = 8 };
#endif
enum { CRITICAL_FP_REGS = 8, CRITICAL_ARGS = 255 };  // the JVM's limit on a method's arguments

typedef struct { uint8_t *at; } CriticalCode;
#ifdef __x86_64__
static void put(CriticalCode *c, const char *bytes, size_t n) { memcpy(c->at, bytes, n), c->at += n; }
static void put32(CriticalCode *c, uint32_t v) { memcpy(c->at, &v, 4), c->at += 4; }
static void put64(CriticalCode *c, uint64_t v) { memcpy(c->at, &v, 8), c->at += 8; }
#define PUT(s) put(c, s, sizeof s - 1)
#else
static void put_a64(CriticalCode *c, uint32_t v) { memcpy(c->at, &v, 4), c->at += 4; }
#endif

// The code for target, whose signature is sig, at `at`: its end, or NULL when sig is not one ART allows (an object).
static uint8_t *critical_thunk_at(uint8_t *at, const char *sig, void *target) {
  // The stack arguments of the call that comes: which of them fill the registers, which stay on the stack.
  int whole = 0, fp = 0, in = 0, stay = 0, fill[2] = {0, 0}, from[CRITICAL_ARGS];
  for (const char *p = sig + 1; *p != ')'; p++) {
    if (!*p || !strchr("ZBCSIJFD", *p) || whole + fp == CRITICAL_ARGS) return NULL;
    if (*p == 'F' || *p == 'D') {
      if (fp++ >= CRITICAL_FP_REGS) from[stay++] = in++;
    } else {
      int k = whole++;
      if (k >= CRITICAL_REGS) from[stay++] = in++;
      else if (k >= CRITICAL_REGS - 2) fill[k - (CRITICAL_REGS - 2)] = in++;
    }
  }
  int second = whole >= CRITICAL_REGS, first = whole >= CRITICAL_REGS - 1;  // whether the last two registers get one
  CriticalCode code = {at}, *c = &code;
#ifdef __x86_64__
  if (stay) {
    PUT("\x55\x48\x89\xe5\x48\x81\xec"), put32(c, ((uint32_t)stay * 8 + 15) & ~15u);  // push rbp; mov rbp, rsp; sub rsp, N
    for (int i = 0; i < stay; i++) {
      PUT("\x48\x8b\x85"), put32(c, 16 + (uint32_t)from[i] * 8);  // mov rax, [rbp + 16 + 8 * from]
      PUT("\x48\x89\x84\x24"), put32(c, (uint32_t)i * 8);         // mov [rsp + 8 * i], rax
    }
  }
  PUT("\x48\x89\xd7\x48\x89\xce\x4c\x89\xc2\x4c\x89\xc9");  // mov rdi, rdx; mov rsi, rcx; mov rdx, r8; mov rcx, r9
  if (stay) {
    if (first) PUT("\x4c\x8b\x85"), put32(c, 16 + (uint32_t)fill[0] * 8);   // mov r8, [rbp + ...]
    if (second) PUT("\x4c\x8b\x8d"), put32(c, 16 + (uint32_t)fill[1] * 8);  // mov r9, [rbp + ...]
  } else {
    if (first) PUT("\x4c\x8b\x84\x24"), put32(c, 8 + (uint32_t)fill[0] * 8);   // mov r8, [rsp + ...]
    if (second) PUT("\x4c\x8b\x8c\x24"), put32(c, 8 + (uint32_t)fill[1] * 8);  // mov r9, [rsp + ...]
  }
  PUT("\x48\xb8"), put64(c, (uint64_t)(uintptr_t)target);  // movabs rax, target
  if (stay) PUT("\xff\xd0\xc9\xc3");  // call rax; leave; ret
  else PUT("\xff\xe0");               // jmp rax
#else
  uint32_t base = stay ? 29 : 31, skip = stay ? 2 : 0;  // x29 or sp, and the slots a frame puts before the arguments
#define A64_LDR(rt, rn, slot) put_a64(c, 0xf9400000u | (uint32_t)(slot) << 10 | (uint32_t)(rn) << 5 | (uint32_t)(rt))
  if (stay) {
    put_a64(c, 0xa9bf7bfd);  // stp x29, x30, [sp, #-16]!
    put_a64(c, 0x910003fd);  // mov x29, sp
    put_a64(c, 0xd10003ff | (((uint32_t)stay * 8 + 15) & ~15u) << 10);  // sub sp, sp, #N
    for (int i = 0; i < stay; i++) {
      A64_LDR(16, base, skip + (uint32_t)from[i]);
      put_a64(c, 0xf90003f0u | (uint32_t)i << 10);  // str x16, [sp, #8 * i]
    }
  }
  for (uint32_t i = 0; i < 6; i++) put_a64(c, 0xaa0003e0u | (i + 2) << 16 | i);  // mov xI, x(I + 2)
  if (first) A64_LDR(6, base, skip + (uint32_t)fill[0]);
  if (second) A64_LDR(7, base, skip + (uint32_t)fill[1]);
#undef A64_LDR
  for (uint32_t i = 0; i < 4; i++) {
    uint32_t part = (uint32_t)((uint64_t)(uintptr_t)target >> 16 * i) & 0xffff;
    put_a64(c, (i ? 0xf2800010u : 0xd2800010u) | i << 21 | part << 5);  // movz, then movk x16, #part, lsl #(16 * i)
  }
  if (stay) {
    put_a64(c, 0xd63f0200);  // blr x16
    put_a64(c, 0x910003bf);  // mov sp, x29
    put_a64(c, 0xa8c17bfd);  // ldp x29, x30, [sp], #16
    put_a64(c, 0xd65f03c0);  // ret
  } else {
    put_a64(c, 0xd61f0200);  // br x16
  }
  __builtin___clear_cache((char *)at, (char *)c->at);
#endif
  return c->at;
}

// The same in memory of its own, which is never given back, as the method can be called for good: registered again, it
// has the thunk it had. NULL: no memory, or a signature ART would not take either.
static void *critical_thunk(const char *sig, void *target) {
  enum { CHUNK = 65536, MOST = 128 + CRITICAL_ARGS * 16, LISTS = 256 };
  typedef struct Made { struct Made *next; void *target, *code; char sig[]; } Made;
  static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
  static uint8_t *next, *end;
  static Made *made[LISTS];
  Made **list = &made[((uintptr_t)target >> 4) % LISTS], *m;
  void *code = NULL;
  pthread_mutex_lock(&lock);
  for (m = *list; m && (m->target != target || strcmp(m->sig, sig)); m = m->next) {}
  if (m) {
    code = m->code;
    goto done;
  }
  if (end - next < MOST) {
    void *p = mmap(NULL, CHUNK, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (p == MAP_FAILED) goto done;
    next = p, end = next + CHUNK;
  }
  uint8_t *after = critical_thunk_at(next, sig, target);
  if (!after || !(m = malloc(sizeof *m + strlen(sig) + 1))) goto done;
  code = next;
  next += (after - next + 15) & ~15;
  m->target = target, m->code = code, m->next = *list;
  strcpy(m->sig, sig);
  *list = m;
done:
  pthread_mutex_unlock(&lock);
  return code;
}

// RegisterNatives (HotSpot's is orig), whether ELF code (JNI_OnLoad) or nativeBind asks: a @CriticalNative method gets its
// thunk for its function. One that cannot have it is refused, and the others with it. A native "<clinit>" gets its name.
static jint critical_register(JNIEnv *env, jclass c, const JNINativeMethod *methods, jint n,
                              jint(JNICALL *orig)(JNIEnv *, jclass, const JNINativeMethod *, jint)) {
  char *critical = NULL;
  if (methods && !critical_list(env, c, methods, n, &critical)) return critical_refuse(env, NULL, "out of memory");
  jint i = 0;
  while (methods && i < n && hotspot_name(methods[i].name) == methods[i].name) i++;
  if (!critical && (!methods || i >= n)) return orig(env, c, methods, n);
  JNINativeMethod *copy = malloc(sizeof *copy * (size_t)n);
  jint r = copy ? JNI_OK : critical_refuse(env, NULL, "out of memory");
  for (i = 0; i < n && r == JNI_OK; i++) {
    copy[i] = methods[i];
    copy[i].name = hotspot_name(copy[i].name);
    if (!copy[i].fnPtr || !critical_has(critical, copy[i].name, copy[i].signature)) continue;
    copy[i].fnPtr = critical_thunk(copy[i].signature, copy[i].fnPtr);
    if (!copy[i].fnPtr) r = critical_refuse(env, &methods[i], "no memory for the code that calls it");
  }
  if (r == JNI_OK) r = orig(env, c, copy, n);
  free(copy), free(critical);
  return r;
}
