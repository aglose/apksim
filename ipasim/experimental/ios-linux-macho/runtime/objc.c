// The Objective-C runtime for Apple-ABI images: classes stay where the image has them; what the runtime keeps about one
// hangs off the class's fourth word (Apple's cache mask, unused by compiled code). Messages: msgsend.S.
#include "host.h"

// ---- Image layouts (Apple's ABI) ----
typedef struct ApxCache { uint64_t mask, pad; struct { SEL sel; void *imp; } e[]; } ApxCache;
struct ObjcClass {
  ObjcClass *isa, *super;
  ApxCache *_Atomic cache;
  struct ClassRT *rt;
  uintptr_t data;  // ClassRO, low 3 bits flags
};
typedef struct {
  uint32_t flags, instance_start, instance_size, reserved;
  const void *ivar_layout;
  const char *name;
  void *methods, *protocols, *ivars;
  const void *weak_layout;
  void *properties;
} ClassRO;
enum { RO_META = 1, RO_ROOT = 2, RO_HAS_CXX = 4, RO_SWIFT_INIT = 64 /* a function that completes the class follows the fields */,
       RO_NO_ASSOC = 1024 };
typedef struct { uint32_t entsize_flags, count; } ListHeader;
typedef struct { int32_t *offset; const char *name, *type; uint32_t alignment, size; } Ivar;
typedef struct { const char *name, *attributes; } Property;
typedef struct Protocol {
  ObjcClass *isa;
  const char *name;
  struct { uint64_t count; struct Protocol *list[]; } *protocols;
  ListHeader *methods[4];  // required instance, required class, optional instance, optional class
  ListHeader *properties;
  uint32_t size, flags;
  const char **ext_types;
  const char *demangled;
  ListHeader *cproperties;
} Protocol;
typedef struct { const char *name; ObjcClass *cls; ListHeader *imethods, *cmethods; void *protocols; ListHeader *properties, *cproperties; } Category;

// ---- What the runtime keeps ----
typedef struct Method { SEL name; const char *types; void *imp; } Method;
typedef struct MethodList { struct MethodList *next; uint32_t count; Method m[]; } MethodList;
typedef struct PtrList { struct PtrList *next; void *ptr; } PtrList;
enum { RT_META = 1, RT_REALIZED = 2, RT_IMMORTAL = 4, RT_CUSTOM_RR = 8, RT_BLOCK = 16, RT_INITING = 32, RT_INITED = 64,
       RT_DYNAMIC = 128 /* being made */, RT_MISSING = 256, RT_LOADED = 512, RT_HAS_CXX = 1024,
       RT_NATIVE = 2048 /* its objects are Swift's own: they count themselves and have no Header */,
       RT_NO_ASSOC = 4096 /* an actor's class, or one below it: nothing can be associated with its objects */ };
typedef struct ClassRT {
  const char *name;        // NULL until somebody asks, for a specialized generic class of Swift: class_getName
  ClassRO *ro;
  uint32_t flags;
  uint32_t instance_size;
  ObjcClass *nonmeta, *subclasses, *next_sibling;
  MethodList *methods;     // newest (categories) first
  PtrList *categories;     // waiting for the class to be realized
  PtrList *protocols;      // Protocol lists
  PtrList *properties;     // ListHeader *
  PtrList *ivars;          // of a class made at run time: Ivar *
  const uint8_t *ivar_layout, *weak_layout;  // of a class made at run time
  void *cxx_destruct, *cxx_construct;
  int version;
  pthread_t init_thread;
  ApxImage *image;
} ClassRT;

typedef struct { _Atomic uint32_t rc; _Atomic uint32_t flags; uint64_t extra; } Header;  // 16 bytes before each object
enum { OBJ_DEALLOCATING = 1, OBJ_WEAK = 2, OBJ_ASSOC = 4, OBJ_ALIGNED = 8 /* `extra` is the distance to its memory's start */ };
#define HDR(o) ((Header *)(o) - 1)

static struct { uint64_t mask, pad; struct { SEL sel; void *imp; } e[1]; } empty_cache;  // an ApxCache with no entry
#define EMPTY_CACHE ((ApxCache *)(void *)&empty_cache)
ObjcClass _NSConcreteStackBlock, _NSConcreteGlobalBlock, _NSConcreteMallocBlock;
static ObjcClass collected_blocks[3];  // of the garbage collector, which iOS never had: names to compare with, no block is one
static ObjcClass block_metas[3];
static pthread_mutex_t rt_lock;  // recursive
static pthread_cond_t init_cond = PTHREAD_COND_INITIALIZER;
static ObjcClass *cls_NSObject, *cls_Protocol;
extern void apx_forward_imp(void), _objc_msgForward(void), method_invoke(void);  // msgsend.S

#define LOCK() pthread_mutex_lock(&rt_lock)
#define UNLOCK() pthread_mutex_unlock(&rt_lock)

// ---- String maps ----
typedef struct { const char **k; void **v; size_t cap, n; } Map;
static uint64_t str_hash(const char *s) {
  uint64_t h = 1469598103934665603ULL;
  for (; *s; s++) h = (h ^ (uint8_t)*s) * 1099511628211ULL;
  return h ^ (h >> 29);
}
static void **map_slot(Map *m, const char *key, bool add);
static void map_resize(Map *m, size_t cap) {
  Map old = *m;
  m->cap = cap;
  m->k = calloc(m->cap, sizeof *m->k);
  m->v = calloc(m->cap, sizeof *m->v);
  m->n = 0;
  for (size_t i = 0; i < old.cap; i++)
    if (old.k[i]) *map_slot(m, old.k[i], true) = old.v[i];
  free(old.k);
  free(old.v);
}
static void **map_slot(Map *m, const char *key, bool add) {
  if (add && (m->n + 1) * 4 > m->cap * 3) map_resize(m, m->cap ? m->cap * 2 : 1024);
  if (!m->cap) return NULL;
  size_t i = str_hash(key) & (m->cap - 1);
  while (m->k[i]) {
    if (!strcmp(m->k[i], key)) return &m->v[i];
    i = (i + 1) & (m->cap - 1);
  }
  if (!add) return NULL;
  m->k[i] = key;
  m->n++;
  return &m->v[i];
}
static Map selectors, classes, protocols, missing_classes;

static SEL sel_intern(const char *name, bool copy) {
  if (!name) return NULL;
  LOCK();
  void **slot = map_slot(&selectors, name, true);
  if (!*slot) *slot = (void *)(selectors.k[slot - selectors.v] = copy ? strdup(name) : name);
  SEL s = *slot;
  UNLOCK();
  return s;
}
SEL sel_registerName(const char *name) { return sel_intern(name, true); }
static const char *sel_getName(SEL s) { return s ? s : "<null selector>"; }
static int sel_isEqual(SEL a, SEL b) { return a == b; }
static int sel_isMapped(SEL s) { return s && sel_intern(s, true) == s; }
#define SELECTOR(var, name) static SEL var; if (!var) var = sel_registerName(name)

// ---- Method lists ----
static inline ListHeader *list(void *p) { return (ListHeader *)((uintptr_t)p & ~1ULL); }

static void add_methods(ObjcClass *cls, ListHeader *l) {
  if (!l || !l->count) return;
  bool relative = l->entsize_flags & 0x80000000u, direct = l->entsize_flags & 0x40000000u;
  uint32_t entsize = l->entsize_flags & 0xfffc;
  MethodList *ml = malloc(sizeof *ml + l->count * sizeof(Method));
  ml->count = l->count;
  uint8_t *p = (uint8_t *)(l + 1);
  for (uint32_t i = 0; i < l->count; i++, p += entsize) {
    if (relative) {
      int32_t *r = (int32_t *)p;
      uint8_t *name = (uint8_t *)&r[0] + r[0];
      ml->m[i] = (Method){sel_intern(direct ? (const char *)name : *(const char **)name, false),
                          (const char *)&r[1] + r[1], (uint8_t *)&r[2] + r[2]};
    } else {
      Method *m = (Method *)p;
      ml->m[i] = (Method){sel_intern(m->name, false), m->types, m->imp};
    }
  }
  ml->next = cls->rt->methods;
  cls->rt->methods = ml;
}
static Method *own_method(ObjcClass *cls, SEL sel) {
  for (MethodList *l = cls->rt->methods; l; l = l->next)
    for (uint32_t i = 0; i < l->count; i++)
      if (l->m[i].name == sel) return &l->m[i];
  return NULL;
}
static void append(PtrList **head, void *ptr) {
  while (*head) head = &(*head)->next;
  *head = malloc(sizeof **head);
  **head = (PtrList){NULL, ptr};
}
static void push(PtrList **head, void *ptr) {
  if (!ptr) return;
  PtrList *n = malloc(sizeof *n);
  *n = (PtrList){*head, ptr};
  *head = n;
}

// ---- Classes ----
static ClassRT *make_rt(ObjcClass *cls, const char *name, bool meta) {
  ClassRT *rt = calloc(1, sizeof *rt);
  rt->name = name;
  rt->flags = meta ? RT_META : 0;
  rt->nonmeta = meta ? NULL : cls;
  cls->rt = rt;
  cls->cache = EMPTY_CACHE;
  return rt;
}
static bool is_meta(ObjcClass *c) { return c->rt && (c->rt->flags & RT_META); }

static const char *const rr_names[] = {"retain", "release", "autorelease", "_tryRetain", "retainWeakReference", "allowsWeakReference"};
static const char *class_getName(ObjcClass *c);
enum { RR_NAMES = sizeof rr_names / sizeof *rr_names };
static bool is_rr(SEL sel) { for (int i = 0; i < RR_NAMES; i++) if (!strcmp(sel, rr_names[i])) return true; return false; }
static bool own_rr(ObjcClass *cls) {
  for (int i = 0; i < RR_NAMES; i++)
    if (own_method(cls, sel_registerName(rr_names[i]))) return true;
  return false;
}

enum { CLASS_PROPERTIES = 1 };  // added to a waiting category's address: its image's compiler wrote cproperties
static void add_category(ObjcClass *cls, void *tagged) {
  Category *cat = (Category *)((uintptr_t)tagged & ~7ul);
  bool meta = is_meta(cls), cprops = (uintptr_t)tagged & CLASS_PROPERTIES;
  add_methods(cls, list(meta ? cat->cmethods : cat->imethods));
  push(&cls->rt->protocols, cat->protocols);
  push(&cls->rt->properties, list(!meta ? cat->properties : cprops ? cat->cproperties : NULL));
}

static void realize(ObjcClass *cls);
// A Swift class whose layout depends on another module's types: Swift computes it, then calls _objc_realizeClassFromSwift.
// Without our lock, since Swift takes its own, under which other threads call us.
static void complete_swift_class(ObjcClass *cls) {
  static __thread struct At { struct At *up; ObjcClass *cls; } *completing;  // by this thread; others wait in Swift
  ClassRO *ro = cls->rt->ro;
  if (!ro || !(ro->flags & RO_SWIFT_INIT) || (ro->flags & RO_META) || !(cls->data & 2)) return;
  for (struct At *a = completing; a; a = a->up) if (a->cls == cls) return;
  struct At here = {completing, cls};
  completing = &here;
  ((ObjcClass *(*)(ObjcClass *, void *))*(void **)(ro + 1))(cls, NULL);
  completing = here.up;
}
// Reads the class's tables, moves its ivars past its superclass's real size, attaches waiting categories.
static void realize_now(ObjcClass *cls);
static void realize(ObjcClass *cls) {
  if (!cls || !cls->rt || (__atomic_load_n(&cls->rt->flags, __ATOMIC_ACQUIRE) & RT_REALIZED)) return;
  const char *absent = apx_missing_at(cls->super);
  if (absent) apx_fail(134, "the app used its class %s, whose superclass the Linux runner does not have (%s)", cls->rt->name, apx_swift_name(absent));
  if (cls->super) realize(cls->super);
  complete_swift_class(cls);
  realize_now(cls);
}
static void realize_now(ObjcClass *cls) {
  LOCK();
  ClassRT *rt = cls->rt;
  if (rt->flags & RT_REALIZED) { UNLOCK(); return; }
  if (cls->super) realize(cls->super);
  ClassRO *ro = rt->ro;
  bool meta = rt->flags & RT_META;
  if (ro) {
    if (ro->flags & RO_NO_ASSOC) rt->flags |= RT_NO_ASSOC;
    uint32_t size = ro->instance_size;
    ListHeader *ivars = ro->ivars;
    if (cls->super && cls->super->rt && !meta) {
      uint32_t super_size = cls->super->rt->instance_size;
      if (super_size > ro->instance_start) {
        uint32_t diff = super_size - ro->instance_start, align = 1;
        uint8_t *p = (uint8_t *)(ivars + 1);
        for (uint32_t i = 0; ivars && i < ivars->count; i++) {
          Ivar *iv = (Ivar *)(p + i * ivars->entsize_flags);
          uint32_t a = iv->alignment == ~0u ? 8 : 1u << (iv->alignment & 31);
          if (a > align) align = a;
        }
        diff = (diff + align - 1) & ~(align - 1);
        for (uint32_t i = 0; ivars && i < ivars->count; i++) {
          Ivar *iv = (Ivar *)(p + i * ivars->entsize_flags);
          if (iv->offset) *iv->offset += (int32_t)diff;
        }
        size += diff;
      }
    }
    rt->instance_size = size;
    add_methods(cls, list(ro->methods));
    push(&rt->protocols, ro->protocols);
    push(&rt->properties, list(ro->properties));
  }
  if (rt->flags & RT_MISSING) rt->instance_size = cls->super->rt->instance_size;
  // Oldest first, so the last one loaded wins.
  PtrList *in_order = NULL;
  for (PtrList *n = rt->categories, *next; n; n = next) { next = n->next; n->next = in_order; in_order = n; }
  for (PtrList *n = in_order; n; n = n->next) add_category(cls, n->ptr);
  rt->categories = NULL;
  ObjcClass *super = cls->super;
  if (super && super->rt) {
    rt->next_sibling = super->rt->subclasses;
    super->rt->subclasses = cls;
    rt->flags |= super->rt->flags & (RT_CUSTOM_RR | RT_IMMORTAL | RT_BLOCK | RT_HAS_CXX | RT_NATIVE | RT_NO_ASSOC);
  }
  if (!meta) {
    SELECTOR(s_destruct, ".cxx_destruct");
    SELECTOR(s_construct, ".cxx_construct");
    Method *d = own_method(cls, s_destruct), *c = own_method(cls, s_construct);
    rt->cxx_destruct = d ? d->imp : NULL;
    rt->cxx_construct = c ? c->imp : NULL;
    if (c) rt->flags |= RT_HAS_CXX;
    SELECTOR(s_weak, "_setWeaklyReferenced");
    if (own_method(cls, s_weak)) rt->flags |= RT_NATIVE | RT_CUSTOM_RR;
    if (super && own_rr(cls)) rt->flags |= RT_CUSTOM_RR;
  }
  if (meta) rt->flags |= RT_IMMORTAL;  // class objects
  __atomic_fetch_or(&rt->flags, RT_REALIZED, __ATOMIC_RELEASE);
  if (!meta) realize(cls->isa);
  UNLOCK();
}

// A Swift class or protocol that is in a module and nothing else has a name such as _TtC6Module4Name (_TtP...4Name_) in the
// image and is Module.Name to those who ask. Both find it. The names of nested, private and generic ones stay as they are.
static const char *readable_name(const char *raw) {
  if (!raw || strncmp(raw, "_Tt", 3) || (raw[3] != 'C' && raw[3] != 'P')) return raw;
  const char *at = raw + 4, *part[2];
  int length[2];
  size_t left = strlen(at);
  for (int i = 0; i < 2; i++) {
    char *end;
    if (*at < '1' || *at > '9') return raw;  // an operator, a substitution such as "s" for the module Swift, a nested type
    unsigned long n = strtoul(at, &end, 10);
    if (n > left - (size_t)(end - at)) return raw;
    left -= (size_t)(end - at) + n;
    part[i] = end;
    length[i] = (int)n;
    at = end + n;
  }
  if (strcmp(at, raw[3] == 'P' ? "_" : "")) return raw;
  static Map known;
  LOCK();
  void **slot = map_slot(&known, raw, true);
  char *name = *slot;
  if (!name && asprintf(&name, "%.*s.%.*s", length[0], part[0], length[1], part[1]) >= 0) *slot = name;
  UNLOCK();
  return name ? name : raw;
}
// The entry for a name, or for the one in an image that it is short for; under the lock.
static void **named_slot(Map *map, const char *name, char kind) {
  void **slot = map_slot(map, name, false);
  const char *dot = slot && *slot ? NULL : strchr(name, '.');
  char *raw;
  if (!dot || dot == name || !dot[1] || strchr(dot + 1, '.')) return slot;
  if (asprintf(&raw, "_Tt%c%zu%.*s%zu%s%s", kind, (size_t)(dot - name), (int)(dot - name), name, strlen(dot + 1), dot + 1, kind == 'P' ? "_" : "") < 0) return slot;
  slot = map_slot(map, raw, false);
  free(raw);
  return slot;
}

typedef int (*GetClassHook)(const char *name, ObjcClass **out);
static int no_class(const char *name, ObjcClass **out) { (void)name; *out = NULL; return 0; }
static GetClassHook get_class_hook = no_class;
ObjcClass *objc_lookUpClass(const char *name) {
  if (!name) return NULL;
  LOCK();
  void **slot = named_slot(&classes, name, 'C');
  ObjcClass *c = slot ? *slot : NULL;
  UNLOCK();
  return c || !apx_metal_class(name) ? c : objc_lookUpClass(name);
}
// Called with the header of each image: of those there are, and of each that comes later. Swift Testing finds its tests by it.
typedef void (*LoadImageFunc)(const void *header);
static LoadImageFunc load_image_funcs[16];
static int load_image_funcs_n, images_added;  // under the lock, so that each function gets each image once
static void objc_addLoadImageFunc(LoadImageFunc f) {
  LOCK();
  if (load_image_funcs_n == 16) apx_fail(134, "objc_addLoadImageFunc: more than 16 functions");
  load_image_funcs[load_image_funcs_n++] = f;
  int n = images_added;
  UNLOCK();
  for (int i = 0; i < n; i++) f(apx_images[i]->text);
}
static void objc_setHook_getClass(GetClassHook hook, GetClassHook *old) {
  *old = get_class_hook;
  get_class_hook = hook;
}
// Swift's hook ends the app for a class with a superclass that is not here, where a name should just not be found. The descriptors of
// classes, as docs/ABI/TypeMetadata.rst of Swift has them, say what the superclass is.
static const void *relative(const uint8_t *at) {
  int32_t offset;
  memcpy(&offset, at, 4);
  return offset ? at + offset : NULL;
}
static bool ancestor_missing(const uint8_t *descriptor, int depth) {
  uint32_t flags;
  memcpy(&flags, descriptor, 4);
  const char *super = (flags & 31) == 16 && depth < 64 ? relative(descriptor + 20) : NULL;
  if (!super) return false;
  char name[256];
  int length;
  if (*super == 1) return ancestor_missing(relative((const uint8_t *)super + 1), depth + 1);
  if (*super == 2) {
    const uint8_t *next;
    memcpy(&next, relative((const uint8_t *)super + 1), sizeof next);
    return !next || ancestor_missing(next, depth + 1);
  }
  if (sscanf(super, "So%d", &length) != 1 || length < 1 || length >= (int)sizeof name) return false;
  memcpy(name, super + strcspn(super, "0123456789") + strspn(super + 2, "0123456789"), (size_t)length);
  name[length] = 0;
  return !objc_lookUpClass(name);
}
static bool swift_ancestor_missing(const char *mangled) {
  size_t n = strlen(mangled);
  for (int i = 0; i < apx_image_count; i++) {
    unsigned long size = 0;
    const uint8_t *types = apx_images[i]->is_app ? apx_image_section(apx_images[i], "__TEXT", "__swift5_types", &size) : NULL;
    for (const uint8_t *at = types; types && at + 4 <= types + size; at += 4) {
      int32_t offset;
      memcpy(&offset, at, 4);
      if (offset & 3) continue;  // not a type of this image
      const uint8_t *descriptor = at + offset;
      if ((*descriptor & 31) != 16) continue;
      char last[300];
      int k = snprintf(last, sizeof last, "%zu%s", strlen(relative(descriptor + 8)), (const char *)relative(descriptor + 8));
      if (k > 0 && (size_t)k < sizeof last && (size_t)k <= n && !strcmp(mangled + n - k, last) && ancestor_missing(descriptor, 0)) return true;
    }
  }
  return false;
}
static ObjcClass *objc_getClass(const char *name) {  // lets a hook make the class
  ObjcClass *c = objc_lookUpClass(name);
  if (c || !name || get_class_hook == no_class) return c;
  const char *dot = strchr(name, '.');
  char *raw = NULL;
  if (dot && dot != name && dot[1] && !strchr(dot + 1, '.') &&
      asprintf(&raw, "_TtC%zu%.*s%zu%s", (size_t)(dot - name), (int)(dot - name), name, strlen(dot + 1), dot + 1) >= 0) name = raw;
  if (!strncmp(name, "_TtC", 4) && swift_ancestor_missing(name)) c = NULL;
  else if (!get_class_hook(name, &c)) c = NULL;
  free(raw);
  return c;
}
static ObjcClass *objc_getMetaClass(const char *name) {
  ObjcClass *c = objc_getClass(name);
  return c ? c->isa : NULL;
}

static void flush_caches(ObjcClass *cls) {
  cls->cache = EMPTY_CACHE;  // the old one may be in use by another thread: left to leak, it is small
  for (ObjcClass *s = cls->rt->subclasses; s; s = s->rt->next_sibling) flush_caches(s);
}
static void _objc_flush_caches(ObjcClass *cls) { LOCK(); if (cls && cls->rt) { flush_caches(cls); if (!is_meta(cls)) flush_caches(cls->isa); } UNLOCK(); }
// objc_retain and the others go around -retain unless a class has its own. Blocks are the exception: see objc_init.
static void set_custom_rr(ObjcClass *cls) {
  if (cls->rt->flags & RT_BLOCK) return;
  cls->rt->flags |= RT_CUSTOM_RR;
  for (ObjcClass *s = cls->rt->subclasses; s; s = s->rt->next_sibling) if (!is_meta(s)) set_custom_rr(s);
}
static void attach_category(ObjcClass *cls, void *tagged) {
  if (!(cls->rt->flags & RT_REALIZED)) { push(&cls->rt->categories, tagged); return; }
  add_category(cls, tagged);
  if (!is_meta(cls) && cls->super && own_rr(cls)) set_custom_rr(cls);
  flush_caches(cls);
}

static void cache_fill(ObjcClass *cls, SEL sel, void *imp) {
  LOCK();
  ApxCache *c = cls->cache;
  size_t used = c == EMPTY_CACHE ? 0 : c->pad;
  if (c == EMPTY_CACHE || (used + 1) * 4 > (c->mask + 1) * 3) {
    size_t cap = c == EMPTY_CACHE ? 16 : (c->mask + 1) * 2;
    ApxCache *n = calloc(1, sizeof *n + cap * sizeof n->e[0]);
    n->mask = cap - 1;
    for (size_t i = 0; c != EMPTY_CACHE && i <= c->mask; i++) {
      if (!c->e[i].sel) continue;
      size_t j = ((uintptr_t)c->e[i].sel >> 3) & n->mask;
      while (n->e[j].sel) j = (j + 1) & n->mask;
      n->e[j].sel = c->e[i].sel;
      n->e[j].imp = c->e[i].imp;
      n->pad++;
    }
    atomic_store_explicit(&cls->cache, n, memory_order_release);
    c = n;
  }
  size_t j = ((uintptr_t)sel >> 3) & c->mask;
  while (c->e[j].sel && c->e[j].sel != sel) j = (j + 1) & c->mask;
  if (!c->e[j].sel) {
    c->e[j].imp = imp;
    atomic_store_explicit((_Atomic(SEL) *)&c->e[j].sel, sel, memory_order_release);
    c->pad++;
  }
  UNLOCK();
}

static Method *find_method(ObjcClass *cls, SEL sel) {
  for (ObjcClass *c = cls; c; c = c->super) {
    realize(c);
    if (!c->rt) return NULL;
    Method *m = own_method(c, sel);
    if (m) return m;
  }
  return NULL;
}

static void initialized(ClassRT **rt) {  // also when +initialize throws, as on iOS
  LOCK();
  (*rt)->flags = ((*rt)->flags & ~(uint32_t)RT_INITING) | RT_INITED;
  pthread_cond_broadcast(&init_cond);
  UNLOCK();
}
static void initialize(ObjcClass *cls) {
  if (atomic_load((_Atomic uint32_t *)&cls->rt->flags) & RT_INITED) return;
  if (cls->super && cls->super->rt) initialize(cls->super);
  LOCK();
  ClassRT *rt = cls->rt;
  while ((rt->flags & RT_INITING) && !pthread_equal(rt->init_thread, pthread_self())) pthread_cond_wait(&init_cond, &rt_lock);
  if (rt->flags & (RT_INITED | RT_INITING)) { UNLOCK(); return; }
  rt->flags |= RT_INITING;
  rt->init_thread = pthread_self();
  SELECTOR(s_init, "initialize");
  Method *m = find_method(cls->isa, s_init);
  UNLOCK();
  ClassRT *done __attribute__((cleanup(initialized), unused)) = rt;
  if (m) ((void (*)(id, SEL))m->imp)((id)cls, s_init);
}

// Finds what a message to the class runs. Never NULL. `send`: it is about to run, so the class is initialized first.
static void *lookup(id self, SEL sel, ObjcClass *cls, bool send) {
  if (!cls->rt)
    apx_fail(134, "message %s to %p, whose class %p is not a class (a released or foreign object?)", sel, self, (void *)cls);
  realize(cls);
  ObjcClass *owner = is_meta(cls) ? cls->rt->nonmeta : cls;
  if (send && owner) initialize(owner);
  for (bool resolved = false;; resolved = true) {
    // One lock over finding and caching: a method changed in between would leave its old code in the cache for good.
    LOCK();
    Method *m = find_method(cls, sel);
    void *imp = m ? m->imp : resolved ? (void *)apx_forward_imp : NULL;
    // Nothing is cached until +initialize has ended, so that other threads come here and wait for it.
    if (imp && (!owner || (owner->rt->flags & RT_INITED))) cache_fill(cls, sel, imp);
    UNLOCK();
    if (imp) return imp;
    // +resolveInstanceMethod: / +resolveClassMethod: (Core Data and hand-written dynamic accessors)
    SELECTOR(s_ri, "resolveInstanceMethod:");
    SELECTOR(s_rc, "resolveClassMethod:");
    SEL r = is_meta(cls) ? s_rc : s_ri;
    if (sel != s_ri && sel != s_rc && owner && lookup((id)owner, r, owner->isa, false) != (void *)apx_forward_imp)
      ((int (*)(id, SEL, SEL))objc_msgSend)((id)owner, r, sel);
  }
}
void *apx_objc_lookup(id self, SEL sel, ObjcClass *cls) { return lookup(self, sel, cls, true); }

static int (*forward_handler)(id, SEL, void *);
void apx_set_forward_handler(int (*h)(id, SEL, void *)) { forward_handler = h; }

static const char *describe(id obj, char *buf, size_t cap, SEL sel) {
  ObjcClass *cls = *(ObjcClass **)obj;
  bool meta = is_meta(cls);
  snprintf(buf, cap, "%c[%s %s]", meta ? '+' : '-', class_getName(cls), sel);
  return buf;
}

// See apx_forward_imp (msgsend.S).
id apx_objc_forward(uint64_t *frame) {
  id self = (id)frame[0];
  SEL sel = (SEL)frame[1];
  ObjcClass *cls = *(ObjcClass **)self;
  SELECTOR(s_target, "forwardingTargetForSelector:");
  if (sel != s_target && lookup(self, s_target, cls, false) != (void *)apx_forward_imp) {
    id target = ((id(*)(id, SEL, SEL))objc_msgSend)(self, s_target, sel);
    if (target && target != self) return target;
  }
  if (forward_handler && forward_handler(self, sel, frame)) return NULL;
  char what[512];
  apx_gap(describe(self, what, sizeof what, sel));
  memset(frame, 0, 16);
  memset((uint8_t *)frame + 80, 0, 64);
  return NULL;
}

static void init_pair(ObjcClass *cls, ObjcClass *meta, ObjcClass *super, const char *name) {
  ObjcClass *root = super;
  while (root && root->super) root = root->super;
  *cls = (ObjcClass){.isa = meta, .super = super};
  *meta = (ObjcClass){.isa = root ? root->isa : meta, .super = super ? super->isa : cls};
  make_rt(cls, name, false);
  make_rt(meta, name, true)->nonmeta = cls;
  cls->rt->instance_size = super && super->rt ? super->rt->instance_size : 8;
  meta->rt->instance_size = sizeof(ObjcClass);
  cls->rt->flags |= RT_DYNAMIC;
  meta->rt->flags |= RT_DYNAMIC;
}
// A class of Swift's goes on after what Objective-C knows of it: its methods, where its fields are, its type arguments; and some
// words come before it. Swift code calls through an object's class, so a subclass that is made at run time (for key-value observing)
// needs all that too. (swift/include/swift/ABI/Metadata.h: TargetClassMetadataObjCInterop)
typedef struct {
  ObjcClass objc;
  uint32_t flags, instance_address_point, instance_size;
  uint16_t instance_align, reserved;
  uint32_t size, address_point;  // of all this, and where in it the class is
  void *description;             // of the type. NULL: a class made by somebody else, whose superclass is the type
} SwiftClass;
static bool is_swift_class(ObjcClass *cls) {
  const SwiftClass *swift = (const SwiftClass *)cls;
  return cls && cls->data & 2 && !is_meta(cls) && swift->size >= sizeof *swift && swift->address_point <= swift->size - sizeof *swift;
}
static ObjcClass *allocate_class(ObjcClass *like, size_t extra) {
  const SwiftClass *swift = (const SwiftClass *)like;
  if (!is_swift_class(like)) return calloc(1, sizeof(ObjcClass) + extra);
  uint8_t *all = calloc(1, swift->size + extra);
  memcpy(all, (const uint8_t *)like - swift->address_point, swift->size);
  SwiftClass *made = (SwiftClass *)(all + swift->address_point);
  memset(&made->objc, 0, sizeof made->objc);
  made->description = NULL;
  return &made->objc;
}
ObjcClass *objc_allocateClassPair(ObjcClass *super, const char *name, size_t extra) {
  if (super) realize(super);
  if (!name || objc_lookUpClass(name)) return NULL;
  ObjcClass *cls = allocate_class(super, extra), *meta = calloc(1, sizeof *meta);
  init_pair(cls, meta, super, strdup(name));
  if (super) cls->data = super->data & 2;
  return cls;
}
void objc_registerClassPair(ObjcClass *cls) {
  LOCK();
  realize(cls);
  cls->rt->flags &= ~(uint32_t)RT_DYNAMIC;  // no more ivars
  *map_slot(&classes, cls->rt->name, true) = cls;
  UNLOCK();
}
static void objc_disposeClassPair(ObjcClass *cls) {
  LOCK();
  void **slot = map_slot(&classes, class_getName(cls), false);
  if (slot && *slot == cls) *slot = NULL;
  UNLOCK();
}

// Moves the class, and its metaclass, below another. What its instances look like must already fit.
static void adopt(ObjcClass *cls, ObjcClass *super) {
  ObjcClass **at = cls->super && cls->super->rt ? &cls->super->rt->subclasses : NULL;
  while (at && *at && *at != cls) at = &(*at)->rt->next_sibling;
  if (at && *at) *at = cls->rt->next_sibling;
  cls->super = super;
  cls->rt->next_sibling = super ? super->rt->subclasses : NULL;
  if (super) super->rt->subclasses = cls;
}
static ObjcClass *class_setSuperclass(ObjcClass *cls, ObjcClass *super) {
  if (!cls || !super) return NULL;
  LOCK();
  realize(cls);
  realize(super);
  ObjcClass *old = cls->super;
  adopt(cls, super);
  adopt(cls->isa, super->isa);
  if (super->rt->flags & RT_CUSTOM_RR) set_custom_rr(cls);
  cls->rt->flags |= super->rt->flags & (RT_HAS_CXX | RT_NO_ASSOC);
  flush_caches(cls);
  flush_caches(cls->isa);
  UNLOCK();
  return old;
}
static ObjcClass *objc_duplicateClass(ObjcClass *from, const char *name, size_t extra) {  // it shares the metaclass
  if (!from || !name) return NULL;
  LOCK();
  realize(from);
  ObjcClass *cls = allocate_class(from, extra);
  cls->isa = from->isa;
  cls->super = from->super;
  cls->data = from->data & 2;
  ClassRT *rt = make_rt(cls, strdup(name), false), *was = from->rt;
  *rt = *was;
  rt->name = strdup(name);
  rt->nonmeta = cls;
  rt->image = NULL;
  rt->subclasses = NULL;
  rt->next_sibling = NULL;
  rt->methods = NULL;
  for (MethodList *m = was->methods, **end = &rt->methods; m; m = m->next, end = &(*end)->next) {
    size_t size = sizeof *m + m->count * sizeof(Method);
    *end = memcpy(malloc(size), m, size);
  }
  if (cls->super) { rt->next_sibling = cls->super->rt->subclasses; cls->super->rt->subclasses = cls; }
  *map_slot(&classes, rt->name, true) = cls;
  UNLOCK();
  return cls;
}
static int class_getVersion(ObjcClass *cls) { return cls ? cls->rt->version : 0; }
static void class_setVersion(ObjcClass *cls, int version) { if (cls) cls->rt->version = version; }

// What stands in for a class that the frameworks lack: an empty view for a view, so that the rest of the screen is there.
static ObjcClass *stand_in_base(const char *name) {
  static const char *const kinds[][2] = {{"ViewController", "UIViewController"}, {"View", "UIView"}};
  for (int i = 0; i < 2; i++) {
    size_t n = strlen(name), k = strlen(kinds[i][0]);
    ObjcClass *base = n > k && !strcmp(name + n - k, kinds[i][0]) ? objc_lookUpClass(kinds[i][1]) : NULL;
    if (base) return base;
  }
  return cls_NSObject;
}
static void stand_in_place(ObjcClass *cls) {
  ObjcClass *base = stand_in_base(cls->rt->name);
  if (!base) return;  // the frameworks are not there yet: apx_objc_init does it
  cls->super = base;
  cls->isa->super = base->isa;
  cls->isa->isa = cls_NSObject->isa;
}
// Is the class such a stand-in, or made from one?
int apx_class_missing(ObjcClass *c) {
  for (; c; c = c->super) if (c->rt && c->rt->flags & RT_MISSING) return 1;
  return 0;
}
void *apx_class_symbol(const char *name, bool meta) {
  ObjcClass *c = objc_lookUpClass(name);
  if (!c) {
    // Our stand-in for a class the frameworks lack: made while images are being bound, so its superclass is set in
    // apx_objc_init, and it is never found by name, as on a system without it.
    void **slot = map_slot(&missing_classes, strdup(name), true);
    if (!*slot) {
      ObjcClass *cls = calloc(1, sizeof *cls), *m = calloc(1, sizeof *m);
      init_pair(cls, m, NULL, strdup(name));
      cls->rt->flags |= RT_MISSING;
      stand_in_place(cls);
      *slot = cls;
      char what[300];
      snprintf(what, sizeof what, "class %s", name);
      apx_gap(what);
    }
    c = *slot;
  }
  return meta ? c->isa : c;
}

ObjcClass *apx_class_in_type(const char *name) {
  ObjcClass *c = objc_getClass(name);
  return c || !name || !strncmp(name, "_Tt", 3) ? c : apx_class_symbol(name, false);
}

// ---- Class queries ----
ObjcClass *object_getClass(id o) { return o ? *(ObjcClass **)o : NULL; }
static int object_isClass(id o) { return o && is_meta(*(ObjcClass **)o); }
static ObjcClass *object_setClass(id o, ObjcClass *c) {
  if (!o) return NULL;
  realize(c);
  return atomic_exchange((_Atomic(ObjcClass *) *)o, c);
}
typedef const char *(*ClassNamer)(ObjcClass *);
static const char *no_name(ObjcClass *c) { (void)c; return NULL; }
static ClassNamer class_namer = no_name;
static void objc_setHook_lazyClassNamer(ClassNamer namer, ClassNamer *old) { *old = class_namer; class_namer = namer; }
static const char *class_getName(ObjcClass *c) {
  if (!c || !c->rt) return "nil";
  const char *name = __atomic_load_n(&c->rt->name, __ATOMIC_ACQUIRE);
  if (name) return name;
  ObjcClass *cls = c->rt->nonmeta;
  if (!(name = cls ? class_namer(cls) : NULL)) return "?";
  __atomic_store_n(&cls->rt->name, name, __ATOMIC_RELEASE);
  __atomic_store_n(&cls->isa->rt->name, name, __ATOMIC_RELEASE);
  return name;
}
const char *object_getClassName(id o) { return class_getName(object_getClass(o)); }
ObjcClass *class_getSuperclass(ObjcClass *c) { return c ? c->super : NULL; }
static int class_isMetaClass(ObjcClass *c) { return c && is_meta(c); }
static size_t class_getInstanceSize(ObjcClass *c) {
  if (!c) return 0;
  realize(c);
  return (c->rt->instance_size + 7) & ~7ul;
}
static Method *class_getInstanceMethod(ObjcClass *c, SEL s) {  // like the next, without initializing the class
  if (!c || !s || lookup((id)c, s, c, false) == (void *)apx_forward_imp) return NULL;
  LOCK();
  Method *m = find_method(c, s);
  UNLOCK();
  return m;
}
static Method *class_getClassMethod(ObjcClass *c, SEL s) { return c ? class_getInstanceMethod(is_meta(c) ? c : c->isa, s) : NULL; }
int class_respondsToSelector(ObjcClass *c, SEL s) {
  return c && s && lookup((id)c, s, c, false) != (void *)apx_forward_imp;
}
static void *class_getMethodImplementation(ObjcClass *c, SEL s) {
  void *imp = c && s ? lookup((id)c, s, c, true) : NULL;
  return imp == (void *)apx_forward_imp ? (void *)_objc_msgForward : imp;
}
static SEL method_getName(Method *m) { return m ? m->name : NULL; }
static void *method_getImplementation(Method *m) { return m ? m->imp : NULL; }
static const char *method_getTypeEncoding(Method *m) { return m ? m->types : NULL; }

static const char *skip_type(const char *t) {
  while (strchr("rnNoORVA", *t) && *t) t++;
  if (*t == '^') return skip_type(t + 1);
  if (*t == '@') {
    t++;
    if (*t == '?') { t++; if (*t == '<') { int d = 0; do { d += *t == '<'; d -= *t == '>'; t++; } while (*t && d); } }
    else if (*t == '"') { t = strchr(t + 1, '"'); return t ? t + 1 : ""; }
    return t;
  }
  if (*t == '{' || *t == '(' || *t == '[') {
    int depth = 0;
    do {
      if (*t == '{' || *t == '(' || *t == '[') depth++;
      if (*t == '}' || *t == ')' || *t == ']') depth--;
      t++;
    } while (*t && depth);
    return t;
  }
  if (*t == 'b') { t++; while (*t >= '0' && *t <= '9') t++; return t; }
  return *t ? t + 1 : t;
}
static char *nth_type(const char *t, int n) {
  if (!t) return NULL;
  for (int i = 0; *t; i++) {
    const char *end = skip_type(t);
    if (i == n) return strndup(t, (size_t)(end - t));
    t = end;
    while ((*t >= '0' && *t <= '9') || *t == '-' || *t == '+') t++;
  }
  return NULL;
}
static unsigned method_getNumberOfArguments(Method *m) {
  if (!m) return 0;
  unsigned n = 0;
  for (char *s; (s = nth_type(m->types, (int)n + 1)); n++) free(s);
  return n;
}
static char *method_copyReturnType(Method *m) { return m ? nth_type(m->types, 0) : NULL; }
static char *method_copyArgumentType(Method *m, unsigned i) { return m ? nth_type(m->types, (int)i + 1) : NULL; }
static void put_type(char *type, char *out, size_t cap) { if (out) strncpy(out, type ? type : "", cap); free(type); }
static void method_getReturnType(Method *m, char *out, size_t cap) { put_type(method_copyReturnType(m), out, cap); }
static void method_getArgumentType(Method *m, unsigned i, char *out, size_t cap) { put_type(method_copyArgumentType(m, i), out, cap); }
static void *method_getDescription(Method *m) { return m; }  // begins with the name and the types

static ObjcClass *owner_of(Method *m) {
  for (size_t i = 0; i < classes.cap; i++) {
    ObjcClass *c = classes.k[i] ? classes.v[i] : NULL;
    for (int k = 0; c && k < 2; k++, c = c->isa)
      for (MethodList *l = c->rt->methods; l; l = l->next)
        if (m >= l->m && m < l->m + l->count) return c;
  }
  return NULL;
}
static void *method_setImplementation(Method *m, void *imp) {
  if (!m) return NULL;
  LOCK();
  void *old = m->imp;
  m->imp = imp;
  ObjcClass *c = owner_of(m);
  if (c) flush_caches(c);
  else for (size_t i = 0; i < classes.cap; i++) {  // of a class that is not found by name, such as an image's second copy of one
    ObjcClass *root = classes.k[i] ? classes.v[i] : NULL;
    if (root && !root->super) { flush_caches(root); flush_caches(root->isa); }
  }
  if (c && !is_meta(c) && is_rr(m->name)) set_custom_rr(c);
  UNLOCK();
  return old;
}
static void method_exchangeImplementations(Method *a, Method *b) {
  if (!a || !b) return;
  LOCK();
  void *ia = a->imp;
  method_setImplementation(a, b->imp);
  method_setImplementation(b, ia);
  UNLOCK();
}
static void insert_method(ObjcClass *cls, SEL sel, void *imp, const char *types) {
  MethodList *l = malloc(sizeof *l + sizeof(Method));
  l->count = 1;
  l->m[0] = (Method){sel, types ? strdup(types) : "", imp};
  l->next = cls->rt->methods;
  cls->rt->methods = l;
  if (!is_meta(cls) && is_rr(sel)) set_custom_rr(cls);
  flush_caches(cls);
}
int class_addMethod(ObjcClass *cls, SEL sel, void *imp, const char *types) {
  if (!cls || !sel || !imp) return 0;
  LOCK();
  realize(cls);
  int added = !own_method(cls, sel);
  if (added) insert_method(cls, sel, imp, types);
  UNLOCK();
  return added;
}
static void *class_replaceMethod(ObjcClass *cls, SEL sel, void *imp, const char *types) {
  if (!cls || !sel) return NULL;
  LOCK();
  realize(cls);
  Method *m = own_method(cls, sel);
  void *old = m ? m->imp : NULL;
  if (m) { m->imp = imp; flush_caches(cls); } else insert_method(cls, sel, imp, types);
  UNLOCK();
  return old;
}
static Method **class_copyMethodList(ObjcClass *cls, unsigned *count) {
  if (count) *count = 0;
  if (!cls) return NULL;
  realize(cls);
  LOCK();
  size_t n = 0;
  for (MethodList *l = cls->rt->methods; l; l = l->next) n += l->count;
  Method **out = n ? malloc((n + 1) * sizeof *out) : NULL;
  size_t k = 0;
  for (MethodList *l = cls->rt->methods; l; l = l->next)
    for (uint32_t i = 0; i < l->count; i++) out[k++] = &l->m[i];
  if (out) out[k] = NULL;
  if (count) *count = (unsigned)n;
  UNLOCK();
  return out;
}

// ---- Ivars and properties ----
static Ivar **class_copyIvarList(ObjcClass *cls, unsigned *count) {
  if (count) *count = 0;
  if (!cls) return NULL;
  realize(cls);
  ListHeader *l = cls->rt->ro ? cls->rt->ro->ivars : NULL;
  size_t n = l ? l->count : 0, k = 0;
  for (PtrList *p = cls->rt->ivars; p; p = p->next) n++;
  if (!n) return NULL;
  Ivar **out = calloc(n + 1, sizeof *out);
  for (uint32_t i = 0; l && i < l->count; i++) {
    Ivar *iv = (Ivar *)((uint8_t *)(l + 1) + i * l->entsize_flags);
    if (iv->offset) out[k++] = iv;  // an unnamed bit-field has none
  }
  for (PtrList *p = cls->rt->ivars; p; p = p->next) out[k++] = p->ptr;
  if (count) *count = (unsigned)k;
  return out;
}
static Ivar *class_getInstanceVariable(ObjcClass *cls, const char *name) {
  for (ObjcClass *c = cls; c && name; c = c->super) {
    unsigned n;
    Ivar **l = class_copyIvarList(c, &n), *found = NULL;
    for (unsigned i = 0; i < n && !found; i++)
      if (l[i]->name && !strcmp(l[i]->name, name)) found = l[i];
    free(l);
    if (found) return found;
  }
  return NULL;
}
static int class_addIvar(ObjcClass *cls, const char *name, size_t size, uint8_t align, const char *type) {
  // Until the class is registered; methods may have been added before.
  if (!cls || !(cls->rt->flags & RT_DYNAMIC) || is_meta(cls) || size > INT32_MAX || !name) return 0;
  for (PtrList *p = cls->rt->ivars; p; p = p->next) if (!strcmp(((Ivar *)p->ptr)->name, name)) return 0;
  uint32_t a = 1u << (align & 31), off = (cls->rt->instance_size + a - 1) & ~(a - 1);
  Ivar *iv = malloc(sizeof *iv);
  *iv = (Ivar){malloc(4), strdup(name), strdup(type ? type : ""), align, (uint32_t)size};
  *iv->offset = (int32_t)off;
  cls->rt->instance_size = off + (uint32_t)size;
  append(&cls->rt->ivars, iv);
  return 1;
}
static const char *ivar_getName(Ivar *iv) { return iv ? iv->name : NULL; }
static const char *ivar_getTypeEncoding(Ivar *iv) { return iv ? iv->type : NULL; }
static ptrdiff_t ivar_getOffset(Ivar *iv) { return iv ? *iv->offset : 0; }
// Who owns what an ivar holds, from the class's layouts: bytes of (words to skip, words of that kind), from its own first word.
static bool in_layout(const uint8_t *layout, size_t word) {
  size_t at = 0;
  for (; layout && *layout; layout++) {
    at += *layout >> 4;
    if (word < at) return false;
    at += *layout & 15;
    if (word < at) return true;
  }
  return false;
}
enum { NOT_OWNED, STRONG, WEAK };
static int ivar_ownership(id o, Ivar *iv) {
  for (ObjcClass *c = *(ObjcClass **)o; c; c = c->super) {
    ClassRO *ro = c->rt->ro;
    ListHeader *l = ro ? ro->ivars : NULL;
    if (!l || (uint8_t *)iv < (uint8_t *)l || (uint8_t *)iv >= (uint8_t *)(l + 1) + l->count * l->entsize_flags) continue;
    uint32_t moved = c->rt->instance_size - ro->instance_size, at = (uint32_t)*iv->offset - moved, first = (ro->instance_start + 7) & ~7u;
    if (at < first) return NOT_OWNED;
    return in_layout(ro->weak_layout, (at - first) / 8) ? WEAK : in_layout(ro->ivar_layout, (at - first) / 8) ? STRONG : NOT_OWNED;
  }
  for (ObjcClass *c = *(ObjcClass **)o; c; c = c->super) {  // a class made at run time, whose layouts begin where its ivars do
    uint32_t first = c->super ? (c->super->rt->instance_size + 7) & ~7u : 0, at = (uint32_t)*iv->offset;
    for (PtrList *p = c->rt->ivars; p; p = p->next)
      if (p->ptr == iv) return at < first ? NOT_OWNED : in_layout(c->rt->weak_layout, (at - first) / 8) ? WEAK : in_layout(c->rt->ivar_layout, (at - first) / 8) ? STRONG : NOT_OWNED;
  }
  return NOT_OWNED;
}
static id objc_storeWeak(id *loc, id o), objc_loadWeak(id *loc);
static void objc_storeStrong(id *loc, id o);
static id object_getIvar(id o, Ivar *iv) {
  if (!o || !iv) return NULL;
  id *at = (id *)((uint8_t *)o + *iv->offset);
  return ivar_ownership(o, iv) == WEAK ? objc_loadWeak(at) : *at;
}
static void set_ivar(id o, Ivar *iv, id v, int unknown) {
  if (!o || !iv) return;
  id *at = (id *)((uint8_t *)o + *iv->offset);
  int kind = ivar_ownership(o, iv);
  if (kind == NOT_OWNED) kind = unknown;
  if (kind == WEAK) objc_storeWeak(at, v);
  else if (kind == STRONG) objc_storeStrong(at, v);
  else *at = v;
}
static void object_setIvar(id o, Ivar *iv, id v) { set_ivar(o, iv, v, NOT_OWNED); }
static void object_setIvarWithStrongDefault(id o, Ivar *iv, id v) { set_ivar(o, iv, v, STRONG); }
static Ivar *object_getInstanceVariable(id o, const char *name, void **out) {
  Ivar *iv = o ? class_getInstanceVariable(*(ObjcClass **)o, name) : NULL;
  if (out) *out = iv ? *(void **)((uint8_t *)o + *iv->offset) : NULL;
  return iv;
}
static Ivar *object_setInstanceVariable(id o, const char *name, void *value) {
  Ivar *iv = o ? class_getInstanceVariable(*(ObjcClass **)o, name) : NULL;
  object_setIvar(o, iv, value);
  return iv;
}
static Ivar *class_getClassVariable(ObjcClass *cls, const char *name) { return cls ? class_getInstanceVariable(cls->isa, name) : NULL; }
static const void *class_getIvarLayout(ObjcClass *cls) { return !cls ? NULL : cls->rt->ro ? cls->rt->ro->ivar_layout : cls->rt->ivar_layout; }
static const void *class_getWeakIvarLayout(ObjcClass *cls) { return !cls ? NULL : cls->rt->ro ? cls->rt->ro->weak_layout : cls->rt->weak_layout; }
static void class_setIvarLayout(ObjcClass *cls, const char *l) { if (cls && cls->rt->flags & RT_DYNAMIC) cls->rt->ivar_layout = l ? (uint8_t *)strdup(l) : NULL; }
static void class_setWeakIvarLayout(ObjcClass *cls, const char *l) { if (cls && cls->rt->flags & RT_DYNAMIC) cls->rt->weak_layout = l ? (uint8_t *)strdup(l) : NULL; }

static Property **copy_properties(PtrList *lists, unsigned *count) {
  size_t n = 0, k = 0;
  for (PtrList *p = lists; p; p = p->next) n += ((ListHeader *)p->ptr)->count;
  if (count) *count = (unsigned)n;
  if (!n) return NULL;
  Property **out = calloc(n + 1, sizeof *out);
  for (PtrList *p = lists; p; p = p->next) {
    ListHeader *l = p->ptr;
    for (uint32_t i = 0; i < l->count; i++) out[k++] = (Property *)((uint8_t *)(l + 1) + i * l->entsize_flags);
  }
  return out;
}
static Property **class_copyPropertyList(ObjcClass *cls, unsigned *count) {
  if (count) *count = 0;
  if (!cls) return NULL;
  realize(cls);
  return copy_properties(cls->rt->properties, count);
}
static Property *class_getProperty(ObjcClass *cls, const char *name) {
  for (ObjcClass *c = cls; c && name; c = c->super) {
    unsigned n;
    Property **l = class_copyPropertyList(c, &n), *found = NULL;
    for (unsigned i = 0; i < n && !found; i++)
      if (!strcmp(l[i]->name, name)) found = l[i];
    free(l);
    if (found) return found;
  }
  return NULL;
}
static const char *property_getName(Property *p) { return p ? p->name : NULL; }
static const char *property_getAttributes(Property *p) { return p ? p->attributes : NULL; }
// Attributes are separated by commas: a letter or a "quoted name", then the value.
typedef struct { const char *name, *value; } PropertyAttribute;
typedef struct { const char *name, *value; size_t name_len, value_len; } AttributeRange;
static const char *next_attribute(const char *a, AttributeRange *out) {  // NULL at the end
  if (!a || !*a) return NULL;
  const char *end = a, *close = *a == '"' ? strchr(a + 1, '"') : NULL;
  bool quoted = false;
  while (*end && (quoted || *end != ',')) quoted ^= *end++ == '"';
  *out = close && close < end ? (AttributeRange){a + 1, close + 1, (size_t)(close - a - 1), (size_t)(end - close - 1)}
                              : (AttributeRange){a, a + (end > a), end > a, end > a ? (size_t)(end - a - 1) : 0};
  return *end ? end + 1 : end;
}
static char *property_copyAttributeValue(Property *p, const char *name) {
  AttributeRange r;
  for (const char *a = p && name && *name ? p->attributes : NULL; (a = next_attribute(a, &r));)
    if (r.name_len == strlen(name) && !strncmp(r.name, name, r.name_len)) return strndup(r.value, r.value_len);
  return NULL;
}
static PropertyAttribute *property_copyAttributeList(Property *p, unsigned *count) {
  AttributeRange r;
  size_t n = 0, k = 0, len = p ? strlen(p->attributes) : 0;
  for (const char *a = p ? p->attributes : NULL; (a = next_attribute(a, &r));) n++;
  if (count) *count = (unsigned)n;
  if (!n) return NULL;
  PropertyAttribute *out = calloc(1, (n + 1) * sizeof *out + len + 2 * n);  // one block, strings and all
  char *text = (char *)(out + n + 1);
  for (const char *a = p->attributes; (a = next_attribute(a, &r)); k++) {
    out[k].name = memcpy(text, r.name, r.name_len);
    text += r.name_len + 1;
    out[k].value = memcpy(text, r.value, r.value_len);
    text += r.value_len + 1;
  }
  return out;
}
static char *attribute_string(const PropertyAttribute *attrs, unsigned n) {
  char *text = NULL;
  size_t len = 0;
  FILE *f = open_memstream(&text, &len);
  const char *comma = "";
  for (unsigned i = 0; i < n; i++) {
    if (!attrs[i].name || !attrs[i].value) continue;
    fprintf(f, strlen(attrs[i].name) > 1 ? "%s\"%s\"%s" : "%s%s%s", comma, attrs[i].name, attrs[i].value);
    comma = ",";
  }
  fclose(f);
  return text;
}
static int put_property(ObjcClass *cls, const char *name, const PropertyAttribute *attrs, unsigned n, bool replace) {
  if (!cls || !name) return 0;
  LOCK();
  unsigned count = 0;
  Property **own = class_copyPropertyList(cls, &count), *found = replace ? NULL : class_getProperty(cls, name);
  for (unsigned i = 0; i < count && !found; i++) if (!strcmp(own[i]->name, name)) found = own[i];
  free(own);
  if (found && replace) found->attributes = attribute_string(attrs, n);
  if (!found) {
    struct { ListHeader h; Property p; } *one = malloc(sizeof *one);
    *one = (typeof(*one)){{sizeof(Property), 1}, {strdup(name), attribute_string(attrs, n)}};
    push(&cls->rt->properties, one);
  }
  UNLOCK();
  return !found;
}
static int class_addProperty(ObjcClass *cls, const char *name, const PropertyAttribute *attrs, unsigned n) { return put_property(cls, name, attrs, n, false); }
static void class_replaceProperty(ObjcClass *cls, const char *name, const PropertyAttribute *attrs, unsigned n) { put_property(cls, name, attrs, n, true); }

// ---- Protocols ----
static Protocol *canonical(Protocol *p) {
  if (!p) return NULL;
  LOCK();
  void **slot = map_slot(&protocols, p->name, false);
  if (slot && *slot) p = *slot;
  UNLOCK();
  return p;
}
static Protocol *objc_getProtocol(const char *name) {
  LOCK();
  void **slot = name ? named_slot(&protocols, name, 'P') : NULL;
  Protocol *p = slot ? *slot : NULL;
  UNLOCK();
  return p;
}
static int protocol_isEqual(Protocol *a, Protocol *b) { return a == b || (a && b && !strcmp(a->name, b->name)); }
static int protocol_conformsToProtocol(Protocol *p, Protocol *want) {
  if (!p || !want) return 0;
  p = canonical(p);
  if (protocol_isEqual(p, want)) return 1;
  for (uint64_t i = 0; p->protocols && i < p->protocols->count; i++)
    if (protocol_conformsToProtocol(p->protocols->list[i], want)) return 1;
  return 0;
}
typedef struct { uint64_t count; Protocol *list[]; } ProtocolList;
static int class_conformsToProtocol(ObjcClass *cls, Protocol *want) {  // own protocols only, like Apple's
  if (!cls || !want) return 0;
  realize(cls);
  for (PtrList *p = cls->rt->protocols; p; p = p->next) {
    ProtocolList *l = p->ptr;
    for (uint64_t i = 0; i < l->count; i++)
      if (protocol_conformsToProtocol(l->list[i], want)) return 1;
  }
  return 0;
}
static int class_addProtocol(ObjcClass *cls, Protocol *p) {
  if (!cls || !p || class_conformsToProtocol(cls, p)) return 0;
  ProtocolList *l = malloc(sizeof *l + sizeof p);
  l->count = 1;
  l->list[0] = p;
  LOCK();
  push(&cls->rt->protocols, l);
  UNLOCK();
  return 1;
}
static Protocol **class_copyProtocolList(ObjcClass *cls, unsigned *count) {
  if (count) *count = 0;
  if (!cls) return NULL;
  realize(cls);
  size_t n = 0, k = 0;
  for (PtrList *p = cls->rt->protocols; p; p = p->next) n += ((ProtocolList *)p->ptr)->count;
  if (count) *count = (unsigned)n;
  if (!n) return NULL;
  Protocol **out = calloc(n + 1, sizeof *out);
  for (PtrList *p = cls->rt->protocols; p; p = p->next) {
    ProtocolList *l = p->ptr;
    for (uint64_t i = 0; i < l->count; i++) out[k++] = canonical(l->list[i]);
  }
  return out;
}
static const char *protocol_getName(Protocol *p) { return p ? readable_name(p->name) : NULL; }
typedef struct { SEL name; const char *types; } MethodDesc;
static MethodDesc *protocol_copyMethodDescriptionList(Protocol *p, int required, int instance, unsigned *count) {
  if (count) *count = 0;
  p = canonical(p);
  ListHeader *l = p ? list(p->methods[(required & 1 ? 0 : 2) + (instance & 1 ? 0 : 1)]) : NULL;
  if (!l || !l->count) return NULL;
  bool relative = l->entsize_flags & 0x80000000u;
  MethodDesc *out = calloc(l->count + 1, sizeof *out);
  uint8_t *q = (uint8_t *)(l + 1);
  for (uint32_t i = 0; i < l->count; i++, q += l->entsize_flags & 0xfffc) {
    if (relative) {
      int32_t *r = (int32_t *)q;
      out[i] = (MethodDesc){sel_intern(*(const char **)((uint8_t *)&r[0] + r[0]), false), (const char *)&r[1] + r[1]};
    } else {
      out[i] = (MethodDesc){sel_intern(((Method *)q)->name, false), ((Method *)q)->types};
    }
  }
  if (count) *count = l->count;
  return out;
}
static MethodDesc protocol_getMethodDescription(Protocol *p, SEL sel, int required, int instance) {
  unsigned n;
  MethodDesc *l = protocol_copyMethodDescriptionList(p, required, instance, &n), found = {0};
  for (unsigned i = 0; i < n; i++)
    if (l[i].name == sel) found = l[i];
  free(l);
  p = canonical(p);
  for (uint64_t i = 0; !found.name && p && p->protocols && i < p->protocols->count; i++)
    found = protocol_getMethodDescription(p->protocols->list[i], sel, required, instance);
  return found;
}
// The method's types with class names and block signatures, which the compiler keeps in a table of their own.
static const char *_protocol_getMethodTypeEncoding(Protocol *p, SEL sel, int required, int instance) {
  if (!(p = canonical(p)) || !sel) return NULL;
  int want = (required & 1 ? 0 : 2) + (instance & 1 ? 0 : 1);
  unsigned at = 0, n;
  for (int i = 0; i < want; i++) if (list(p->methods[i])) at += list(p->methods[i])->count;
  MethodDesc *l = protocol_copyMethodDescriptionList(p, required, instance, &n);
  const char *types = NULL;
  for (unsigned i = 0; i < n && !types; i++)
    if (l[i].name == sel) types = p->size >= sizeof *p && p->ext_types ? p->ext_types[at + i] : l[i].types;
  free(l);
  for (uint64_t i = 0; !types && p->protocols && i < p->protocols->count; i++)
    types = _protocol_getMethodTypeEncoding(p->protocols->list[i], sel, required, instance);
  return types;
}
static Protocol **protocol_copyProtocolList(Protocol *p, unsigned *count) {
  p = canonical(p);
  size_t n = p && p->protocols ? p->protocols->count : 0;
  if (count) *count = (unsigned)n;
  if (!n) return NULL;
  Protocol **out = calloc(n + 1, sizeof *out);
  for (size_t i = 0; i < n; i++) out[i] = canonical(p->protocols->list[i]);
  return out;
}
static Protocol **objc_copyProtocolList(unsigned *count) {
  LOCK();
  Protocol **out = calloc(protocols.n + 1, sizeof *out);
  unsigned n = 0;
  for (size_t i = 0; i < protocols.cap; i++) if (protocols.k[i] && protocols.v[i]) out[n++] = protocols.v[i];
  UNLOCK();
  if (count) *count = n;
  return out;
}
static Protocol *objc_allocateProtocol(const char *name) {
  if (!name || objc_getProtocol(name)) return NULL;
  Protocol *p = calloc(1, sizeof *p);
  *p = (Protocol){.isa = cls_Protocol, .name = strdup(name), .size = sizeof *p};
  return p;
}
static void objc_registerProtocol(Protocol *p) {
  if (!p) return;
  LOCK();
  void **slot = map_slot(&protocols, p->name, true);
  if (!*slot) *slot = p;
  UNLOCK();
}
static void protocol_addMethodDescription(Protocol *p, SEL sel, const char *types, int required, int instance) {
  if (!p || !sel || objc_getProtocol(p->name) == p) return;  // only before it is registered
  ListHeader **slot = &p->methods[(required & 1 ? 0 : 2) + (instance & 1 ? 0 : 1)], *l = *slot;
  uint32_t n = l ? l->count : 0;
  l = realloc(l, sizeof *l + (n + 1) * sizeof(Method));
  *l = (ListHeader){sizeof(Method), n + 1};
  ((Method *)(l + 1))[n] = (Method){sel, strdup(types ? types : ""), NULL};
  *slot = l;
}
static void protocol_addProtocol(Protocol *p, Protocol *adopted) {
  if (!p || !adopted || objc_getProtocol(p->name) == p) return;
  uint64_t n = p->protocols ? p->protocols->count : 0;
  p->protocols = realloc(p->protocols, sizeof *p->protocols + (n + 1) * sizeof adopted);
  p->protocols->count = n + 1;
  p->protocols->list[n] = adopted;
}
static Property **protocol_copyPropertyList(Protocol *p, unsigned *count) {
  p = canonical(p);
  PtrList one = {NULL, p ? list(p->properties) : NULL};
  if (count) *count = 0;
  return one.ptr ? copy_properties(&one, count) : NULL;
}

static Property **protocol_copyPropertyList2(Protocol *p, unsigned *count, int required, int instance) {  // optional ones are not recorded
  if (count) *count = 0;
  if (!(p = canonical(p)) || !(required & 1)) return NULL;
  if (instance & 1) return protocol_copyPropertyList(p, count);
  PtrList one = {NULL, p->size > offsetof(Protocol, cproperties) ? list(p->cproperties) : NULL};
  return one.ptr ? copy_properties(&one, count) : NULL;
}
static void protocol_addProperty(Protocol *p, const char *name, const PropertyAttribute *attrs, unsigned n, int required, int instance) {
  if (!p || !name || !(required & 1) || objc_getProtocol(p->name) == p) return;
  ListHeader **slot = instance & 1 ? &p->properties : &p->cproperties, *l = *slot;
  uint32_t k = l ? l->count : 0;
  l = realloc(l, sizeof *l + (k + 1) * sizeof(Property));
  *l = (ListHeader){sizeof(Property), k + 1};
  ((Property *)(l + 1))[k] = (Property){strdup(name), attribute_string(attrs, n)};
  *slot = l;
}

static Property *protocol_getProperty(Protocol *p, const char *name, int required, int instance) {
  if (!(p = canonical(p)) || !name || !(required & 1) || !(instance & 1)) return NULL;  // Apple's lists only these too
  unsigned n;
  Property **l = protocol_copyPropertyList(p, &n), *found = NULL;
  for (unsigned i = 0; i < n && !found; i++) if (!strcmp(l[i]->name, name)) found = l[i];
  free(l);
  for (uint64_t i = 0; !found && p->protocols && i < p->protocols->count; i++)
    found = protocol_getProperty(p->protocols->list[i], name, required, instance);
  return found;
}

static ObjcClass **objc_copyClassList(unsigned *count);
// Classes of an image (its header; NULL is the caller's, -1 those made at run time) that fit all the conditions given.
static void objc_enumerateClasses(const void *image, const char *prefix, Protocol *conforming, ObjcClass *subclassing, void *block) {
  ApxImage *img = NULL;
  const uint8_t *at = image ? image : __builtin_return_address(0);
  for (int i = 0; i < apx_image_count; i++) if (at >= apx_images[i]->base && at < apx_images[i]->base + apx_images[i]->vm_size) img = apx_images[i];
  unsigned n;
  signed char stop = 0;
  ObjcClass **all = objc_copyClassList(&n);
  for (unsigned i = 0; i < n && !stop; i++) {
    ObjcClass *super = all[i];
    if (all[i]->rt->image != img || (prefix && strncmp(class_getName(all[i]), prefix, strlen(prefix)))) continue;
    while (subclassing && super && super != subclassing) super = super->super;
    bool conforms = !conforming;
    for (ObjcClass *c = all[i]; c && !conforms; c = c->super) conforms = class_conformsToProtocol(c, conforming);
    if (super && conforms) ((void (*)(void *, ObjcClass *, signed char *))((ApxBlock *)block)->invoke)(block, all[i], &stop);
  }
  free(all);
}
static int objc_getClassList(ObjcClass **buf, int cap) {
  LOCK();
  int n = 0;
  for (size_t i = 0; i < classes.cap; i++)
    if (classes.k[i] && classes.v[i]) { if (buf && n < cap) buf[n] = classes.v[i]; n++; }
  UNLOCK();
  return n;
}
static ObjcClass **objc_copyClassList(unsigned *count) {
  int n = objc_getClassList(NULL, 0);
  ObjcClass **out = calloc((size_t)n + 1, sizeof *out);
  objc_getClassList(out, n);
  if (count) *count = (unsigned)n;
  return out;
}

typedef signed char (*ImageNamer)(ObjcClass *, const char **);  // Swift's, for a class made at run time from a generic one
static signed char class_image(ObjcClass *cls, const char **out) {
  *out = cls->rt && cls->rt->image ? cls->rt->image->path : NULL;
  if (*out && cls->rt->name && !strcmp(cls->rt->name, "NSObject")) *out = "/usr/lib/libobjc.A.dylib";  // its home, and not one of the app's
  return *out != NULL;
}
static ImageNamer image_namer = class_image;
static void objc_setHook_getImageName(ImageNamer namer, ImageNamer *old) { *old = image_namer; image_namer = namer; }
static const char *class_getImageName(ObjcClass *cls) {
  const char *name;
  return cls && image_namer(cls, &name) ? name : NULL;
}
static const char **objc_copyImageNames(unsigned *count) {
  const char **out = calloc((size_t)apx_image_count + 1, sizeof *out);
  for (int i = 0; i < apx_image_count; i++) out[i] = apx_images[i]->path;
  if (count) *count = (unsigned)apx_image_count;
  return out;
}
static const char **objc_copyClassNamesForImage(const char *path, unsigned *count) {
  ApxImage *img = NULL;
  for (int i = 0; path && i < apx_image_count; i++) if (!strcmp(apx_images[i]->path, path)) img = apx_images[i];
  size_t n = img ? img->classlist.size / 8 : 0;
  if (count) *count = (unsigned)n;
  if (!img) return NULL;
  const char **out = calloc(n + 1, sizeof *out);
  for (size_t i = 0; i < n; i++) out[i] = class_getName(((ObjcClass **)img->classlist.addr)[i]);
  return out;
}

// ---- Objects ----
// Objects of Swift's own classes (RT_NATIVE) come from Swift's allocator and count themselves.
static inline bool is_native(id o) { return (*(ObjcClass **)o)->rt->flags & RT_NATIVE; }
static int asks_native(id o, SEL sel) { return ((int (*)(id, SEL))objc_msgSend)(o, sel) & 1; }
id class_createInstance(ObjcClass *cls, size_t extra) {
  if (!cls) return NULL;
  realize(cls);
  size_t size = ((size_t)cls->rt->instance_size + 7) & ~7ul;
  Header *h = calloc(1, sizeof *h + size + extra);
  if (!h) apx_fail(134, "out of memory allocating %s", class_getName(cls));
  h->rc = 1;
  h->extra = size;
  id obj = h + 1;
  *(ObjcClass **)obj = cls;
  if (cls->rt->flags & RT_HAS_CXX) {
    ObjcClass *chain[64];
    int n = 0;
    for (ObjcClass *c = cls; c && n < 64; c = c->super)
      if (c->rt->cxx_construct) chain[n++] = c;
    while (n--) ((id(*)(id, SEL))chain[n]->rt->cxx_construct)(obj, ".cxx_construct");
  }
  return obj;
}
// An object of the size and alignment that the caller knows: Swift's box for a value (swift/build.py).
id apx_object_create(ObjcClass *cls, size_t size, size_t alignment) {
  realize(cls);
  if (alignment < 16) alignment = 16;
  uint8_t *memory = aligned_alloc(alignment, (alignment + size + alignment - 1) & ~(alignment - 1));
  if (!memory) apx_fail(134, "out of memory allocating %s", class_getName(cls));
  id o = memset(memory, 0, alignment + size) + alignment;
  *HDR(o) = (Header){.rc = 1, .flags = OBJ_ALIGNED, .extra = alignment};
  *(ObjcClass **)o = cls;
  return o;
}
void *apx_extra_bytes(void *obj) { return (uint8_t *)obj + HDR(obj)->extra; }
static void objc_copyWeak(id *dst, id *src);
static id object_copy(id o, size_t extra) {  // bytes, with a retain for each strong ivar and a registration for each weak one
  if (!o) return NULL;
  ObjcClass *cls = *(ObjcClass **)o;
  if (cls->rt->flags & RT_NATIVE) apx_fail(134, "object_copy of a Swift object (class %s) is not supported", class_getName(cls));
  size_t size = HDR(o)->extra;
  Header *h = calloc(1, sizeof *h + size + extra);
  if (!h) return NULL;
  *h = (Header){.rc = 1, .extra = size};
  id copy = memcpy(h + 1, o, size);
  for (ObjcClass *c = cls; c; c = c->super) {
    unsigned n;
    Ivar **l = class_copyIvarList(c, &n);
    for (unsigned i = 0; i < n; i++) {
      id *to = (id *)((uint8_t *)copy + *l[i]->offset);
      int kind = ivar_ownership(o, l[i]);
      if (kind == STRONG && *to) objc_retain(*to);
      if (kind == WEAK) { *to = NULL; objc_copyWeak(to, (id *)((uint8_t *)o + *l[i]->offset)); }
    }
    free(l);
  }
  return copy;
}
static void *object_getIndexedIvars(id o) {
  if (!o) return NULL;
  if (is_meta(*(ObjcClass **)o))  // objc_allocateClassPair's extra bytes
    return is_swift_class(o) ? (uint8_t *)o - ((SwiftClass *)o)->address_point + ((SwiftClass *)o)->size : (uint8_t *)((ObjcClass *)o + 1);
  return (uint8_t *)o + class_getInstanceSize(*(ObjcClass **)o);
}
void apx_class_set_immortal(void *cls) {
  realize(cls);
  ((ObjcClass *)cls)->rt->flags |= RT_IMMORTAL;
}
static inline uint32_t obj_flags(id o) {
  ObjcClass *c = *(ObjcClass **)o;
  if (!c || !c->rt) apx_fail(134, "retain or release of %p, which is not an object (released too often?)", o);
  if (!(c->rt->flags & RT_REALIZED)) realize(c);
  return c->rt->flags;
}

id _objc_rootRetain(id o) {
  if (o && !(obj_flags(o) & RT_IMMORTAL)) atomic_fetch_add_explicit(&HDR(o)->rc, 1, memory_order_relaxed);
  return o;
}
int apx_try_retain(id o) {
  uint32_t f = obj_flags(o);
  if (f & RT_IMMORTAL) return 1;
  if (f & RT_NATIVE) { SELECTOR(s, "_tryRetain"); return asks_native(o, s); }
  if (atomic_load(&HDR(o)->flags) & OBJ_DEALLOCATING) return 0;
  uint32_t rc = atomic_load(&HDR(o)->rc);
  while (rc)
    if (atomic_compare_exchange_weak(&HDR(o)->rc, &rc, rc + 1)) return 1;
  return 0;
}
static void block_dispose(ApxBlock *b);
void _objc_rootRelease(id o) {
  if (!o) return;
  uint32_t f = obj_flags(o);
  if (f & RT_IMMORTAL) return;
  Header *h = HDR(o);
  if (atomic_fetch_sub_explicit(&h->rc, 1, memory_order_acq_rel) != 1) return;
  if (atomic_fetch_or(&h->flags, OBJ_DEALLOCATING) & OBJ_DEALLOCATING) return;  // balanced retain/release in dealloc
  if (f & RT_BLOCK) { block_dispose(o); return; }
  SELECTOR(s_dealloc, "dealloc");
  ((void (*)(id, SEL))objc_msgSend)(o, s_dealloc);
}
id objc_retain(id o) {
  if (!o) return NULL;
  if (obj_flags(o) & RT_CUSTOM_RR) { SELECTOR(s, "retain"); return ((id(*)(id, SEL))objc_msgSend)(o, s); }
  return _objc_rootRetain(o);
}
void objc_release(id o) {
  if (!o) return;
  if (obj_flags(o) & RT_CUSTOM_RR) { SELECTOR(s, "release"); ((void (*)(id, SEL))objc_msgSend)(o, s); return; }
  _objc_rootRelease(o);
}
static uintptr_t _objc_rootRetainCount(id o) { return obj_flags(o) & RT_IMMORTAL ? (uintptr_t)-1 : HDR(o)->rc; }

// ---- Autorelease pools ----
static __thread struct { id *v; size_t n, cap; } pool;
static pthread_key_t pool_key;  // set in a thread that has a pool, whose end empties it
static void pool_add(id o) {
  if (!pool.v) pthread_setspecific(pool_key, &pool);
  if (pool.n == pool.cap) pool.v = realloc(pool.v, (pool.cap = pool.cap ? pool.cap * 2 : 256) * sizeof(id));
  pool.v[pool.n++] = o;
}
void *objc_autoreleasePoolPush(void) { pool_add(NULL); return (void *)pool.n; }
void objc_autoreleasePoolPop(void *token) {
  size_t to = (size_t)token;
  if (!to) return;
  while (pool.n >= to) {  // releasing may autorelease more
    id o = pool.v[--pool.n];
    if (o) objc_release(o);
  }
}
void apx_autorelease_thread_exit(void) { objc_autoreleasePoolPop((void *)1); free(pool.v); pool.v = NULL; pool.cap = 0; }
// An object in its dealloc is gone before a pool empties. Subviews ask one for their superview then: Apple's getters return
// it as it is, ours, which are compiled with ARC, retain and autorelease it for callers without ARC.
id _objc_rootAutorelease(id o) {
  uint32_t f = o ? obj_flags(o) : RT_IMMORTAL;
  if (!(f & RT_IMMORTAL) && (f & RT_NATIVE || !(atomic_load(&HDR(o)->flags) & OBJ_DEALLOCATING))) pool_add(o);
  return o;
}
id objc_autorelease(id o) {
  if (!o) return NULL;
  if (obj_flags(o) & RT_CUSTOM_RR) { SELECTOR(s, "autorelease"); return ((id(*)(id, SEL))objc_msgSend)(o, s); }
  return _objc_rootAutorelease(o);
}
static id objc_retainAutorelease(id o) { return objc_autorelease(objc_retain(o)); }

// A method that returns an object to an ARC caller hands over its reference instead of going through the pool, so the object
// dies when the caller lets go of it, and a loop does not collect garbage. The caller says that it takes part in the code
// after its call: Apple's marker, `mov x29, x29`, or for iOS 16 and later a call of objc_claimAutoreleasedReturnValue.
static __thread id handed;
static id objc_retainAutoreleasedReturnValue(id o) {
  id was = handed;
  handed = NULL;
  return o && was == o ? o : objc_retain(o);
}
static id objc_claimAutoreleasedReturnValue(id o) { __asm__(""); return objc_retainAutoreleasedReturnValue(o); }  // an address of its own
static id objc_unsafeClaimAutoreleasedReturnValue(id o) {
  if (o && handed == o) { handed = NULL; objc_release(o); }
  return o;
}
static bool caller_claims(const uint32_t *pc) {
  if (*pc == 0xaa1d03fd) return true;
  if (*pc >> 26 != 0x25) return false;  // bl to the import's stub: adrp x16, page; ldr x16, [x16, offset]; br x16
  const uint32_t *stub = pc + ((int32_t)(*pc << 6) >> 6);
  if ((stub[0] & 0x9f00001f) != 0x90000010 || (stub[1] & 0xffc003ff) != 0xf9400210 || stub[2] != 0xd61f0200) return false;
  int64_t page = (int32_t)((stub[0] >> 5 & 0x7ffff) << 13 | (stub[0] >> 29 & 3) << 11) >> 11;
  void **slot = (void **)((((uintptr_t)stub >> 12) + (uintptr_t)page) << 12) + (stub[1] >> 10 & 0xfff);
  return *slot == (void *)objc_claimAutoreleasedReturnValue;
}
static id hand_over(id o, const void *caller) {
  if (!o || !caller_claims(caller)) return objc_autorelease(o);
  return handed = o;
}
static id objc_autoreleaseReturnValue(id o) { return hand_over(o, __builtin_return_address(0)); }
static id objc_retainAutoreleaseReturnValue(id o) { return hand_over(objc_retain(o), __builtin_return_address(0)); }

static void objc_storeStrong(id *loc, id o) {
  id old = *loc;
  if (old == o) return;
  objc_retain(o);
  *loc = o;
  objc_release(old);
}

// ---- Weak references: object -> its locations ----
typedef struct WeakEntry { struct WeakEntry *next; id obj; id **locs; size_t n, cap; } WeakEntry;
#define WEAK_BUCKETS 4096
static WeakEntry *weak_table[WEAK_BUCKETS];
static pthread_mutex_t weak_lock = PTHREAD_RECURSIVE_MUTEX_INITIALIZER_NP;  // a class that is asked with it held may use weak references itself
static WeakEntry **weak_find(id o) {
  WeakEntry **p = &weak_table[((uintptr_t)o >> 4) % WEAK_BUCKETS];
  while (*p && (*p)->obj != o) p = &(*p)->next;
  return p;
}
static void weak_unregister(id o, id *loc) {
  WeakEntry *e = o ? *weak_find(o) : NULL;
  for (size_t i = 0; e && i < e->n; i++)
    if (e->locs[i] == loc) { e->locs[i] = e->locs[--e->n]; return; }
}
static id weak_register(id o, id *loc, bool or_nil) {  // weak_lock held; returns what to store
  if (!o) return NULL;
  if (obj_flags(o) & RT_IMMORTAL) return o;
  bool native = is_native(o), dying;
  if (native) { SELECTOR(s, "allowsWeakReference"); dying = !asks_native(o, s); }
  else dying = (atomic_load(&HDR(o)->flags) & OBJ_DEALLOCATING) || !atomic_load(&HDR(o)->rc);
  if (!dying && !native && obj_flags(o) & RT_CUSTOM_RR) {
    SELECTOR(s, "allowsWeakReference");
    if (!class_respondsToSelector(*(ObjcClass **)o, s)) return NULL;  // a root class of the app's own
    dying = !asks_native(o, s);
  }
  if (dying) {
    if (or_nil) return NULL;
    apx_fail(134, "Cannot form weak reference to instance (%p) of class %s. It is possible that this object was over-released, or is in the process of deallocation.", o, class_getName(*(ObjcClass **)o));
  }
  WeakEntry **p = weak_find(o);
  if (!*p) { *p = calloc(1, sizeof **p); (*p)->obj = o; }
  WeakEntry *e = *p;
  if (e->n == e->cap) e->locs = realloc(e->locs, (e->cap = e->cap ? e->cap * 2 : 4) * sizeof *e->locs);
  e->locs[e->n++] = loc;
  if (native) { SELECTOR(s, "_setWeaklyReferenced"); ((void (*)(id, SEL))objc_msgSend)(o, s); }
  else atomic_fetch_or(&HDR(o)->flags, OBJ_WEAK);
  return o;
}
static id store_weak(id *loc, id o, bool or_nil) {
  pthread_mutex_lock(&weak_lock);
  weak_unregister(*loc, loc);
  o = *loc = weak_register(o, loc, or_nil);
  pthread_mutex_unlock(&weak_lock);
  return o;
}
static id objc_storeWeak(id *loc, id o) { return store_weak(loc, o, false); }
static id objc_storeWeakOrNil(id *loc, id o) { return store_weak(loc, o, true); }
static id objc_initWeak(id *loc, id o) { *loc = NULL; return store_weak(loc, o, false); }
static id objc_initWeakOrNil(id *loc, id o) { *loc = NULL; return store_weak(loc, o, true); }
static void objc_destroyWeak(id *loc) { objc_storeWeak(loc, NULL); }
static id objc_loadWeakRetained(id *loc) {
  pthread_mutex_lock(&weak_lock);
  id o = *loc;
  // A class that counts its references itself is asked, as it is told of the release that follows.
  if (o && obj_flags(o) & RT_CUSTOM_RR && !is_native(o)) { SELECTOR(s, "retainWeakReference"); if (!class_respondsToSelector(*(ObjcClass **)o, s) || !asks_native(o, s)) o = NULL; }
  else if (o && !apx_try_retain(o)) o = NULL;
  pthread_mutex_unlock(&weak_lock);
  return o;
}
static id objc_loadWeak(id *loc) { return objc_autorelease(objc_loadWeakRetained(loc)); }
static void objc_copyWeak(id *dst, id *src) {
  id o = objc_loadWeakRetained(src);
  objc_initWeak(dst, o);
  objc_release(o);
}
static void objc_moveWeak(id *dst, id *src) { objc_copyWeak(dst, src); objc_destroyWeak(src); }
static void weak_clear(id o) {
  pthread_mutex_lock(&weak_lock);
  WeakEntry **p = weak_find(o), *e = *p;
  if (e) {
    for (size_t i = 0; i < e->n; i++) *e->locs[i] = NULL;
    *p = e->next;
    free(e->locs);
    free(e);
  }
  pthread_mutex_unlock(&weak_lock);
}

// ---- Associated objects ----
typedef struct Assoc { struct Assoc *next; id obj; const void *key; id value; uintptr_t policy; } Assoc;
static Assoc *assoc_table[WEAK_BUCKETS];
static pthread_mutex_t assoc_lock = PTHREAD_MUTEX_INITIALIZER;
static void objc_setAssociatedObject(id o, const void *key, id value, uintptr_t policy) {
  if (!o) return;
  if (value && obj_flags(o) & RT_NO_ASSOC)
    apx_fail(134, "objc_setAssociatedObject called on instance (%p) of class %s which does not allow associated objects", o, class_getName(object_getClass(o)));
  if (value && (policy & 0xff) == 3) { SELECTOR(s_copy, "copy"); value = ((id(*)(id, SEL))objc_msgSend)(value, s_copy); }
  else if (value && (policy & 0xff) == 1) objc_retain(value);
  id old = NULL;
  uintptr_t old_policy = 0;
  pthread_mutex_lock(&assoc_lock);
  Assoc **p = &assoc_table[((uintptr_t)o >> 4) % WEAK_BUCKETS];
  while (*p && ((*p)->obj != o || (*p)->key != key)) p = &(*p)->next;
  if (*p) {
    old = (*p)->value;
    old_policy = (*p)->policy;
    if (value) { (*p)->value = value; (*p)->policy = policy; }
    else { Assoc *gone = *p; *p = gone->next; free(gone); }
  } else if (value) {
    *p = malloc(sizeof **p);
    **p = (Assoc){NULL, o, key, value, policy};
    uint32_t f = obj_flags(o);
    if (f & RT_NATIVE) { SELECTOR(s, "_noteAssociatedObjects"); ((void (*)(id, SEL))objc_msgSend)(o, s); }
    else if (!(f & RT_IMMORTAL)) atomic_fetch_or(&HDR(o)->flags, OBJ_ASSOC);
  }
  pthread_mutex_unlock(&assoc_lock);
  if (old && (old_policy & 1)) objc_release(old);
}
static id objc_getAssociatedObject(id o, const void *key) {
  if (!o) return NULL;
  pthread_mutex_lock(&assoc_lock);
  Assoc *a = assoc_table[((uintptr_t)o >> 4) % WEAK_BUCKETS];
  while (a && (a->obj != o || a->key != key)) a = a->next;
  id v = a ? a->value : NULL;
  bool retained = a && (a->policy & 1) && (a->policy & 0x300);  // of the atomic policies only, like Apple's
  if (retained) objc_retain(v);
  pthread_mutex_unlock(&assoc_lock);
  return retained ? objc_autorelease(v) : v;
}
static void objc_removeAssociatedObjects(id o) {
  for (;;) {
    pthread_mutex_lock(&assoc_lock);
    Assoc **p = &assoc_table[((uintptr_t)o >> 4) % WEAK_BUCKETS], *a;
    while (*p && (*p)->obj != o) p = &(*p)->next;
    if ((a = *p)) *p = a->next;
    pthread_mutex_unlock(&assoc_lock);
    if (!a) return;
    if (a->policy & 1) objc_release(a->value);
    free(a);
  }
}

void *objc_destructInstance(id o) {
  if (!o) return NULL;
  for (ObjcClass *c = *(ObjcClass **)o; c; c = c->super)
    if (c->rt->cxx_destruct) ((void (*)(id, SEL))c->rt->cxx_destruct)(o, ".cxx_destruct");
  uint32_t f = is_native(o) ? OBJ_ASSOC | OBJ_WEAK : atomic_load(&HDR(o)->flags);
  if (f & OBJ_ASSOC) objc_removeAssociatedObjects(o);
  if (f & OBJ_WEAK) weak_clear(o);
  return o;
}
id object_dispose(id o) {
  if (!o) return NULL;
  objc_destructInstance(o);
  uint32_t f = atomic_load(&HDR(o)->flags);
  *(ObjcClass **)o = NULL;  // a later message fails with a clear report instead of running on freed memory
  free(f & OBJ_ALIGNED ? (uint8_t *)o - HDR(o)->extra : (uint8_t *)HDR(o));
  return NULL;
}
void _objc_rootDealloc(id o) { object_dispose(o); }

// ---- Blocks ----
enum { BLOCK_HAS_COPY_DISPOSE = 1 << 25, BLOCK_IS_GLOBAL = 1 << 28 };
typedef struct { uintptr_t reserved, size; void (*copy)(void *, const void *); void (*dispose)(const void *); } BlockDesc;
void *_Block_copy(const void *block) {
  const ApxBlock *b = block;
  if (!b || (b->flags & BLOCK_IS_GLOBAL)) return (void *)b;
  if (b->isa == &_NSConcreteMallocBlock) return _objc_rootRetain((id)b);
  BlockDesc *d = b->descriptor;
  Header *h = malloc(sizeof *h + d->size);
  *h = (Header){.rc = 1};
  ApxBlock *n = (ApxBlock *)(h + 1);
  memcpy(n, b, d->size);
  n->isa = &_NSConcreteMallocBlock;
  if (b->flags & BLOCK_HAS_COPY_DISPOSE) d->copy(n, b);
  return n;
}
static void block_dispose(ApxBlock *b) {
  if (b->flags & BLOCK_HAS_COPY_DISPOSE) ((BlockDesc *)b->descriptor)->dispose(b);
  if (atomic_load(&HDR(b)->flags) & OBJ_WEAK) weak_clear(b);
  if (atomic_load(&HDR(b)->flags) & OBJ_ASSOC) objc_removeAssociatedObjects(b);
  free(HDR(b));
}
void _Block_release(const void *block) {
  if (block && ((ApxBlock *)block)->isa == &_NSConcreteMallocBlock) _objc_rootRelease((id)block);
}
static const char *_Block_signature(const void *block) {
  const ApxBlock *b = block;
  if (!b || !(b->flags & (1 << 30))) return NULL;
  void **d = (void **)b->descriptor;
  return d[(b->flags & BLOCK_HAS_COPY_DISPOSE) ? 4 : 2];
}
typedef struct Byref { void *isa; struct Byref *forwarding; int32_t flags; uint32_t size; void (*keep)(struct Byref *, struct Byref *); void (*destroy)(struct Byref *); } Byref;
enum { BYREF_COUNT = 0xffffff };  // Apple counts in 16 bits and lets a full count leak; bits 16 to 23 are free
enum { FIELD_OBJECT = 3, FIELD_BLOCK = 7, FIELD_BYREF = 8, FIELD_WEAK = 16, BYREF_CALLER = 128 };
static void _Block_object_assign(void *dst, const void *src, int flags) {
  void **d = dst;
  switch (flags & (BYREF_CALLER | FIELD_WEAK | FIELD_BYREF | 7)) {
    case FIELD_OBJECT: *d = objc_retain((id)src); break;
    case FIELD_BLOCK: *d = _Block_copy(src); break;
    case FIELD_BYREF:
    case FIELD_BYREF | FIELD_WEAK: {
      Byref *s = (Byref *)src;
      if (s->forwarding == s && !(s->flags & (1 << 24))) {  // still on the stack: move it; the count is in reserved flag bits
        Byref *n = malloc(s->size);
        memcpy(n, s, s->size);
        n->flags = (s->flags & ~BYREF_COUNT) | (1 << 24) | 4;  // two references, counted by twos
        n->forwarding = s->forwarding = n;
        if (s->flags & BLOCK_HAS_COPY_DISPOSE) n->keep(n, s);
        *d = n;
      } else {
        atomic_fetch_add((_Atomic int32_t *)&s->forwarding->flags, 2);
        *d = s->forwarding;
      }
      break;
    }
    default: *d = (void *)src; break;  // __block variables in MRC code are not retained
  }
}
static void _Block_object_dispose(const void *obj, int flags) {
  switch (flags & (BYREF_CALLER | FIELD_WEAK | FIELD_BYREF | 7)) {
    case FIELD_OBJECT: objc_release((id)obj); break;
    case FIELD_BLOCK: _Block_release(obj); break;
    case FIELD_BYREF:
    case FIELD_BYREF | FIELD_WEAK: {
      Byref *b = ((Byref *)obj)->forwarding;
      if (!(b->flags & (1 << 24))) break;
      if ((atomic_fetch_sub((_Atomic int32_t *)&b->flags, 2) & BYREF_COUNT) == 2) {
        if (b->flags & BLOCK_HAS_COPY_DISPOSE) b->destroy(b);
        free(b);
      }
      break;
    }
  }
}
static void *imp_implementationWithBlock(void *b) { return apx_thunk_block(_Block_copy(b)); }
static void *imp_getBlock(void *imp) { return apx_thunk_block_get(imp); }
static int imp_removeBlock(void *imp) {
  void *b = apx_thunk_block_take(imp);
  _Block_release(b);
  return b != NULL;
}

// ---- What ARC and the compiler call ----
static id objc_alloc(ObjcClass *c) {
  if (!c) return NULL;
  SELECTOR(s, "alloc");
  return ((id(*)(id, SEL))objc_msgSend)((id)c, s);
}
static id objc_allocWithZone(ObjcClass *c) {  // what [self allocWithZone:nil] compiles to, also in an override of +alloc
  if (!c) return NULL;
  SELECTOR(s, "allocWithZone:");
  if (!class_respondsToSelector(c->isa, s)) return objc_alloc(c);
  return ((id(*)(id, SEL, void *))objc_msgSend)((id)c, s, NULL);
}
static id objc_alloc_init(ObjcClass *c) {
  SELECTOR(s, "init");
  return ((id(*)(id, SEL))objc_msgSend)(objc_alloc(c), s);
}
static id objc_opt_new(ObjcClass *c) {
  SELECTOR(s, "new");
  return c ? ((id(*)(id, SEL))objc_msgSend)((id)c, s) : NULL;
}
static id objc_opt_class(id o) {
  SELECTOR(s, "class");
  return ((id(*)(id, SEL))objc_msgSend)(o, s);
}
static id objc_opt_self(id o) {  // Swift asks this of a class to have it initialized
  if (!o || !is_meta(*(ObjcClass **)o) || ((ObjcClass *)o)->rt->flags & RT_INITED) return o;
  SELECTOR(s, "self");
  return ((id(*)(id, SEL))objc_msgSend)(o, s);
}
// A class that Swift lays out at run time is referred to by a stub {1, function that makes the class}: the 1 where a class has
// its isa. A reference in compiled code has bit 0 set too. Categories that name the stub wait here for the class.
static bool is_stub(const void *cls) { return cls && (((uintptr_t)cls & 1) || (*(const uintptr_t *)cls >= 1 && *(const uintptr_t *)cls < 16)); }
typedef struct Stub { struct Stub *next; void *stub; ObjcClass *cls; PtrList *categories; } Stub;
static Stub *stubs;
static Stub *stub_entry(void *stub) {
  for (Stub *s = stubs; s; s = s->next) if (s->stub == stub) return s;
  Stub *s = calloc(1, sizeof *s);
  *s = (Stub){stubs, stub, NULL, NULL};
  return stubs = s;
}
static ObjcClass *stub_class(void *tagged) {
  ObjcClass **stub = (ObjcClass **)((uintptr_t)tagged & ~1ul);
  ObjcClass *cls = ((ObjcClass *(*)(void *, void *))stub[1])(stub, NULL);
  realize(cls);
  return cls;
}
static ObjcClass *objc_loadClassref(ObjcClass **ref) {
  ObjcClass *cls = __atomic_load_n(ref, __ATOMIC_ACQUIRE);
  if (!((uintptr_t)cls & 1)) return cls;
  cls = stub_class(cls);
  __atomic_store_n(ref, cls, __ATOMIC_RELEASE);
  return cls;
}
static int objc_isUniquelyReferenced(id o) { return o && !(obj_flags(o) & (RT_IMMORTAL | RT_CUSTOM_RR)) && atomic_load(&HDR(o)->rc) == 1; }
static int objc_opt_respondsToSelector(id o, SEL sel) {
  SELECTOR(s, "respondsToSelector:");
  return o ? ((int (*)(id, SEL, SEL))objc_msgSend)(o, s, sel) & 1 : 0;
}
static int objc_opt_isKindOfClass(id o, ObjcClass *c) {
  SELECTOR(s, "isKindOfClass:");
  return o ? ((int (*)(id, SEL, ObjcClass *))objc_msgSend)(o, s, c) & 1 : 0;
}
static pthread_mutex_t atomic_lock = PTHREAD_MUTEX_INITIALIZER;
static id objc_getProperty(id self, SEL cmd, ptrdiff_t off, int atomic) {
  (void)cmd;
  if (!self) return NULL;
  id *slot = (id *)((uint8_t *)self + off);
  if (!atomic) return *slot;
  pthread_mutex_lock(&atomic_lock);
  id v = objc_retain(*slot);
  pthread_mutex_unlock(&atomic_lock);
  return hand_over(v, __builtin_return_address(0));  // the getter's caller: a getter ends in a jump here
}
static void set_property(id self, ptrdiff_t off, id v, bool copy) {
  if (!self) return;
  if (copy && v) { SELECTOR(s, "copy"); v = ((id(*)(id, SEL))objc_msgSend)(v, s); }
  else objc_retain(v);
  pthread_mutex_lock(&atomic_lock);
  id *slot = (id *)((uint8_t *)self + off), old = *slot;
  *slot = v;
  pthread_mutex_unlock(&atomic_lock);
  objc_release(old);
}
static void objc_setProperty(id self, SEL cmd, ptrdiff_t off, id v, int atomic, signed char copy) {
  (void)cmd; (void)atomic;
  if (copy == 2 && v) {  // MUTABLE_COPY
    SELECTOR(s, "mutableCopy");
    v = ((id(*)(id, SEL))objc_msgSend)(v, s);
    set_property(self, off, v, false);
    objc_release(v);
    return;
  }
  set_property(self, off, v, copy != 0);
}
static void objc_setProperty_atomic(id self, SEL cmd, id v, ptrdiff_t off) { (void)cmd; set_property(self, off, v, false); }
static void objc_setProperty_atomic_copy(id self, SEL cmd, id v, ptrdiff_t off) { (void)cmd; set_property(self, off, v, true); }
static void objc_copyStruct(void *dst, const void *src, ptrdiff_t size, int atomic, int strong) {
  (void)atomic; (void)strong;
  pthread_mutex_lock(&atomic_lock);
  memmove(dst, src, (size_t)size);
  pthread_mutex_unlock(&atomic_lock);
}
static void objc_copyCppObjectAtomic(void *dst, const void *src, void (*copy)(void *, const void *)) {
  pthread_mutex_lock(&atomic_lock);
  copy(dst, src);
  pthread_mutex_unlock(&atomic_lock);
}
// Foundation sets the handler, which throws NSGenericException.
static void (*mutation_handler)(id);
static void objc_setEnumerationMutationHandler(void (*h)(id)) { mutation_handler = h; }
static void objc_enumerationMutation(id o) {
  if (mutation_handler) mutation_handler(o);
  apx_fail(134, "a collection of class %s was changed while it was enumerated", object_getClassName(o));
}

typedef struct SyncEntry { struct SyncEntry *next; id obj; int users; pthread_mutex_t m; } SyncEntry;
static SyncEntry *sync_table[256];
static pthread_mutex_t sync_lock = PTHREAD_MUTEX_INITIALIZER;
static int objc_sync_enter(id o) {
  if (!o) return 0;
  pthread_mutex_lock(&sync_lock);
  SyncEntry **p = &sync_table[((uintptr_t)o >> 4) % 256];
  while (*p && (*p)->obj != o) p = &(*p)->next;
  if (!*p) {
    *p = calloc(1, sizeof **p);
    (*p)->obj = o;
    pthread_mutexattr_t a;
    pthread_mutexattr_init(&a);
    pthread_mutexattr_settype(&a, PTHREAD_MUTEX_RECURSIVE);
    pthread_mutex_init(&(*p)->m, &a);
  }
  SyncEntry *e = *p;
  e->users++;
  pthread_mutex_unlock(&sync_lock);
  return pthread_mutex_lock(&e->m);
}
static int objc_sync_exit(id o) {
  if (!o) return 0;
  pthread_mutex_lock(&sync_lock);
  SyncEntry **p = &sync_table[((uintptr_t)o >> 4) % 256];
  while (*p && (*p)->obj != o) p = &(*p)->next;
  SyncEntry *e = *p;
  int rc = e ? pthread_mutex_unlock(&e->m) : -1;
  if (e && !rc && --e->users == 0) { *p = e->next; pthread_mutex_destroy(&e->m); free(e); }
  pthread_mutex_unlock(&sync_lock);
  return rc;
}

// ---- Images ----
static void add_class(ObjcClass *cls, ApxImage *img) {
  ClassRO *ro = (ClassRO *)(cls->data & ~7ul);
  ObjcClass *meta = cls->isa;
  // An app for iOS 12.1 and older marks its Swift classes by the bit of the Swift that such a system knew. One of today's Swift says
  // so by a 0 in its own flags, and gets the bit that the libraries look for (ClassFlags::IsSwiftPreStableABI).
  if ((cls->data & 3) == 1 && !(((SwiftClass *)cls)->flags & 1)) cls->data ^= 3;
  const char *name = readable_name(ro->name);
  make_rt(cls, name, false)->ro = ro;
  cls->rt->image = img;
  ClassRT *mrt = make_rt(meta, name, true);
  mrt->ro = (ClassRO *)(meta->data & ~7ul);
  mrt->nonmeta = cls;
  mrt->image = img;
  if (!ro->name || apx_missing_at(cls->super)) return;  // the latter is not found by name, as on a system without its superclass
  void **slot = map_slot(&classes, ro->name, true);
  if (*slot) {
    char line[400];
    snprintf(line, sizeof line, "class %s is implemented in both %s and %s; the first is used by name", ro->name,
             ((ObjcClass *)*slot)->rt->image ? ((ObjcClass *)*slot)->rt->image->name : "?", img->name);
    apx_log(line);
  } else {
    *slot = cls;
  }
}

// Registers a class that is laid out as the compiler does it. ARCLite, which is in every app for iOS 8 and older, takes a
// system without this function for an old one and replaces methods of it, such as -[NSManagedObject init], which is NSObject's.
// The categories that waited for a class: `at` is its stub, or the class itself where Swift registers it when it is first used.
static Stub *attach_waiting(ObjcClass *cls, void *at) {
  Stub *s = stub_entry(at);
  for (PtrList *p = s->categories; p; p = p->next) { attach_category(cls, p->ptr); attach_category(cls->isa, p->ptr); }
  s->categories = NULL;
  return s;
}

static ObjcClass *objc_readClassPair(ObjcClass *cls, const uint32_t *info) {
  (void)info;
  if (!cls || !cls->isa || (cls->super && !cls->super->rt)) return NULL;
  LOCK();
  const char *name = ((ClassRO *)(cls->data & ~7ul))->name;
  bool taken = name && objc_lookUpClass(name);
  if (!taken) {
    add_class(cls, NULL);
    attach_waiting(cls, cls);
    realize(cls);
  }
  UNLOCK();
  return taken ? NULL : cls;
}

// Swift has laid the class out: it may be one of an image, or new and known elsewhere by its stub.
static ObjcClass *_objc_realizeClassFromSwift(ObjcClass *cls, void *previously) {
  if (!cls) return NULL;
  if (cls->super) realize(cls->super);
  LOCK();
  if (!cls->rt) {
    add_class(cls, NULL);
    attach_waiting(cls, cls);
  }
  if (previously && previously != cls) attach_waiting(cls, (void *)((uintptr_t)previously & ~1ul))->cls = cls;
  realize_now(cls);
  UNLOCK();
  return cls;
}

void apx_objc_add_image(ApxImage *img) {
  LOCK();
  SEL *sels = (SEL *)img->selrefs.addr;
  if (!selectors.cap) {  // the frameworks: they have most of the names, and to grow is to hash them all again
    size_t cap = 1024;
    while (cap * 3 < img->selrefs.size / 8 * 5) cap *= 2;
    map_resize(&selectors, cap);
  }
  for (size_t i = 0; i < img->selrefs.size / 8; i++) sels[i] = sel_intern(sels[i], false);
  ObjcClass **cl = (ObjcClass **)img->classlist.addr;
  size_t classes_n = img->classlist.size / 8;
  for (size_t i = 0; i < classes_n; i++) add_class(cl[i], img);
  // __ARCLite__, which Xcode linked into every app that supported old systems, is only in the list of those with +load.
  ObjcClass **nl = (ObjcClass **)img->nlclslist.addr;
  for (size_t i = 0; i < img->nlclslist.size / 8; i++) {
    size_t k = 0;
    while (k < classes_n && cl[k] != nl[i]) k++;
    if (k == classes_n) add_class(nl[i], img);
  }
  if (!cls_NSObject && (cls_NSObject = objc_lookUpClass("NSObject"))) {
    cls_Protocol = objc_lookUpClass("Protocol");
    if (cls_Protocol) apx_class_set_immortal(cls_Protocol);  // the compiler's have no header to count in
    ObjcClass *base = objc_lookUpClass("NSBlock");
    ObjcClass *b[3] = {&_NSConcreteStackBlock, &_NSConcreteGlobalBlock, &_NSConcreteMallocBlock};
    static const char *const names[3] = {"__NSStackBlock__", "__NSGlobalBlock__", "__NSMallocBlock__"};
    for (int i = 0; i < 3; i++) {
      init_pair(b[i], &block_metas[i], base ? base : cls_NSObject, names[i]);
      objc_registerClassPair(b[i]);
      b[i]->rt->flags |= RT_BLOCK | (i < 2 ? RT_IMMORTAL : 0);
      b[i]->rt->flags &= ~(uint32_t)RT_CUSTOM_RR;
    }
    for (size_t i = 0; i < missing_classes.cap; i++) {
      ObjcClass *m = missing_classes.k[i] ? missing_classes.v[i] : NULL;
      if (m) stand_in_place(m);
    }
  }
  Protocol **pl = (Protocol **)img->protolist.addr;
  for (size_t i = 0; i < img->protolist.size / 8; i++) {
    pl[i]->isa = cls_Protocol;
    void **slot = map_slot(&protocols, pl[i]->name, true);
    if (!*slot) *slot = pl[i];
  }
  Protocol **pr = (Protocol **)img->protorefs.addr;
  for (size_t i = 0; i < img->protorefs.size / 8; i++) pr[i] = canonical(pr[i]);
  bool cprops = img->imageinfo.size >= 8 && ((uint32_t *)img->imageinfo.addr)[1] & 64;
  ApxSect cats[2] = {img->catlist, img->catlist2};
  for (int k = 0; k < 2; k++) {
    Category **c = (Category **)cats[k].addr;
    for (size_t i = 0; i < cats[k].size / 8; i++) {
      void *tagged = (uint8_t *)c[i] + (cprops ? CLASS_PROPERTIES : 0);
      if (apx_missing_at(c[i]->cls)) continue;
      if (is_stub(c[i]->cls)) {
        Stub *s = stub_entry((void *)((uintptr_t)c[i]->cls & ~1ul));
        if (!s->cls) { append(&s->categories, tagged); continue; }
        attach_category(s->cls, tagged);
        attach_category(s->cls->isa, tagged);
        continue;
      }
      if (!c[i]->cls) continue;  // on a weakly linked class that is absent
      if (!c[i]->cls->rt) { append(&stub_entry(c[i]->cls)->categories, tagged); continue; }
      attach_category(c[i]->cls, tagged);
      attach_category(c[i]->cls->isa, tagged);
    }
  }
  images_added++;
  int told = load_image_funcs_n;
  UNLOCK();
  for (int i = 0; i < told; i++) load_image_funcs[i](img->text);
}

static void load_class(ObjcClass *cls) {
  if (!cls || !cls->rt || (cls->rt->flags & RT_LOADED)) return;
  load_class(cls->super);
  cls->rt->flags |= RT_LOADED;
  realize(cls);
  // The class's own +load, not a category's: those run after all classes', from their own lists.
  ListHeader *l = cls->isa->rt->ro ? list(cls->isa->rt->ro->methods) : NULL;
  if (!l) return;
  MethodList *ml = cls->isa->rt->methods, *last = NULL;
  for (; ml; ml = ml->next) last = ml;
  SEL s = sel_registerName("load");
  for (uint32_t i = 0; last && i < last->count; i++)
    if (last->m[i].name == s) ((void (*)(id, SEL))last->m[i].imp)((id)cls, s);
}
void apx_objc_run_loads(ApxImage *img) {
  void *p = objc_autoreleasePoolPush();
  ObjcClass **cl = (ObjcClass **)img->nlclslist.addr;
  for (size_t i = 0; i < img->nlclslist.size / 8; i++) load_class(cl[i]);
  Category **c = (Category **)img->nlcatlist.addr;
  SEL s = sel_registerName("load");
  for (size_t i = 0; i < img->nlcatlist.size / 8; i++) {
    ListHeader *l = list(c[i]->cmethods);
    if (!l || !c[i]->cls || (uintptr_t)c[i]->cls & 1 || !c[i]->cls->rt) continue;
    ObjcClass tmp = {0};  // reads the list with add_methods
    ClassRT rt = {0};
    tmp.rt = &rt;
    add_methods(&tmp, l);
    for (uint32_t k = 0; rt.methods && k < rt.methods->count; k++)
      if (rt.methods->m[k].name == s) ((void (*)(id, SEL))rt.methods->m[k].imp)((id)c[i]->cls, s);
    free(rt.methods);
  }
  objc_autoreleasePoolPop(p);
}

void apx_objc_init(void) {
  pthread_mutexattr_t a;
  pthread_mutexattr_init(&a);
  pthread_mutexattr_settype(&a, PTHREAD_MUTEX_RECURSIVE);
  pthread_mutex_init(&rt_lock, &a);
  pthread_key_create(&pool_key, (void (*)(void *))apx_autorelease_thread_exit);  // before the app's: none of them is 0
}

static const uint64_t isa_class_mask = ~7ull;  // for code that reads an isa itself: here it is the class, without other bits
extern void objc_msgSendSuper(void), objc_msgSendSuper2(void);
#define RR(n) extern void objc_retain_x##n(void), objc_release_x##n(void);
RR(0) RR(1) RR(2) RR(3) RR(4) RR(5) RR(6) RR(7) RR(8) RR(9) RR(10) RR(11) RR(12) RR(13) RR(14) RR(15)
RR(19) RR(20) RR(21) RR(22) RR(23) RR(24) RR(25) RR(26) RR(27) RR(28)
#undef RR

const ApxSym apx_syms_objc[] = {
    // SYMBOLS-BEGIN
    X(objc_msgSend) X(objc_msgSendSuper) X(objc_msgSendSuper2)
    X(_objc_msgForward) X(method_invoke) X(objc_alloc) X(objc_allocWithZone) X(objc_alloc_init) X(objc_opt_new) X(objc_opt_class)
    X(objc_opt_self) X(objc_opt_respondsToSelector) X(objc_opt_isKindOfClass)
    X(objc_retain) X(objc_release) X(objc_autorelease) X(objc_retainAutorelease) X(objc_storeStrong)
    {"_objc_retainBlock", (void *)_Block_copy},
    X(objc_autoreleaseReturnValue) X(objc_retainAutoreleaseReturnValue) X(objc_retainAutoreleasedReturnValue)
    X(objc_claimAutoreleasedReturnValue) X(objc_unsafeClaimAutoreleasedReturnValue)
    X(objc_retain_x0) X(objc_retain_x1) X(objc_retain_x2) X(objc_retain_x3) X(objc_retain_x4) X(objc_retain_x5)
    X(objc_retain_x6) X(objc_retain_x7) X(objc_retain_x8) X(objc_retain_x9) X(objc_retain_x10) X(objc_retain_x11)
    X(objc_retain_x12) X(objc_retain_x13) X(objc_retain_x14) X(objc_retain_x15) X(objc_retain_x19) X(objc_retain_x20)
    X(objc_retain_x21) X(objc_retain_x22) X(objc_retain_x23) X(objc_retain_x24) X(objc_retain_x25) X(objc_retain_x26)
    X(objc_retain_x27) X(objc_retain_x28)
    X(objc_release_x0) X(objc_release_x1) X(objc_release_x2) X(objc_release_x3) X(objc_release_x4) X(objc_release_x5)
    X(objc_release_x6) X(objc_release_x7) X(objc_release_x8) X(objc_release_x9) X(objc_release_x10) X(objc_release_x11)
    X(objc_release_x12) X(objc_release_x13) X(objc_release_x14) X(objc_release_x15) X(objc_release_x19) X(objc_release_x20)
    X(objc_release_x21) X(objc_release_x22) X(objc_release_x23) X(objc_release_x24) X(objc_release_x25) X(objc_release_x26)
    X(objc_release_x27) X(objc_release_x28)
    X(objc_autoreleasePoolPush) X(objc_autoreleasePoolPop)
    X(objc_initWeak) X(objc_storeWeak) X(objc_loadWeak) X(objc_loadWeakRetained) X(objc_copyWeak) X(objc_moveWeak)
    X(objc_destroyWeak) X(objc_initWeakOrNil) X(objc_storeWeakOrNil)
    X(objc_getProperty) X(objc_setProperty) X(objc_setProperty_atomic) X(objc_setProperty_atomic_copy)
    {"_objc_setProperty_nonatomic", (void *)objc_setProperty_atomic},
    {"_objc_setProperty_nonatomic_copy", (void *)objc_setProperty_atomic_copy},
    X(objc_copyStruct) X(objc_copyCppObjectAtomic) X(objc_enumerationMutation) X(objc_setEnumerationMutationHandler)
    X(objc_sync_enter) X(objc_sync_exit)
    X(objc_destructInstance) X(object_dispose) X(_objc_rootDealloc) X(_objc_rootRetain) X(_objc_rootRelease)
    X(_objc_rootAutorelease) X(_objc_rootRetainCount) {"__objc_rootTryRetain", (void *)apx_try_retain},
    X(class_createInstance) X(objc_lookUpClass) X(objc_getClass) X(objc_getMetaClass) {"_objc_getRequiredClass", (void *)objc_getClass}, {"_objc_getFutureClass", (void *)objc_getClass},
    X(objc_setHook_getClass) X(objc_addLoadImageFunc) X(objc_enumerateClasses) X(objc_duplicateClass) X(object_copy) X(object_isClass) X(class_setSuperclass)
    X(class_getVersion) X(class_setVersion) X(class_setIvarLayout) X(class_setWeakIvarLayout) X(_objc_flush_caches)
    X(protocol_addProperty) X(protocol_copyPropertyList2)
    {"__objc_autoreleasePoolPush", (void *)objc_autoreleasePoolPush}, {"__objc_autoreleasePoolPop", (void *)objc_autoreleasePoolPop},
    X(objc_getClassList) X(objc_copyClassList) X(object_getClass) X(object_setClass) X(object_getClassName)
    X(class_getName) X(class_getSuperclass) X(class_isMetaClass) X(class_getInstanceSize) X(class_getInstanceMethod)
    X(class_getClassMethod) X(class_respondsToSelector) X(class_getMethodImplementation) X(class_addMethod)
    X(class_replaceMethod) X(class_copyMethodList) X(method_getName) X(method_getImplementation)
    X(method_setImplementation) X(method_exchangeImplementations) X(method_getTypeEncoding)
    X(method_getNumberOfArguments) X(method_copyReturnType) X(method_copyArgumentType)
    X(method_getReturnType) X(method_getArgumentType) X(method_getDescription) X(object_getIndexedIvars)
    X(object_setIvarWithStrongDefault) X(object_getInstanceVariable) X(object_setInstanceVariable) X(class_getClassVariable)
    X(class_getIvarLayout) X(class_getWeakIvarLayout) X(class_getImageName) X(objc_copyImageNames) X(objc_copyClassNamesForImage)
    X(class_copyIvarList) X(class_getInstanceVariable) X(class_addIvar) X(ivar_getName) X(ivar_getTypeEncoding)
    X(ivar_getOffset) X(object_getIvar) X(object_setIvar)
    X(class_copyPropertyList) X(class_getProperty) X(property_getName) X(property_getAttributes)
    X(property_copyAttributeValue) X(property_copyAttributeList) X(class_addProperty) X(class_replaceProperty)
    X(objc_copyProtocolList) X(objc_allocateProtocol) X(objc_registerProtocol) X(protocol_addMethodDescription)
    X(protocol_addProtocol) X(protocol_copyProtocolList) X(protocol_getProperty) X(_protocol_getMethodTypeEncoding)
    X(objc_getProtocol) X(protocol_isEqual) X(protocol_conformsToProtocol) X(protocol_getName)
    X(protocol_getMethodDescription) X(protocol_copyMethodDescriptionList) X(protocol_copyPropertyList)
    X(class_conformsToProtocol) X(class_addProtocol) X(class_copyProtocolList)
    X(objc_allocateClassPair) X(objc_registerClassPair) X(objc_disposeClassPair) X(objc_readClassPair)
    X(_objc_realizeClassFromSwift) X(objc_loadClassref) X(objc_setHook_lazyClassNamer) X(objc_setHook_getImageName)
    X(objc_isUniquelyReferenced)
    X(sel_registerName) {"_sel_getUid", (void *)sel_registerName}, X(sel_getName) X(sel_isEqual) X(sel_isMapped)
    X(objc_setAssociatedObject) X(objc_getAssociatedObject) X(objc_removeAssociatedObjects)
    X(imp_implementationWithBlock) X(imp_getBlock) X(imp_removeBlock)
    X(_Block_copy) X(_Block_release) X(_Block_object_assign) X(_Block_object_dispose) X(_Block_signature)
    {"__NSConcreteStackBlock", &_NSConcreteStackBlock}, {"__NSConcreteGlobalBlock", &_NSConcreteGlobalBlock},
    {"__NSConcreteMallocBlock", &_NSConcreteMallocBlock}, {"__NSConcreteAutoBlock", &collected_blocks[0]},
    {"__NSConcreteFinalizingBlock", &collected_blocks[1]}, {"__NSConcreteWeakBlockVariable", &collected_blocks[2]},
    {"_objc_debug_isa_class_mask", (void *)&isa_class_mask}, {"__objc_empty_cache", &empty_cache}, {"__objc_empty_vtable", &empty_cache},
    // SYMBOLS-END
    {NULL, NULL}};
\n