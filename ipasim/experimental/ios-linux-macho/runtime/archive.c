#include "archive.h"
#include "host.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <ftw.h>
#include <limits.h>
#include <stdarg.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <zlib.h>

static char *say(const char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  char *s;
  if (vasprintf(&s, fmt, ap) < 0) s = strdup("out of memory");
  va_end(ap);
  return s;
}
int apx_mkdirs(const char *path) {
  char p[PATH_MAX];
  if (snprintf(p, sizeof p, "%s", path) >= (int)sizeof p) { errno = ENAMETOOLONG; return -1; }
  for (char *s = p + 1; *s; s++)
    if (*s == '/') { *s = 0; if (mkdir(p, 0755) && errno != EEXIST) return -1; *s = '/'; }
  if (!mkdir(p, 0755)) return 0;
  struct stat st;
  if (errno != EEXIST) return -1;
  if (stat(p, &st) == 0 && S_ISDIR(st.st_mode)) return 0;
  errno = ENOTDIR;
  return -1;
}
static int remove_one(const char *p, const struct stat *s, int type, struct FTW *f) { (void)s; (void)type; (void)f; return remove(p); }
char *apx_remove_tree(const char *path) {
  struct stat s;
  if (lstat(path, &s)) return NULL;
  if (nftw(path, remove_one, 32, FTW_DEPTH | FTW_PHYS)) return say("cannot remove %s: %s", path, strerror(errno));
  return NULL;
}

// ---- Reading ----
typedef struct { const uint8_t *p; size_t n; } Bytes;
static uint32_t u16(const uint8_t *p) { return p[0] | (uint32_t)p[1] << 8; }
static uint32_t u32(const uint8_t *p) { return u16(p) | u16(p + 2) << 16; }

static bool safe_name(const char *n) {
  if (!*n || *n == '/' || strchr(n, '\\')) return false;
  for (const char *p = n; *p;) {
    const char *e = strchrnul(p, '/');
    if (e - p == 2 && p[0] == '.' && p[1] == '.') return false;
    p = *e ? e + 1 : e;
  }
  return true;
}
// Whether a link at `name` (relative to the root) with this target stays inside the root. The folders before it are
// real ones (open_folder), but what the target names may be links themselves, and ".." after one leads out of the
// folder that it points at, wherever that is: so ".." may only come first.
static bool safe_link(const char *name, const char *target) {
  if (!*target || *target == '/') return false;
  int depth = -1;  // of the folder the link is in: "l" is in the root
  bool named = false;
  for (const char *p = name; *p;) {
    const char *e = strchrnul(p, '/');
    if (e != p && !(e - p == 1 && *p == '.')) depth++;
    p = *e ? e + 1 : e;
  }
  for (const char *p = target; *p;) {
    const char *e = strchrnul(p, '/');
    if (e - p == 2 && !strncmp(p, "..", 2)) { if (named || --depth < 0) return false; }
    else if (e != p && !(e - p == 1 && *p == '.')) named = true;
    p = *e ? e + 1 : e;
  }
  return true;
}
// Opens the folder that the first n characters of `name` lead to from root, and makes what is missing of it; -1: errno.
// Each part is opened in the one before it and none may be a link: an entry would go wherever an earlier entry points.
static int open_folder(int root, const char *name, size_t n) {
  int at = openat(root, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  for (const char *p = name, *end = name + n; p < end && at >= 0;) {
    const char *e = memchr(p, '/', (size_t)(end - p));
    if (!e) e = end;
    if (e != p && !(e - p == 1 && *p == '.')) {
      char part[PATH_MAX];
      snprintf(part, sizeof part, "%.*s", (int)(e - p), p);
      int next = -1;
      if (!mkdirat(at, part, 0755) || errno == EEXIST)
        next = openat(at, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
      int why = errno;
      close(at);
      errno = why;
      at = next;
    }
    p = e + 1;
  }
  return at;
}

static char *inflate_to(int fd, const uint8_t *in, uint32_t in_len, uint32_t method, uint32_t size, uint32_t crc, const char *name) {
  uint32_t got = 0, sum = 0;
  if (method == 0) {
    if (in_len != size) return say("%s: sizes do not agree", name);
    for (uint32_t off = 0; off < size;) {
      ssize_t w = write(fd, in + off, size - off);
      if (w <= 0) return say("cannot write %s: %s", name, strerror(errno));
      off += (uint32_t)w;
    }
    got = size;
    sum = (uint32_t)crc32(0, in, size);
  } else {
    static __thread uint8_t out[1 << 16];
    z_stream z = {.next_in = (Bytef *)in, .avail_in = in_len};
    if (inflateInit2(&z, -15) != Z_OK) return say("out of memory");
    int r;
    char *err = NULL;
    do {
      z.next_out = out;
      z.avail_out = sizeof out;
      r = inflate(&z, Z_NO_FLUSH);
      uint32_t n = (uint32_t)(sizeof out - z.avail_out);
      if ((r != Z_OK && r != Z_STREAM_END) || n > size - got) { err = say("%s is damaged", name); break; }
      if (!n && r != Z_STREAM_END) { err = say("%s is cut short", name); break; }
      sum = (uint32_t)crc32(sum, out, n);
      for (uint32_t off = 0; off < n && !err;) {
        ssize_t w = write(fd, out + off, n - off);
        if (w <= 0) err = say("cannot write %s: %s", name, strerror(errno));
        else off += (uint32_t)w;
      }
      got += n;
    } while (r != Z_STREAM_END && !err);
    inflateEnd(&z);
    if (err) return err;
  }
  return got != size || sum != crc ? say("%s is damaged (checksum)", name) : NULL;
}

static char *unzip_entry(Bytes z, const uint8_t *c, const char *name, int root) {
  uint32_t flags = u16(c + 8), method = u16(c + 10), crc = u32(c + 16), clen = u32(c + 20), size = u32(c + 24), off = u32(c + 42);
  uint32_t mode = u32(c + 38) >> 16;
  if (flags & 1) return say("%s is encrypted with a password", name);
  if (method != 0 && method != 8) return say("%s uses compression method %u, which is not supported", name, method);
  if (off > z.n || z.n - off < 30 || u32(z.p + off) != 0x04034b50) return say("%s: damaged entry", name);
  size_t data = (size_t)off + 30 + u16(z.p + off + 26) + u16(z.p + off + 28);
  if (data > z.n || clen > z.n - data) return say("%s runs past the end of the archive", name);
  const char *slash = strrchr(name, '/'), *last = slash ? slash + 1 : name;
  int dir = open_folder(root, name, (size_t)(last - name));
  if (dir < 0 && (errno == ENOTDIR || errno == ELOOP))
    return say("%s goes through something that is not a folder", name);
  if (dir < 0) return say("cannot create %s: %s", name, strerror(errno));
  char *err = NULL, target[1024] = {0};
  if (S_ISLNK(mode) && *last) {
    int mem = memfd_create("link", MFD_CLOEXEC);
    if (size >= sizeof target) err = say("%s: link too long", name);
    else if (mem < 0) err = say("memfd: %s", strerror(errno));
    else err = inflate_to(mem, z.p + data, clen, method, size, crc, name);
    if (!err && pread(mem, target, size, 0) != (ssize_t)size) err = say("%s: cannot read link", name);
    if (mem >= 0) close(mem);
    if (!err && (strlen(target) != size || !safe_link(name, target))) err = say("%s links outside the archive", name);
    if (!err && symlinkat(target, dir, last)) err = say("cannot create %s: %s", name, strerror(errno));
  } else if (*last) {
    // O_EXCL and O_NOFOLLOW: an entry can neither replace an earlier one nor write through a link.
    int fd = openat(dir, last, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode & 0111 ? 0755 : 0644);
    if (fd < 0)
      err = errno == EEXIST ? say("%s is in the archive twice", name)
                            : say("cannot create %s: %s", name, strerror(errno));
    else err = inflate_to(fd, z.p + data, clen, method, size, crc, name);
    if (fd >= 0 && close(fd) && !err) err = say("cannot write %s: %s", name, strerror(errno));
  }
  close(dir);
  return err;
}

char *apx_unzip(const char *zip, const char *dir) {
  int fd = open(zip, O_RDONLY | O_CLOEXEC);
  struct stat st;
  if (fd < 0 || fstat(fd, &st)) { char *e = say("cannot open %s: %s", zip, strerror(errno)); if (fd >= 0) close(fd); return e; }
  if (!S_ISREG(st.st_mode) || st.st_size < 22) { close(fd); return say("%s is not a zip archive", zip); }
  Bytes z = {mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, fd, 0), (size_t)st.st_size};
  close(fd);
  if (z.p == MAP_FAILED) return say("cannot map %s", zip);
  char *err = NULL;
  int root = -1;
  size_t end = z.n - 22, low = z.n > 65557 ? z.n - 65557 : 0;
  while (u32(z.p + end) != 0x06054b50) { if (end == low) { err = say("%s is not a zip archive", zip); goto out; } end--; }
  uint32_t count = u16(z.p + end + 10), clen = u32(z.p + end + 12), coff = u32(z.p + end + 16);
  if (count == 0xffff || coff == 0xffffffff) { err = say("%s is a zip64 archive, which is not supported", zip); goto out; }
  if (coff > end || clen > end - coff) { err = say("%s: damaged directory", zip); goto out; }
  if (apx_mkdirs(dir) || (root = open(dir, O_RDONLY | O_DIRECTORY | O_CLOEXEC)) < 0) {
    err = say("cannot create %s: %s", dir, strerror(errno));
    goto out;
  }
  uint64_t total = 0;
  const uint8_t *c = z.p + coff, *stop = c + clen;
  for (uint32_t i = 0; i < count && !err; i++) {
    if (stop - c < 46 || u32(c) != 0x02014b50) { err = say("%s: damaged directory", zip); break; }
    uint32_t nlen = u16(c + 28), more = u16(c + 30) + u16(c + 32);
    if ((size_t)(stop - c) < 46u + nlen + more || nlen >= PATH_MAX) { err = say("%s: damaged directory", zip); break; }
    char name[PATH_MAX];
    memcpy(name, c + 46, nlen);
    name[nlen] = 0;
    total += u32(c + 24);
    if (strlen(name) != nlen || !safe_name(name)) err = say("%s holds an unsafe path: %s", zip, name);
    else if (total > (8ull << 30)) err = say("%s unpacks to more than 8 GB", zip);
    else if (strncmp(name, "__MACOSX/", 9)) err = unzip_entry(z, c, name, root);
    c += 46 + nlen + more;
  }
out:
  if (root >= 0) close(root);
  munmap((void *)z.p, z.n);
  return err;
}

// ---- Writing ----
typedef struct { FILE *f; FILE *dir; uint32_t count; char *err; const char *root; } Writer;
static Writer *writing;
static void p16(FILE *f, uint32_t v) { fputc((int)(v & 255), f); fputc((int)(v >> 8 & 255), f); }
static void p32(FILE *f, uint32_t v) { p16(f, v & 0xffff); p16(f, v >> 16); }
static int zip_one(const char *path, const struct stat *s, int type, struct FTW *ftw) {
  (void)ftw;
  Writer *w = writing;
  const char *name = path + strlen(w->root) + 1;
  static const char *const skipped[] = {"Library/Caches", "Library/SplashBoard"};
  for (int i = 0; i < 2; i++) { size_t n = strlen(skipped[i]); if (!strncmp(name, skipped[i], n) && (!name[n] || name[n] == '/')) return 0; }
  bool dir = type == FTW_D;
  if (!dir && type != FTW_F && type != FTW_SL) return 0;
  uint8_t *data = NULL;
  size_t n = 0;
  if (type == FTW_SL) {
    data = calloc(1, PATH_MAX);
    ssize_t r = readlink(path, (char *)data, PATH_MAX - 1);
    if (r <= 0 || !safe_link(name, (char *)data)) { free(data); return 0; }
    n = (size_t)r;
  } else if (!dir) {
    FILE *in = fopen(path, "rb");
    if (!in) { w->err = say("cannot read %s: %s", path, strerror(errno)); return 1; }
    if ((uint64_t)s->st_size > (2ull << 30)) { fclose(in); w->err = say("%s is too large to export", path); return 1; }
    n = (size_t)s->st_size;
    data = malloc(n + 1);
    n = data ? fread(data, 1, n, in) : 0;
    bool bad = !data || ferror(in);
    fclose(in);
    if (bad) { free(data); w->err = say("cannot read %s", path); return 1; }
  }
  uint32_t crc = data ? (uint32_t)crc32_z(0, data, n) : 0, off = (uint32_t)ftell(w->f), clen = (uint32_t)n, method = 0;
  if (n > 64) {
    uLong cap = deflateBound(NULL, n) + 64;
    uint8_t *out = malloc(cap);
    z_stream z = {.next_in = data, .avail_in = (uInt)n, .next_out = out, .avail_out = (uInt)cap};
    if (out && deflateInit2(&z, 6, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY) == Z_OK) {
      if (deflate(&z, Z_FINISH) == Z_STREAM_END && z.total_out < n) { clen = (uint32_t)z.total_out; method = 8; free(data); data = out; out = NULL; }
      deflateEnd(&z);
    }
    free(out);
  }
  uint32_t nlen = (uint32_t)strlen(name) + dir;
  for (int central = 0; central < 2; central++) {
    FILE *o = central ? w->dir : w->f;
    p32(o, central ? 0x02014b50 : 0x04034b50);
    if (central) p16(o, 0x0314);
    p16(o, 20); p16(o, 0x800); p16(o, method); p16(o, 0); p16(o, 0x21);
    p32(o, crc); p32(o, clen); p32(o, (uint32_t)n); p16(o, nlen); p16(o, 0);
    if (central) { p16(o, 0); p16(o, 0); p16(o, 0); p32(o, (uint32_t)s->st_mode << 16); p32(o, off); }
    fputs(name, o);
    if (dir) fputc('/', o);
  }
  if (clen) fwrite(data, 1, clen, w->f);  // a folder has none
  free(data);
  if (++w->count > 65000) { w->err = say("too many files to export"); return 1; }
  if (ferror(w->f) || ferror(w->dir)) { w->err = say("cannot write the archive: %s", strerror(errno)); return 1; }
  return 0;
}
char *apx_zip_dirs(const char *zip, const char *root, const char *const *names, long *bytes) {
  static pthread_mutex_t one = PTHREAD_MUTEX_INITIALIZER;  // nftw's callback has no context
  char tmp[PATH_MAX], *dirbuf = NULL;
  size_t dirlen = 0;
  if (snprintf(tmp, sizeof tmp, "%s.%d.tmp", zip, getpid()) >= (int)sizeof tmp) return say("path too long");
  Writer w = {.f = fopen(tmp, "wbx"), .root = root};
  if (!w.f) return say("cannot write %s: %s", tmp, strerror(errno));
  w.dir = open_memstream(&dirbuf, &dirlen);
  pthread_mutex_lock(&one);
  writing = &w;
  for (; *names && !w.err; names++) {
    char p[PATH_MAX];
    snprintf(p, sizeof p, "%s/%s", root, *names);
    if (!access(p, F_OK) && nftw(p, zip_one, 32, FTW_PHYS) && !w.err) w.err = say("cannot read %s: %s", p, strerror(errno));
  }
  pthread_mutex_unlock(&one);
  fclose(w.dir);
  long off = ftell(w.f);
  fwrite(dirbuf, 1, dirlen, w.f);
  p32(w.f, 0x06054b50); p32(w.f, 0); p16(w.f, w.count); p16(w.f, w.count); p32(w.f, (uint32_t)dirlen); p32(w.f, (uint32_t)off); p16(w.f, 0);
  free(dirbuf);
  long size = ftell(w.f);
  if (!w.err && size > 0xf0000000L) w.err = say("the container is too large to export");
  bool bad = ferror(w.f);
  if ((fclose(w.f) || bad) && !w.err) w.err = say("cannot write %s: %s", tmp, strerror(errno));
  if (!w.err && rename(tmp, zip)) w.err = say("cannot write %s: %s", zip, strerror(errno));
  if (w.err) unlink(tmp);
  else *bytes = size;
  return w.err;
}

// The new folders are made in full beside the old ones, on the same disk, and then only renamed: a bad archive or a
// full disk changes nothing, and a rename that fails takes back those before it.
char *apx_unzip_dirs(const char *zip, const char *root, const char *const *names) {
  enum { MOST = 8 };
  char *work = say("%s/.import-XXXXXX", root), *in = NULL, *out = NULL, *err = NULL;
  char *live[MOST] = {0}, *fresh[MOST] = {0}, *old[MOST] = {0};
  bool moved[MOST] = {0}, any = false;
  int n = 0;
  if (!mkdtemp(work)) err = say("cannot write to %s: %s", root, strerror(errno));
  in = say("%s/new", work);
  out = say("%s/old", work);
  if (!err && (apx_mkdirs(in) || apx_mkdirs(out))) err = say("cannot write to %s: %s", root, strerror(errno));
  if (!err) err = apx_unzip(zip, in);
  for (; n < MOST && names[n]; n++) {
    struct stat s;
    live[n] = say("%s/%s", root, names[n]);
    fresh[n] = say("%s/%s", in, names[n]);
    old[n] = say("%s/%s", out, names[n]);
    if (err) continue;
    if (!lstat(fresh[n], &s) && S_ISDIR(s.st_mode)) { any = true; continue; }
    err = apx_remove_tree(fresh[n]);  // it has none of this name: an empty one
    if (!err && mkdir(fresh[n], 0755)) err = say("cannot write to %s: %s", root, strerror(errno));
  }
  if (!err && !any) err = say("not an app container archive (no Documents, Library or tmp at its top): %s", zip);
  for (int i = 0; i < n && !err; i++) {
    moved[i] = !rename(live[i], old[i]);
    if ((moved[i] || errno == ENOENT) && !rename(fresh[i], live[i])) continue;
    err = say("cannot replace %s: %s", live[i], strerror(errno));
    for (int k = i; k >= 0; k--) {
      if (k < i && rename(live[k], fresh[k])) continue;
      if (moved[k]) moved[k] = rename(old[k], live[k]) != 0;
    }
  }
  if (err) {  // what is in `out` now could not be put back, and is the only copy
    free(apx_remove_tree(in));
    if (rmdir(out) && (errno == ENOTEMPTY || errno == EEXIST)) {
      char *why = err;
      err = say("%s; the old data is in %s", why, out);
      free(why);
    }
    else rmdir(work);
  } else free(apx_remove_tree(work));
  for (int i = 0; i < n; i++) { free(live[i]); free(fresh[i]); free(old[i]); }
  free(work); free(in); free(out);
  return err;
}

// ---- Bundles ----
static char *app_in(const char *dir) {
  struct dirent **e;
  int n = scandir(dir, &e, NULL, alphasort);
  char *found = NULL;
  for (int i = 0; i < n; i++) {
    size_t k = strlen(e[i]->d_name);
    char *p = NULL, *info = NULL;
    if (!found && k > 4 && !strcmp(e[i]->d_name + k - 4, ".app") && asprintf(&p, "%s/%s", dir, e[i]->d_name) > 0 &&
        asprintf(&info, "%s/Info.plist", p) > 0 && !access(info, R_OK)) { found = p; p = NULL; }
    free(info);
    free(p);
    free(e[i]);
  }
  if (n >= 0) free(e);
  return found;
}
char *apx_find_app(const char *dir) {
  char p[PATH_MAX];
  snprintf(p, sizeof p, "%s/Payload", dir);
  char *found = app_in(p);
  if (!found) found = app_in(dir);
  struct dirent **e;
  int n = scandir(dir, &e, NULL, alphasort);
  for (int i = 0; i < n; i++) {
    if (!found && e[i]->d_name[0] != '.') { snprintf(p, sizeof p, "%s/%s", dir, e[i]->d_name); found = app_in(p); }
    free(e[i]);
  }
  if (n >= 0) free(e);
  return found;
}

// ---- Property lists ----
static uint64_t be(const uint8_t *p, unsigned n) { uint64_t v = 0; while (n--) v = v << 8 | *p++; return v; }
typedef struct { const uint8_t *p; size_t n; unsigned off_size, ref_size; uint64_t count, table; } BPlist;
static const uint8_t *bobject(const BPlist *b, uint64_t i, unsigned *type, uint64_t *len) {
  if (i >= b->count) return NULL;
  uint64_t off = be(b->p + b->table + i * b->off_size, b->off_size);
  if (off >= b->table) return NULL;
  *type = b->p[off] >> 4;
  *len = b->p[off] & 15;
  off++;
  if (*len == 15) {
    if (off >= b->table || (b->p[off] >> 4) != 1) return NULL;
    unsigned k = 1u << (b->p[off] & 15);
    if (k > 8 || off + 1 + k > b->table) return NULL;
    *len = be(b->p + off + 1, k);
    off += 1 + k;
  }
  uint64_t size = *type == 5 || *type == 4 ? *len : *type == 6 ? *len * 2 : *type == 13 ? *len * 2 * b->ref_size : 0;
  if (*len > b->n || size > b->table - off) return NULL;
  return b->p + off;
}
static char *btext(const BPlist *b, uint64_t i) {
  unsigned type;
  uint64_t len;
  const uint8_t *p = bobject(b, i, &type, &len);
  if (!p || (type != 5 && type != 6)) return NULL;
  char *s = malloc(len * 3 + 1), *o = s;
  if (type == 5) { memcpy(s, p, len); o += len; }
  else for (uint64_t k = 0; k < len; k++) {  // UTF-16 without surrogate pairs: names here are identifiers and file names
    unsigned c = (unsigned)be(p + k * 2, 2);
    if (c < 0x80) *o++ = (char)c;
    else if (c < 0x800) { *o++ = (char)(0xc0 | c >> 6); *o++ = (char)(0x80 | (c & 63)); }
    else { *o++ = (char)(0xe0 | c >> 12); *o++ = (char)(0x80 | (c >> 6 & 63)); *o++ = (char)(0x80 | (c & 63)); }
  }
  *o = 0;
  return s;
}
static char *from_binary(const uint8_t *p, size_t n, const char *key) {
  if (n < 40) return NULL;
  const uint8_t *t = p + n - 32;
  BPlist b = {p, n, t[6], t[7], be(t + 8, 8), be(t + 24, 8)};
  uint64_t top = be(t + 16, 8), len;
  if (!b.off_size || b.off_size > 8 || !b.ref_size || b.ref_size > 8 || b.table > n - 32 || b.count > (n - 32 - b.table) / b.off_size) return NULL;
  unsigned type;
  const uint8_t *d = bobject(&b, top, &type, &len);
  if (!d || type != 13) return NULL;
  for (uint64_t i = 0; i < len; i++) {
    char *k = btext(&b, be(d + i * b.ref_size, b.ref_size));
    bool hit = k && !strcmp(k, key);
    free(k);
    if (hit) return btext(&b, be(d + (len + i) * b.ref_size, b.ref_size));
  }
  return NULL;
}
static char *from_xml(const char *s, const char *key) {
  int depth = 0;
  bool take = false;
  while ((s = strchr(s, '<'))) {
    if (!strncmp(s, "<!--", 4)) { s = strstr(s, "-->"); if (!s) return NULL; continue; }
    const char *end = strchr(s, '>');
    if (!end) return NULL;
    bool empty = end[-1] == '/';
    if ((!strncmp(s, "<dict", 5) || !strncmp(s, "<array", 6)) && !empty) { depth++; take = false; }
    else if (!strncmp(s, "</dict", 6) || !strncmp(s, "</array", 7)) depth--;
    else if (!strncmp(s, "<key>", 5) || !strncmp(s, "<string>", 8)) {
      const char *stop = strchr(end + 1, '<');
      if (!stop) return NULL;
      size_t n = (size_t)(stop - end - 1);
      if (s[1] == 'k') take = depth == 1 && n == strlen(key) && !strncmp(end + 1, key, n);
      else if (take && depth == 1) {
        char *out = malloc(n + 1), *o = out;
        for (const char *p = end + 1; p < stop;) {
          static const struct { const char *e; char c; } ents[] = {{"&amp;", '&'}, {"&lt;", '<'}, {"&gt;", '>'}, {"&quot;", '"'}, {"&apos;", '\''}};
          int k = 0;
          while (k < 5 && strncmp(p, ents[k].e, strlen(ents[k].e))) k++;
          if (k < 5) { *o++ = ents[k].c; p += strlen(ents[k].e); } else *o++ = *p++;
        }
        *o = 0;
        return out;
      }
    } else if (s[1] != '/') take = false;
    s = end;
  }
  return NULL;
}
char *apx_plist_string(const char *path, const char *key) {
  FILE *f = fopen(path, "rb");
  if (!f) return NULL;
  char *buf = malloc((4 << 20) + 1);
  size_t n = fread(buf, 1, 4 << 20, f);
  fclose(f);
  buf[n] = 0;
  char *r = n > 8 && !memcmp(buf, "bplist00", 8) ? from_binary((uint8_t *)buf, n, key) : from_xml(buf, key);
  free(buf);
  return r;
}
