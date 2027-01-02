/*
 * Copyright (c) 1989, 1990, 1993, 1994
 *	The Regents of the University of California.  All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 * 3. Neither the name of the University nor the names of its contributors
 *    may be used to endorse or promote products derived from this software
 *    without specific prior written permission.
 *
 * THIS SOFTWARE IS PROVIDED BY THE REGENTS AND CONTRIBUTORS ``AS IS'' AND
 * ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 * ARE DISCLAIMED.  IN NO EVENT SHALL THE REGENTS OR CONTRIBUTORS BE LIABLE
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
 * OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
 * LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
 * OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
 * SUCH DAMAGE.
 */
// <fts.h> for both hosts' shims (issue 1135): bionic's fts.c, which is OpenBSD's (fts.c 1.60, fts.h 1.12), shortened and
// changed for apksim. FTS, FTSENT and the struct stat in it are the app's to read, and macOS and glibc have others under
// the same names, so the host's functions cannot be used. What was changed:
// - the structs are bionic's by layout; the stat of an entry is the host's turned into bionic's
// - an errno is Android's in fts_errno, and set in both copies of errno (macOS)
// - folders are read with the host's opendir and readdir, called from here as from the app: devicepaths.c maps the path
// - with FTS_NOSTAT the listing says what is a folder, not the parent's link count, which not every file system here
//   keeps as Linux's do
// - no list of children is used after it was freed (bionic's was after FTS_AGAIN on a followed link), and what only ftw
//   needed is left out
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "elfloader.h"

// FTSENT and FTS, by the names their members have after fts_.
typedef struct Ent {
  struct Ent *cycle, *parent, *link;
  long number;     // the app's own, as is pointer
  void *pointer;
  char *accpath, *path;
  int error, symfd;
  size_t pathlen, namelen;
  uint64_t ino, dev;
  uint32_t nlink;
  short level;
  unsigned short info, flags, instr;
  void *statp;
  char name[1];
} Ent;
typedef int (*Order)(const Ent **, const Ent **);  // the app's function
typedef struct {
  Ent *cur, *child, **array;
  uint64_t dev;
  char *path;
  int rfd;
  size_t pathlen;
  int nitems;
  Order compar;
  int options;
} Fts;
_Static_assert(sizeof(Fts) == 80 && offsetof(Fts, path) == 32 && offsetof(Fts, compar) == 64 && offsetof(Fts, options) == 72, "bionic's FTS");
_Static_assert(sizeof(Ent) == 128 && offsetof(Ent, accpath) == 40 && offsetof(Ent, error) == 56 && offsetof(Ent, ino) == 80 && offsetof(Ent, nlink) == 96 &&
                   offsetof(Ent, level) == 100 && offsetof(Ent, info) == 102 && offsetof(Ent, statp) == 112 && offsetof(Ent, name) == 120, "bionic's FTSENT");

enum { ROOT_PARENT = -1, ROOT = 0, MAX_LEVEL = 0x7fff };
enum { D = 1, DC, DEFAULT, DNR, DOT, DP, ERR, FILE_, INIT, NS, NSOK, SL, SLNONE };  // fts_info
enum { DONTCHDIR = 1, SYMFOLLOW = 2 };                                                  // fts_flags
enum { AGAIN = 1, FOLLOW, NOINSTR, SKIP };                                              // fts_instr
enum { COMFOLLOW = 1, LOGICAL = 2, NOCHDIR = 4, NOSTAT = 8, PHYSICAL = 0x10, SEEDOT = 0x20, XDEV = 0x40, OPTIONS = 0xff, NAMEONLY = 0x1000, STOP = 0x2000 };
enum { FIRST_PATH = 4096 };  // Android's PATH_MAX
typedef enum { CHILDREN, NAMES, READ } Build;

#ifdef __APPLE__
enum { STAT_SIZE = 128 };
#else
enum { STAT_SIZE = sizeof(struct stat) };  // the kernel's, in both C libraries
#endif

static int is_dot(const char *n) { return n[0] == '.' && (!n[1] || (n[1] == '.' && !n[2])); }
static void *fail(int e) { return bionic_set_errno(e), NULL; }
static int here(void) { return open(".", O_RDONLY | O_CLOEXEC); }
static int go(Fts *f, int fd) { return !(f->options & NOCHDIR) && fchdir(fd); }
// Where the name of an entry goes in the path of its folder: after the slash, which a root may end with.
static size_t slash_at(const Ent *e) { return e->path[e->pathlen - 1] == '/' ? e->pathlen - 1 : e->pathlen; }

static Ent *new_entry(Fts *f, const char *name, size_t len) {
  // The name and the stat follow the struct, in one allocation.
  Ent *e = calloc(1, sizeof *e + len + (f->options & NOSTAT ? 0 : 16 + STAT_SIZE));
  if (!e) return NULL;
  e->path = f->path;
  e->namelen = len;
  e->instr = NOINSTR;
  if (!(f->options & NOSTAT)) e->statp = (void *)(((uintptr_t)e->name + len + 1 + 15) & ~(uintptr_t)15);
  memcpy(e->name, name, len);
  return e;
}

static void free_list(Ent *e) {
  for (Ent *next; e; e = next) next = e->link, free(e);
}

// Makes room for `more` characters, and some.
static int grow_path(Fts *f, size_t more) {
  char *p = NULL;
  more += 256;
  if (f->pathlen + more < more) errno = ENAMETOOLONG;
  else p = realloc(f->path, f->pathlen + more);
  if (!p) {
    int e = errno;
    free(f->path);
    f->path = NULL;
    errno = e;
    return -1;
  }
  memset(p + f->pathlen, 0, more);
  f->pathlen += more;
  f->path = p;
  return 0;
}

static void keep_stat(Ent *e, const struct stat *s) {
  if (!e->statp) return;
  if (!s) memset(e->statp, 0, STAT_SIZE);
#ifdef __APPLE__
  else bionic_stat_to_android(s, e->statp);
#else
  else memcpy(e->statp, s, sizeof *s);
#endif
}

// What the entry is (fts_info). dfd: the folder it is in, for its name, or -1 for its access path.
static unsigned short look_at(Fts *f, Ent *e, int follow, int dfd) {
  const char *path = dfd == -1 ? e->accpath : e->name;
  if (dfd == -1) dfd = AT_FDCWD;
  struct stat s;
  int followed = f->options & LOGICAL || follow;
  if (fstatat(dfd, path, &s, followed ? 0 : AT_SYMLINK_NOFOLLOW)) {
    int error = errno;
    if (followed && !fstatat(dfd, path, &s, AT_SYMLINK_NOFOLLOW)) return keep_stat(e, &s), errno = 0, SLNONE;
    e->error = bionic_errno_to_android(error);
    keep_stat(e, NULL);
    return NS;
  }
  keep_stat(e, &s);
  if (S_ISDIR(s.st_mode)) {
    e->dev = (uint64_t)s.st_dev;
    e->ino = s.st_ino;
    e->nlink = (uint32_t)s.st_nlink;
    if (is_dot(e->name)) return DOT;
    for (Ent *t = e->parent; t->level >= ROOT; t = t->parent) {
      if (e->ino == t->ino && e->dev == t->dev) return e->cycle = t, DC;
    }
    return D;
  }
  return S_ISLNK(s.st_mode) ? SL : S_ISREG(s.st_mode) ? FILE_ : DEFAULT;
}

// Into the folder `e` by descriptor or, with -1, by path: only if that is still the folder that was looked at.
static int enter(Fts *f, const Ent *e, int fd, const char *path) {
  struct stat s;
  int to = fd, r = -1;
  if (f->options & NOCHDIR) return 0;
  if (fd == -1 && (to = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)) == -1) return -1;
  if (!fstat(to, &s)) {
    if (e->dev != (uint64_t)s.st_dev || e->ino != s.st_ino) errno = ENOENT;
    else r = fchdir(to);
  }
  int error = errno;
  if (fd == -1) close(to);
  errno = error;
  return r;
}

static Ent *sorted(Fts *f, Ent *head, int n) {
  if (n > f->nitems) {
    Ent **a = realloc(f->array, ((size_t)n + 40) * sizeof *a);
    if (!a) {  // in the order they are in, then
      free(f->array);
      f->array = NULL;
      f->nitems = 0;
      return head;
    }
    f->nitems = n + 40;
    f->array = a;
  }
  Ent **a = f->array;
  int i = 0;
  for (Ent *e = head; e; e = e->link) a[i++] = e;
  qsort(a, (size_t)n, sizeof *a, (int (*)(const void *, const void *))f->compar);
  for (i = 0; i < n; i++) a[i]->link = i + 1 < n ? a[i + 1] : NULL;
  return a[0];
}

static Fts *f_open(char *const *argv, int options, Order compar) {
  if (options & ~OPTIONS || !*argv) return fail(EINVAL);
  Fts *f = calloc(1, sizeof *f);
  if (!f) return fail(ENOMEM);
  f->compar = compar;
  f->options = options & LOGICAL ? options | NOCHDIR : options;
  size_t longest = FIRST_PATH;
  for (char *const *a = argv; *a; a++) if (strlen(*a) + 1 > longest) longest = strlen(*a) + 1;
  Ent *root = NULL, *last = NULL, *parent = NULL;
  int n = 0;
  if (grow_path(f, longest) || !(parent = new_entry(f, "", 0))) goto failed;
  parent->level = ROOT_PARENT;
  for (; *argv; argv++, n++) {
    Ent *e = new_entry(f, *argv, strlen(*argv));
    if (!e) goto failed;
    e->level = ROOT;
    e->parent = parent;
    e->accpath = e->name;
    e->info = look_at(f, e, options & COMFOLLOW, -1);
    if (e->info == DOT) e->info = D;  // "." and ".." as they are given are folders like any other
    if (last) last->link = e;
    else root = e;
    last = e;
  }
  if (compar && n > 1) root = sorted(f, root, n);
  // The first fts_read goes on from here to the first root.
  if (!(f->cur = new_entry(f, "", 0))) goto failed;
  f->cur->link = root;
  f->cur->info = INIT;
  if (!(f->options & NOCHDIR) && (f->rfd = here()) == -1) f->options |= NOCHDIR;
  return f;
failed:
  free_list(root);
  free(parent);
  free(f->path);
  free(f);
  return fail(ENOMEM);
}

// To the next root: its path is all there is, and its name from now on the last part of it.
static void load(Fts *f, Ent *e) {
  size_t len = e->pathlen = e->namelen;
  memmove(f->path, e->name, len + 1);
  char *slash = strrchr(e->name, '/');
  if (slash && (slash != e->name || slash[1])) {
    e->namelen = strlen(++slash);
    memmove(e->name, slash, e->namelen + 1);
  }
  e->accpath = e->path = f->path;
  f->dev = e->dev;
}

static int f_close(Fts *f) {
  if (f->cur) {
    Ent *e = f->cur;
    while (e->level >= ROOT) {
      Ent *done = e;
      e = e->link ? e->link : e->parent;
      free(done);
    }
    free(e);
  }
  int rfd = f->options & NOCHDIR ? -1 : f->rfd, r = 0;
  free_list(f->child);
  free(f->array);
  free(f->path);
  free(f);
  if (rfd != -1) {
    r = fchdir(rfd);
    int error = errno;
    close(rfd);
    if (r) bionic_set_errno(error);
  }
  return r;
}

static Ent *build_failed(Fts *f, DIR *d, Ent *head, int error) {
  free_list(head);
  if (d) closedir(d);
  f->cur->info = ERR;
  f->options |= STOP;
  return fail(error);
}

// The entries of the current folder. NULL when there are none, with the folder's fts_info saying which end it is.
static Ent *build(Fts *f, Build type) {
  Ent *cur = f->cur, *head = NULL, *last = NULL;
  DIR *d = opendir(cur->accpath);
  if (!d) {
    if (type == READ) {
      cur->info = DNR;
      cur->error = bionic_errno_to_android(errno);
    }
    return fail(errno);
  }
  int folders_only = f->options & NOSTAT && f->options & PHYSICAL;
  // Whether there is something in it to look at: with folders_only not when its links say that it has no folders.
  int look = type != NAMES && (!folders_only || (int)cur->nlink != (f->options & SEEDOT ? 0 : 2));
  // Into the folder for that, or to stay there. If that fails it is taken for empty, with the error.
  int wanted = look || type == READ, entered = wanted && !enter(f, cur, dirfd(d), NULL);
  if (wanted && !entered) {
    bionic_set_errno(errno);
    if (look && type == READ) cur->error = bionic_errno_to_android(errno);
    cur->flags |= DONTCHDIR;
    closedir(d);
    d = NULL;
  }
  size_t len = slash_at(cur) + 1, room = f->pathlen - len;
  if (f->options & NOCHDIR) f->path[len - 1] = '/';
  int n = 0, moved = 0;
  for (struct dirent *item; d && (item = readdir(d));) {
    if (!(f->options & SEEDOT) && is_dot(item->d_name)) continue;
    size_t name = strlen(item->d_name);
    Ent *e = new_entry(f, item->d_name, name);
    if (!e) return build_failed(f, d, head, ENOMEM);
    if (name >= room) {
      char *was = f->path;
      if (grow_path(f, name + len + 1)) {
        int why = errno;
        free(e);
        return build_failed(f, d, head, why);
      }
      moved |= was != f->path;
      room = f->pathlen - len;
    }
    e->level = cur->level < MAX_LEVEL ? cur->level + 1 : cur->level;
    e->parent = cur;
    e->pathlen = len + name;
    e->accpath = f->options & NOCHDIR ? e->path : e->name;
    if (type == NAMES || (folders_only && item->d_type != DT_DIR && item->d_type != DT_UNKNOWN)) e->info = NSOK;
    else e->info = look_at(f, e, 0, dirfd(d));
    if (last) last->link = e;
    else head = e;
    last = e;
    n++;
  }
  if (d) closedir(d);
  // The path is somewhere else now: for the new entries, and for all that are above them or come after those.
  for (Ent *e = moved ? head : NULL; e && e->level >= ROOT; e = e->link ? e->link : e->parent) {
    if (e->accpath == e->path) e->accpath = f->path;
    e->path = f->path;
  }
  if (f->options & NOCHDIR) f->path[len == f->pathlen || !n ? len - 1 : len] = 0;
  // Back out, for fts_children or when there is nothing to stay for.
  if (entered && (type == CHILDREN || !n) && (cur->level == ROOT ? go(f, f->rfd) : enter(f, cur->parent, -1, ".."))) {
    int why = errno;
    return build_failed(f, NULL, head, why);
  }
  if (!n) {
    if (type == READ) cur->info = DP;
    return NULL;
  }
  return f->compar && n > 1 ? sorted(f, head, n) : head;
}

// The link is followed: the way back from a folder it leads to is a descriptor.
static void follow(Fts *f, Ent *e) {
  e->info = look_at(f, e, 1, -1);
  if (e->info != D || f->options & NOCHDIR) return;
  if ((e->symfd = here()) == -1) {
    e->error = bionic_errno_to_android(errno);
    e->info = ERR;
  } else {
    e->flags |= SYMFOLLOW;
  }
}

static Ent *stopped(Fts *f, Ent *at) {
  int error = errno;
  f->options |= STOP;
  if (at) f->cur = at;
  return fail(error);
}

static Ent *f_read(Fts *f) {
  if (!f->cur || f->options & STOP) return NULL;
  Ent *e = f->cur, *done;
  int instr = e->instr;
  e->instr = NOINSTR;
  if (instr == AGAIN) return e->info = look_at(f, e, 0, -1), e;
  if (instr == FOLLOW && (e->info == SL || e->info == SLNONE)) return follow(f, e), e;
  if (e->info == D) {
    if (instr == SKIP || (f->options & XDEV && e->dev != f->dev)) {
      if (e->flags & SYMFOLLOW) close(e->symfd);
      free_list(f->child);
      f->child = NULL;
      e->info = DP;
      return e;
    }
    if (f->child && f->options & NAMEONLY) {  // names alone will not do now
      f->options &= ~NAMEONLY;
      free_list(f->child);
      f->child = NULL;
    }
    if (f->child) {
      if (enter(f, e, -1, e->accpath)) {
        e->error = bionic_errno_to_android(errno);
        e->flags |= DONTCHDIR;
        for (Ent *c = f->child; c; c = c->link) c->accpath = e->accpath;
      }
    } else if (!(f->child = build(f, READ))) {
      return f->options & STOP ? NULL : e;
    }
    e = f->child;
    f->child = NULL;
  } else {
    free_list(f->child);  // of a followed link that FTS_AGAIN made a link again
    f->child = NULL;
    for (;;) {
      done = e;
      if (!(e = e->link)) break;
      free(done);
      if (e->level == ROOT) {
        f->cur = e;
        if (go(f, f->rfd)) return stopped(f, NULL);
        load(f, e);
        return e;
      }
      if (e->instr == SKIP) continue;
      if (e->instr == FOLLOW) {
        follow(f, e);
        e->instr = NOINSTR;
      }
      break;
    }
    if (!e) {
      // Up to the folder, which is left now.
      e = done->parent;
      free(done);
      if (e->level == ROOT_PARENT) {
        free(e);
        bionic_set_errno(0);  // the end, and no error
        return f->cur = NULL;
      }
      f->path[e->pathlen] = 0;
      if (e->level == ROOT) {
        if (go(f, f->rfd)) return stopped(f, e);
      } else if (e->flags & SYMFOLLOW) {
        int r = go(f, e->symfd), error = errno;
        close(e->symfd);
        errno = error;
        if (r) return stopped(f, e);
      } else if (!(e->flags & DONTCHDIR) && enter(f, e->parent, -1, "..")) {
        return stopped(f, e);
      }
      e->info = e->error ? ERR : DP;
      return f->cur = e;
    }
  }
  char *t = f->path + slash_at(e->parent);
  *t++ = '/';
  memmove(t, e->name, e->namelen + 1);
  return f->cur = e;
}

static int f_set(Fts *f, Ent *e, int instr) {
  if (instr < 0 || instr > SKIP) return bionic_set_errno(EINVAL), 1;
  e->instr = (unsigned short)instr;
  return 0;
}

static Ent *f_children(Fts *f, int instr) {
  if (instr && instr != NAMEONLY) return fail(EINVAL);
  Ent *e = f->cur;
  bionic_set_errno(0);  // an empty folder is no error
  if (!e || f->options & STOP) return NULL;
  if (e->info == INIT) return e->link;
  if (e->info != D) return NULL;
  free_list(f->child);
  f->child = NULL;
  if (instr) f->options |= NAMEONLY;
  Build type = instr ? NAMES : CHILDREN;
  if (e->level != ROOT || e->accpath[0] == '/' || f->options & NOCHDIR) return f->child = build(f, type);
  // A root by a relative path, before fts_read has gone there: only this leads back.
  int fd = here();
  if (fd == -1) return fail(errno);
  f->child = build(f, type);
  int r = fchdir(fd), error = errno;
  close(fd);
  return r ? fail(error) : f->child;
}

void *fts_lookup(const char *name) {
  if (strncmp(name, "fts_", 4)) return NULL;
  static const struct { const char *name; void *fn; } table[] = {
      {"open", (void *)f_open}, {"read", (void *)f_read}, {"children", (void *)f_children}, {"set", (void *)f_set}, {"close", (void *)f_close},
  };
  for (size_t i = 0; i < sizeof table / sizeof table[0]; i++) if (!strcmp(table[i].name, name + 4)) return table[i].fn;
  return NULL;
}
