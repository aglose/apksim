// Part of libloaderfixture.so: <fts.h>, which Swift's Foundation lists folders with (issue 1135). FTS, FTSENT and the
// struct stat it points to are bionic's own; macOS and glibc have others under the same names. A device should pass
// all of it, but it has not been run on one. NativeLoaderTest runs it (checkLibc). As a program, to hold it against
// another C library or a Linux kernel:
//   clang -DMAIN ftsfixture.c && ./a.out FOLDER
#define _GNU_SOURCE
#include <sys/types.h>
#include <sys/stat.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <fts.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static char err[3000];
#define FAIL(...) do { snprintf(err, sizeof err, __VA_ARGS__); return err; } while (0)
#ifdef __ANDROID__
_Static_assert(sizeof(FTSENT) == 128 && sizeof(FTS) == 80, "the layout the shim has");
#endif

static int by_name(const FTSENT **a, const FTSENT **b) { return strcmp((*a)->fts_name, (*b)->fts_name); }
static int by_name_down(const FTSENT **a, const FTSENT **b) { return -by_name(a, b); }

static const char *info(const FTSENT *e) {
  static const char *const NAMES[] = {"?", "D", "DC", "DEFAULT", "DNR", "DOT", "DP", "ERR", "F", "INIT", "NS", "NSOK", "SL", "SLNONE"};
  return NAMES[e->fts_info > 13 ? 0 : e->fts_info];
}

static char top[400], tree[2000], bad[1200];
#define BAD(...) do { if (!bad[0]) snprintf(bad, sizeof bad, __VA_ARGS__); } while (0)

static void note(const FTSENT *e) {
  size_t at = strlen(tree);
  snprintf(tree + at, sizeof tree - at, "%s%s:%s:%d", at ? " " : "", e->fts_level ? e->fts_name : "TOP", info(e), e->fts_level);
}

// What holds for every entry of a walk of `top`.
static void look(const FTSENT *e, int options) {
  size_t n = strlen(e->fts_path);
  if (e->fts_pathlen != n || e->fts_namelen != strlen(e->fts_name)) BAD("%s: lengths %zu and %zu", e->fts_path, (size_t)e->fts_pathlen, (size_t)e->fts_namelen);
  if (strncmp(e->fts_path, top, strlen(top))) BAD("path %s is not in %s", e->fts_path, top);
  if (strcmp(e->fts_path + n - e->fts_namelen, e->fts_name)) BAD("path %s, name %s", e->fts_path, e->fts_name);
  if (e->fts_level > 0 && (e->fts_parent->fts_level != e->fts_level - 1 || e->fts_parent->fts_info != FTS_D)) BAD("%s: parent %s", e->fts_path, e->fts_parent->fts_name);
  if (options & (FTS_NOCHDIR | FTS_LOGICAL) && strcmp(e->fts_accpath, e->fts_path)) BAD("%s: accpath %s", e->fts_path, e->fts_accpath);
  struct stat s;
  if (e->fts_info == FTS_SLNONE || e->fts_info == FTS_NS) return;
  // The access path leads to the entry from the folder the process is in now, whichever that is.
  int follow = options & FTS_LOGICAL ? 0 : AT_SYMLINK_NOFOLLOW;
  if (fstatat(AT_FDCWD, e->fts_accpath, &s, follow)) BAD("stat of %s (%s): errno %d", e->fts_accpath, e->fts_path, errno);
  else if (!(options & FTS_NOSTAT) && (e->fts_statp->st_ino != s.st_ino || e->fts_statp->st_dev != s.st_dev || e->fts_statp->st_mode != s.st_mode ||
                                       e->fts_statp->st_size != s.st_size || e->fts_statp->st_nlink != s.st_nlink || e->fts_statp->st_mtime != s.st_mtime)) BAD("%s: another file's stat", e->fts_path);
  else if (e->fts_info == FTS_D && (e->fts_ino != s.st_ino || e->fts_dev != s.st_dev)) BAD("%s: inode %llu", e->fts_path, (unsigned long long)e->fts_ino);
}

// The whole walk as "name:kind:level ...", or NULL with what is wrong in `bad`.
static const char *walk(const char *root, int options, int (*order)(const FTSENT **, const FTSENT **)) {
  char *roots[] = {(char *)root, NULL};
  tree[0] = bad[0] = 0;
  FTS *f = fts_open(roots, options, order);
  if (!f) { BAD("fts_open: errno %d", errno); return NULL; }
  int folders = 0;
  for (FTSENT *e; (errno = 5, e = fts_read(f));) {
    note(e);
    look(e, options);
    // The caller's own fields stay with a folder until it is left.
    if (e->fts_info == FTS_D) e->fts_number = 100 + ++folders, e->fts_pointer = e;
    if (e->fts_info == FTS_DP && (e->fts_number <= 100 || e->fts_pointer != e)) BAD("%s: number %ld", e->fts_path, e->fts_number);
  }
  if (errno) BAD("the end of the walk: errno %d", errno);
  if (fts_close(f)) BAD("fts_close: errno %d", errno);
  return bad[0] ? NULL : tree;
}

static int put(const char *name) {
  char p[500];
  snprintf(p, sizeof p, "%s/%s", top, name);
  int fd = open(p, O_WRONLY | O_CREAT, 0600);
  int r = fd < 0 || write(fd, "12345", 5) != 5;
  if (fd >= 0) close(fd);
  return r;
}
static char *in(const char *name) {
  static char p[4][500];
  static int i;
  snprintf(p[i = (i + 1) % 4], sizeof p[0], "%s/%s", top, name);
  return p[i];
}
static char *names(const FTSENT *e) {
  static char out[400];
  out[0] = 0;
  for (; e; e = e->fts_link) {
    size_t at = strlen(out);
    snprintf(out + at, sizeof out - at, "%s%s:%s", at ? " " : "", e->fts_level ? e->fts_name : "TOP", info(e));
  }
  return out;
}

#define WALK(root, options, order, want) do { \
    const char *got = walk(root, options, order); \
    if (!got) FAIL("%s: %s (%s)", #options, bad, tree); \
    if (strcmp(got, want)) FAIL("%s: %s", #options, got); \
  } while (0)

static const char *check_kinds(void) {
  // top: a (5 bytes), dangling -> nowhere, link -> a, loop -> ., sub/{b, deep/}
  WALK(top, FTS_PHYSICAL | FTS_NOCHDIR, by_name, "TOP:D:0 a:F:1 dangling:SL:1 link:SL:1 loop:SL:1 sub:D:1 b:F:2 deep:D:2 deep:DP:2 sub:DP:1 TOP:DP:0");
  WALK(top, FTS_PHYSICAL | FTS_NOCHDIR, by_name_down, "TOP:D:0 sub:D:1 deep:D:2 deep:DP:2 b:F:2 sub:DP:1 loop:SL:1 link:SL:1 dangling:SL:1 a:F:1 TOP:DP:0");
  WALK(top, FTS_LOGICAL, by_name, "TOP:D:0 a:F:1 dangling:SLNONE:1 link:F:1 loop:DC:1 sub:D:1 b:F:2 deep:D:2 deep:DP:2 sub:DP:1 TOP:DP:0");
  // No stat but of folders, which are told by the directory's own listing.
  WALK(top, FTS_PHYSICAL | FTS_NOCHDIR | FTS_NOSTAT, by_name, "TOP:D:0 a:NSOK:1 dangling:NSOK:1 link:NSOK:1 loop:NSOK:1 sub:D:1 b:NSOK:2 deep:D:2 deep:DP:2 sub:DP:1 TOP:DP:0");
  WALK(in("sub"), FTS_PHYSICAL | FTS_NOCHDIR | FTS_SEEDOT, by_name, "TOP:D:0 .:DOT:1 ..:DOT:1 b:F:1 deep:D:1 .:DOT:2 ..:DOT:2 deep:DP:1 TOP:DP:0");
  // A root that is a link, and one that is missing, or cannot be a name (Android's ENAMETOOLONG is 36).
  WALK(in("link"), FTS_PHYSICAL | FTS_NOCHDIR, NULL, "TOP:SL:0");
  char *roots[] = {in("link"), NULL};
  FTS *f = fts_open(roots, FTS_PHYSICAL | FTS_NOCHDIR | FTS_COMFOLLOW, NULL);
  FTSENT *e = f ? fts_read(f) : NULL;
  if (!e || e->fts_info != FTS_F || e->fts_statp->st_size != 5) FAIL("FTS_COMFOLLOW: %s", e ? info(e) : "nothing");
  fts_close(f);
  static char longest[800];
  snprintf(longest, sizeof longest, "%s/%0300d", top, 0);
  char *missing[] = {in("none"), longest, NULL};
  f = fts_open(missing, FTS_PHYSICAL, NULL);
  if (!f) FAIL("fts_open of nothing: errno %d", errno);
  e = fts_read(f);
  if (!e || e->fts_info != FTS_NS || e->fts_errno != ENOENT || e->fts_statp->st_mode) FAIL("a missing root: %s, errno %d", e ? info(e) : "nothing", e ? e->fts_errno : 0);
  e = fts_read(f);
  if (!e || e->fts_info != FTS_NS || e->fts_errno != ENAMETOOLONG) FAIL("a name too long: %s, errno %d", e ? info(e) : "nothing", e ? e->fts_errno : 0);
  if (fts_read(f) || errno) FAIL("after two missing roots: errno %d", errno);
  fts_close(f);
  // Two roots, sorted when there is a comparator and else as they are given, and a slash at the end, which is not doubled.
  static char slash[500];
  snprintf(slash, sizeof slash, "%s/", in("sub"));
  char *two[] = {in("a"), slash, NULL};
  f = fts_open(two, FTS_PHYSICAL | FTS_NOCHDIR, by_name_down);
  if (!f || !(e = fts_read(f)) || e->fts_info != FTS_D || strcmp(e->fts_path, slash)) FAIL("the first of two sorted roots: %s", f && e ? e->fts_path : "nothing");
  fts_set(f, e, FTS_SKIP);
  if (!(e = fts_read(f)) || e->fts_info != FTS_DP || !(e = fts_read(f)) || strcmp(e->fts_name, "a") || fts_read(f)) FAIL("the second of two sorted roots: %s", e ? e->fts_path : "nothing");
  fts_close(f);
  if (!(f = fts_open(two, FTS_PHYSICAL | FTS_NOCHDIR, NULL))) FAIL("fts_open of two: errno %d", errno);
  if (!(e = fts_read(f)) || strcmp(e->fts_name, "a") || !(e = fts_read(f)) || e->fts_info != FTS_D || strcmp(e->fts_path, slash)) FAIL("two roots: %s", e ? e->fts_path : "nothing");
  if (!(e = fts_read(f)) || strcmp(e->fts_path, in(strcmp(e->fts_name, "b") ? "sub/deep" : "sub/b"))) FAIL("in a root with a slash: %s", e ? e->fts_path : "nothing");
  fts_close(f);  // in the middle of a walk
  return NULL;
}

static const char *check_chdir(void) {
  char before[PATH_MAX], after[PATH_MAX];
  if (!getcwd(before, sizeof before)) FAIL("getcwd: errno %d", errno);
  const char *want = "TOP:D:0 a:F:1 dangling:SL:1 link:SL:1 loop:SL:1 sub:D:1 b:F:2 deep:D:2 deep:DP:2 sub:DP:1 TOP:DP:0";
  WALK(top, FTS_PHYSICAL, by_name, want);
  if (!getcwd(after, sizeof after) || strcmp(before, after)) FAIL("in %s after the walk, %s before", after, before);
  // The process is in the entry's folder, and the access path is the bare name.
  char *roots[] = {top, NULL};
  FTS *f = fts_open(roots, FTS_PHYSICAL, by_name);
  FTSENT *e;
  while (f && (e = fts_read(f)) && strcmp(e->fts_name, "b")) {}
  if (!f || !e || strcmp(e->fts_accpath, "b") || access("b", F_OK) || access("deep", F_OK)) FAIL("without FTS_NOCHDIR: accpath %s", f && e ? e->fts_accpath : "none");
  if (fts_close(f) || !getcwd(after, sizeof after) || strcmp(before, after)) FAIL("in %s after fts_close, %s before", after, before);
  return NULL;
}

static const char *check_children(void) {
  char *roots[] = {top, NULL};
  FTS *f = fts_open(roots, FTS_PHYSICAL, by_name);
  if (!f) FAIL("fts_open: errno %d", errno);
  if (strcmp(names(fts_children(f, 0)), "TOP:D")) FAIL("fts_children before fts_read: %s", names(fts_children(f, 0)));
  fts_read(f);
  FTSENT *e = fts_children(f, 0);
  if (strcmp(names(e), "a:F dangling:SL link:SL loop:SL sub:D")) FAIL("fts_children: %s", names(e));
  if (e->fts_statp->st_size != 5) FAIL("fts_children: a's size is %lld", (long long)e->fts_statp->st_size);
  errno = 0;
  if (fts_children(f, 77) || errno != EINVAL) FAIL("fts_children(77): errno %d", errno);
  // The children asked for with an instruction each: a link followed, a folder left out.
  e = fts_children(f, 0);
  for (FTSENT *c = e; c; c = c->fts_link) {
    if (!strcmp(c->fts_name, "link") && fts_set(f, c, FTS_FOLLOW)) FAIL("fts_set: errno %d", errno);
    if (!strcmp(c->fts_name, "a") || !strcmp(c->fts_name, "dangling") || !strcmp(c->fts_name, "loop")) fts_set(f, c, FTS_SKIP);
  }
  tree[0] = 0;
  int again = 0;
  while ((e = fts_read(f))) {
    note(e);
    if (!strcmp(e->fts_name, "link") && !again++) fts_set(f, e, FTS_AGAIN);
    if (e->fts_info == FTS_F && !strcmp(e->fts_name, "link") && e->fts_statp->st_size != 5) FAIL("the followed link's size is %lld", (long long)e->fts_statp->st_size);
    if (e->fts_info == FTS_D && !strcmp(e->fts_name, "sub")) fts_set(f, e, FTS_SKIP);
    if (e->fts_info == FTS_F && (errno = 7, fts_children(f, 0) || errno)) FAIL("the children of a file: errno %d", errno);
  }
  // FTS_AGAIN looks at the link itself again. (The first child is returned as it is: its FTS_SKIP is for fts_read's next.)
  const char *want = "a:F:1 link:F:1 link:SL:1 sub:D:1 sub:DP:1 TOP:DP:0";
  if (strcmp(tree, want)) FAIL("fts_set: %s", tree);
  if (fts_close(f)) FAIL("fts_close: errno %d", errno);
  if (!(f = fts_open(roots, FTS_PHYSICAL | FTS_NOCHDIR, NULL)) || !(e = fts_read(f))) FAIL("fts_open: errno %d", errno);
  errno = 0;
  if (!fts_set(f, e, 77) || errno != EINVAL) FAIL("fts_set(77): errno %d", errno);
  fts_close(f);
  // Names only, and then the walk, which looks at the files after all.
  if (!(f = fts_open(roots, FTS_PHYSICAL | FTS_NOCHDIR, by_name)) || !fts_read(f)) FAIL("fts_open: errno %d", errno);
  e = fts_children(f, FTS_NAMEONLY);
  if (strcmp(names(e), "a:NSOK dangling:NSOK link:NSOK loop:NSOK sub:NSOK")) FAIL("FTS_NAMEONLY: %s", names(e));
  if (!(e = fts_read(f)) || strcmp(e->fts_name, "a") || e->fts_info != FTS_F || e->fts_statp->st_size != 5) FAIL("after FTS_NAMEONLY: %s", e ? info(e) : "nothing");
  fts_close(f);
  // What fts_open refuses.
#ifdef __ANDROID__  // others open it, and find nothing
  char *none[] = {NULL};
  errno = 0;
  if (fts_open(none, FTS_PHYSICAL, NULL) || errno != EINVAL) FAIL("fts_open of no path: errno %d", errno);
#endif
  errno = 0;
  if (fts_open(roots, FTS_PHYSICAL | 0x10000, NULL) || errno != EINVAL) FAIL("fts_open with an unknown option: errno %d", errno);
  return NULL;
}

static const char *check_unreadable(void) {
  if (!geteuid()) return NULL;  // root reads it all the same
  if (chmod(in("sub/deep"), 0)) FAIL("chmod: errno %d", errno);
  char *roots[] = {in("sub/deep"), NULL};
  FTS *f = fts_open(roots, FTS_PHYSICAL | FTS_NOCHDIR, NULL);
  FTSENT *e = f && fts_read(f) ? fts_read(f) : NULL;
  int kind = e ? e->fts_info : 0, why = e ? e->fts_errno : 0;
  if (f) fts_close(f);
  chmod(in("sub/deep"), 0700);
  if (kind != FTS_DNR || why != EACCES) FAIL("a folder that cannot be read: kind %d, errno %d", kind, why);
  return NULL;
}

// A path longer than the first buffer (PATH_MAX and 256): it moves while the entries point into it. Then all of it is
// deleted as rm -r does, by the access path.
static const char *check_deep(void) {
  char name[241];
  memset(name, 'd', 240);
  name[240] = 0;
  int at = open(in("sub/deep"), O_RDONLY | O_DIRECTORY);
  for (int i = 0; i < 20 && at >= 0; i++) {
    int next = mkdirat(at, name, 0700) ? -1 : openat(at, name, O_RDONLY | O_DIRECTORY);
    close(at);
    at = next;
  }
  if (at < 0) FAIL("a deep folder: errno %d", errno);
  close(at);
  char *roots[] = {top, NULL};
  FTS *f = fts_open(roots, FTS_PHYSICAL, by_name);
  if (!f) FAIL("fts_open: errno %d", errno);
  size_t longest = 0;
  for (FTSENT *e; (e = fts_read(f));) {
    if (e->fts_info == FTS_ERR || e->fts_info == FTS_NS || e->fts_info == FTS_DNR) FAIL("level %d: %s, errno %d", e->fts_level, info(e), e->fts_errno);
    if (strlen(e->fts_path) != e->fts_pathlen || strncmp(e->fts_path, top, strlen(top))) FAIL("level %d: length %zu, not %zu", e->fts_level, strlen(e->fts_path), (size_t)e->fts_pathlen);
    for (FTSENT *p = e->fts_parent; p->fts_level >= 0; p = p->fts_parent) if (p->fts_path != e->fts_path) FAIL("level %d: its parents have the old path", e->fts_level);
    if (e->fts_pathlen > longest) longest = e->fts_pathlen;
    if (e->fts_info != FTS_D && unlinkat(AT_FDCWD, e->fts_accpath, e->fts_info == FTS_DP ? AT_REMOVEDIR : 0)) FAIL("delete at level %d: errno %d", e->fts_level, errno);
  }
  if (errno) FAIL("the deep walk ended with errno %d", errno);
  if (fts_close(f)) FAIL("fts_close: errno %d", errno);
  if (longest < 4800) FAIL("the longest path has %zu characters", longest);
  if (!access(top, F_OK)) FAIL("the deleted tree is still there");
  return NULL;
}

const char *check_fts(const char *dir) {
  snprintf(top, sizeof top, "%s/ftsXXXXXX", dir);
  if (!mkdtemp(top)) FAIL("mkdtemp: errno %d", errno);
  if (put("a") || mkdir(in("sub"), 0700) || put("sub/b") || mkdir(in("sub/deep"), 0700)) FAIL("the files: errno %d", errno);
  if (symlink("a", in("link")) || symlink("nowhere", in("dangling")) || symlink(".", in("loop"))) FAIL("symlink: errno %d", errno);
  const char *r = check_kinds();
  if (!r) r = check_children();
  if (!r) r = check_unreadable();
  if (!r) r = check_chdir();
  if (!r) r = check_deep();
  return r ? r : "ok";
}

// The folder Foundation lists as it makes its certificate store: a device's path, whose files are elsewhere here.
const char *check_fts_device(void) {
  static const char dir[] = "/system/etc/security/cacerts";
  char *roots[] = {(char *)dir, NULL};
  int listed = 0, walked = 0;
  DIR *d = opendir(dir);
  if (!d) FAIL("opendir: errno %d", errno);
  for (struct dirent *e; (e = readdir(d));) listed += e->d_name[0] != '.';
  closedir(d);
  FTS *f = fts_open(roots, FTS_PHYSICAL | FTS_XDEV | FTS_NOCHDIR | FTS_NOSTAT, NULL);
  if (!f) FAIL("fts_open: errno %d", errno);
  for (FTSENT *e; (e = fts_read(f));) {
    if (e->fts_level == 0) {
      if (strcmp(e->fts_path, dir) || (e->fts_info != FTS_D && e->fts_info != FTS_DP)) FAIL("%s is %s, errno %d", e->fts_path, info(e), e->fts_errno);
      continue;
    }
    struct stat s;
    char p[600];
    snprintf(p, sizeof p, "%s/%s", dir, e->fts_name);
    if (strcmp(e->fts_path, p) || strcmp(e->fts_accpath, p)) FAIL("%s is at %s (%s)", e->fts_name, e->fts_path, e->fts_accpath);
    int fd = open(e->fts_accpath, O_RDONLY);
    if (fd < 0 || fstat(fd, &s) || s.st_size < 100) FAIL("%s cannot be read: errno %d", e->fts_accpath, errno);
    close(fd);
    walked++;
  }
  if (errno || fts_close(f)) FAIL("the end: errno %d", errno);
  if (walked != listed || walked < 20) FAIL("%d certificates walked, %d listed", walked, listed);
  return "ok";
}

#ifdef MAIN
int main(int c, char **v) {
  const char *r = check_fts(c > 1 ? v[1] : ".");
  return puts(r), strcmp(r, "ok") != 0;
}
#endif
