// Exceptions: @throw, landing pads, and the unwind tables of Mach-O images rewritten as the .eh_frame that libgcc's
// unwinder reads. It walks our own frames too: they have tables from the compiler and the .cfi lines of msgsend.S.
// Once libc++ is loaded (macho.c, only for apps that link it), an Objective-C exception is a C++ one with a type_info of
// its own kind, as on iOS: libc++abi then keeps what is caught, and @catch (...) and catch (...) see both languages.
#include "host.h"

#include <unwind.h>

extern void __register_frame(void *);
static _Unwind_Reason_Code objc_personality_v0(int, _Unwind_Action, _Unwind_Exception_Class, struct _Unwind_Exception *, struct _Unwind_Context *);

// ---- Reading: nothing in a file is trusted; `bad` is set by a read past the end ----
typedef struct { const uint8_t *p, *end; bool bad; } Reader;
static uint64_t fixed(Reader *r, size_t n) {
  uint64_t v = 0;
  if ((size_t)(r->end - r->p) < n) { r->bad = true; r->p = r->end; return 0; }
  memcpy(&v, r->p, n);
  r->p += n;
  return v;
}
static uint64_t uleb(Reader *r) {
  uint64_t v = 0, b;
  int shift = 0;
  do { b = fixed(r, 1); if (shift < 64) v |= (b & 0x7f) << shift; shift += 7; } while (b & 0x80);
  return v;
}
static int64_t sleb(Reader *r) {
  uint64_t v = 0, b;
  int shift = 0;
  do { b = fixed(r, 1); if (shift < 64) v |= (b & 0x7f) << shift; shift += 7; } while (b & 0x80);
  return (int64_t)(shift < 64 && (b & 0x40) ? v | -(1ull << shift) : v);
}
static void skip(Reader *r, uint64_t n) {
  if (n > (uint64_t)(r->end - r->p)) { r->bad = true; n = 0; }
  r->p += n;
}
enum { PE_OMIT = 0xff, PE_PCREL = 0x10, PE_INDIRECT = 0x80 };  // DW_EH_PE_*
static size_t encoded_size(uint8_t enc) { return (enc & 7) == 2 ? 2 : (enc & 7) == 3 ? 4 : 8; }
static uint64_t encoded(Reader *r, uint8_t enc) {  // an indirect value is returned as the address that holds it
  uint64_t at = (uint64_t)r->p, v;
  if (enc == PE_OMIT) return 0;
  if ((enc & 0xf) == 1) v = uleb(r);
  else if ((enc & 0xf) == 9) v = (uint64_t)sleb(r);
  else v = fixed(r, encoded_size(enc));
  if ((enc & 0xf) == 10) v = (uint64_t)(int16_t)v;
  if ((enc & 0xf) == 11) v = (uint64_t)(int32_t)v;
  if ((enc & 0x70) == PE_PCREL) return v ? v + at : 0;
  if (enc & 0x70) r->bad = true;
  return v;
}
static ApxImage *image_of(uint64_t addr) {
  for (int i = 0; i < apx_image_count; i++)
    if (addr - (uint64_t)apx_images[i]->base < apx_images[i]->vm_size) return apx_images[i];
  return NULL;
}

// ---- __TEXT,__unwind_info (<mach-o/compact_unwind_encoding.h>) to .eh_frame ----
enum { MODE = 0x0f000000, FRAMELESS = 0x02000000, IN_DWARF = 0x03000000, FRAME = 0x04000000, HAS_LSDA = 0x40000000 };
typedef struct {
  ApxImage *img;
  uint8_t *out;
  size_t n, cap;
  bool bad;
  uint64_t lsda, lsda_end;  // what is left of the index of exception tables, sorted by function
  uint32_t cies[4];         // offset + 1 in `out`, by frame and exception table
} Tables;
static uint64_t get(Tables *t, uint64_t off, size_t n) {
  ApxSect s = t->img->unwind_info;
  uint64_t v = 0;
  if (off > s.size || n > s.size - off) t->bad = true;
  else memcpy(&v, s.addr + off, n);
  return v;
}
static void put_bytes(Tables *t, const void *p, size_t n) {
  if (t->n + n > t->cap) {
    t->out = realloc(t->out, t->cap = (t->cap + n) * 2 + 1024);
    if (!t->out) apx_fail(134, "out of memory for the unwind tables of %s", t->img->name);
  }
  memcpy(t->out + t->n, p, n);
  t->n += n;
}
static void put(Tables *t, uint64_t v, size_t n) { put_bytes(t, &v, n); }
static void put_end(Tables *t, size_t entry) {
  while (t->n & 7) put(t, 0, 1);  // DW_CFA_nop
  uint32_t len = (uint32_t)(t->n - entry - 4);
  memcpy(t->out + entry, &len, 4);
}
// head: code alignment, data alignment and return address register, as a CIE holds them. Pointers are absolute.
static uint32_t put_cie(Tables *t, const uint8_t *head, size_t head_n, bool lsda, const uint8_t *ops, size_t n) {
  size_t at = t->n;
  put(t, 0, 8);
  put(t, 1, 1);
  put_bytes(t, lsda ? "zPLR" : "zR", lsda ? 5 : 3);
  put_bytes(t, head, head_n);
  put(t, lsda ? 11 : 1, 1);
  if (lsda) { put(t, 0, 1); put(t, (uint64_t)objc_personality_v0, 8); put(t, 0, 1); }
  put(t, 0, 1);
  put_bytes(t, ops, n);
  put_end(t, at);
  return (uint32_t)at;
}
static void put_fde(Tables *t, uint32_t cie, uint64_t start, uint64_t size, uint64_t lsda, const uint8_t *ops, size_t n) {
  size_t at = t->n;
  put(t, 0, 4);
  put(t, t->n - cie, 4);
  put(t, start, 8);
  put(t, size, 8);
  put(t, lsda ? 8 : 0, 1);
  if (lsda) put(t, lsda, 8);
  put_bytes(t, ops, n);
  put_end(t, at);
}

// The entry at `off` of the image's own __eh_frame: a reader of what follows its second word, which is *id.
static Reader dwarf_entry(ApxSect s, uint64_t off, uint32_t *id) {
  Reader r = {s.addr, s.addr + s.size, false};
  skip(&r, off);
  uint64_t len = fixed(&r, 4);
  if (len < 4 || len > (uint64_t)(r.end - r.p)) r.bad = true;
  else r.end = r.p + len;
  *id = (uint32_t)fixed(&r, 4);
  return r;
}
// Copies a function's DWARF with its pointers made absolute, and a CIE of its own: few functions need this mode.
static void put_dwarf(Tables *t, uint64_t off, uint64_t start, uint64_t size) {
  ApxSect s = t->img->eh_frame;
  uint32_t delta, zero;
  Reader f = dwarf_entry(s, off, &delta), a;
  if (f.bad || !delta || delta > off + 4) return;  // not an FDE: exceptions end at this function
  Reader c = dwarf_entry(s, off + 4 - delta, &zero);
  uint64_t version = fixed(&c, 1), lsda = 0;
  const char *aug = (const char *)c.p;
  bool sized = *aug == 'z';
  while (fixed(&c, 1)) {}
  uint8_t head[24], fde_enc = 0, lsda_enc = PE_OMIT;
  const uint8_t *align = c.p;
  uleb(&c);
  sleb(&c);
  size_t n = (size_t)(c.p - align);
  uint64_t ra = version == 1 ? fixed(&c, 1) : uleb(&c);
  if (c.bad || zero || (version != 1 && version != 3) || n >= sizeof head || ra > 127 || (*aug && !sized)) return;
  memcpy(head, align, n);
  head[n++] = (uint8_t)ra;
  if (sized) {
    uint64_t len = uleb(&c);
    a = c;
    skip(&c, len);
    a.end = c.p;
    while (*++aug) {
      if (*aug == 'R') fde_enc = (uint8_t)fixed(&a, 1);
      if (*aug == 'L') lsda_enc = (uint8_t)fixed(&a, 1);
      if (*aug == 'P') { uint8_t enc = (uint8_t)fixed(&a, 1); encoded(&a, enc); }
    }
    if (a.bad) return;
  }
  uint64_t begin = encoded(&f, fde_enc), len = encoded(&f, fde_enc & 0xf);
  if (sized) {
    uint64_t n = uleb(&f);
    a = f;
    skip(&f, n);
    a.end = f.p;
    lsda = encoded(&a, lsda_enc);
    if (a.bad) return;
  }
  if (c.bad || f.bad || begin < start || len > size || begin - start > size - len) return;
  put_fde(t, put_cie(t, head, n, lsda, c.p, (size_t)(c.end - c.p)), begin, len, lsda, f.p, (size_t)(f.end - f.p));
}
static void put_function(Tables *t, uint32_t enc, uint64_t from, uint64_t to) {  // offsets from __TEXT
  if (to < from || to > t->img->text_size) t->bad = true;
  if (t->bad || to == from) return;
  uint64_t start = (uint64_t)t->img->text + from, lsda = 0;
  if (enc & HAS_LSDA) {
    while (t->lsda < t->lsda_end && !t->bad && get(t, t->lsda, 4) < from) t->lsda += 8;
    if (t->lsda < t->lsda_end && get(t, t->lsda, 4) == from) lsda = (uint64_t)t->img->text + get(t, t->lsda + 4, 4);
  }
  if ((enc & MODE) == IN_DWARF) { put_dwarf(t, enc & 0xffffff, start, to - from); return; }
  bool frame = (enc & MODE) == FRAME;
  if (!frame && (enc & MODE) != FRAMELESS) return;  // no unwind information
  static const uint8_t head[] = {1, 0x78, 30};      // offsets count 8 bytes downwards; x30 holds the return address
  // def_cfa, offset. An asynchronous Swift function marks the frame that it is in with bit 60 of the saved x29, which is not
  // part of the address: x29 is what lies at CFA - 16 without it (val_expression: lit16 minus deref const8u and).
  static const uint8_t in_frame[] = {0x0c, 29, 16, 0x80 | 30, 1, 0x16, 29, 13, 0x40, 0x1c, 0x06, 0x0e, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xef, 0x1a};
  static const uint8_t no_frame[] = {0x0c, 31, 0};
  uint32_t *cie = &t->cies[frame + (lsda ? 2 : 0)];
  if (!*cie) *cie = put_cie(t, head, sizeof head, lsda, frame ? in_frame : no_frame, frame ? sizeof in_frame : sizeof no_frame) + 1;
  uint8_t ops[64];
  size_t n = 0;
  uint32_t stack = (enc >> 12 & 0xfff) * 16;
  if (!frame) { ops[n++] = 0x0e; for (; stack > 127; stack >>= 7) ops[n++] = (uint8_t)(stack | 0x80); ops[n++] = (uint8_t)stack; }  // def_cfa_offset
  uint8_t slot = frame ? 3 : 1;
  for (int bit = 0; bit < 12; bit++) {  // pairs from x19 at bits 0-4, from d8 (DWARF's 72) at bits 8-11, downwards in this order
    if (!(enc >> bit & 1) || (bit > 4 && bit < 8)) continue;
    int reg = bit < 8 ? 19 + bit * 2 : 72 + (bit - 8) * 2;
    for (int i = 0; i < 2; i++) { ops[n++] = 5; ops[n++] = (uint8_t)(reg + i); ops[n++] = slot++; }  // offset_extended
  }
  put_fde(t, *cie - 1, start, to - from, lsda, ops, n);
}
static void register_image(ApxImage *img) {
  Tables t = {.img = img};
  if (!img->unwind_info.size) return;
  if (get(&t, 0, 4) != 1) t.bad = true;
  uint64_t common = get(&t, 4, 4), ncommon = get(&t, 8, 4), index = get(&t, 20, 4), count = get(&t, 24, 4);
  if (!count) return;
  t.lsda = get(&t, index + 8, 4);
  t.lsda_end = get(&t, index + (count - 1) * 12 + 8, 4);
  // A function ends where the next one begins; the last index entry has no page, only the end of the code.
  uint64_t from = 0, start = 0;
  uint32_t enc = 0;
  for (uint64_t i = 0; i < count && !t.bad; i++) {
    uint64_t base = get(&t, index + i * 12, 4), page = get(&t, index + i * 12 + 4, 4);
    uint64_t kind = page ? get(&t, page, 4) : 0, entries = page + get(&t, page + 4, 2), n = page ? get(&t, page + 6, 2) : 1;
    uint64_t encodings = kind == 3 ? page + get(&t, page + 8, 2) : 0;
    if (page && kind != 2 && kind != 3) t.bad = true;
    for (uint64_t k = 0; k < n && !t.bad; k++, from = start) {
      uint32_t next = 0;
      if (!page) start = base;
      else if (kind == 2) { start = get(&t, entries + k * 8, 4); next = (uint32_t)get(&t, entries + k * 8 + 4, 4); }
      else {
        uint64_t e = get(&t, entries + k * 4, 4), which = e >> 24;
        start = base + (e & 0xffffff);
        next = (uint32_t)(which < ncommon ? get(&t, common + which * 4, 4) : get(&t, encodings + (which - ncommon) * 4, 4));
      }
      put_function(&t, enc, from, start);
      // The linker lists a symbol without code at the address of the function after it, before or behind that one's own entry: the entry that says something counts.
      if (start != from || next) enc = next;
    }
  }
  if (t.bad) {
    fprintf(stderr, "[apksim] %s: damaged unwind information: an exception cannot pass through its code\n", img->name);
    free(t.out);
  } else if (t.n) {
    put(&t, 0, 4);
    __register_frame(t.out);
  }
}
// At the first @throw, since most runs have none: 100,000 functions take some tens of milliseconds.
static void register_images(void) {
  static atomic_int done;
  static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
  if (atomic_load(&done) == apx_image_count) return;
  pthread_mutex_lock(&lock);
  for (int i = atomic_load(&done); i < apx_image_count; i = atomic_fetch_add(&done, 1) + 1) register_image(apx_images[i]);
  pthread_mutex_unlock(&lock);
}

// ---- Exceptions in flight and caught ----
#define OURS 0x415058004f424a43ull  // "APX\0OBJC"
typedef struct { void **vtable; const char *name; ObjcClass *cls; } EHType;  // what @catch (X *) refers to; begins as a type_info
typedef struct {
  id object;            // first: a C++ handler gets the address of this
  EHType type;          // for libc++abi
  int depth;
  void *stack[48];      // return addresses at the @throw
} Object;
typedef struct Thrown {
  struct Thrown *next;  // below it in `caught`
  int handlers;         // @catch blocks it is in; negative from a rethrow until the next one
  Object what;
  struct _Unwind_Exception unwind;
} Thrown;
static __thread Thrown *caught, *flying;
#define THROWN(ue) ((Thrown *)(void *)((char *)(ue) - offsetof(Thrown, unwind)))

// libc++abi's functions, once it is loaded.
static struct {
  _Unwind_Reason_Code (*personality)(int, _Unwind_Action, _Unwind_Exception_Class, struct _Unwind_Exception *, struct _Unwind_Context *);
  void *(*allocate)(size_t), *(*begin)(void *), *(*primary)(void);
  void (*throw_)(void *, EHType *, void (*)(void *)) __attribute__((noreturn));
  void (*end)(void);
  void (*rethrow)(void) __attribute__((noreturn)), (*terminate)(void) __attribute__((noreturn));
  const EHType *(*current)(void);
  void (*unhandled)(void);  // its own terminate handler, which logs a C++ exception
} cxx;

static uint64_t can_catch(const EHType *type, const EHType *thrown, void **object);
static uint64_t no(void) { return 0; }
// As a type_info's: offset to top, type_info, two destructors, noop1, noop2, can_catch, and the searches of a dynamic_cast.
static void *ehtype_vtable[16];
static EHType ehtype_id = {&ehtype_vtable[2], "id", NULL};
__attribute__((constructor)) static void init(void) {
  ehtype_vtable[1] = &ehtype_id;
  for (int i = 2; i < 16; i++) ehtype_vtable[i] = (void *)no;
  ehtype_vtable[6] = (void *)can_catch;
}
static bool catches(const EHType *type, id object) {
  if (!type || type == &ehtype_id) return true;               // @catch (...), @finally, @catch (id)
  if (type->vtable != &ehtype_vtable[2]) return false;        // a C++ type
  for (ObjcClass *c = object_getClass(object); c; c = class_getSuperclass(c)) if (c == type->cls) return true;
  return false;
}
static uint64_t can_catch(const EHType *type, const EHType *thrown, void **object) {
  if (thrown->vtable != &ehtype_vtable[2]) return 0;
  *object = *(void **)*object;
  return catches(type, *object);
}
void *apx_ehtype_symbol(const char *name) {
  EHType *t = malloc(sizeof *t);
  *t = (EHType){&ehtype_vtable[2], strdup(name), apx_class_symbol(name, false)};
  return t;
}

// What a function's exception table says about the call it is in. STOP: nothing may leave this function by exception.
enum { NOTHING, CLEANUP, CATCH, STOP };
static int landing_pad(struct _Unwind_Context *ctx, id object, uint64_t *pad, int64_t *selector) {
  uint64_t lsda = (uint64_t)_Unwind_GetLanguageSpecificData(ctx), func = _Unwind_GetRegionStart(ctx), base = func;
  if (!lsda) return NOTHING;
  ApxImage *img = image_of(lsda);
  if (!img) apx_fail(134, "damaged exception table at %#llx", (unsigned long long)lsda);
  int before = 0;
  uint64_t pc = _Unwind_GetIPInfo(ctx, &before) - func;
  if (!before) pc--;  // a return address may be past the last instruction of its call site
  Reader r = {(const uint8_t *)lsda, img->base + img->vm_size, false};
  uint8_t enc = (uint8_t)fixed(&r, 1);
  if (enc != PE_OMIT) base = encoded(&r, enc);
  uint8_t type_enc = (uint8_t)fixed(&r, 1);
  Reader types = r;
  if (type_enc != PE_OMIT) { uint64_t n = uleb(&r); types = r; skip(&types, n); }
  uint8_t site_enc = (uint8_t)fixed(&r, 1);
  uint64_t n = uleb(&r);
  Reader sites = r, actions = r;
  skip(&actions, n);
  uint64_t types_size = !types.bad && types.p > actions.p ? (uint64_t)(types.p - actions.p) : 0;
  sites.end = actions.p;
  while (sites.p < sites.end && !sites.bad && !actions.bad) {
    uint64_t start = encoded(&sites, site_enc), len = encoded(&sites, site_enc), to = encoded(&sites, site_enc), action = uleb(&sites);
    if (pc < start) break;
    if (pc - start >= len) continue;
    if (!to) return NOTHING;
    *pad = base + to;
    *selector = 0;
    if (!action) return CLEANUP;
    bool cleanup = false;
    skip(&actions, action - 1);
    for (int left = 65536; left && !actions.bad; left--) {
      int64_t filter = sleb(&actions);
      Reader next = actions;
      int64_t step = sleb(&next);
      if (!filter) cleanup = true;
      if (filter < 0) return STOP;  // a C++ exception specification
      if (filter > 0) {
        size_t size = encoded_size(type_enc);
        if ((uint64_t)filter > types_size / size) break;
        Reader t = {types.p - (uint64_t)filter * size, types.p, false};
        uint64_t type = encoded(&t, type_enc);
        if (type && (type_enc & PE_INDIRECT)) {
          ApxImage *in = image_of(type);
          if (!in) break;
          Reader slot = {(const uint8_t *)type, in->base + in->vm_size, false};
          type = fixed(&slot, 8);
          if (slot.bad) break;
        }
        if (catches((const EHType *)type, object)) { *selector = filter; return CATCH; }
      }
      if (!step) return cleanup ? CLEANUP : NOTHING;
      if (step < 0 ? (uint64_t)-step > (uint64_t)(actions.p - r.p) : (uint64_t)step > (uint64_t)(actions.end - actions.p)) break;
      actions.p += step;
    }
    apx_fail(134, "%s: damaged exception table", img->name);
  }
  if (sites.bad || actions.bad) apx_fail(134, "%s: damaged exception table", img->name);
  return STOP;  // no entry for the call: the compiler was told that it does not throw
}
static _Unwind_Reason_Code objc_personality_v0(int version, _Unwind_Action phase, _Unwind_Exception_Class cls,
                                               struct _Unwind_Exception *ue, struct _Unwind_Context *ctx) {
  uint64_t pad = 0;
  int64_t selector = 0;
  if (version != 1 || (phase & _UA_FORCE_UNWIND)) return _URC_CONTINUE_UNWIND;  // pthread_exit runs no landing pads on iOS
  if (cls != OURS) return cxx.personality ? cxx.personality(version, phase, cls, ue, ctx) : _URC_CONTINUE_UNWIND;
  int what = landing_pad(ctx, THROWN(ue)->what.object, &pad, &selector);
  if (what == STOP) return phase & _UA_SEARCH_PHASE ? _URC_FATAL_PHASE1_ERROR : _URC_FATAL_PHASE2_ERROR;
  if (what == NOTHING || (what == CLEANUP && (phase & _UA_SEARCH_PHASE))) return _URC_CONTINUE_UNWIND;
  if (phase & _UA_SEARCH_PHASE) return _URC_HANDLER_FOUND;
  _Unwind_SetGR(ctx, 0, (uint64_t)ue);
  _Unwind_SetGR(ctx, 1, (uint64_t)selector);
  _Unwind_SetIP(ctx, pad);
  return _URC_INSTALL_CONTEXT;
}
// Of apx_callout (msgsend.S): ends the search, so that the process ends with the thrower's stack still there.
_Unwind_Reason_Code apx_callout_personality(int version, _Unwind_Action phase, _Unwind_Exception_Class cls,
                                            struct _Unwind_Exception *ue, struct _Unwind_Context *ctx) {
  (void)version; (void)cls; (void)ue; (void)ctx;
  return phase & _UA_FORCE_UNWIND ? _URC_CONTINUE_UNWIND : phase & _UA_SEARCH_PHASE ? _URC_FATAL_PHASE1_ERROR : _URC_FATAL_PHASE2_ERROR;
}

static __attribute__((noinline)) int return_addresses(void **out, int cap) {  // by frame pointers, which every arm64 iOS function keeps
  static __thread uint64_t top;
  pthread_attr_t a;
  if (!top && !pthread_getattr_np(pthread_self(), &a)) {
    void *low;
    size_t size;
    if (!pthread_attr_getstack(&a, &low, &size)) top = (uint64_t)low + size;
    pthread_attr_destroy(&a);
  }
  int n = 0;
  for (uint64_t fp = (uint64_t)__builtin_frame_address(0), up; n < cap && !(fp & 15) && fp + 16 <= top; fp = up) {
    memcpy(&out[n++], (void *)(fp + 8), 8);
    memcpy(&up, (void *)fp, 8);
    if (up <= fp) break;
  }
  return n;
}
static const char *text_of(id object, const char *property) {
  SEL sel = sel_registerName(property), utf8 = sel_registerName("UTF8String");
  if (!class_respondsToSelector(object_getClass(object), sel)) return NULL;
  id s = ((id (*)(id, SEL))objc_msgSend)(object, sel);
  return s && class_respondsToSelector(object_getClass(s), utf8) ? ((const char *(*)(id, SEL))objc_msgSend)(s, utf8) : NULL;
}
static void (*_Atomic uncaught)(id);
static void *objc_setUncaughtExceptionHandler(void (*h)(id)) { return (void *)atomic_exchange(&uncaught, h); }
// Sees every exception as it is thrown, and says which one to throw: Foundation notes the call stack there.
static id (*_Atomic preprocessor)(id);
static void *objc_setExceptionPreprocessor(id (*h)(id)) { return (void *)atomic_exchange(&preprocessor, h); }
static _Noreturn void terminate(const Object *t) {
  static __thread int nested;  // the handler or -reason may throw as well: then that exception is reported
  id e = t->object;
  void (*handler)(id) = atomic_load(&uncaught);
  if (!nested++ && handler) handler(e);
  const char *name = nested < 3 ? text_of(e, "name") : NULL, *reason = nested < 3 ? text_of(e, "reason") : NULL;
  // Rethrown, if the frame that it was thrown from is gone: then the stack of the report below does not show where.
  void *now[256];
  int n = return_addresses(now, 256), at = 0;
  while (at < n && t->depth > 1 && now[at] != t->stack[1]) at++;
  if (at == n && n < 256) {
    fprintf(stderr, "[apksim] first throw call stack:\n");
    for (int i = 0; i < t->depth; i++) {
      char s[512];
      apx_symbolize((char *)t->stack[i] - 4, s, sizeof s);
      fprintf(stderr, "  #%d %s\n", i, s);
    }
  }
  if (name) apx_fail(134, "*** Terminating app due to uncaught exception '%s', reason: '%s'", name, reason ? reason : "(null)");
  apx_fail(134, "*** Terminating app due to uncaught exception of class '%s'", object_getClassName(e));
}
static _Noreturn void raise_thrown(Thrown *t) {
  flying = t;
  register_images();
  _Unwind_RaiseException(&t->unwind);  // comes back, with nothing unwound, when nobody catches it
  terminate(&t->what);
}
static void destroy(void *o) { objc_release(((Object *)o)->object); }
_Noreturn void objc_exception_throw(id object) {
  id (*first)(id) = atomic_load(&preprocessor);
  Thrown *t = cxx.throw_ ? NULL : calloc(1, sizeof *t);
  Object *o = t ? &t->what : cxx.throw_ ? cxx.allocate(sizeof *o) : NULL;
  if (!o) apx_fail(134, "out of memory for an exception");
  o->object = objc_retain(first ? first(object) : object);
  o->depth = return_addresses(o->stack, sizeof o->stack / sizeof *o->stack);
  o->type = (EHType){&ehtype_vtable[2], object_getClassName(o->object), object_getClass(o->object)};
  if (!t) cxx.throw_(o, &o->type, destroy);
  t->unwind.exception_class = OURS;
  raise_thrown(t);
}
static id objc_begin_catch(struct _Unwind_Exception *ue) {
  if (ue->exception_class != OURS) return cxx.begin(ue);
  Thrown *t = THROWN(ue);
  t->handlers = abs(t->handlers) + 1;
  if (t != caught) { t->next = caught; caught = t; }
  flying = NULL;
  return t->what.object;
}
static void objc_end_catch(void) {
  Thrown *t = caught;
  if (!t && cxx.end) cxx.end();
  if (!t) return;
  if (t->handlers < 0) {  // rethrown: it only leaves this @catch
    if (!++t->handlers) caught = t->next;
    return;
  }
  if (--t->handlers) return;
  caught = t->next;
  id object = t->what.object;
  free(t);
  objc_release(object);
}
_Noreturn void objc_exception_rethrow(void) {
  Thrown *t = caught;
  if (!t && cxx.current && cxx.current()) cxx.rethrow();
  if (!t) apx_fail(134, "@throw without an exception, outside @catch");
  t->handlers = -t->handlers;
  raise_thrown(t);
}
_Noreturn void objc_terminate(void) {  // an exception left code that must not throw, such as a landing pad
  if (flying || caught) terminate(flying ? &flying->what : &caught->what);
  if (cxx.terminate) cxx.terminate();
  apx_fail(134, "objc_terminate was called");
}

// std::terminate's handler, unless the app sets one.
static void unhandled(void) {
  const EHType *type = cxx.current();
  if (type && type->vtable == &ehtype_vtable[2]) terminate(cxx.primary());
  cxx.unhandled();
}
void apx_eh_use_cxx(ApxImage *lib) {
  static const struct { size_t at; const char *name; } wanted[] = {
#define F(f, name) {offsetof(__typeof__(cxx), f), name}
      F(personality, "___gxx_personality_v0"), F(allocate, "___cxa_allocate_exception"), F(begin, "___cxa_begin_catch"),
      F(primary, "___cxa_current_primary_exception"), F(end, "___cxa_end_catch"), F(rethrow, "___cxa_rethrow"),
      F(terminate, "__ZSt9terminatev"), F(current, "___cxa_current_exception_type"), F(throw_, "___cxa_throw")};
#undef F
  for (size_t i = 0; i < sizeof wanted / sizeof *wanted; i++) {
    void *f = apx_image_export(lib, wanted[i].name);
    if (!f) apx_fail(1, "%s is not the libc++ of this runner: it has no %s", lib->path, wanted[i].name + 1);
    memcpy((char *)&cxx + wanted[i].at, &f, sizeof f);
  }
  void (*(*set)(void (*)(void)))(void) = (void (*(*)(void (*)(void)))(void))apx_image_export(lib, "__ZSt13set_terminatePFvvE");
  if (!set) apx_fail(1, "%s is not the libc++ of this runner: it has no set_terminate", lib->path);
  cxx.unhandled = set(unhandled);
}

// What libc++abi and other languages' runtimes call. The tables must be registered before the walk begins.
static _Unwind_Reason_Code raise_exception(struct _Unwind_Exception *e) { register_images(); return _Unwind_RaiseException(e); }
static _Unwind_Reason_Code resume_or_rethrow(struct _Unwind_Exception *e) { register_images(); return _Unwind_Resume_or_Rethrow(e); }
static _Unwind_Reason_Code walk(_Unwind_Trace_Fn f, void *arg) { register_images(); return _Unwind_Backtrace(f, arg); }

const ApxSym apx_syms_eh[] = {
    // SYMBOLS-BEGIN
    {"___objc_personality_v0", (void *)objc_personality_v0}, {"__Unwind_Resume", (void *)_Unwind_Resume},
    {"__Unwind_RaiseException", (void *)raise_exception}, {"__Unwind_Resume_or_Rethrow", (void *)resume_or_rethrow},
    {"__Unwind_Backtrace", (void *)walk}, X(_Unwind_DeleteException) X(_Unwind_GetCFA) X(_Unwind_GetGR) X(_Unwind_GetIP)
    X(_Unwind_GetIPInfo) X(_Unwind_GetLanguageSpecificData) X(_Unwind_GetRegionStart) X(_Unwind_SetGR) X(_Unwind_SetIP)
    X(_Unwind_FindEnclosingFunction)
    X(objc_exception_throw) X(objc_exception_rethrow) X(objc_begin_catch) X(objc_end_catch) X(objc_terminate)
    X(objc_setUncaughtExceptionHandler) X(objc_setExceptionPreprocessor) {"_objc_ehtype_vtable", ehtype_vtable}, {"_OBJC_EHTYPE_id", &ehtype_id},
    // SYMBOLS-END
    {NULL, NULL}};
