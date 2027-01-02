// Compiles runtime/macho.c or runtime/archive.c for the build machine, for tests/loader.py. Nothing loaded is executed.
//   loader_fuzz macho SEED COUNT FILE      loads COUNT mutations of FILE; each must load or be refused with a message
//   loader_fuzz unzip ZIP DIR | app DIR | plist FILE KEY | zip ZIP DIR
//   loader_fuzz import ZIP DIR FAIL...     the renames of these numbers fail, counted from 1
#include "../runtime/archive.h"
#include "../runtime/host.h"
#include <errno.h>
#include <fcntl.h>
#include <setjmp.h>
#include <stdarg.h>
#include <sys/mman.h>
#include <unistd.h>

static jmp_buf refused;
static char message[1024];
void apx_fail(int code, const char *fmt, ...) {
  (void)code;
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(message, sizeof message, fmt, ap);
  va_end(ap);
  longjmp(refused, 1);
}
int apx_argc;
char **apx_argv;
void apx_log(const char *l) { (void)l; }
static char gap[256];
void apx_gap(const char *l) { snprintf(gap, sizeof gap, "%s", l); }
const char *apx_param(const char *k) { return strcmp(k, "bundlePath") ? NULL : "/nonexistent"; }
void apx_objc_add_image(ApxImage *i) { (void)i; }
void apx_objc_run_loads(ApxImage *i) { (void)i; }
void *apx_class_symbol(const char *n, bool m) { (void)n; (void)m; static long c[8]; return c; }
void *apx_thunk_missing(const char *n) { free((void *)n); static long c[8]; return c; }
void *apx_ehtype_symbol(const char *n) { (void)n; static long c[3]; return c; }
ObjcClass *apx_class_in_type(const char *n) { (void)n; return NULL; }
void apx_tlv_get(void) {}
const ApxSym apx_syms_objc[] = {{NULL, NULL}};
void apx_eh_use_cxx(ApxImage *i) { (void)i; }
void apx_images_added(void) {}
void *apx_sqlite(const char *n) { (void)n; return NULL; }
void *apx_gl_stub(const char *n) { (void)n; return NULL; }

void apx_load_reset(void);
static uint64_t state;
static uint64_t rnd(uint64_t n) { state ^= state << 13; state ^= state >> 7; state ^= state << 17; return state % n; }
static int fuzz(uint64_t seed, int count, const char *path) {
  FILE *f = fopen(path, "rb");
  static uint8_t orig[8 << 20], buf[8 << 20];
  size_t n = f ? fread(orig, 1, sizeof orig, f) : 0;
  if (!n) return 2;
  uint32_t cmds;
  size_t head = orig[0] == 0xca ? 4096 : 0;  // the fat file tests/loader.py makes has its slice there
  memcpy(&cmds, orig + head + 20, 4);
  char tmp[] = "/tmp/apxfuzzXXXXXX";
  int fd = mkstemp(tmp), loaded = 0;
  bool found = false;
  for (int i = 0; i < count; i++) {
    state = (seed + (uint64_t)i) * 0x9e3779b97f4a7c15u + 1;
    memcpy(buf, orig, n);
    size_t len = n;
    for (int k = (int)rnd(6); i && k >= 0; k--) {
      size_t at = rnd(3) ? (head && !rnd(4) ? rnd(32) : head + rnd(32 + cmds)) : n - 1 - rnd(n < 20000 ? n : 20000);  // load commands, or the link-edit tables at the end
      switch (rnd(5)) {
        case 0: buf[at] ^= (uint8_t)(1u << rnd(8)); break;
        case 1: buf[at] = (uint8_t)rnd(256); break;
        case 2: { uint32_t v = rnd(2) ? 0xffffffffu - (uint32_t)rnd(64) : (uint32_t)rnd(n + 100); if (at + 4 <= n) memcpy(buf + (at & ~3ul), &v, 4); break; }
        case 3: { uint64_t v = ~rnd(4096); if (at + 8 <= n) memcpy(buf + (at & ~7ul), &v, 8); break; }
        default: if (!rnd(20)) len = rnd(n);
      }
    }
    if (ftruncate(fd, 0) || pwrite(fd, buf, len, 0) != (ssize_t)len) return 2;
    if (!setjmp(refused)) {
      ApxImage *img = apx_image_load(tmp, rnd(2));
      loaded++;
      char s[256];
      found = apx_image_export(img, "_main") != NULL;
      apx_image_export(img, "_OBJC_CLASS_$_NSObject");
      apx_symbolize(img->text + rnd(img->vm_size), s, sizeof s);
      munmap(img->base, img->vm_size);
      free(img->path);
      free(img);
    } else if (!message[0]) { fprintf(stderr, "refused without a message\n"); return 1; }
    apx_image_count = 0;
    apx_load_reset();
  }
  unlink(tmp);
  printf("%s: %d mutations, %d loaded, the others refused; last: %s\n", strrchr(path, '/') + 1, count, loaded, message);
  if (count == 1) printf("_main %s, gap: %s\n", found ? "found" : "not found", gap);
  return loaded ? 0 : 1;
}
// In place of the C library's, for what a test cannot have otherwise: a disk that fails between two renames.
static unsigned failing, renames;
int rename(const char *from, const char *to) {
  if (failing >> ++renames & 1) { errno = EIO; return -1; }
  return renameat(AT_FDCWD, from, AT_FDCWD, to);
}
static const char *const container[] = {"Documents", "Library", "tmp", NULL};
static int say(char *err) { puts(err ? err : "ok"); return err ? 1 : 0; }
int main(int argc, char **argv) {
  if (argc == 5 && !strcmp(argv[1], "macho")) return fuzz(strtoull(argv[2], NULL, 10), atoi(argv[3]), argv[4]);
  if (argc == 4 && !strcmp(argv[1], "unzip")) return say(apx_unzip(argv[2], argv[3]));
  if (argc == 3 && !strcmp(argv[1], "app")) { char *a = apx_find_app(argv[2]); puts(a ? a : "none"); return !a; }
  if (argc == 4 && !strcmp(argv[1], "plist")) { char *a = apx_plist_string(argv[2], argv[3]); puts(a ? a : "none"); return !a; }
  if (argc == 4 && !strcmp(argv[1], "zip")) { long n; return say(apx_zip_dirs(argv[2], argv[3], container, &n)); }
  if (argc >= 4 && !strcmp(argv[1], "import")) {
    for (int i = 4; i < argc; i++) failing |= 1u << atoi(argv[i]);
    return say(apx_unzip_dirs(argv[2], argv[3], container));
  }
  return 2;
}
