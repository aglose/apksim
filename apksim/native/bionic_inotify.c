// Linux's inotify for ELF code on macOS, on kqueue: what dart:io's Directory.watch and other file watchers use. Linux's
// own image has glibc's. The check is testapks/loader-fixture's inotifyfixture.c; docs/internals/native.md says what is
// not done.
//
// The fd the app holds is one end of a socket pair, as an eventfd's is, and the events are bytes in it: poll, select,
// epoll, ALooper and FIONREAD see it as Linux's. One thread, started by the first watch, holds a kqueue with a knote on
// each watched folder and on each file in it (O_EVTONLY descriptors), looks at a folder again when it changed, and says
// what came, went and moved. kqueue does not say when a file is closed, so a file that was written to is looked for
// among this process's descriptors until none has it open for writing: that is IN_CLOSE_WRITE.
#ifdef __APPLE__
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <limits.h>
#include <poll.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/event.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/xattr.h>
#include <time.h>
#include <unistd.h>

void bionic_set_errno(int host);

#define A_O_NONBLOCK 04000
#define A_O_CLOEXEC 02000000
enum {
  A_IN_MODIFY = 0x2, A_IN_ATTRIB = 0x4, A_IN_CLOSE_WRITE = 0x8, A_IN_MOVED_FROM = 0x40, A_IN_MOVED_TO = 0x80, A_IN_CREATE = 0x100,
  A_IN_DELETE = 0x200, A_IN_DELETE_SELF = 0x400, A_IN_MOVE_SELF = 0x800, A_IN_ALL_EVENTS = 0xfff, A_IN_Q_OVERFLOW = 0x4000,
  A_IN_IGNORED = 0x8000, A_IN_ONLYDIR = 0x1000000, A_IN_DONT_FOLLOW = 0x2000000, A_IN_EXCL_UNLINK = 0x4000000,
  A_IN_MASK_CREATE = 0x10000000, A_IN_MASK_ADD = 0x20000000, A_IN_ISDIR = 0x40000000,
};
#define A_IN_ONESHOT 0x80000000u
typedef struct { int32_t wd; uint32_t mask, cookie, len; } Event;  // struct inotify_event, before its name

// A file or folder in a watched folder, or a watch's own.
typedef struct Node {
  char *name;  // NULL: the watch's own
  dev_t dev;
  ino_t ino;
  mode_t mode;
  int fd;            // O_EVTONLY with a knote, -1: only its name is followed
  int seen;          // in this look at the folder
  int busy;          // gone() is at it
  int marked;        // has macOS's own com.apple.provenance
  int64_t check_at;  // when to look whether it is still open for writing (ns), 0: nothing was written
  int64_t wait;      // and how long to wait after that
  struct timespec changed;            // its ctime at the last event
  struct timespec modified, written;  // its mtime and ctime when IN_MODIFY was last said
  off_t size;                         // and its size then
  struct timespec attributed;         // its ctime when IN_ATTRIB was said along with IN_MODIFY
  struct Watch *watch;
  struct Node *next;
} Node;
typedef struct Watch {
  int wd;
  uint32_t mask;
  Node self;
  Node *files;
  struct timespec looked;  // when the folder was last looked at
  struct Notify *of;
  struct Watch *next;
} Watch;
typedef struct Notify {
  int rd, wr, last_wd;
  int overflow;  // IN_Q_OVERFLOW is the last event said
  Watch *watches;
  struct Notify *next;
} Notify;

#define FDS 65536
#define MAX_FILES 4096  // files with a descriptor of their own, in the process; past them a folder's names are followed
static unsigned char in_mark[FDS];
static Notify *all;
static Node *by_fd[FDS];
static int kq = -1, files_open;
static uint32_t cookies;
static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;  // everything above

static int64_t now_ns(void) { return (int64_t)clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

// ---------------------------------------------------------------- events, with mu held

// [keep] bytes stay free after it.
static int put(Notify *n, const void *bytes, size_t len, size_t keep) {
  int room = 0;
  socklen_t size = sizeof room;
  int queued = 0;
  // All of it or nothing: half an event would never be read as one.
  if (getsockopt(n->wr, SOL_SOCKET, SO_SNDBUF, &room, &size) || ioctl(n->rd, FIONREAD, &queued)) return 0;
  if (queued + (int)(len + keep) > room) return 0;
  return send(n->wr, bytes, len, MSG_DONTWAIT) == (ssize_t)len;
}
static void say(Notify *n, int wd, uint32_t mask, uint32_t cookie, const char *name) {
  struct { Event e; char name[NAME_MAX * 3 + 16]; } out = {0};
  out.e = (Event){wd, mask, cookie, 0};
  if (name) {
    size_t l = strlcpy(out.name, name, sizeof out.name - 16);
    out.e.len = (uint32_t)((l / 16 + 1) * 16);  // ends in at least one 0, and keeps the next event aligned
  }
  // An event always leaves room for this one, said when the first is lost: there may be no later event to say it with.
  Event lost = {-1, A_IN_Q_OVERFLOW, 0, 0};
  if (put(n, &out, sizeof(Event) + out.e.len, sizeof lost)) n->overflow = 0;
  else if (!n->overflow) n->overflow = put(n, &lost, sizeof lost, 0);
}
// Tells the watch, if it asked for it; the end of an IN_ONESHOT one.
static void tell(Watch *w, uint32_t mask, uint32_t cookie, const Node *file) {
  if (!(w->mask & mask)) return;
  uint32_t dir = file->name && S_ISDIR(file->mode) ? A_IN_ISDIR : 0;
  if (!file->name && S_ISDIR(file->mode) && mask == A_IN_ATTRIB) dir = A_IN_ISDIR;
  say(w->of, w->wd, mask | dir, cookie, file->name);
  if (w->mask & A_IN_ONESHOT) w->mask = 0;  // nothing more: the thread removes it
}

// ---------------------------------------------------------------- nodes, with mu held

// macOS gives a file this attribute a moment after it made it.
static int marked(int fd) { return fgetxattr(fd, "com.apple.provenance", NULL, 0, 0, 0) >= 0; }
static void node_open(Node *f, int fd) {
  f->fd = -1;
  if (fd < 0) return;
  struct stat s;
  f->marked = marked(fd);
  if (!fstat(fd, &s)) f->changed = s.st_ctimespec, f->modified = s.st_mtimespec, f->size = s.st_size;
  struct kevent k;
  EV_SET(&k, fd, EVFILT_VNODE, EV_ADD | EV_CLEAR, NOTE_DELETE | NOTE_WRITE | NOTE_EXTEND | NOTE_ATTRIB | NOTE_RENAME, 0, NULL);
  if (fd >= FDS || kevent(kq, &k, 1, NULL, 0, NULL)) {
    close(fd);
    return;
  }
  f->fd = fd;
  by_fd[fd] = f;
  files_open++;
}
static void node_close(Node *f) {
  if (f->fd < 0) return;
  by_fd[f->fd] = NULL;
  close(f->fd);
  f->fd = -1;
  files_open--;
}
static void node_free(Node *f) {
  node_close(f);
  free(f->name);
  free(f);
}
static void watch_free(Watch *w) {
  for (Node *f = w->files, *next; f; f = next) {
    next = f->next;
    node_free(f);
  }
  node_close(&w->self);
  free(w);
}
// Opens the file by its name, to hear of its writes. A pipe or a device is not opened: that could wait, or mean something to its other end.
static void node_follow(Node *f) {
  if (f->fd >= 0 || !(S_ISREG(f->mode) || S_ISDIR(f->mode)) || files_open >= MAX_FILES) return;
  int fd = openat(f->watch->self.fd, f->name, O_EVTONLY | O_CLOEXEC | O_NOFOLLOW);
  struct stat now;
  if (fd >= 0 && (fstat(fd, &now) || now.st_ino != f->ino || now.st_dev != f->dev)) {  // another has the name since
    close(fd);
    fd = -1;
  }
  node_open(f, fd);
}
static Node *file_new(Watch *w, const char *name, const struct stat *s) {
  Node *f = calloc(1, sizeof *f);
  if (!f || !(f->name = strdup(name))) {
    free(f);
    return NULL;
  }
  f->dev = s->st_dev;
  f->ino = s->st_ino;
  f->mode = s->st_mode;
  f->watch = w;
  f->fd = -1;
  f->size = s->st_size;
  node_follow(f);
  f->next = w->files;
  w->files = f;
  return f;
}

// Whether this process has the file open for writing.
static int open_for_writing(const Node *f) {
  static struct proc_fdinfo *fds;
  static int cap;
  int need = proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, NULL, 0);
  if (need <= 0) return 0;
  need += 32 * (int)sizeof *fds;
  if (need > cap) {
    struct proc_fdinfo *more = realloc(fds, (size_t)need);
    if (!more) return 0;
    fds = more;
    cap = need;
  }
  int n = proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, fds, cap) / (int)sizeof *fds;
  for (int i = 0; i < n; i++) {
    struct stat s;
    if (fds[i].proc_fdtype != PROX_FDTYPE_VNODE) continue;
    int flags = fcntl(fds[i].proc_fd, F_GETFL);
    if (flags < 0 || (flags & O_ACCMODE) == O_RDONLY || (flags & O_EVTONLY)) continue;
    if (!fstat(fds[i].proc_fd, &s) && s.st_ino == f->ino && s.st_dev == f->dev) return 1;
  }
  return 0;
}
static int before(struct timespec a, struct timespec b) { return a.tv_sec != b.tv_sec ? a.tv_sec < b.tv_sec : a.tv_nsec < b.tv_nsec; }
static int same(struct timespec a, struct timespec b) { return a.tv_sec == b.tv_sec && a.tv_nsec == b.tv_nsec; }
// It was written to: said once for what a look at the file, or at its descriptors, found before its knote's event.
static void modified(Node *f) {
  struct stat s;
  if (f->fd >= 0 && !fstat(f->fd, &s)) {
    if (same(s.st_ctimespec, f->written)) return;
    f->written = f->changed = s.st_ctimespec;
    f->modified = s.st_mtimespec;
    f->size = s.st_size;
  }
  tell(f->watch, A_IN_MODIFY, 0, f);
}
// Whether a file's attributes changed since the last event. The knote says so too when only the access time did (a read
// of the file mapped into memory, by any process), and for what macOS itself sets on a file it has just made.
static int attributes(Node *f) {
  struct stat s;
  if (fstat(f->fd, &s)) return 0;
  // The time IN_MODIFY was said for may be a chmod's just after the write, which is still to be told: the mtime is older then.
  int known = same(s.st_ctimespec, f->attributed) || (same(s.st_ctimespec, f->changed) &&
      (!same(s.st_ctimespec, f->written) || same(s.st_ctimespec, s.st_mtimespec) || before(s.st_ctimespec, s.st_atimespec)));
  if (!known && !f->marked && s.st_mode == f->mode) known = f->marked = marked(f->fd);
  f->changed = s.st_ctimespec;
  f->mode = s.st_mode;
  return !known && s.st_nlink > 0;
}
static void written(Node *f) {
  if (!S_ISREG(f->mode) || !(f->watch->mask & A_IN_CLOSE_WRITE)) return;
  f->wait = 1000000;
  f->check_at = now_ns();
}
// The files whose turn it is to be looked for among the open ones; the time of the next look, 0 for none.
static int64_t closes(void) {
  int64_t next = 0, now = now_ns();
  for (Notify *n = all; n; n = n->next)
    for (Watch *w = n->watches; w; w = w->next)
      for (Node *f = w->self.check_at ? &w->self : w->files; f; f = f == &w->self ? w->files : f->next) {
        if (!f->check_at) continue;
        if (f->check_at <= now) {
          if (open_for_writing(f)) {
            f->check_at = now + f->wait;
            if (f->wait < 200000000) f->wait *= 2;  // up to a fifth of a second, for a log that stays open
          } else {
            struct stat s;
            f->check_at = 0;
            if (f->fd >= 0 && !fstat(f->fd, &s) && !same(s.st_mtimespec, f->modified)) modified(f);  // its event is still to come
            tell(w, A_IN_CLOSE_WRITE, 0, f);
            continue;
          }
        }
        if (!next || f->check_at < next) next = f->check_at;
      }
  return next;
}

// ---------------------------------------------------------------- looking at a folder, with mu held

typedef struct New { char *name; struct stat s; int over; struct New *next; } New;  // a name that was not there

// Whether the path [now] is of a file in the watched folder itself.
static int holds(const Watch *w, const char *now) {
  size_t folder = (size_t)(strrchr(now, '/') - now);
  char path[PATH_MAX];
  return S_ISDIR(w->self.mode) && !fcntl(w->self.fd, F_GETPATH, path) && folder == strlen(path) && !strncmp(now, path, folder);
}
// Whether a file older than the last look came from another folder, and was not just missed by that look: a file is born
// a moment before its folder lists it. The time it was added to the folder is then its birth's.
static int came_in(const Watch *w, const char *name) {
  struct __attribute__((packed)) { uint32_t len; struct timespec born, added; } at = {0};
  struct attrlist ask = {.bitmapcount = ATTR_BIT_MAP_COUNT, .commonattr = ATTR_CMN_CRTIME | ATTR_CMN_ADDEDTIME};
  if (getattrlistat(w->self.fd, name, &ask, &at, sizeof at, FSOPT_NOFOLLOW)) return errno != ENOENT;
  return !same(at.born, at.added);
}
typedef struct Look { Watch *w; New *came; } Look;

static New *new_file(const Look *l, const Node *f) {
  New *c = l->came;
  while (c && (c->s.st_ino != f->ino || c->s.st_dev != f->dev)) c = c->next;
  return c;
}
static New *new_name(const Look *l, const char *name) {
  New *c = l->came;
  while (c && strcmp(c->name, name)) c = c->next;
  return c;
}
static void new_done(Look *l, New *c) {
  for (New **p = &l->came; *p; p = &(*p)->next)
    if (*p == c) {
      *p = c->next;
      free(c->name);
      free(c);
      return;
    }
}
// Whether the node's name in its folder leads to its file still.
static int leads(const Node *f) {
  struct stat s;
  return !fstatat(f->watch->self.fd, f->name, &s, AT_SYMLINK_NOFOLLOW) && s.st_ino == f->ino && s.st_dev == f->dev;
}
static Node *named(const Watch *w, const char *name, const Node *but) {
  Node *f = w->files;
  while (f && (f == but || f->busy || strcmp(f->name, name))) f = f->next;
  return f;
}
// The node, in any folder of the instance, of the file that [s] is now: one whose name leads to it no more. NULL: none.
static Node *moved_from(const Watch *w, const struct stat *s) {
  for (Watch *o = w->of->watches; o; o = o->next)
    for (Node *f = o->files; f; f = f->next)
      if (f->ino == s->st_ino && f->dev == s->st_dev && !leads(f)) return f;
  return NULL;
}
static void unlink_node(Node *f) {
  Node **p = &f->watch->files;
  while (*p != f) p = &(*p)->next;
  *p = f->next;
}

// A file whose name in its folder does not lead to it any more, and where it went.
typedef struct Step {
  Node *f;
  enum { DELETED, AWAY, MOVED } how;  // AWAY: to a folder nobody watches, or where it is known by its name there already
  Watch *to;
  char *name;
  struct timespec changed;
  int cleared;         // what had the new name was seen to
  struct Step *under;  // the one that waits for this one's name
} Step;
static Step *step(const Look *l, Node *f, Step *under) {
  Step *at = calloc(1, sizeof *at);
  if (!at) return NULL;
  at->f = f;
  at->under = under;
  f->busy = 1;
  Watch *w = f->watch;
  const New *c = new_file(l, f);
  struct stat s, there;
  char now[PATH_MAX];
  if (c) {
    at->how = MOVED;
    at->to = l->w;
    at->name = strdup(c->name);
    at->changed = c->s.st_ctimespec;
  } else if (f->fd >= 0 && !fstat(f->fd, &s) && s.st_nlink && !fcntl(f->fd, F_GETPATH, now) && !lstat(now, &there) && there.st_ino == f->ino && there.st_dev == f->dev) {
    const char *name = strrchr(now, '/') + 1;
    // Left with a name this folder had for it already: this one was deleted.
    for (const Node *o = w->files; o; o = o->next)
      if (o != f && o->ino == f->ino && o->dev == f->dev && leads(o)) return at;
    at->how = AWAY;
    at->to = w->of->watches;
    while (at->to && !holds(at->to, now)) at->to = at->to->next;
    const Node *known = at->to ? named(at->to, name, f) : NULL;
    if (at->to && !(known && known->ino == f->ino && known->dev == f->dev)) {
      at->how = MOVED;
      at->name = strdup(name);
      at->changed = s.st_ctimespec;
    }
  }
  if (at->how == MOVED && !at->name) at->how = AWAY;
  return at;
}
static void step_said(Look *l, Step *at) {
  Node *f = at->f;
  Watch *w = f->watch;
  f->busy = 0;
  if (at->how == MOVED) {
    New *c = at->to == l->w ? new_name(l, at->name) : NULL;
    if (c && c->s.st_ino == f->ino && c->s.st_dev == f->dev) new_done(l, c);
    f->seen = 1;
    if (at->to != w || strcmp(at->name, f->name)) {  // else it is where it was, and the listing missed it
      uint32_t cookie = ++cookies;
      tell(w, A_IN_MOVED_FROM, cookie, f);
      if (at->to != w) {  // with its descriptor, and what is still to be said of it
        unlink_node(f);
        f->watch = at->to;
        f->next = at->to->files;
        at->to->files = f;
      }
      free(f->name);
      f->name = at->name;
      at->name = NULL;
      f->changed = at->changed;  // a new name moves it
      tell(at->to, A_IN_MOVED_TO, cookie, f);
    }
    off_t size = f->size;
    if (f->fd < 0) node_follow(f);  // it was renamed before it could be opened
    if (f->fd >= 0 && f->size != size) {
      modified(f);
      written(f);
    }
    free(at->name);
    return;
  }
  if (at->how == AWAY) {
    tell(w, A_IN_MOVED_FROM, ++cookies, f);
  } else {
    New *c = w == l->w ? new_name(l, f->name) : NULL;
    if (c) c->over = 1;  // another file has its name: moved over it, most likely (a file written aside and renamed)
    // One that another took the place of is gone without a word, as on Linux.
    if (!c && !at->under && !named(w, f->name, f)) tell(w, A_IN_DELETE, 0, f);
  }
  unlink_node(f);
  node_free(f);
}
// Says where a file went whose name does not lead to it any more. What had the name it has now made room for it first, and so
// on: of a log's rotation, app.1 to app.2 comes before app to app.1. Files that changed names with each other: any begins.
static void gone(Look *l, Node *f) {
  f->seen = 1;  // whatever comes of it: once in a look
  for (Step *at = step(l, f, NULL); at;) {
    Node *had = at->how == MOVED && !at->cleared ? named(at->to, at->name, at->f) : NULL;
    at->cleared = 1;
    Step *first = had ? step(l, had, at) : NULL;
    if (first) {
      at = first;
      continue;
    }
    step_said(l, at);
    Step *under = at->under;
    free(at);
    at = under;
  }
}

// What is in the folder now against what was; [first], when the watch is new, says nothing.
static void look(Watch *w, int first) {
  int fd = openat(w->self.fd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  DIR *d = fd < 0 ? NULL : fdopendir(fd);
  struct stat s;
  if (!d) {
    if (fd >= 0) close(fd);
    if (first || (!fstat(w->self.fd, &s) && s.st_nlink > 0)) return;
  }  // a deleted folder has nothing in it
  struct timespec last = w->looked;
  clock_gettime(CLOCK_REALTIME, &w->looked);
  for (Node *f = w->files; f; f = f->next) f->seen = 0;
  Look l = {w, NULL};
  New **end = &l.came;
  for (struct dirent *e; d && (e = readdir(d));) {
    if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, "..") || fstatat(fd, e->d_name, &s, AT_SYMLINK_NOFOLLOW)) continue;
    Node *f = w->files;
    while (f && (f->ino != s.st_ino || f->dev != s.st_dev || strcmp(f->name, e->d_name))) f = f->next;
    if (f) {
      f->seen = 1;
      continue;
    }
    New *c = calloc(1, sizeof *c);
    if (!c || !(c->name = strdup(e->d_name))) {
      free(c);
      continue;
    }
    c->s = s;
    *end = c;
    end = &c->next;
  }
  if (d) closedir(d);
  for (Node *f = w->files; f;) {
    if (f->seen || f->busy) {
      f = f->next;
      continue;
    }
    gone(&l, f);
    f = w->files;  // the list is another now
  }
  while (l.came) {
    New *c = l.came;
    Node *from = first ? NULL : moved_from(w, &c->s);
    if (from) gone(&l, from);  // its old folder's look is still to come, or this one read both names
    if (l.came != c) continue;
    Node *f = file_new(w, c->name, &c->s);
    if (f && !first) {
      // A file older than the last look was moved here from a folder nobody watches, unless it is a second name.
      int moved = c->over || ((S_ISDIR(c->s.st_mode) || c->s.st_nlink == 1) && before(c->s.st_birthtimespec, last) && came_in(w, c->name));
      tell(w, moved ? A_IN_MOVED_TO : A_IN_CREATE, moved ? ++cookies : 0, f);
      if (!moved && S_ISREG(c->s.st_mode) && c->s.st_nlink == 1) {
        struct stat now;
        int empty = (f->fd >= 0 && !fstat(f->fd, &now) ? now.st_size : c->s.st_size) == 0;
        if (!empty) modified(f);
        written(f);
        // open() makes the file before it has the descriptor: one not open yet is not closed. A write brings the look forward.
        if (empty && f->check_at) f->check_at += 20000000;
      }
    }
    new_done(&l, c);
  }
}

// ---------------------------------------------------------------- the thread

static void remove_watch(Watch *w, int tell_it) {
  Notify *n = w->of;
  for (Watch **p = &n->watches; *p; p = &(*p)->next)
    if (*p == w) {
      *p = w->next;
      break;
    }
  if (tell_it) say(n, w->wd, A_IN_IGNORED, 0, NULL);
  watch_free(w);
}

static void chmoded(Node *f, const struct stat *now) {
  f->mode = now->st_mode;
  f->attributed = now->st_ctimespec;  // its own event may still come
  tell(f->watch, A_IN_ATTRIB, 0, f);
}
static void changed(Node *f, unsigned what) {
  Watch *w = f->watch;
  struct stat now;
  int mode = 0;  // changed too, by a chmod beside the write
  if (S_ISREG(f->mode) && (what & NOTE_ATTRIB) && !fstat(f->fd, &now)) {
    if (now.st_size != f->size) what |= NOTE_WRITE;  // a file cut shorter has a changed attribute, for kqueue
    mode = (what & (NOTE_WRITE | NOTE_EXTEND)) && now.st_mode != f->mode;
  }
  if (f->name) {  // a file of a folder; that it went, or has another name, its folder says
    struct stat s;
    if ((what & NOTE_RENAME) && !fstat(f->fd, &s)) f->changed = s.st_ctimespec;
    if (S_ISREG(f->mode) && (what & (NOTE_WRITE | NOTE_EXTEND))) {
      modified(f);
      written(f);
      if (mode) chmoded(f, &now);
    } else if ((what & NOTE_ATTRIB) && !(what & (NOTE_DELETE | NOTE_RENAME | NOTE_WRITE)) && attributes(f)) {
      tell(w, A_IN_ATTRIB, 0, f);
    }
    return;
  }
  if (S_ISDIR(f->mode)) {
    if (what & (NOTE_WRITE | NOTE_EXTEND | NOTE_DELETE)) look(w, 0);
  } else if (what & (NOTE_WRITE | NOTE_EXTEND)) {
    modified(f);
    written(f);
    if (mode) chmoded(f, &now);
  }
  if ((what & NOTE_ATTRIB) && !(what & (NOTE_WRITE | NOTE_EXTEND | NOTE_DELETE)) && attributes(f)) tell(w, A_IN_ATTRIB, 0, f);
  if (what & NOTE_RENAME) tell(w, A_IN_MOVE_SELF, 0, f);
  if (what & NOTE_DELETE) {
    struct stat s;
    if (S_ISDIR(f->mode) || fstat(f->fd, &s) || s.st_nlink == 0) {
      tell(w, A_IN_DELETE_SELF, 0, f);
      remove_watch(w, 1);
    }
  }
}

static void *run(void *unused) {
  (void)unused;
  pthread_setname_np("apksim-inotify");
  int64_t next = 0;
  for (;;) {
    struct timespec ts = {0};
    if (next) {
      int64_t left = next - now_ns();
      if (left > 0) ts = (struct timespec){left / 1000000000, left % 1000000000};
    }
    struct kevent k[64];
    int n = kevent(kq, NULL, 0, k, 64, next ? &ts : NULL);
    pthread_mutex_lock(&mu);
    // Files before folders: what was written to a file is said before that it moved or went.
    for (int folders = 0; folders < 2; folders++)
      for (int i = 0; i < n; i++) {
        if (k[i].filter != EVFILT_VNODE || k[i].ident >= FDS) continue;  // EVFILT_USER: only to come round
        Node *f = by_fd[k[i].ident];  // NULL: closed since
        if (f && (f->name == NULL) == folders) changed(f, k[i].fflags);
      }
    next = closes();
    for (Notify *o = all; o; o = o->next)
      for (Watch *w = o->watches, *after; w; w = after) {
        after = w->next;
        if (!w->mask) remove_watch(w, 1);  // an IN_ONESHOT one that had its event, which may be closes()'s
      }
    pthread_mutex_unlock(&mu);
  }
  return NULL;
}
// With mu held.
static int thread_ready(void) {
  if (kq >= 0) return 1;
  int q = kqueue();
  if (q < 0) return 0;
  fcntl(q, F_SETFD, FD_CLOEXEC);
  struct kevent k;
  EV_SET(&k, 1, EVFILT_USER, EV_ADD | EV_CLEAR, 0, 0, NULL);
  pthread_t t;
  pthread_attr_t a;
  pthread_attr_init(&a);
  pthread_attr_setdetachstate(&a, PTHREAD_CREATE_DETACHED);
  kq = q;
  int bad = kevent(q, &k, 1, NULL, 0, NULL) || pthread_create(&t, &a, run, NULL);
  pthread_attr_destroy(&a);
  if (!bad) return 1;
  close(q);
  kq = -1;
  return 0;
}

// ---------------------------------------------------------------- the calls

static Notify *find(int fd) {
  Notify *n = (unsigned)fd < FDS && in_mark[fd] ? all : NULL;
  while (n && n->rd != fd) n = n->next;
  return n;
}
static int fails(int host) {
  bionic_set_errno(host);
  return -1;
}

static int s_inotify_init1(int flags) {
  if (flags & ~(A_O_NONBLOCK | A_O_CLOEXEC)) return fails(EINVAL);
  int p[2];
  if (socketpair(AF_UNIX, SOCK_STREAM, 0, p)) return fails(errno);
  int room = 256 * 1024;  // about eight thousand events with short names; Linux queues 16384
  Notify *n = calloc(1, sizeof *n);
  if (!n || p[0] >= FDS || setsockopt(p[1], SOL_SOCKET, SO_SNDBUF, &room, sizeof room) || setsockopt(p[0], SOL_SOCKET, SO_RCVBUF, &room, sizeof room) ||
      fcntl(p[1], F_SETFD, FD_CLOEXEC) || ((flags & A_O_CLOEXEC) && fcntl(p[0], F_SETFD, FD_CLOEXEC)) ||
      ((flags & A_O_NONBLOCK) && fcntl(p[0], F_SETFL, O_NONBLOCK))) {
    int e = n ? p[0] >= FDS ? EMFILE : errno : ENOMEM;
    free(n);
    close(p[0]);
    close(p[1]);
    return fails(e);
  }
  n->rd = p[0];
  n->wr = p[1];
  pthread_mutex_lock(&mu);
  n->next = all;
  all = n;
  in_mark[n->rd] = 1;
  pthread_mutex_unlock(&mu);
  return n->rd;
}
static int s_inotify_init(void) { return s_inotify_init1(0); }

static int s_inotify_add_watch(int fd, const char *path, uint32_t mask) {
  if (!path) return fails(EFAULT);
  if (!(mask & A_IN_ALL_EVENTS) || ((mask & A_IN_MASK_ADD) && (mask & A_IN_MASK_CREATE))) return fails(EINVAL);
  if (fcntl(fd, F_GETFD) < 0) return fails(EBADF);
  // The call's path as every other file call's: /sdcard and the like are devicepaths.c's.
  int file = open(path, O_EVTONLY | O_CLOEXEC | (mask & A_IN_DONT_FOLLOW ? O_SYMLINK : 0));
  struct stat s;
  if (file < 0) return fails(errno);
  int e = fstat(file, &s) ? errno : (mask & A_IN_ONLYDIR) && !S_ISDIR(s.st_mode) ? ENOTDIR : 0;
  if (!e && S_ISDIR(s.st_mode) && access(path, R_OK)) e = errno;
  if (e) {
    close(file);
    return fails(e);
  }
  uint32_t asked = mask & (A_IN_ALL_EVENTS | A_IN_ONESHOT | A_IN_EXCL_UNLINK);
  int wd = -1;
  pthread_mutex_lock(&mu);
  Notify *n = find(fd);
  Watch *w = n ? n->watches : NULL;
  while (w && (w->self.ino != s.st_ino || w->self.dev != s.st_dev || !w->mask)) w = w->next;
  if (!n) {
    e = EINVAL;
  } else if (w) {  // the file has one already: the same watch, asked for something else
    if (mask & A_IN_MASK_CREATE) e = EEXIST;
    else {
      w->mask = mask & A_IN_MASK_ADD ? w->mask | asked : asked;
      wd = w->wd;
    }
  } else if (!thread_ready() || !(w = calloc(1, sizeof *w))) {
    e = ENOMEM;
  } else {
    w->self = (Node){.dev = s.st_dev, .ino = s.st_ino, .mode = s.st_mode, .watch = w, .fd = -1};
    w->mask = asked;
    w->of = n;
    node_open(&w->self, file);
    file = -1;  // node_open closed it if it could not be watched
    if (w->self.fd < 0) {
      e = ENOSPC;
      free(w);
    } else {
      w->wd = wd = ++n->last_wd;
      w->next = n->watches;
      n->watches = w;
      if (S_ISDIR(s.st_mode)) look(w, 1);
    }
  }
  pthread_mutex_unlock(&mu);
  if (file >= 0) close(file);
  return wd < 0 ? fails(e) : wd;
}

static int s_inotify_rm_watch(int fd, int wd) {
  if (fcntl(fd, F_GETFD) < 0) return fails(EBADF);
  pthread_mutex_lock(&mu);
  Notify *n = find(fd);
  Watch *w = n ? n->watches : NULL;
  while (w && w->wd != wd) w = w->next;
  if (w) remove_watch(w, 1);
  pthread_mutex_unlock(&mu);
  return w ? 0 : fails(EINVAL);
}

// read of an inotify fd (events_read): as many whole events as fit. 0 when [fd] is not one, else 1 with the answer in [r].
int inotify_reads(int fd, void *buf, size_t n, ssize_t *r) {
  if ((unsigned)fd >= FDS || !in_mark[fd]) return 0;
  for (;;) {
    pthread_mutex_lock(&mu);
    ssize_t got = -1;
    int e = EBADF;
    if (find(fd)) {
      got = recv(fd, buf, n, MSG_PEEK | MSG_DONTWAIT);
      e = errno;
      size_t whole = 0;
      while (got > 0 && whole + sizeof(Event) <= (size_t)got) {
        uint32_t len;
        memcpy(&len, (char *)buf + whole + offsetof(Event, len), sizeof len);
        if (whole + sizeof(Event) + len > (size_t)got) break;
        whole += sizeof(Event) + len;
      }
      if (whole) got = recv(fd, buf, whole, MSG_DONTWAIT);
      else if (got >= 0) got = -1, e = EINVAL;  // the first does not fit
    }
    pthread_mutex_unlock(&mu);
    if (got < 0 && e == EAGAIN && !(fcntl(fd, F_GETFL) & O_NONBLOCK)) {
      struct pollfd p = {fd, POLLIN, 0};
      if (poll(&p, 1, -1) >= 0) continue;
      e = errno;
    }
    if (got < 0) bionic_set_errno(e);
    *r = got;
    return 1;
  }
}

// Any fd ELF code closes (events_closing): an inotify one takes its watches with it; a watched file's may be its last one
// for writing, so the thread comes round. Not for any other: each look goes through all the process's descriptors.
void inotify_closing(int fd) {
  struct stat s = {0};
  if (((unsigned)fd >= FDS || !in_mark[fd]) && (kq < 0 || fstat(fd, &s) || !S_ISREG(s.st_mode))) return;
  pthread_mutex_lock(&mu);
  Notify *n = find(fd);
  if (n) {
    for (Notify **p = &all; *p; p = &(*p)->next)
      if (*p == n) {
        *p = n->next;
        break;
      }
    in_mark[fd] = 0;
    for (Watch *w = n->watches, *next; w; w = next) {
      next = w->next;
      watch_free(w);
    }
    close(n->wr);
    free(n);
  } else {
    int waiting = 0;
    for (Notify *o = all; o; o = o->next)
      for (Watch *w = o->watches; w; w = w->next)
        for (Node *f = w->self.check_at ? &w->self : w->files; f; f = f == &w->self ? w->files : f->next)
          if (f->check_at && f->ino == s.st_ino && f->dev == s.st_dev) waiting = 1, f->wait = 1000000, f->check_at = now_ns() + f->wait;
    struct kevent k;
    EV_SET(&k, 1, EVFILT_USER, 0, NOTE_TRIGGER, 0, NULL);
    if (waiting) kevent(kq, &k, 1, NULL, 0, NULL);
  }
  pthread_mutex_unlock(&mu);
}

typedef struct { const char *name; void *fn; } Entry;
#define E(a, b) {a, (void *)b}
static const Entry table[] = {
    E("inotify_init", s_inotify_init), E("inotify_init1", s_inotify_init1), E("inotify_add_watch", s_inotify_add_watch), E("inotify_rm_watch", s_inotify_rm_watch),
};

void *inotify_lookup(const char *name) {
  for (size_t i = 0; i < sizeof table / sizeof table[0]; i++)
    if (!strcmp(table[i].name, name)) return table[i].fn;
  return NULL;
}
#endif
