// Executable stubs that carry one pointer each. A region is code pages followed by as many data pages; stub i loads slot i
// of the data, so code is never writable and executable at once.
#include "host.h"

#include <sys/mman.h>
#include <unistd.h>

enum { REGION = 65536, STUB = 32, PER_REGION = REGION / STUB };
typedef struct Region { struct Region *next; uint8_t *code; int used, kind; } Region;
enum { KIND_BLOCK, KIND_MISSING };
static Region *regions;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
extern void apx_missing_common(void);

static void write_stub(uint32_t *c, int kind) {
  uint32_t load = 0x58000000 | (REGION / 4) << 5;  // ldr xN, [pc + REGION] at the stub's first word
  if (kind == KIND_BLOCK) {
    c[0] = load | 16;       // ldr x16, block
    c[1] = 0xaa0003e1;      // mov x1, x0
    c[2] = 0xaa1003e0;      // mov x0, x16
    c[3] = 0xf9400810;      // ldr x16, [x0, #16]
    c[4] = 0xd61f0200;      // br x16
  } else {
    c[0] = load | 17;       // ldr x17, name
    c[1] = 0x58000000 | (REGION / 4 + 1) << 5 | 16;  // ldr x16, the common part
    c[2] = 0xd61f0200;      // br x16
  }
}

static void *make(int kind, void *data) {
  pthread_mutex_lock(&lock);
  Region *r = regions;
  while (r && (r->kind != kind || r->used == PER_REGION)) r = r->next;
  if (!r) {
    r = calloc(1, sizeof *r);
    r->kind = kind;
    r->code = mmap(NULL, REGION * 2, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (r->code == MAP_FAILED) apx_fail(134, "cannot map thunks");
    for (int i = 0; i < PER_REGION; i++) write_stub((uint32_t *)(r->code + i * STUB), kind);
    __builtin___clear_cache((char *)r->code, (char *)r->code + REGION);
    if (mprotect(r->code, REGION, PROT_READ | PROT_EXEC)) apx_fail(134, "cannot make thunks executable");
    r->next = regions;
    regions = r;
  }
  uint8_t *stub = r->code + r->used++ * STUB;
  void **slot = (void **)(stub + REGION);
  slot[0] = data;
  // Second literal: 4 bytes after the first load, so 4 bytes after its slot + 4 = the next word pair.
  slot[1] = (void *)apx_missing_common;
  pthread_mutex_unlock(&lock);
  return stub;
}

void *apx_thunk_block(void *block) { return make(KIND_BLOCK, block); }
void *apx_thunk_missing(const char *name) { return make(KIND_MISSING, (void *)name); }
static void *block_of(void *imp, bool take) {
  void *found = NULL;
  pthread_mutex_lock(&lock);
  for (Region *r = regions; r; r = r->next) {
    if (r->kind != KIND_BLOCK || (uint8_t *)imp < r->code || (uint8_t *)imp >= r->code + REGION) continue;
    void **slot = (void **)((uint8_t *)imp + REGION);
    found = *slot;
    if (take) *slot = NULL;
  }
  pthread_mutex_unlock(&lock);
  return found;
}
void *apx_thunk_block_get(void *imp) { return block_of(imp, false); }
void *apx_thunk_block_take(void *imp) { return block_of(imp, true); }
// Is what a function of this name returns nothing, so that the app can go on as if it had been called? Of a name such as
// "A.b(c: (D) -> E) -> ()": one arrow outside of brackets, nothing between it and the parameters, and () after it. Or a setter.
static bool returns_nothing(const char *name) {
  if (strstr(name, ".setter : ")) return true;
  const char *arrow = NULL;
  int depth = 0, arrows = 0;
  for (const char *p = name; *p; p++) {
    if (p[0] == '-' && p[1] == '>') { if (!depth) { arrow = p; arrows++; } p++; }
    else if (strchr("([<", *p)) depth++;
    else if (strchr(")]>", *p)) depth--;
  }
  return arrows == 1 && !strcmp(arrow, "-> ()") && arrow - name > 2 && arrow[-2] == ')';  // else it is async or throws
}
void apx_missing_called(const char *name) {
  char what[1200];
  if (strncmp(name, "_$s", 3) && strncmp(name, "_swift_", 7)) {
    snprintf(what, sizeof what, "function %s", name);
    apx_gap(what);
    return;
  }
  char *swift = apx_swift_name(name);
  snprintf(what, sizeof what, "function %s", swift);
  bool nothing = returns_nothing(swift);
  free(swift);
  apx_gap(what);
  if (!nothing) apx_fail(134, "the app called the %s, which the Linux runner does not have", what);
}
