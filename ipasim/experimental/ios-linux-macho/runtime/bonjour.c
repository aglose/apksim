#include "bonjour.h"
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/file.h>
#include <sys/inotify.h>
#include <sys/stat.h>
#include <unistd.h>
#include "archive.h"
#include "host.h"

enum { MOST = 64, MAX_TXT = 65535, MAX_LINE = 2 * (255 + 64 + MAX_TXT) + 32 };
static struct { int fd; char file[64], *line; } ours[MOST];  // line: without the TXT record's part and what follows
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static int last;

static const char *folder(char path[PATH_MAX]) {
  const char *state = apx_param("stateDir");
  if (!state) return NULL;
  snprintf(path, PATH_MAX, "%s/bonjour", state);
  return apx_mkdirs(path) ? NULL : path;
}
static void hex(FILE *f, const void *bytes, size_t n) { for (size_t i = 0; i < n; i++) fprintf(f, "%02x", ((const uint8_t *)bytes)[i]); }

// The line of one file, or NULL for what is no service that somebody still offers.
static char *line_of(int dir, const char *file) {
  char *line = NULL;
  for (bool again = true; again;) {
    int fd = openat(dir, file, O_RDONLY | O_CLOEXEC | O_NOFOLLOW);
    struct stat st, now;
    if (fd < 0) return NULL;
    again = false;
    if (!fstat(fd, &st) && S_ISREG(st.st_mode) && st.st_size > 0 && st.st_size < MAX_LINE) {
      if (!flock(fd, LOCK_SH | LOCK_NB)) {  // nobody's, also when it was ours: each open file has a lock of its own
        // With a new record another file has the name before the old one is let go: see place(). That one is alive.
        again = !fstatat(dir, file, &now, AT_SYMLINK_NOFOLLOW) && (now.st_ino != st.st_ino || now.st_dev != st.st_dev);
        if (!again) unlinkat(dir, file, 0);
      } else if ((line = calloc(1, st.st_size + 1)) && pread(fd, line, st.st_size, 0) != st.st_size) free(line), line = NULL;
    }
    close(fd);
  }
  size_t n = line ? strspn(line, "0123456789abcdef\t") : 0;
  int tabs = 0;
  for (size_t i = 0; line && i < n; i++) tabs += line[i] == '\t';
  if (line && (line[n] || tabs != 3)) free(line), line = NULL;  // not of ours
  return line;
}
static int compare(const void *a, const void *b) { return strcmp(*(char *const *)a, *(char *const *)b); }
// Port zero reserves a name without advertising a reachable service.
static char *list_services(const char *type, bool placeholders) {
  char path[PATH_MAX], *all = NULL, *lines[1024];
  size_t length = 0, count = 0;
  FILE *f = open_memstream(&all, &length);
  DIR *d = folder(path) ? opendir(path) : NULL;
  for (struct dirent *e; d && count < 1024 && (e = readdir(d));) {
    if (strncmp(e->d_name, "s-", 2)) continue;
    char *line = line_of(dirfd(d), e->d_name);
    if (line) lines[count++] = line;
  }
  if (d) closedir(d);
  if (count) qsort(lines, count, sizeof *lines, compare);
  char *wanted = NULL;
  size_t n = 0;
  if (type) {
    FILE *w = open_memstream(&wanted, &n);
    hex(w, type, strlen(type));
    fclose(w);
  }
  for (size_t i = 0; i < count; i++) {
    const char *of = strchr(lines[i], '\t') + 1;
    if ((placeholders || strcmp(strrchr(of, '\t') + 1, "0")) &&
        (!wanted || (!strncmp(of, wanted, n) && of[n] == '\t'))) fprintf(f, "%s\n", lines[i]);
    free(lines[i]);
  }
  free(wanted);
  fclose(f);
  return all;
}

char *apx_bonjour_list(const char *type) { return list_services(type, false); }

int apx_bonjour_watch(void) {
  char path[PATH_MAX];
  if (!folder(path)) return -1;
  int fd = inotify_init1(IN_CLOEXEC | IN_NONBLOCK);
  if (fd >= 0 && inotify_add_watch(fd, path, IN_CLOSE_WRITE | IN_MOVED_TO | IN_DELETE) < 0) close(fd), fd = -1;
  return fd;
}

// The whole file anew beside the old one, locked before anybody sees it.
static int place(int slot, const char *path, const void *txt, size_t n, const char *port) {
  char tmp[PATH_MAX + 80], to[PATH_MAX + 80];
  snprintf(tmp, sizeof tmp, "%s/t-%s", path, ours[slot].file);
  snprintf(to, sizeof to, "%s/%s", path, ours[slot].file);
  unlink(tmp);  // of a runner that had our number
  int fd = open(tmp, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
  if (fd < 0 || flock(fd, LOCK_EX | LOCK_NB)) { if (fd >= 0) close(fd); return -1; }
  char *text = NULL;
  size_t length = 0;
  FILE *f = open_memstream(&text, &length);
  fputs(ours[slot].line, f);
  hex(f, txt, n);
  fprintf(f, "\t%s", port);
  fclose(f);
  bool ok = write(fd, text, length) == (ssize_t)length && !rename(tmp, to);
  free(text);
  if (!ok) { unlink(tmp); close(fd); return -1; }
  if (ours[slot].fd > 0) close(ours[slot].fd);
  ours[slot].fd = fd;
  return 0;
}
static char ports[MOST][16];

int apx_bonjour_publish(const char *name, const char *type, int port, const void *txt, size_t txt_len, int rename, char actual[256]) {
  char path[PATH_MAX], tried[256], *prefix = NULL;
  size_t n = strlen(name), length;
  if (port < 0 || port > 65535 || !n || n > 63 || !*type || strlen(type) > 255 || txt_len > MAX_TXT || !folder(path)) return -2;
  int guard = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC), slot = 0, result = -2;
  if (guard < 0) return -2;
  flock(guard, LOCK_EX);  // between the look at the names that are there and our own
  pthread_mutex_lock(&lock);
  while (slot < MOST && ours[slot].fd > 0) slot++;
  char *all = list_services(type, true);
  for (int i = 1; slot < MOST && i < 100 && result == -2; i++) {
    char end[8] = "";
    if (i > 1) snprintf(end, sizeof end, " (%d)", i);
    size_t keep = n + strlen(end) > 63 ? 63 - strlen(end) : n;
    while (keep < n && keep && ((uint8_t)name[keep] & 0xc0) == 0x80) keep--;
    snprintf(tried, sizeof tried, "%.*s%s", (int)keep, name, end);
    free(prefix);
    FILE *f = open_memstream(&prefix, &length);
    hex(f, tried, strlen(tried));
    fputc('\t', f);
    hex(f, type, strlen(type));
    fputc('\t', f);
    fclose(f);
    bool taken = false;
    for (char *l = all; l && *l && !taken; l = strchr(l, '\n') + 1) taken = !strncmp(l, prefix, length);
    if (taken) {
      if (!rename) result = -1;
      continue;
    }
    ours[slot].line = prefix;
    snprintf(ours[slot].file, sizeof ours[slot].file, "s-%d-%d", getpid(), ++last);
    snprintf(ports[slot], sizeof ports[slot], "%d", port);
    if (place(slot, path, txt, txt_len, ports[slot])) break;
    prefix = NULL;
    snprintf(actual, 256, "%s", tried);
    result = slot + 1;
  }
  free(prefix);
  free(all);
  pthread_mutex_unlock(&lock);
  close(guard);
  return result;
}
void apx_bonjour_set_txt(int handle, const void *txt, size_t n) {
  char path[PATH_MAX];
  pthread_mutex_lock(&lock);
  if (handle > 0 && handle <= MOST && ours[handle - 1].fd > 0 && n <= MAX_TXT && folder(path)) place(handle - 1, path, txt, n, ports[handle - 1]);
  pthread_mutex_unlock(&lock);
}
void apx_bonjour_unpublish(int handle) {
  char path[PATH_MAX], file[PATH_MAX + 80];
  pthread_mutex_lock(&lock);
  if (handle > 0 && handle <= MOST && ours[handle - 1].fd > 0) {
    if (folder(path)) snprintf(file, sizeof file, "%s/%s", path, ours[handle - 1].file), unlink(file);
    close(ours[handle - 1].fd);
    free(ours[handle - 1].line);
    ours[handle - 1].fd = 0;
    ours[handle - 1].line = NULL;
  }
  pthread_mutex_unlock(&lock);
}
