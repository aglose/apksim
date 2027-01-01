// Loads arm64 iOS Mach-O images: segments, chained fixups and the older dyld opcodes, export tries, thread-locals,
// initializers. The file is untrusted: every offset is checked before use, and a bad one ends the process with a message.
#include "host.h"

#include <dlfcn.h>
#include <fcntl.h>
#include <stdarg.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

enum { LC_SEGMENT_64 = 0x19, LC_SYMTAB = 2, LC_DYSYMTAB = 0xb, LC_LOAD_DYLIB = 0xc, LC_ID_DYLIB = 0xd, LC_LOAD_WEAK_DYLIB = 0x80000018,
       LC_REEXPORT_DYLIB = 0x8000001f, LC_LOAD_UPWARD_DYLIB = 0x80000023, LC_RPATH = 0x8000001c, LC_MAIN = 0x80000028,
       LC_DYLD_INFO = 0x22, LC_DYLD_INFO_ONLY = 0x80000022, LC_DYLD_EXPORTS_TRIE = 0x80000033,
       LC_DYLD_CHAINED_FIXUPS = 0x80000034, LC_ENCRYPTION_INFO_64 = 0x2c, LC_BUILD_VERSION = 0x32 };
typedef struct { uint32_t cmd, cmdsize; char segname[16]; uint64_t vmaddr, vmsize, fileoff, filesize; uint32_t maxprot, initprot, nsects, flags; } Segment;
typedef struct { char sectname[16], segname[16]; uint64_t addr, size; uint32_t offset, align, reloff, nreloc, flags, r1, r2, r3; } Section;
typedef struct { uint32_t strx; uint8_t type, sect; uint16_t desc; uint64_t value; } Nlist;

ApxImage *apx_images[256];
int apx_image_count;
ApxImage *apx_main_image;

typedef struct Load { const char *path; const uint8_t *file; size_t size; ApxImage *img; Segment seg[32]; int nseg; struct Load *up; } Load;

static __thread const char *loading;
static Load *current;  // the image being loaded, whose `up` is the one that needs it
#define BAD(...) apx_fail(1, __VA_ARGS__)
static const uint8_t *file_range(Load *l, uint64_t off, uint64_t len) {
  if (off > l->size || len > l->size - off) BAD("%s: damaged: offset %llu+%llu is past the end of the file", l->path, (unsigned long long)off, (unsigned long long)len);
  return l->file + off;
}
static uint8_t *vm_range(ApxImage *img, uint64_t vm, uint64_t len) {
  uint64_t off = vm - img->min_vm;
  if (vm < img->min_vm || off > img->vm_size || len > img->vm_size - off) BAD("%s: damaged: address %#llx is outside the image", img->path, (unsigned long long)vm);
  return img->base + off;
}

// ---- Symbols ----
static uint64_t uleb(const uint8_t **p, const uint8_t *end) {
  uint64_t v = 0;
  for (unsigned shift = 0; *p < end; shift += 7) {
    uint8_t b = *(*p)++;
    if (shift < 64) v |= (uint64_t)(b & 0x7f) << shift;
    if (!(b & 0x80)) return v;
  }
  BAD("%s: damaged: a number runs past its table", loading ? loading : "image");
}
static int64_t sleb(const uint8_t **p, const uint8_t *end) {
  uint64_t v = 0;
  unsigned shift = 0;
  while (*p < end) {
    uint8_t b = *(*p)++;
    if (shift < 64) v |= (uint64_t)(b & 0x7f) << shift;
    shift += 7;
    if (!(b & 0x80)) return (int64_t)(shift < 64 && (b & 0x40) ? v | ~0ULL << shift : v);
  }
  BAD("%s: damaged: a number runs past its table", loading ? loading : "image");
}

// The symbol that an export of another name stands for, which may be one again. Names that stand for each other have no
// end: a chain gives up at 16, and a file whose chains branch at every image is damaged.
static __thread int following, followed;
static void *follow(ApxImage *img, const char *other) {
  if (!following) followed = 0;
  if (following == 16) return NULL;
  if (++followed > 10000) BAD("%s: damaged: its exports are other names of each other", img->path);
  following++;
  void *a = apx_find_symbol(other);
  following--;
  return a;
}
// A library without a list of exports has them in its table of symbols, as the one with a Flutter app's Dart code: Dart writes the file itself.
static void *plain_export(ApxImage *img, const char *symbol) {
  for (uint32_t k = img->first_ext; k < img->nsyms && k - img->first_ext < img->next_ext; k++) {
    Nlist n;
    memcpy(&n, img->symtab + k * sizeof n, sizeof n);
    if ((n.type & 0xe0) || !(n.type & 1) || (n.type & 0xe) != 0xe || n.strx >= img->strsize || n.value < img->min_vm || n.value - img->min_vm >= img->vm_size) continue;
    size_t room = img->strsize - n.strx, length = strlen(symbol);
    if (length < room && !memcmp(img->strtab + n.strx, symbol, length + 1)) return img->base + (n.value - img->min_vm);
  }
  return NULL;
}
void *apx_image_export(ApxImage *img, const char *symbol) {
  if (!img->exports || !img->exports_size) return plain_export(img, symbol);
  const uint8_t *start = img->exports, *end = start + img->exports_size, *p = start;
  const char *s = symbol;
  for (int depth = 0; depth < 4096; depth++) {
    uint64_t terminal = uleb(&p, end);
    if (terminal > (uint64_t)(end - p)) return NULL;
    if (!*s) {
      if (!terminal) return NULL;
      uint64_t flags = uleb(&p, end);
      if (flags & 8) {  // re-export: library ordinal, name there ("" = the same)
        uleb(&p, end);
        const char *other = (const char *)p;
        if (!memchr(p, 0, (size_t)(end - p))) return NULL;
        return *other && strcmp(other, symbol) ? follow(img, other) : NULL;
      }
      uint64_t off = uleb(&p, end);
      if ((flags & 3) == 2) return (void *)off;  // absolute
      return off < img->vm_size ? img->text + off : NULL;
    }
    p += terminal;
    if (p >= end) return NULL;
    int children = *p++;
    const uint8_t *next = NULL;
    while (children-- && !next) {
      size_t n = 0;
      bool match = true;
      while (p < end && *p) { if (match && s[n] == (char)*p) n++; else match = false; p++; }
      if (p >= end) return NULL;
      p++;
      uint64_t off = uleb(&p, end);
      if (match) { if (off >= img->exports_size) return NULL; next = start + off; s += n; }
    }
    if (!next) return NULL;
    p = next;
  }
  return NULL;
}

static const ApxSym **host_table;
static size_t host_cap;
static uint64_t hash_name(const char *s) {
  uint64_t h = 5381;
  for (; *s; s++) h = h * 33 ^ (uint8_t)*s;
  return h;
}
static void *host_symbol(const char *name) {
  if (!host_table) {
#ifdef APX_FUZZ
    const ApxSym *const tables[] = {apx_syms_objc};  // tests/loader_fuzz.c has no more of the host
#else
    const ApxSym *const tables[] = {apx_syms_objc, apx_syms_libc, apx_syms_dispatch, apx_syms_eh, apx_syms_system, apx_syms_cxx,
                                    apx_syms_sockets, apx_syms_kqueue, apx_syms_terminal, apx_syms_libs};
#endif
    enum { TABLES = sizeof tables / sizeof *tables };
    size_t n = 0;
    for (int t = 0; t < TABLES; t++) for (const ApxSym *s = tables[t]; s->name; s++) n++;
    for (host_cap = 1024; host_cap < n * 2;) host_cap *= 2;
    host_table = calloc(host_cap, sizeof *host_table);
    for (int t = 0; t < TABLES; t++)
      for (const ApxSym *s = tables[t]; s->name; s++) {
        size_t i = hash_name(s->name) & (host_cap - 1);
        while (host_table[i] && strcmp(host_table[i]->name, s->name)) i = (i + 1) & (host_cap - 1);
        if (!host_table[i]) host_table[i] = s;
      }
  }
  for (size_t i = hash_name(name) & (host_cap - 1); host_table[i]; i = (i + 1) & (host_cap - 1))
    if (!strcmp(host_table[i]->name, name)) return host_table[i]->addr;
  // The host's own API, and cairo's, whose calls are the same in both conventions.
  if (!strncmp(name, "_apx_", 5) || !strncmp(name, "_cairo_", 7)) return dlsym(RTLD_DEFAULT, name + 1);
  if (!strncmp(name, "_sqlite3_", 9)) return apx_sqlite(name + 1);
  if (!strncmp(name, "_gl", 3)) return apx_gl_stub(name + 1);
  return NULL;
}
static pthread_mutex_t opening = PTHREAD_RECURSIVE_MUTEX_INITIALIZER_NP;  // an initializer may open another
static ApxImage *metal;
static bool metal_wanted(const char *symbol);
void *apx_find_symbol(const char *symbol) {
  void *a = NULL;
  for (int i = 0; i < apx_image_count && !a; i++)
    if (!apx_images[i]->is_app) a = apx_image_export(apx_images[i], symbol);
  if (!a) a = host_symbol(symbol);
  for (int i = 0; i < apx_image_count && !a; i++)
    if (apx_images[i]->is_app) a = apx_image_export(apx_images[i], symbol);
  if (!a && metal_wanted(symbol)) a = apx_image_export(metal, symbol);
  return a;
}

// A weak definition (a template, an inline variable, operator new) is one for all images: the executable's if it has one, so
// that libc++ allocates with the app's operator new too. The executable's exports are known before what it needs is loaded.
static void *coalesced(ApxImage *img, const char *name) {
  void *a = apx_main_image ? apx_image_export(apx_main_image, name) : NULL;
  for (int i = 0; i < apx_image_count && !a; i++)
    if (apx_images[i]->is_app) a = apx_image_export(apx_images[i], name);
  if (!a) a = apx_image_export(img, name);
  return a ? a : apx_find_symbol(name);
}

static const char *plain(const char *name) { return name + (*name == '_'); }  // as in the source; a name can be empty
// Is what an image imports by this name a function? The image has a stub for each function that it calls; of a name without one it
// reads the address, as of a constant. 1: a function, 0: it has none, -1: its tables do not say.
static int calls(const ApxImage *img, const char *name) {
  if (!img->nstubs) return -1;
  uint32_t symbol = 0;
  Nlist n;
  for (; symbol < img->nsyms; symbol++) {
    memcpy(&n, img->symtab + (size_t)symbol * sizeof n, sizeof n);
    if (!(n.type & 0xe0) && !(n.type & 0xe) && n.strx < img->strsize && !strncmp((const char *)img->strtab + n.strx, name, img->strsize - n.strx)) break;
  }
  if (symbol == img->nsyms) return -1;
  for (int s = 0; s < img->nstubs; s++)
    for (uint32_t i = 0; i < img->stubs[s].count; i++) {
      uint32_t at;
      memcpy(&at, img->indirect + ((size_t)img->stubs[s].first + i) * 4, 4);
      if (at == symbol) return 1;
    }
  return 0;
}
// For an image whose tables do not say: a string constant the frameworks lack (NSFooNotification, kUTTypeX, UIKeyboardYKey), told
// from a function by its spelling.
static bool looks_like_constant(const char *s) {
  static const char *const ends[] = {"Notification", "Key", "Name", "Domain", "Mode", "Identifier", "Attribute",
                                     "AttributeName", "Type", "Exception", "Trait", "Style", "Scheme", "Option"};
  // Families of constants. An app fills a set or a dictionary with such names before it asks whether the phone has the
  // thing, also with those of frameworks that are not here at all: the second half.
  static const char *const starts[] = {
      "_AV", "_CLLocationPush", "_CNContact", "_CNContainer", "_CNError", "_CNGroup", "_CNInstantMessage", "_CNLabel",
      "_CNPostalAddress", "_CNSocialProfile", "_CTCallState", "_CTRadioAccessTechnology", "_CTService", "_CTSubscriber",
      "_EK", "_GCHaptic", "_GCInput", "_GCKey", "_GCProductCategory", "_LAError", "_MFMail", "_MFMessage",
      "_MKAnnotation", "_MKLaunchOptions", "_MKMapItemType", "_MKMapViewDefault", "_MKPointOfInterest",
      "_PHContentEditing", "_PHImage", "_PHLivePhoto", "_PHLocalIdentifier", "_SFAuthentication", "_SFContentBlocker",
      "_SFExtension", "_SKAdNetwork", "_SKCloudService", "_SKReceipt", "_SKStore", "_UNNotification", "_UTType",
      "_WKWebsiteDataType",
      "_ACAccountType", "_ARBlendShapeLocation", "_ASAuthorization", "_CBAdvertisementData", "_CBCentralManager",
      "_CBConnectPeripheral", "_CBPeripheralManager", "_CHHaptic", "_CKCurrentUserDefault", "_CKError",
      "_CKOwnerDefault", "_CKRecord", "_CSSearchable", "_HKCategoryTypeIdentifier", "_HKCharacteristicTypeIdentifier",
      "_HKCorrelationTypeIdentifier", "_HKMetadataKey", "_HKPredicateKeyPath", "_HKQuantityTypeIdentifier",
      "_HMAccessoryCategoryType", "_HMCharacteristicType", "_HMServiceType", "_INPersonHandleLabel",
      "_MPLanguageOption", "_MPMediaItemProperty", "_MPMediaPlaylistProperty", "_MPMovie", "_MPNowPlaying",
      "_NLLanguage", "_NLTag", "_PKContactField", "_PKEncryptionScheme", "_PKPayment", "_PKPushType", "_SLServiceType",
      "_VNBarcodeSymbology"};
  static const char *const functions[] = {  // among those
      "_AVCaptionDimensionMake", "_AVCaptionPointMake", "_AVCaptionSizeMake",
      "_AVCaptureReactionSystemImageNameForType", "_AVSampleBufferAttachContentKey", "_GCInputArcadeButtonName",
      "_GCInputBackLeftButton", "_GCInputBackRightButton", "_UTTypeCopyDeclaration", "_UTTypeCopyDeclaringBundleURL"};
  size_t n = strlen(s);
  if (n > 2 && s[1] == 'k' && s[2] >= 'A' && s[2] <= 'Z') return true;
  for (size_t i = 0; i < sizeof functions / sizeof *functions; i++)
    if (!strcmp(s, functions[i])) return false;
  for (size_t i = 0; i < sizeof starts / sizeof *starts; i++)
    if (!strncmp(s, starts[i], strlen(starts[i]))) return true;
  if (n > 12 && !strcmp(s + n - 11, "ErrorDomain")) return true;
  if (n > 12 && !strcmp(s + n - 12, "Notification") && (strstr(s, "Did") || strstr(s, "Will"))) return true;
  if (strncmp(s, "_NS", 3) && strncmp(s, "_UI", 3) && strncmp(s, "_CA", 3)) return false;
  for (size_t i = 0; i < sizeof ends / sizeof *ends; i++) {
    size_t k = strlen(ends[i]);
    if (n > k && !strcmp(s + n - k, ends[i])) return true;
  }
  return false;
}
// Code only compares and stores a constant, so a string of its own name serves. It may be a function all the same, whose address the
// app hands on: what is here cannot be executed, and a call of it is known by its address (apx_constant_called).
enum { CONSTANTS = 4096 };
typedef struct { void *value; struct { void *isa; uint64_t flags; const char *s; uint64_t n; } string; char spare[24]; } Constant;
static Constant *constants;
static int constant_count;
const char *apx_constant_called(const void *pc) {
  size_t at = (size_t)((const uint8_t *)pc - (const uint8_t *)constants);
  return constants && at < (size_t)constant_count * sizeof *constants && !(at % sizeof *constants) ? constants[at / sizeof *constants].string.s : NULL;
}
static void *constant_named(const char *name) {
  if (!strncmp(name, "_UTType", 7)) return apx_find_symbol("_UTTypeData");  // no string: what every file is
  void *cls = apx_find_symbol("___CFConstantStringClassReference");
  if (!cls) return NULL;
  if (!constants) {
    void *at = mmap(NULL, CONSTANTS * sizeof *constants, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (at == MAP_FAILED) return NULL;
    constants = at;
  }
  for (int i = 0; i < constant_count; i++) if (!strcmp(constants[i].string.s, plain(name))) return &constants[i];  // one for all images
  if (constant_count == CONSTANTS) return NULL;
  Constant *c = &constants[constant_count++];
  c->string = (typeof(c->string)){cls, 0x7c8, strdup(plain(name)), strlen(plain(name))};
  c->value = &c->string;
  return c;
}

// ---- Swift symbols that nothing here defines ----
// The app starts all the same and says at once what it lacks, since most apps link more than they come to use:
//   a function: the thunk that any missing function gets (thunks.c), which ends the app if it would have to return something;
//   what the runtime takes 0 for, as of a weak name on an older system: descriptors of requirements, whose default is then
//     used, of types, whose conformances are then not there, and of properties, whose key paths then ask the app's own code;
//   other data (metadata, witness tables, protocols): an address of its own that cannot be read. The crash report names what was there.
// All but functions are gaps from the start, one for each library.
enum { NO_MEMORY_NAMES = 8192, NO_MEMORY_STEP = 8192 };
static uint8_t *no_memory;
static const char *no_memory_names[NO_MEMORY_NAMES];
static int no_memory_count;
static bool ends_in(const char *s, const char *const *ends, size_t count) {
  size_t n = strlen(s);
  for (size_t i = 0; i < count; i++) {
    size_t k = strlen(ends[i]);
    if (n > k && !strcmp(s + n - k, ends[i])) return true;
  }
  return false;
}
#define ENDS_IN(s, ...) ({ static const char *const ends_[] = {__VA_ARGS__}; ends_in(s, ends_, sizeof ends_ / sizeof *ends_); })
static bool is_swift(const char *name) { return !strncmp(name, "_$s", 3) || !strncmp(name, "_swift_", 7) || !strncmp(name, "__swift_FORCE_LOAD_$_", 21); }
static bool is_swift_function(const char *s) {
  return strncmp(s, "_$s", 3) ? !strncmp(s, "_swift_", 7)
                              : ENDS_IN(s, "F", "FZ", "fC", "fc", "fD", "fd", "vg", "vs", "vM", "vr", "vgZ", "vsZ", "vMZ", "vrZ", "vau", "ig", "is", "iM", "ir",
                                        "igZ", "isZ", "Tj", "Ma");
}
static void *unreadable(const char *name) {
  if (!no_memory) no_memory = mmap(NULL, (size_t)NO_MEMORY_NAMES * NO_MEMORY_STEP, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
  if (no_memory == MAP_FAILED || no_memory_count == NO_MEMORY_NAMES) return NULL;
  no_memory_names[no_memory_count] = strdup(name);
  return no_memory + (size_t)no_memory_count++ * NO_MEMORY_STEP + NO_MEMORY_STEP / 2;  // some words come before metadata
}
const char *apx_missing_at(const void *address) {
  size_t at = (size_t)((const uint8_t *)address - no_memory);
  return no_memory && no_memory != MAP_FAILED && at < (size_t)no_memory_count * NO_MEMORY_STEP ? no_memory_names[at / NO_MEMORY_STEP] : NULL;
}
// The name as it is in the source, malloc'd: "Network.NWConnection.start(queue: ...) -> ()".
char *apx_swift_name(const char *symbol) {
  typedef char *(*Demangle)(const char *, size_t, char *, size_t *, uint32_t);
  static Demangle demangle;
  if (!demangle) demangle = (Demangle)apx_find_symbol("_swift_demangle");
  char *s = demangle && !strncmp(symbol, "_$s", 3) ? demangle(symbol + 1, strlen(symbol) - 1, NULL, NULL, 0) : NULL;
  return s ? s : strdup(plain(symbol));
}
// What an image lacks of one library, by what it has it for: said when all of the image is bound.
typedef struct Lacks { struct Lacks *next; char *library; bool data; int count; char **names; } Lacks;
static Lacks *lacks;
static void note_missing(ApxImage *img, int ordinal, const char *symbol, bool data) {
  const char *from = ordinal > 0 && ordinal <= img->ndeps ? img->dep_names[ordinal - 1] : "Swift's libraries";
  from = strrchr(from, '/') ? strrchr(from, '/') + 1 : from;
  char *name = apx_swift_name(symbol), *what = strstr(name, " for ");  // "nominal type descriptor for X"
  if (data && what) memmove(name, what + 5, strlen(what + 5) + 1);
  Lacks *l = lacks;
  while (l && (l->data != data || strcmp(l->library, from))) l = l->next;
  if (!l) {
    l = calloc(1, sizeof *l);
    *l = (Lacks){.next = lacks, .library = strdup(from), .data = data};
    lacks = l;
  }
  for (int i = 0; i < l->count; i++) if (!strcmp(l->names[i], name)) { free(name); return; }
  l->names = realloc(l->names, sizeof *l->names * (size_t)(l->count + 1));
  l->names[l->count++] = name;
}
static void say_missing(ApxImage *img) {
  enum { IN_GAP = 12 };  // the log has all
  for (Lacks *l = lacks, *next; l; l = next) {
    char *all, *few;
    size_t size;
    FILE *f = open_memstream(&all, &size), *g = open_memstream(&few, &size);
    if (l->data) fprintf(f, "%s refers to types of %s that are not here, and ends when it uses one: ", img->name, l->library);
    else fprintf(f, "%s refers to functions of %s that are not here, and ends if it calls one that returns something: ", img->name, l->library);
    fprintf(g, "%s in Swift, for %s: ", l->library, img->name);
    for (int i = 0; i < l->count; i++) {
      fprintf(f, "%s%s", i ? "; " : "", l->names[i]);
      if (i < IN_GAP) fprintf(g, "%s%s", i ? "; " : "", l->names[i]);
      free(l->names[i]);
    }
    if (l->count > IN_GAP) fprintf(g, " and %d more", l->count - IN_GAP);
    fclose(f);
    fclose(g);
    if (!l->data || l->count > IN_GAP) apx_log(all);
    if (l->data) apx_gap(few);
    free(all);
    free(few);
    free(l->names);
    free(l->library);
    next = l->next;
    free(l);
  }
  lacks = NULL;
}
static void *missing_swift(ApxImage *img, int ordinal, const char *name, bool weak) {
  bool function = is_swift_function(name);
  // Swift asks for the system's version and not for a function's address before it calls something newer, so one that is
  // weakly linked says as well what it is. Swift's support libraries, in C, do look at the addresses of the runtime's.
  if (weak && !(function && name[1] == '$')) return NULL;
  if (function) { if (!weak) note_missing(img, ordinal, name, false); return apx_thunk_missing(strdup(name)); }
  if (!strncmp(name, "__swift_FORCE_LOAD_$_", 21)) return NULL;
  note_missing(img, ordinal, name, true);
  return ENDS_IN(name, "Tq", "Tl", "Tn", "Tb", "Mn", "MV") ? NULL : unreadable(name);
}

// A name that Swift finds 0 for: where the 0 stands. The runtime's own message knows only the address of the pointer.
typedef struct Absent { struct Absent *next; const void *slot; char *name; } Absent;
static Absent *absent;
static void note_absent(const ApxImage *img, const void *slot, const char *name) {
  if (!img->is_app || !is_swift(name)) return;
  Absent *a = malloc(sizeof *a);
  *a = (Absent){absent, slot, strdup(name)};
  absent = a;
}
const char *apx_absent_at(const void *slot) {
  for (Absent *a = absent; a; a = a->next) if (a->slot == slot) return a->name;
  return NULL;
}

// ---- Types that Swift's runtime cannot make ----
// An app asks for a type by its mangled name, and reads what it gets without looking. Without a word here it ends at address -8.
// Names contain pointers to descriptors: docs/ABI/Mangling.rst of Swift, "Symbolic references".
static void say_descriptor(FILE *f, const uint8_t *d, int depth) {
  uint32_t flags;
  int32_t parent, name;
  memcpy(&flags, d, 4);
  memcpy(&parent, d + 4, 4);
  memcpy(&name, d + 8, 4);
  int kind = flags & 31;
  if (parent && kind && depth < 16) {
    const uint8_t *up = d + 4 + (parent & ~1);
    if (parent & 1) memcpy(&up, (const void *)up, sizeof up);
    if (up) { say_descriptor(f, up, depth + 1); if (kind != 2) fputc('.', f); }
  }
  if (!kind || kind == 3 || kind >= 16) fputs((const char *)d + 8 + name, f);
}
static char *say_mangled(const char *s, size_t length) {
  char *out;
  size_t size;
  FILE *f = open_memstream(&out, &size);
  for (const char *at = s, *end = s + length; at < end; at++) {
    if (*at >= 0x18 && *at < 0x20) { at += 8; fputs("{?}", f); continue; }
    if (*at < 1 || *at > 0x17) { fputc(*at, f); continue; }
    int32_t offset;
    memcpy(&offset, at + 1, 4);
    const uint8_t *to = (const uint8_t *)at + 1 + offset;
    const char *absent = NULL;
    if (*at == 2) { absent = apx_absent_at(to); memcpy(&to, (const void *)to, sizeof to); }
    char *name = absent ? apx_swift_name(absent) : NULL;
    fputc('{', f);
    if (name) fputs(name, f);
    else if (*at <= 2 && to && !apx_missing_at(to)) say_descriptor(f, to, 0);
    else fputc('?', f);
    fputc('}', f);
    free(name);
    at += 4;
  }
  fclose(f);
  return out;
}
static const void *(*type_by_name)(const char *, size_t, const void *, const void *const *);
static const void *(*type_by_name_in_state)(size_t, const char *, size_t, const void *, const void *const *);
static const void *made(const void *type, const char *name, size_t length) {
  if (type) return type;
  char what[1000], *said = say_mangled(name, length);
  snprintf(what, sizeof what, "Swift cannot make the type %s", said);
  free(said);
  apx_gap(what);
  return NULL;
}
static const void *say_type_by_name(const char *name, size_t length, const void *context, const void *const *arguments) {
  return made(type_by_name(name, length, context, arguments), name, length);
}
static const void *say_type_by_name_in_state(size_t state, const char *name, size_t length, const void *context, const void *const *arguments) {
  return made(type_by_name_in_state(state, name, length, context, arguments), name, length);
}

static void *resolve(ApxImage *img, int ordinal, const char *name, bool weak) {
  void *a = NULL;
  if (ordinal > 0 && ordinal <= img->ndeps && img->deps[ordinal - 1]) a = apx_image_export(img->deps[ordinal - 1], name);
  if (!a && ordinal == 0) a = apx_image_export(img, name);
  if (!a && ordinal == -3) a = coalesced(img, name);
  if (!a) a = apx_find_symbol(name);
  if (!a) a = apx_image_export(img, name);  // not in the list yet
  if (!a && ordinal > 0 && ordinal == img->gnu_cxx)
    BAD("%s was built with the C++ library of iOS 6 (it needs %s of libstdc++.6.dylib), which the Linux runner does not have", img->name, plain(name));
  if (a && img->is_app && (!strcmp(name, "_swift_getTypeByMangledNameInContext") || !strcmp(name, "_swift_getTypeByMangledNameInContext2"))) {
    type_by_name = (typeof(type_by_name))a;
    return (void *)say_type_by_name;
  }
  if (a && img->is_app && (!strcmp(name, "_swift_getTypeByMangledNameInContextInMetadataState") || !strcmp(name, "_swift_getTypeByMangledNameInContextInMetadataState2"))) {
    type_by_name_in_state = (typeof(type_by_name_in_state))a;
    return (void *)say_type_by_name_in_state;
  }
  if (a && !img->is_app && !strcmp(name, "_objc_getClass") && !strcmp(img->name, "libswiftCore.dylib")) return (void *)apx_class_in_type;
  if (a) return a;
  if (img->is_app && is_swift(name)) return missing_swift(img, ordinal, name, weak);
  if (weak) return NULL;
  if (!strcmp(name, "__tlv_bootstrap")) { extern void apx_tlv_get(void); return (void *)apx_tlv_get; }
  if (!strcmp(name, "dyld_stub_binder")) return (void *)abort;
  if (!strncmp(name, "_OBJC_CLASS_$_", 14)) return apx_class_symbol(name + 14, false);
  if (!strncmp(name, "_OBJC_METACLASS_$_", 18)) return apx_class_symbol(name + 18, true);
  if (!strncmp(name, "_OBJC_EHTYPE_$_", 15)) return apx_ehtype_symbol(name + 15);
  if (!img->is_app) {
    char line[300];
    snprintf(line, sizeof line, "the frameworks use %s, which nothing defines", plain(name));
    apx_log(line);
  }
  int function = calls(img, name);
  if (function < 0 ? looks_like_constant(name) : !function) {
    char what[300];
    snprintf(what, sizeof what, "constant %s", plain(name));
    apx_gap(what);
    return constant_named(name);
  }
  return apx_thunk_missing(strdup(plain(name)));
}

// ---- Chained fixups ----
typedef struct { uint32_t version, starts, imports, symbols, imports_count, imports_format, symbols_format; } FixupsHeader;
static void chained_fixups(Load *l, uint64_t off, uint64_t size) {
  ApxImage *img = l->img;
  const uint8_t *fx = file_range(l, off, size);
#define IN(o, n) ((uint64_t)(o) <= size && (uint64_t)(n) <= size - (o))
#define NEED(c) do { if (!(c)) BAD("%s: damaged chained fixups", l->path); } while (0)
  NEED(size >= sizeof(FixupsHeader));
  FixupsHeader h;
  memcpy(&h, fx, sizeof h);
  if (h.symbols_format) BAD("%s: compressed fixup symbols are not supported", l->path);
  NEED(h.imports_format >= 1 && h.imports_format <= 3 && h.symbols <= size);  // without imports there are no names
  size_t entry = h.imports_format == 1 ? 4 : h.imports_format == 2 ? 8 : 16;
  NEED(IN(h.imports, (uint64_t)h.imports_count * entry));
  const char *syms = (const char *)fx + h.symbols;
  size_t syms_len = size - h.symbols;
  uint64_t *bound = calloc((size_t)h.imports_count + 1, sizeof *bound);
  const char **names = calloc((size_t)h.imports_count + 1, sizeof *names);
  for (uint32_t i = 0; i < h.imports_count; i++) {
    const uint8_t *e = fx + h.imports + i * entry;
    int ordinal;
    bool weak;
    uint64_t name;
    int64_t addend = 0;
    if (h.imports_format == 3) {
      uint64_t v[2];
      memcpy(v, e, 16);
      ordinal = (int16_t)(v[0] & 0xffff); weak = v[0] >> 16 & 1; name = v[0] >> 32; addend = (int64_t)v[1];
    } else {
      uint32_t v;
      memcpy(&v, e, 4);
      ordinal = (v & 0xff) > 0xf0 ? (int8_t)(v & 0xff) : (int)(v & 0xff); weak = v >> 8 & 1; name = v >> 9;
      if (h.imports_format == 2) { int32_t a; memcpy(&a, e + 4, 4); addend = a; }
    }
    NEED(name < syms_len && memchr(syms + name, 0, syms_len - name));
    void *a = resolve(img, ordinal, syms + name, weak);
    bound[i] = a ? (uint64_t)a + (uint64_t)addend : 0;
    names[i] = syms + name;
  }
  NEED(IN(h.starts, 4));
  uint32_t nseg;
  memcpy(&nseg, fx + h.starts, 4);
  NEED(IN(h.starts + 4, (uint64_t)nseg * 4));
  for (uint32_t s = 0; s < nseg; s++) {
    uint32_t so;
    memcpy(&so, fx + h.starts + 4 + s * 4, 4);
    if (!so) continue;
    uint64_t at = (uint64_t)h.starts + so;
    NEED(IN(at, 22));
    uint16_t page_size, format, pages;
    uint64_t seg_off;
    memcpy(&page_size, fx + at + 4, 2);
    memcpy(&format, fx + at + 6, 2);
    memcpy(&seg_off, fx + at + 8, 8);
    memcpy(&pages, fx + at + 20, 2);
    NEED(IN(at + 22, (uint64_t)pages * 2));
    if (format != 2 && format != 6) BAD("%s: fixup format %u (arm64e?) is not supported", l->path, format);
    for (uint32_t pg = 0; pg < pages; pg++) {
      uint16_t start;
      memcpy(&start, fx + at + 22 + pg * 2, 2);
      if (start == 0xffff) continue;
      uint64_t o = seg_off + (uint64_t)pg * page_size + start;
      for (;;) {
        NEED(o <= img->vm_size - 8);
        uint64_t *slot = (uint64_t *)(img->base + o), v = *slot;
        if (v >> 63) {
          uint32_t ord = v & 0xffffff;
          NEED(ord < h.imports_count);
          *slot = bound[ord] ? bound[ord] + (v >> 24 & 0xff) : 0;
          if (!*slot) note_absent(img, slot, names[ord]);
        } else {
          uint64_t target = v & 0xfffffffffULL, high = (v >> 36 & 0xff) << 56;
          uint64_t rel = format == 6 ? target : target - img->min_vm;
          NEED(rel <= img->vm_size);
          *slot = ((uint64_t)img->base + rel) | high;
        }
        uint64_t next = (v >> 51 & 0xfff) * 4;
        if (!next) break;
        o += next;
      }
    }
  }
  free(bound);
  free(names);
#undef NEED
#undef IN
}

// ---- LC_DYLD_INFO: rebase and bind opcodes (deployment targets before iOS 13.4) ----
static uint64_t *info_slot(Load *l, int seg, uint64_t off) {
  if (seg < 0 || seg >= l->nseg || l->seg[seg].vmsize < 8 || off > l->seg[seg].vmsize - 8) BAD("%s: damaged dyld info", l->path);
  return (uint64_t *)vm_range(l->img, l->seg[seg].vmaddr + off, 8);
}
static void rebase_opcodes(Load *l, const uint8_t *p, const uint8_t *end) {
  int seg = -1;
  uint64_t off = 0;
  while (p < end) {
    uint8_t op = *p & 0xf0, imm = *p & 0xf;
    p++;
    uint64_t count = 0, skip = 0;
    switch (op) {
      case 0x00: return;
      case 0x10: continue;
      case 0x20: seg = imm; off = uleb(&p, end); continue;
      case 0x30: off += uleb(&p, end); continue;
      case 0x40: off += imm * 8u; continue;
      case 0x50: count = imm; break;
      case 0x60: count = uleb(&p, end); break;
      case 0x70: count = 1; skip = uleb(&p, end); break;
      case 0x80: count = uleb(&p, end); skip = uleb(&p, end); break;
      default: BAD("%s: unknown rebase opcode %#x", l->path, op);
    }
    if (count > l->img->vm_size / 8) BAD("%s: damaged dyld info", l->path);
    for (; count; count--, off += 8 + skip) *info_slot(l, seg, off) += (uint64_t)l->img->slide;
  }
}
static void bind_opcodes(Load *l, const uint8_t *p, const uint8_t *end, bool lazy, bool weak_table) {
  int seg = -1, ordinal = 0;
  uint64_t off = 0;
  int64_t addend = 0;
  const char *name = NULL;
  bool weak = false;
  void *addr = NULL;
  while (p < end) {
    uint8_t op = *p & 0xf0, imm = *p & 0xf;
    p++;
    uint64_t count = 0, skip = 0;
    switch (op) {
      case 0x00: if (lazy) continue; return;
      case 0x10: ordinal = imm; continue;
      case 0x20: ordinal = (int)uleb(&p, end); continue;
      case 0x30: ordinal = imm ? (int8_t)(0xf0 | imm) : 0; continue;
      case 0x40:
        name = (const char *)p;
        weak = imm & 1;
        while (p < end && *p) p++;
        if (p++ >= end) BAD("%s: damaged bind table", l->path);
        addr = weak_table ? NULL : resolve(l->img, ordinal, name, weak);
        if (weak_table) addr = coalesced(l->img, name);  // it points at a definition already
        continue;
      case 0x50: continue;
      case 0x60: addend = sleb(&p, end); continue;
      case 0x70: seg = imm; off = uleb(&p, end); continue;
      case 0x80: off += uleb(&p, end); continue;
      case 0x90: count = 1; break;
      case 0xa0: count = 1; skip = uleb(&p, end); break;
      case 0xb0: count = 1; skip = imm * 8u; break;
      case 0xc0: count = uleb(&p, end); skip = uleb(&p, end); break;
      default: BAD("%s: unknown bind opcode %#x", l->path, op);
    }
    if (count > l->img->vm_size / 8 || (count && !name)) BAD("%s: damaged dyld info", l->path);
    for (; count; count--, off += 8 + skip) {
      uint64_t *slot = info_slot(l, seg, off);
      if (addr) *slot = (uint64_t)addr + (uint64_t)addend;
      else if (!weak_table) { *slot = 0; note_absent(l->img, slot, name); }
    }
  }
}

// ---- Thread-locals ----
typedef struct { void *thunk; uint64_t key, offset; } TlvDescriptor;
void *apx_tlv_address(TlvDescriptor *d) {
  ApxImage *img = apx_images[d->key];
  uint8_t *block = pthread_getspecific(img->tlv_key);
  if (!block) {
    block = calloc(1, img->tlv_size + 16);
    memcpy(block, img->tlv_data.addr, img->tlv_data.size);
    pthread_setspecific(img->tlv_key, block);
  }
  return block + d->offset;
}

// ---- Loading ----
static bool sect_is(const Section *s, const char *name) { return !strncmp(s->sectname, name, 16); }
static void note_section(ApxImage *img, const Section *s) {
  static const struct { const char *name; size_t field; } known[] = {
#define F(n, f) {n, offsetof(ApxImage, f)}
      F("__objc_classlist", classlist), F("__objc_nlclslist", nlclslist), F("__objc_catlist", catlist),
      F("__objc_catlist2", catlist2), F("__objc_nlcatlist", nlcatlist), F("__objc_protolist", protolist),
      F("__objc_protorefs", protorefs), F("__objc_selrefs", selrefs), F("__objc_imageinfo", imageinfo),
      F("__unwind_info", unwind_info), F("__eh_frame", eh_frame)};
#undef F
  if (!s->size) return;
  uint32_t type = s->flags & 0xff;
  ApxSect here = {vm_range(img, s->addr, s->size), s->size};
  if (type == 9) img->mod_init = here;
  else if (type == 0x16) img->init_offsets = here;
  else if (type == 0x13) img->tlv = here;
  else if (type == 0x11) img->tlv_data = here;
  else if (type == 0x12) img->tlv_bss = here;
  else if (type == 8 && s->r2 && s->r1 < img->nindirect && img->nstubs < 4) {  // code that calls what is imported
    uint64_t n = s->size / s->r2, most = img->nindirect - s->r1;
    img->stubs[img->nstubs++] = (typeof(*img->stubs)){s->r1, (uint32_t)(n < most ? n : most)};
  }
  for (size_t i = 0; i < sizeof known / sizeof *known; i++)
    if (sect_is(s, known[i].name)) *(ApxSect *)((uint8_t *)img + known[i].field) = here;
}

static bool exists(const char *p) { return !access(p, R_OK); }
// The file at `rest` below the folder, or NULL. A path that goes up (@loader_path/../Other.framework/Other) must still
// end in the bundle.
static char *file_below(const char *folder, const char *rest, const char *bundle) {
  char *out = NULL;
  if (asprintf(&out, "%s%s", folder, rest) < 0) return NULL;
  bool ok = exists(out);
  if (ok && strstr(rest, "/..")) {
    char *real = realpath(out, NULL), *top = realpath(bundle, NULL);
    size_t n = top ? strlen(top) : 0;
    ok = real && top && !strncmp(real, top, n) && real[n] == '/';
    free(real);
    free(top);
  }
  if (ok) return out;
  free(out);
  return NULL;
}
// @rpath, @executable_path and @loader_path inside the bundle; NULL for the system's libraries.
static char *dependency_path(const char *name, const char *loader) {
  if (name[0] != '@') return NULL;
  const char *bundle = apx_param("bundlePath"), *rest = strchr(name, '/');
  if (!rest || !bundle) return NULL;
  char *dir = strdup(loader), *slash = strrchr(dir, '/'), *frameworks = NULL, *out = NULL;
  if (slash) *slash = 0;
  if (!strncmp(name, "@loader_path/", 13)) out = file_below(dir, rest, bundle);
  // An app extension's program, and what it brings, has paths of its own first: PlugIns/NAME.appex and its Frameworks.
  const char *appex = strstr(loader, ".appex/");
  if (!out && appex && asprintf(&frameworks, "%.*s%s", (int)(appex + 6 - loader), loader, strncmp(name, "@executable_path/", 17) ? "/Frameworks" : "") > 0)
    out = file_below(frameworks, rest, bundle);
  free(frameworks);
  frameworks = NULL;
  if (!out && asprintf(&frameworks, "%s/Frameworks", bundle) > 0) out = file_below(frameworks, rest, bundle);
  if (!out) out = file_below(bundle, rest, bundle);
  free(dir);
  free(frameworks);
  return out;
}

// LLVM's libc++ and libc++abi, one library here, loaded when the first image needs it.
static bool is_cxx(const char *name) { return !strcmp(name, "/usr/lib/libc++.1.dylib") || !strcmp(name, "/usr/lib/libc++abi.dylib"); }
static ApxImage *cxx_library(const char *needed_by) {
  static ApxImage *lib;
  const char *path = apx_param("cxxLibrary");
  if (lib) return lib;
  if (!path || !exists(path))
    BAD("%s needs the C++ library, and this installation of the runner has no %s (`build.py cxx` makes it)", needed_by, path ? path : "libc++.1.dylib");
  lib = apx_image_load(path, false);
  apx_eh_use_cxx(lib);
  return lib;
}

// JavaScriptCore, a library of its own as few apps have scripts (javascriptcore/README.md).
static bool is_javascript(const char *name) { return !strcmp(name, "/System/Library/Frameworks/JavaScriptCore.framework/JavaScriptCore"); }
static ApxImage *javascript_library(const char *needed_by) {
  static ApxImage *lib;
  const char *path = apx_param("javascriptLibrary");
  if (lib) return lib;
  for (int i = 0; path && i < apx_image_count; i++) if (!strcmp(apx_images[i]->path, path)) return lib = apx_images[i];  // of dlopen
  if (!path || !exists(path))
    BAD("%s needs JavaScriptCore, and this installation of the runner has no %s (`build.py javascriptcore` makes it)", needed_by, path ? path : "JavaScriptCore.dylib");
  return lib = apx_image_load(path, false);
}

// Metal, MetalKit and MetalPerformanceShaders, a library of its own as few apps draw with them. Many link it without a use for it, so not the link counts but the first
// symbol or class of its names that somebody asks for: an app's imports, dlsym, a name in a storyboard, and SwiftUI for the first shader.
static bool metal_wanted(const char *name) {
  static bool tried;
  static const char *const starts[] = {"MTL", "MTK", "MPS", "CAMetal", "CAEDR", "CVMetal", "ApxShaderEffect"};
  name += *name == '_';
  if (!strncmp(name, "OBJC_CLASS_$_", 13)) name += 13;
  else if (!strncmp(name, "OBJC_METACLASS_$_", 17)) name += 17;
  else if (!strncmp(name, "kCVMetal", 8)) name++;
  bool its = false;
  for (size_t i = 0; i < sizeof starts / sizeof *starts; i++) its |= !strncmp(name, starts[i], strlen(starts[i]));
  if (!its || !apx_image_count) return false;
  pthread_mutex_lock(&opening);
  if (!tried) {
    tried = true;
    const char *path = apx_param("metalLibrary");
    if (path && exists(path)) {
      Lacks *of_app = lacks;  // it is loaded while an image is bound, whose list this is
      lacks = NULL;
      ApxImage *lib = apx_image_load(path, false);
      lacks = of_app;
      if (!current) apx_image_run_initializers(lib);  // else before those of the app: apx_image_run_initializers
      metal = lib;
    } else apx_gap("Metal: this installation of the runner has no Metal.dylib (`build.py frameworks` makes it)");
  }
  pthread_mutex_unlock(&opening);
  return metal != NULL;
}
bool apx_metal_class(const char *name) { return !metal && metal_wanted(name); }

// Swift's libraries, which we build (swift/build.py), also where an app brings its own copy: that one is made for Apple's
// Objective-C runtime. NULL if we have no such library.
static bool is_swift_library(const char *name) {
  const char *last = strrchr(name, '/');
  return last && !strncmp(last, "/libswift", 9) && (!strncmp(name, "/usr/lib/swift/", 15) || !strncmp(name, "@rpath/", 7));
}
static ApxImage *swift_library(const char *name, const char *needed_by) {
  const char *folder = apx_param("swiftLibraries");
  char *path, *core;
  if (!folder || asprintf(&core, "%s/libswiftCore.dylib", folder) < 0 || asprintf(&path, "%s%s", folder, strrchr(name, '/')) < 0) return NULL;
  if (!exists(core))
    BAD("%s is written in Swift, and this installation of the runner has no Swift libraries in %s (`swift/build.py` makes them)", needed_by, folder);
  ApxImage *lib = exists(path) ? apx_image_load(path, false) : NULL;
  free(core);
  free(path);
  return lib;
}
// For code in Swift a framework is two libraries here: the kit's Objective-C, and the Swift side, which has the name of Swift's own
// one of old, libswiftUIKit.dylib. One that has only a Swift side is a file of its own name. NULL if there is none.
// Our own libraries, which are not apps, name those of the first kind themselves.
static ApxImage *swift_side(const char *name, const char *needed_by, bool is_app) {
  const char *folder = apx_param("swiftLibraries"), *last = strrchr(name, '/');
  if (!folder || !last || !strstr(name, ".framework/") || name[0] == '@') return NULL;
  if (!strcmp(last, "/SwiftUICore")) last = "/SwiftUI";  // another path of the same
  static const char *const files[] = {"%s/libswift%s.dylib", "%s/%s.dylib"};
  ApxImage *lib = NULL;
  for (int i = is_app ? 0 : 1; i < 2 && !lib; i++) {
    char *path;
    if (asprintf(&path, files[i], folder, last + 1) < 0) return NULL;
    for (Load *u = current; u; u = u->up) if (!strcmp(strrchr(u->path, '/'), strrchr(path, '/'))) { free(path); return NULL; }  // it is being loaded
    if (exists(path)) { swift_library("/libswiftCore.dylib", needed_by); lib = apx_image_load(path, false); }
    free(path);
  }
  return lib;
}
// Swift's support libraries, which are linked into apps for old systems, read their thread-local values through the
// register that Darwin keeps them in and Linux leaves 0. libc.c puts them where Linux's register leads to.
static void use_linux_thread_register(uint8_t *code, size_t size) {
  uint32_t *p = (uint32_t *)code, *end = p + size / 4;
  for (; p < end; p++) {
    if ((*p & ~31u) != 0xd53bd060) continue;  // mrs xN, TPIDRRO_EL0
    if (!apx_swift_keys_in_place()) apx_fail(70, "the runner's thread-locals are not laid out for Swift");
    *p = (*p & 31) | 0xd53bd040;              // mrs xN, TPIDR_EL0
  }
}

// Frameworks that few apps use are libraries of their own beside the kit, ApksimKit-NAME.dylib (build.py's PARTS). One is loaded with the
// first image that is linked with it, by dlopen of its framework, or when the kit asks for something in it. NULL if there is none.
static ApxImage *kit_part(const char *name) {
  char *path;
  const char *kit = apx_image_count ? apx_images[0]->path : "", *last = strrchr(kit, '/');
  if (!last || !*name || strchr(name, '/') || asprintf(&path, "%.*s/ApksimKit-%s.dylib", (int)(last - kit), kit, name) < 0) return NULL;
  ApxImage *lib = exists(path) ? apx_image_load(path, false) : NULL;
  free(path);
  return lib;
}
static ApxImage *framework_part(const char *path) {
  if (strncmp(path, "/System/Library/Frameworks/", 27) || !strstr(path + 27, ".framework/")) return NULL;
  return kit_part(strrchr(path, '/') + 1);
}
void apx_kit_open(const char *framework) {
  pthread_mutex_lock(&opening);
  ApxImage *lib = framework_part(framework);
  if (lib) apx_image_run_initializers(lib);
  pthread_mutex_unlock(&opening);
}
void *apx_kit_part_symbol(const char *part, const char *symbol, int load) {
  char name[128];
  snprintf(name, sizeof name, "ApksimKit-%s.dylib", part);
  ApxImage *lib = NULL;
  pthread_mutex_lock(&opening);
  for (int i = 0; i < apx_image_count && !lib; i++) if (!apx_images[i]->is_app && !strcmp(apx_images[i]->name, name)) lib = apx_images[i];
  if (!lib && load && (lib = kit_part(part))) apx_image_run_initializers(lib);
  pthread_mutex_unlock(&opening);
  return lib ? apx_image_export(lib, symbol) : NULL;
}

#ifdef APX_FUZZ
bool apx_swift_keys_in_place(void) { return true; }
void apx_load_reset(void);
void apx_load_reset(void) { current = NULL; lacks = NULL; apx_main_image = NULL; following = 0; }
#endif

ApxImage *apx_image_load(const char *path, bool is_app) {
  char *real = realpath(path, NULL);
  if (!real) BAD("cannot open %s", path);
  for (int i = 0; i < apx_image_count; i++)
    if (!strcmp(apx_images[i]->path, real)) { free(real); return apx_images[i]; }
  int fd = open(real, O_RDONLY | O_CLOEXEC);
  struct stat st;
  if (fd < 0 || fstat(fd, &st) || !S_ISREG(st.st_mode) || st.st_size < 32) BAD("%s is not a Mach-O file", path);
  Load l = {.path = real, .size = (size_t)st.st_size};
  l.file = mmap(NULL, l.size, PROT_READ, MAP_PRIVATE, fd, 0);
  const uint8_t *file = l.file;
  if (l.file == MAP_FAILED) BAD("cannot map %s", path);
  const char *before = loading;
  loading = real;
  for (Load *u = current; u; u = u->up)
    if (!strcmp(u->path, real)) BAD("%s and %s need each other, which is not supported", current->path, real);
  l.up = current;
  current = &l;

  uint32_t magic;
  memcpy(&magic, l.file, 4);
  if (magic == 0xbebafecau || magic == 0xbfbafecau) {  // universal, big-endian
    bool wide = magic == 0xbfbafecau;
    uint32_t n;
    memcpy(&n, l.file + 4, 4);
    n = __builtin_bswap32(n);
    size_t esz = wide ? 32 : 20;
    const uint8_t *e = file_range(&l, 8, (uint64_t)(n > 64 ? 64 : n) * esz);
    uint64_t off = 0, size = 0;
    for (uint32_t i = 0; i < n && i < 64; i++, e += esz) {
      uint32_t w[5];
      memcpy(w, e, 20);
      if (__builtin_bswap32(w[0]) != 0x0100000c || (__builtin_bswap32(w[1]) & 0xff) == 2) continue;  // arm64, not arm64e
      if (wide) { uint64_t q[2]; memcpy(q, e + 8, 16); off = __builtin_bswap64(q[0]); size = __builtin_bswap64(q[1]); }
      else { off = __builtin_bswap32(w[2]); size = __builtin_bswap32(w[3]); }
    }
    if (!size) BAD("%s has no arm64 slice", path);
    l.file = file_range(&l, off, size);
    l.size = size;
  }
  if (l.size < 32) BAD("%s is not a Mach-O file", path);
  uint32_t h[8];
  memcpy(h, l.file, 32);
  if (h[0] != 0xfeedfacf) BAD("%s is not a 64-bit Mach-O file", path);
  if (h[1] != 0x0100000c) BAD("%s is not built for arm64", path);
  uint32_t ncmds = h[4], cmds = h[5];
  const uint8_t *lc = file_range(&l, 32, cmds), *lc_end = lc + cmds;

  ApxImage *img = l.img = calloc(1, sizeof *img);
  img->path = real;
  img->name = strrchr(real, '/') ? strrchr(real, '/') + 1 : real;
  img->is_app = is_app;
  if (is_app && !apx_main_image) apx_main_image = img;
  uint64_t lo = UINT64_MAX, hi = 0;
  struct { uint32_t off, size; } fixups = {0}, info[5] = {{0}}, trie = {0};  // info: rebase, bind, weak, lazy, export
  // Commands are walked twice: once to check and size, once for what needs the mapping.
#define EACH_COMMAND(...)                                                                                                        \
  do {                                                                                                                           \
    const uint8_t *c_ = lc;                                                                                                      \
    for (uint32_t i_ = 0; i_ < ncmds; i_++) {                                                                                    \
      uint32_t cmd[2];                                                                                                           \
      if (lc_end - c_ < 8) BAD("%s: damaged load commands", real);                                                               \
      memcpy(cmd, c_, 8);                                                                                                        \
      if (cmd[1] < 8 || cmd[1] % 4 || cmd[1] > (size_t)(lc_end - c_)) BAD("%s: damaged load commands", real);                    \
      const uint8_t *c = c_;                                                                                                     \
      __VA_ARGS__                                                                                                                \
      c_ += cmd[1];                                                                                                              \
    }                                                                                                                            \
  } while (0)
#define WANT(n) do { if (cmd[1] < (n)) BAD("%s: damaged load command %#x", real, cmd[0]); } while (0)
  EACH_COMMAND({
    if (cmd[0] == LC_SEGMENT_64) {
      WANT(sizeof(Segment));
      Segment s;
      memcpy(&s, c, sizeof s);
      if ((uint64_t)s.nsects * sizeof(Section) > cmd[1] - sizeof s) BAD("%s: damaged segment", real);
      if (l.nseg == 32) BAD("%s has too many segments", real);
      l.seg[l.nseg++] = s;
      if (strncmp(s.segname, "__PAGEZERO", 16) && (s.vmsize || s.filesize)) {
        if (s.vmaddr + s.vmsize < s.vmaddr || s.filesize > s.vmsize) BAD("%s: damaged segment", real);
        if (s.filesize) file_range(&l, s.fileoff, s.filesize);
        if (s.vmaddr < lo) lo = s.vmaddr;
        if (s.vmaddr + s.vmsize > hi) hi = s.vmaddr + s.vmsize;
      }
    } else if (cmd[0] == LC_MAIN) {
      WANT(24);
      memcpy(&img->entryoff, c + 8, 8);
    } else if (cmd[0] == LC_DYLD_CHAINED_FIXUPS || cmd[0] == LC_DYLD_EXPORTS_TRIE) {
      WANT(16);
      memcpy(cmd[0] == LC_DYLD_EXPORTS_TRIE ? (void *)&trie : (void *)&fixups, c + 8, 8);
    } else if (cmd[0] == LC_DYLD_INFO || cmd[0] == LC_DYLD_INFO_ONLY) {
      WANT(48);
      memcpy(info, c + 8, 40);
    } else if (cmd[0] == LC_SYMTAB) {
      WANT(24);
      uint32_t s[4];
      memcpy(s, c + 8, 16);
      img->symtab = file_range(&l, s[0], (uint64_t)s[1] * sizeof(Nlist));
      img->nsyms = s[1];
      img->strtab = file_range(&l, s[2], s[3]);
      img->strsize = s[3];
    } else if (cmd[0] == LC_DYSYMTAB) {
      WANT(80);
      uint32_t s[2];
      memcpy(&img->first_ext, c + 16, 4);
      memcpy(&img->next_ext, c + 20, 4);
      memcpy(s, c + 56, 8);
      img->indirect = file_range(&l, s[0], (uint64_t)s[1] * 4);
      img->nindirect = s[1];
    } else if (cmd[0] == LC_ENCRYPTION_INFO_64) {
      WANT(20);
      uint32_t id;
      memcpy(&id, c + 16, 4);
      if (id) BAD("%s is encrypted (an App Store build): it cannot run anywhere but on a device signed in to its owner's account", img->name);
    } else if (cmd[0] == LC_BUILD_VERSION) {
      WANT(24);
      uint32_t platform;
      memcpy(&platform, c + 8, 4);
      if (platform != 2 && platform != 7) BAD("%s is not an iOS binary (platform %u)", img->name, platform);
    }
  });
  if (lo >= hi || hi - lo < 4096 || hi - lo > (1ull << 32)) BAD("%s: damaged: no usable segments", real);
  img->min_vm = lo;
  img->vm_size = hi - lo;
  img->base = mmap(NULL, img->vm_size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  if (img->base == MAP_FAILED) BAD("cannot reserve %llu bytes for %s", (unsigned long long)img->vm_size, real);
  img->slide = (intptr_t)img->base - (intptr_t)lo;
  img->text = img->base;
  uint64_t copied = 0;  // from here on __TEXT is not the file's
  for (int i = 0; i < l.nseg; i++) {
    Segment *s = &l.seg[i];
    if (!s->filesize || !strncmp(s->segname, "__PAGEZERO", 16)) continue;
    uint8_t *to = img->base + (s->vmaddr - lo);
    uint64_t at = (uint64_t)(l.file - file) + s->fileoff, page = (uint64_t)sysconf(_SC_PAGESIZE), mapped = 0;
    // Ours are mapped: Foundation's Swift library is 48 MB, most of it data for the languages of the world, and only what is read comes
    // into memory. Their code needs no copy, and nobody has to tell the processor about it. Other files may be replaced while they are
    // in use, and are copied.
    if (!is_app && s->filesize > 1 << 20 && !(at % page) && !((uintptr_t)to % page)) {
      mapped = s->filesize / page * page;
      if (mmap(to, mapped, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, fd, (off_t)at) == MAP_FAILED) BAD("cannot map %s", path);
    }
    memcpy(to + mapped, l.file + s->fileoff + mapped, s->filesize - mapped);
    if (!strncmp(s->segname, "__TEXT", 16)) { img->text = img->base + (s->vmaddr - lo); img->text_size = s->vmsize; copied = mapped; }
  }
  close(fd);
  if (trie.size) { img->exports = file_range(&l, trie.off, trie.size); img->exports_size = trie.size; }
  else if (info[4].size) { img->exports = file_range(&l, info[4].off, info[4].size); img->exports_size = info[4].size; }

  bool swift = false, cxx = false;
  ApxSect code = {0};
  EACH_COMMAND({
    if (cmd[0] == LC_SEGMENT_64) {
      Segment s;
      memcpy(&s, c, sizeof s);
      for (uint32_t k = 0; k < s.nsects; k++) {
        Section sect;
        memcpy(&sect, c + sizeof s + k * sizeof sect, sizeof sect);
        if (s.vmsize && strncmp(s.segname, "__PAGEZERO", 16)) note_section(img, &sect);
        if (sect.size && !strncmp(sect.sectname, "__text", 16)) code = (ApxSect){vm_range(img, sect.addr, sect.size), sect.size};
      }
    } else if (cmd[0] == LC_LOAD_DYLIB || cmd[0] == LC_LOAD_WEAK_DYLIB || cmd[0] == LC_REEXPORT_DYLIB ||
               cmd[0] == LC_LOAD_UPWARD_DYLIB) {
      WANT(24);
      uint32_t name_off;
      memcpy(&name_off, c + 8, 4);
      if (name_off >= cmd[1] || !memchr(c + name_off, 0, cmd[1] - name_off)) BAD("%s: damaged library name", real);
      const char *name = (const char *)c + name_off;
      if (!strcmp(name, "@rpath/XCTest.framework/XCTest") || !strcmp(name, "@rpath/XCUIAutomation.framework/XCUIAutomation"))
        name = "/System/Library/Frameworks/XCTest.framework/XCTest";
      if (!strcmp(name, "@rpath/libXCTestSwiftSupport.dylib")) name = "/usr/lib/swift/libswiftXCTest.dylib";
      if (img->ndeps == 256) BAD("%s needs too many libraries", real);
      int slot = img->ndeps++;
      img->dep_names[slot] = strdup(name);
      if (is_swift_library(name)) {
        if (apx_image_count == 0) BAD("the frameworks must be loaded first");
        swift = true;
        img->deps[slot] = swift_library(name, img->name);
        if (!img->deps[slot] && !is_app) BAD("%s needs %s, which is not beside it", img->name, name);
      } else if ((is_app || !strncmp(img->name, "libswift", 8)) && is_cxx(name)) {
        cxx = true;
      } else if (!strncmp(name, "/usr/lib/libstdc++.6.", 21)) {
        img->gnu_cxx = slot + 1;
      } else if (is_app && is_javascript(name)) {
        if (apx_image_count == 0) BAD("the frameworks must be loaded first");
        img->deps[slot] = javascript_library(img->name);
      } else {
        char *dep = is_app ? dependency_path(name, real) : NULL;
        if (dep) {
          if (apx_image_count == 0) BAD("the frameworks must be loaded first");
          img->deps[slot] = apx_image_load(dep, true);
          free(dep);
        } else if (name[0] == '@' && cmd[0] != LC_LOAD_WEAK_DYLIB) {
          BAD("%s needs %s, which is not in the app's bundle", img->name, name);
        }
      }
    }
  });
  // The Objective-C side comes first, as the Swift side is bound to it.
  int named = img->ndeps;
  bool part_of_ours = !strncmp(img->name, "ApksimKit-", 10);  // some are linked with others: build.py's NEEDS
  for (int i = is_app || part_of_ours ? 0 : named; i <= named; i++) {
    char own[64] = "";
    if (i == named && (is_app || sscanf(img->name, "libswift%63[^.]", own) != 1)) break;
    ApxImage *part = i < named ? img->deps[i] ? NULL : framework_part(img->dep_names[i]) : kit_part(own);
    if (!part) continue;
    if (img->ndeps == 256) BAD("%s needs too many libraries", real);
    img->deps[img->ndeps++] = part;
  }
  for (int i = 0; swift && i < named; i++) if (!img->deps[i]) img->deps[i] = swift_side(img->dep_names[i], img->name, is_app);
  if (swift && is_app && code.addr) use_linux_thread_register(code.addr, code.size);

  if (cxx) {
    if (apx_image_count == 0) BAD("the frameworks must be loaded first");
    ApxImage *lib = cxx_library(img->name);
    if (img->ndeps == 256) BAD("%s needs too many libraries", real);
    img->deps[img->ndeps++] = lib;  // for its initializers; its symbols are found in any image of ours
  }

  if (fixups.size) chained_fixups(&l, fixups.off, fixups.size);
  if (info[0].size) { const uint8_t *p = file_range(&l, info[0].off, info[0].size); rebase_opcodes(&l, p, p + info[0].size); }
  if (info[1].size) { const uint8_t *p = file_range(&l, info[1].off, info[1].size); bind_opcodes(&l, p, p + info[1].size, false, false); }
  if (info[3].size) { const uint8_t *p = file_range(&l, info[3].off, info[3].size); bind_opcodes(&l, p, p + info[3].size, true, false); }
  if (info[2].size) { const uint8_t *p = file_range(&l, info[2].off, info[2].size); bind_opcodes(&l, p, p + info[2].size, false, true); }

  say_missing(img);
  if (apx_image_count == 256) BAD("too many images");
  int index = apx_image_count;
  if (img->tlv.size) {
    img->tlv_size = img->tlv_data.size + img->tlv_bss.size;
    if (img->tlv_data.addr && img->tlv_bss.addr) {
      if (img->tlv_bss.addr < img->tlv_data.addr + img->tlv_data.size) BAD("%s: damaged thread-local sections", real);
      img->tlv_size = (size_t)(img->tlv_bss.addr + img->tlv_bss.size - img->tlv_data.addr);
    }
    pthread_key_create(&img->tlv_key, free);
    extern void apx_tlv_get(void);
    TlvDescriptor *d = (TlvDescriptor *)img->tlv.addr;
    for (size_t i = 0; i < img->tlv.size / sizeof *d; i++) { d[i].thunk = (void *)apx_tlv_get; d[i].key = (uint64_t)index; }
  }
  if (img->text_size) {
    __builtin___clear_cache((char *)img->text + copied, (char *)img->text + img->text_size);
    if (mprotect(img->text, img->text_size, PROT_READ | PROT_EXEC)) BAD("cannot make %s's code executable (is this container's seccomp or SELinux policy forbidding it?)", img->name);
  }
  apx_images[apx_image_count++] = img;
  loading = before;
  current = l.up;
  apx_objc_add_image(img);
  if (!current) apx_images_added();
  return img;
}

void apx_image_run_initializers(ApxImage *img) {
  if (img->initialized) return;
  img->initialized = true;
  if (metal && img->is_app) apx_image_run_initializers(metal);
  for (int i = 0; i < img->ndeps; i++)
    if (img->deps[i]) apx_image_run_initializers(img->deps[i]);
  apx_objc_run_loads(img);
  typedef void (*Init)(int, char **, char **, char **);
  char *apple[] = {NULL};
  Init *f = (Init *)img->mod_init.addr;
  for (size_t i = 0; i < img->mod_init.size / 8; i++) f[i](apx_argc, apx_argv, environ, apple);
  uint32_t *o = (uint32_t *)img->init_offsets.addr;
  for (size_t i = 0; i < img->init_offsets.size / 4; i++) ((Init)(img->text + o[i]))(apx_argc, apx_argv, environ, apple);
}

// The image that holds pc, the nearest symbol before it (NULL if none; without the leading underscore, ends in a 0) and
// the symbol's address.
ApxImage *apx_image_at(const void *pc, const char **symbol, const uint8_t **start) {
  *symbol = NULL;
  for (int i = 0; i < apx_image_count; i++) {
    ApxImage *img = apx_images[i];
    const uint8_t *p = pc;
    if (p < img->base || p >= img->base + img->vm_size) continue;
    uint64_t vm = (uint64_t)(p - img->base) + img->min_vm, best = 0;
    for (uint32_t k = 0; k < img->nsyms; k++) {
      Nlist n;
      memcpy(&n, img->symtab + k * sizeof n, sizeof n);
      if ((n.type & 0xe0) || (n.type & 0xe) != 0xe || n.value > vm || n.value < best || n.value < img->min_vm || n.strx >= img->strsize) continue;
      const char *name = (const char *)img->strtab + n.strx;
      if (!memchr(name, 0, img->strsize - n.strx)) continue;
      best = n.value;
      *symbol = name + (*name == '_');
      *start = img->base + (n.value - img->min_vm);
    }
    return img;
  }
  return NULL;
}

// dlopen's work: an image of the app's bundle or data folder, loaded with what it needs and its initializers run.
ApxImage *apx_image_open(const char *path, bool load, char *why, size_t cap) {
  bool script = is_javascript(path);
  if (script && apx_param("javascriptLibrary")) path = apx_param("javascriptLibrary");
  char *file = NULL, *below = NULL;
  if (path[0] == '@') file = dependency_path(path, apx_argv[0]);
  else if (path[0] == '/') file = strdup(path);
  else {  // `Name.framework/Name`, as Dart asks for its native assets: along the app's run paths, then from the current folder
    if (path[0] != '.' && asprintf(&below, "@rpath/%s", path) > 0) file = dependency_path(below, apx_argv[0]);
    if (!file) file = strdup(path);
    free(below);
  }
  char *real = file ? realpath(file, NULL) : NULL;
  free(file);
  if (!real) { snprintf(why, cap, "dlopen(%s): no such file", path); return NULL; }
  uint32_t magic = 0;
  int fd = open(real, O_RDONLY | O_CLOEXEC);
  bool macho = fd >= 0 && read(fd, &magic, 4) == 4 && (magic == 0xfeedfacf || magic == 0xbebafecau || magic == 0xbfbafecau);
  if (fd >= 0) close(fd);
  ApxImage *img = NULL;
  pthread_mutex_lock(&opening);
  for (int i = 0; i < apx_image_count && !img; i++) if (!strcmp(apx_images[i]->path, real)) img = apx_images[i];
  if (!img && !macho) snprintf(why, cap, "dlopen(%s): not a mach-o file", path);
  else if (!img && !load) snprintf(why, cap, "dlopen(%s): not loaded", path);
  else if (!img) img = apx_image_load(real, !script);
  if (img) apx_image_run_initializers(img);
  pthread_mutex_unlock(&opening);
  free(real);
  return img;
}

void apx_symbolize(const void *pc, char *out, size_t cap) {
  const char *name;
  const uint8_t *start;
  ApxImage *img = apx_image_at(pc, &name, &start);
  if (img) {
    if (name) snprintf(out, cap, "%s`%s + %td", img->name, name, (const uint8_t *)pc - start);
    else snprintf(out, cap, "%s + %#tx", img->name, (const uint8_t *)pc - img->base);
    return;
  }
  // A host function that is not exported has only its offset in the file, which addr2line takes.
  Dl_info d;
  if (!dladdr(pc, &d) || !d.dli_fname) { snprintf(out, cap, "%p", pc); return; }
  const char *file = strrchr(d.dli_fname, '/') ? strrchr(d.dli_fname, '/') + 1 : d.dli_fname;
  if (d.dli_sname) snprintf(out, cap, "%s`%s + %ld", file, d.dli_sname, (long)((char *)pc - (char *)d.dli_saddr));
  else snprintf(out, cap, "%s + %#lx", file, (long)((char *)pc - (char *)d.dli_fbase));
}
