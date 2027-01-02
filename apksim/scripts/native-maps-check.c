// /proc/self/maps and smaps (native/devicepaths.c), what the test app's native code cannot check:
// - a private mapping of a file has its path, inode and offset after it was written to, split and forked, page by page;
//   where macOS no longer tells the offset it has no file, and never a wrong offset;
// - absolute open and openat in a handler that interrupted malloc or a holder of devicepaths.c's lock. Most app
//   handlers do not run in apksim (native.md "Signals"), so this is a separate host program.
//   native-maps-check FOLDER   (native-loader-check.sh)
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <libproc.h>
#include <stdlib.h>
#include <unistd.h>
#include <sys/mman.h>
#include <signal.h>
#include <sys/wait.h>
#include <stdatomic.h>
#define PAGE 16384L

// Force the races between kernel calls. These hooks are idle during the threaded tests.
static char *scratch, *replace_page, *replace_region;
static int file_fd;
static void remap_page(void);
static void *scratch_map(void *addr, size_t len, int prot, int flags, int fd, off_t offset) {
  return scratch ? scratch : mmap(addr, len, prot, flags, fd, offset);
}
static kern_return_t page_answer(vm_map_read_t task, mach_vm_address_t at, vm_page_info_flavor_t flavor,
                                 vm_page_info_t info, mach_msg_type_number_t *count) {
  if (replace_page && at == (uintptr_t)replace_page) remap_page();
  return mach_vm_page_info(task, at, flavor, info, count);
}
static kern_return_t region_answer(vm_map_read_t task, mach_vm_address_t *at, mach_vm_size_t *size, natural_t *depth,
                                   vm_region_recurse_info_t info, mach_msg_type_number_t *count) {
  kern_return_t k = mach_vm_region_recurse(task, at, size, depth, info, count);
  if (k == KERN_SUCCESS && replace_region && *at == (uintptr_t)replace_region) {
    // Some Macs put even a clean mapping behind a shadow. Model the direct answer, then really
    // replace it before the path question. The file object stays the same, only the shadow changes.
    struct proc_regionwithpathinfo path;
    if (proc_pidinfo(getpid(), PROC_PIDREGIONPATHINFO, *at, &path, sizeof path) != sizeof path) exit(2);
    vm_region_submap_short_info_data_64_t *i = (void *)info;
    i->shadow_depth = 0;
    i->object_id = path.prp_prinfo.pri_obj_id;
    if (mmap(replace_region, *size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, file_fd, PAGE * 9) == MAP_FAILED) exit(2);
    replace_region[0] = 1;
    replace_region = NULL;
  }
  return k;
}
// Hold set_folder between writing the first name and resolving the second.
static atomic_int resolving;
static char *resolve_path(const char *p, char *out) {
  if (resolving == 1) {
    resolving = 2;
    while (resolving == 2) usleep(100);
  }
  return realpath(p, out);
}
#define realpath(p, out) resolve_path(p, out)
#define mmap scratch_map
#define mach_vm_page_info page_answer
#define mach_vm_region_recurse region_answer
#include "../native/devicepaths.c"
#undef mach_vm_region_recurse
#undef mach_vm_page_info
#undef mmap
#undef realpath

static int failed;
static const char *const FILES[] = {"/proc/self/maps", "/proc/self/smaps"};
static struct stat file_stat;

static void check(int ok, const char *what, const char *detail) {
  if (!ok) failed = 1;
  printf("%s %s%s%s\n", ok ? "ok   " : "FAIL ", what, detail[0] ? ": " : "", detail);
  fflush(stdout);
}

/** For each page from [at] on a letter in [got]: n for [ino]'s with the right offset, u for one without a file, X for a wrong one, ? for none. */
static void pages(const char *file, const char *at, int count, long offset, unsigned long ino, char *got) {
  memset(got, '?', (size_t)count);
  got[count] = 0;
  int fd = dp_open(file, O_RDONLY | O_CLOEXEC);
  FILE *f = fd < 0 ? NULL : fdopen(fd, "r");
  char line[2048];
  while (f && fgets(line, sizeof line, f)) {
    unsigned long lo, hi, off, inode;
    unsigned major, minor;
    char perms[8], path[1100] = "";
    if (sscanf(line, "%lx-%lx %7s %lx %x:%x %lu %1099[^\n]", &lo, &hi, perms, &off, &major, &minor, &inode, path) < 7) continue;
    for (int i = 0; i < count; i++) {
      unsigned long a = (unsigned long)at + (unsigned long)(PAGE * i);
      if (a < lo || a >= hi) continue;
      got[i] = !path[0] && !inode && !off ? 'u' : path[0] && inode == ino && off + (a - lo) == (unsigned long)(offset + PAGE * i) ? 'n' : 'X';
    }
  }
  if (f) fclose(f);
}
static const long OFFSET = PAGE * 5;
static void shape(const char *what, const char *at, const char *want) {
  for (int i = 0; i < 2; i++) {
    char got[65], detail[256] = "", name[128];
    pages(FILES[i], at, (int)strlen(want), OFFSET, file_stat.st_ino, got);
    snprintf(name, sizeof name, "%s, %s", FILES[i], what);
    if (strcmp(got, want)) snprintf(detail, sizeof detail, "%s, not %s", got, want);
    check(!detail[0], name, detail);
  }
}
static char *map_private(int count) {
  char *p = mmap(NULL, (size_t)(PAGE * count), PROT_READ | PROT_WRITE, MAP_PRIVATE, file_fd, OFFSET);
  if (p == MAP_FAILED) perror("mmap"), exit(2);
  return p;
}
static void private_writes(const char *folder) {
  char name[PATH_MAX];
  snprintf(name, sizeof name, "%s/private.bin", folder);
  file_fd = open(name, O_RDWR | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
  if (file_fd < 0 || ftruncate(file_fd, PAGE * 1000) || fstat(file_fd, &file_stat)) perror(name), exit(2);

  char *p = map_private(4);
  shape("not written to", p, "nnnn");
  p[PAGE] = 1;
  shape("a page written", p, "nnnn");
  mprotect(p + PAGE, PAGE, PROT_READ);
  shape("the written page split off", p, "nnnn");
  p = map_private(3);
  p[0] = 1;
  mprotect(p, PAGE, PROT_READ);
  shape("the first page written and split off", p, "nnn");
  p = map_private(4);
  p[0] = p[PAGE] = p[PAGE * 2] = 1;
  mprotect(p, PAGE, PROT_READ);
  mprotect(p + PAGE, PAGE, PROT_NONE);
  shape("only a later region tells", p, "nnnn");
  p = map_private(600);
  for (int i = 0; i < 599; i++) p[PAGE * i] = 1;
  shape("only the last of many pages tells", p, "nnnnnnnnnnnnnnnnnnnn");
  p = map_private(4);
  p[0] = 1;
  fflush(stdout);
  pid_t child = fork();
  if (!child) {
    alarm(20);
    failed = 0;
    p[PAGE] = 1;
    shape("written to in a forked child", p, "nnnn");
    _exit(failed);
  }
  int status = 1;
  waitpid(child, &status, 0);
  p[PAGE * 2] = 1;
  shape("written to after a fork", p, "nnnn");
  if (status) failed = 1;

  // What macOS cannot tell: no file, not a wrong one.
  p = map_private(3);
  for (int i = 0; i < 3; i++) p[PAGE * i] = 1;
  shape("all pages written", p, "uuu");
  p = map_private(4);
  mprotect(p + PAGE, PAGE, PROT_READ);
  p[0] = p[PAGE * 2] = 1;
  shape("split, then all of the first region written", p, "unnn");

  unlink(name);
  p = map_private(2);
  p[0] = 1;
  shape("a deleted file", p, "nn");
}

static ElfBacking library_backing(char *p) {
  mach_vm_address_t start = (uintptr_t)p;
  mach_vm_size_t size;
  natural_t depth = 0;
  vm_region_submap_short_info_data_64_t i;
  if (maps_ask(&start, &size, &depth, &i) != KERN_SUCCESS || start > (uintptr_t)p || start + size < (uintptr_t)p + 3 * PAGE) exit(2);
  return (ElfBacking){NULL, start, start + size, i.offset, i.object_id, !!i.external_pager};
}

// Replace the middle page of a library while the surrounding pages keep their names.
static void elf_replaced(void) {
  char *p = mmap(NULL, 3 * PAGE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
  if (p == MAP_FAILED) exit(2);
  memset(p, 1, 3 * PAGE);  // the loader copies file bytes into its arena
  if (mprotect(p, 3 * PAGE, PROT_READ)) exit(2);
  ElfPhdr ph = {.type = 1, .offset = OFFSET, .filesz = 3 * PAGE, .align = PAGE};
  ElfBacking backing = library_backing(p);
  ElfMap library = {.base = (uintptr_t)p, .end = (uintptr_t)p + 3 * PAGE, .dev = file_stat.st_dev, .ino = file_stat.st_ino,
                    .path = "/lib/fixture.so", .phdr = &ph, .phnum = 1, .backings = &backing};
  apksim_elf_maps = &library;
  shape("anonymous library before replacement", p, "nnn");
  if (mmap(p + PAGE, PAGE, PROT_READ, MAP_PRIVATE | MAP_ANON | MAP_FIXED, -1, 0) == MAP_FAILED) exit(2);
  shape("anonymous replacement in a published library", p, "nun");
  if (mmap(p + PAGE, PAGE, PROT_READ, MAP_PRIVATE | MAP_FIXED, file_fd, 9 * PAGE) == MAP_FAILED) exit(2);
  for (int i = 0; i < 2; i++) {
    char got[4];
    for (int j = 0; j < 3; j++)
      pages(FILES[i], p + j * PAGE, 1, j == 1 ? 9 * PAGE : OFFSET + j * PAGE, file_stat.st_ino, got + j);
    check(!strcmp(got, "nnn"), "same file remapped inside a published library", got);
  }
  // A write hides the original file offset. The ELF header now describes the wrong page.
  if (mmap(p + PAGE, PAGE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, file_fd, 9 * PAGE) == MAP_FAILED) exit(2);
  p[PAGE] = 1;
  shape("dirty replacement in a published library", p, "nun");
  apksim_elf_maps = NULL;
  munmap(p, 3 * PAGE);

  // The loader can itself patch every page. Those pages keep their offsets until replaced.
  p = map_private(3);
  p[0] = p[PAGE] = p[2 * PAGE] = 1;
  backing = library_backing(p);
  library.base = (uintptr_t)p, library.end = (uintptr_t)p + 3 * PAGE;
  apksim_elf_maps = &library;
  shape("code patched throughout by the loader", p, "nnn");
  if (mmap(p + PAGE, PAGE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, file_fd, 9 * PAGE) == MAP_FAILED) exit(2);
  p[PAGE] = 1;
  shape("dirty replacement between patched pages", p, "nun");
  if (mmap(p + PAGE, PAGE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_FIXED, -1, 0) == MAP_FAILED) exit(2);
  p[PAGE] = 1;
  shape("anonymous replacement between patched pages", p, "nun");
  apksim_elf_maps = NULL;
  munmap(p, 3 * PAGE);
}

static void direct_replaced(void) {
  char *p = mmap(NULL, PAGE * 2, PROT_READ | PROT_WRITE, MAP_PRIVATE, file_fd, 0);
  if (p == MAP_FAILED) exit(2);
  replace_region = p;
  char got[3];
  pages(FILES[0], p, 2, PAGE * 9, file_stat.st_ino, got);
  check(!replace_region && !strcmp(got, "nn"), "direct zero replaced by written nonzero before path lookup", got);
  replace_region = NULL;
  munmap(p, 2 * PAGE);
}

// Replace the split neighbour just before its page answers. Its new offset must not be used to name the written page.
static long replacement;
static void remap_page(void) {
  if (mmap(replace_page, PAGE, PROT_READ, MAP_PRIVATE | MAP_FIXED, file_fd, replacement) == MAP_FAILED) perror("replace"), exit(2);
  replace_page = NULL;
}
static void split_neighbour(void) {
  for (int i = 0; i < 2; i++) {
    char *p = map_private(2);
    p[0] = 1;
    if (mprotect(p, PAGE, PROT_READ)) perror("split"), exit(2);
    replacement = i ? 0 : 12 * PAGE;  // the smaller offset used to wrap the shift
    replace_page = p + PAGE;
    char got[2];
    pages(FILES[i], p, 1, OFFSET, file_stat.st_ino, got);
    check(!replace_page && got[0] == 'u', "same file remapped over the split neighbour", got);
    replace_page = NULL;
    munmap(p, 2 * PAGE);
  }
}

// Supply maps_open the middle of a single region. Only the page on either side should survive the snapshot.
static void scratch_pages(void) {
  size_t len = (sizeof(Maps) + PAGE - 1) & ~(PAGE - 1);
  for (int i = 0; i < 2; i++) {
    char *p = mmap(NULL, len + PAGE * 2, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    if (p == MAP_FAILED) perror("scratch"), exit(2);
    scratch = p + PAGE;
    char got[sizeof(Maps) / PAGE + 4];
    pages(FILES[i], p, 2 + (int)(len / PAGE), 0, 0, got);
    scratch = NULL;
    check(got[0] == 'u' && strspn(got + 1, "?") == len / PAGE && got[1 + len / PAGE] == 'u', "only the scratch pages left out", got);
    munmap(p, PAGE);
    munmap(p + PAGE + len, PAGE);
  }
}

// Two private mappings in turns at one address, one clean at offset zero or both written to, as the list is read.
static atomic_int stop;
static char *turns_at;
static int turns_fd, clean_zero;
static void *take_turns(void *unused) {
  (void)unused;
  while (!stop) {
    mmap(turns_at, PAGE * 2, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, file_fd, clean_zero ? 0 : OFFSET);
    if (!clean_zero) turns_at[0] = 1;
    mmap(turns_at, PAGE * 2, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, turns_fd, PAGE * 9);
    turns_at[0] = 1;
  }
  return NULL;
}
static void remapped(const char *folder, int clean) {
  clean_zero = clean;
  stop = 0;
  char name[PATH_MAX], detail[96];
  struct stat other;
  snprintf(name, sizeof name, "%s/turns.bin", folder);
  turns_fd = open(name, O_RDWR | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
  if (turns_fd < 0 || ftruncate(turns_fd, PAGE * 20) || fstat(turns_fd, &other)) perror(name), exit(2);
  turns_at = mmap(NULL, PAGE * 2, PROT_READ | PROT_WRITE, MAP_PRIVATE, file_fd, clean ? 0 : OFFSET);
  if (turns_at == MAP_FAILED) perror("turns"), exit(2);
  pthread_t t;
  pthread_create(&t, NULL, take_turns, NULL);
  int wrong = 0, named = 0, reads = 1500;
  for (int i = 0; i < reads; i++) {
    char line[2048];
    int fd = dp_open(FILES[0], O_RDONLY | O_CLOEXEC);
    FILE *f = fdopen(fd, "r");
    while (f && fgets(line, sizeof line, f)) {
      unsigned long lo, hi, off, inode;
      if (sscanf(line, "%lx-%lx %*s %lx %*s %lu", &lo, &hi, &off, &inode) != 4 || (unsigned long)turns_at < lo || (unsigned long)turns_at >= hi || !inode) continue;
      off += (unsigned long)turns_at - lo;
      named++;
      wrong += inode == file_stat.st_ino ? off != (unsigned long)(clean ? 0 : OFFSET) : inode == other.st_ino ? off != (unsigned long)PAGE * 9 : 1;
    }
    if (f) fclose(f);
  }
  stop = 1;
  pthread_join(t, NULL);
  munmap(turns_at, PAGE * 2);
  close(turns_fd);
  unlink(name);
  snprintf(detail, sizeof detail, "%d wrong of %d with a file, in %d reads", wrong, named, reads);
  check(!wrong && named, clean ? "clean zero and written nonzero offsets in turns" : "two written files mapped in turns", detail);
}

// Three sets cycle through two buffers, so a reader overtaken twice would see parts of different names.
static char names[3][PATH_MAX];
static void *rename_folders(void *unused) {
  (void)unused;
  for (unsigned k = 0; !stop; k++) {
    char *set[OWN_MAX] = {names[k % 3], names[k % 3]};
    pthread_mutex_lock(&proc_lock);
    own_set(set);
    pthread_mutex_unlock(&proc_lock);
  }
  return NULL;
}
static void folder_reads(void) {
  for (int i = 0; i < 3; i++) memset(names[i], 'a' + i, PATH_MAX - 1);
  own_set((char *[OWN_MAX]){names[0], names[0]});
  stop = 0;
  pthread_t t;
  if (pthread_create(&t, NULL, rename_folders, NULL)) exit(2);
  int mixed = 0;
  for (int j = 0; j < 2000; j++) {
    Folders w;
    own_now(&w);
    mixed += strcmp(w.shown[0], w.shown[1]) || (strcmp(w.shown[0], names[0]) && strcmp(w.shown[0], names[1]) && strcmp(w.shown[0], names[2]));
  }
  stop = 1;
  pthread_join(t, NULL);
  check(!mixed, "whole folder names during concurrent publication", "");
}

static void *set_lazy_paths(void *arg) {
  char **paths = arg;
  publish_path(&ca, paths[0]);
  publish_path(&tz, paths[1]);
  return NULL;
}

static void lazy_paths(const char *folder) {
  char paths[2][PATH_MAX], real[2][PATH_MAX], out[PATH_MAX];
  const char *device[] = {CACERTS, TZDATA};
  Maps c = {0};
  for (int i = 0; i < 2; i++) {
    snprintf(real[i], PATH_MAX, "%s/real%d", folder, i);
    snprintf(paths[i], PATH_MAX, "%s/link%d", folder, i);
    if (mkdir(real[i], 0700) || symlink(real[i], paths[i])) exit(2);
  }
  pthread_t t;
  resolving = 1;
  if (pthread_create(&t, NULL, set_lazy_paths, (char *[]){paths[0], paths[1]})) exit(2);
  for (int i = 0; i < 2; i++) {
    for (int j = 0; resolving != 2; j++) {
      if (j == 50000) exit(2);
      usleep(100);
    }
    maps_path(&c, paths[i], out);
    check(!strcmp(out, paths[i]), "unpublished path stays hidden while resolving", device[i]);
    resolving = i ? 0 : 1;
    // Observe publication through maps_path itself, before pthread_join synchronizes with the writer.
    for (int j = 0; j < 50000 && !strcmp(out, paths[i]); j++) {
      usleep(100);
      maps_path(&c, paths[i], out);
    }
    int ok = !strcmp(out, device[i]);
    maps_path(&c, real[i], out);
    check(ok && !strcmp(out, device[i]), "both path forms published together", device[i]);
  }
  pthread_join(t, NULL);
  int dir = open(real[0], O_RDONLY | O_DIRECTORY);
  check(dir >= 0 && served_relative(dir, "cert", out) && !strcmp(out, CACERTS "/cert"), "published certificate directory by descriptor", "");
  if (dir >= 0) close(dir);
  for (int i = 0; i < 2; i++) unlink(paths[i]), rmdir(real[i]);
  LazyPath missing = {.once = PTHREAD_MUTEX_INITIALIZER};
  publish_path(&missing, NULL);
  check(path_state(&missing) < 0 && !made_ready(NULL, &missing), "failed setup stays unavailable", "");
}

static void open_flags(void) {
  int cwd = open(".", O_RDONLY | O_DIRECTORY), dir = dp_open("/proc/self", O_RDONLY | O_DIRECTORY);
  if (cwd < 0 || dir < 0) exit(2);
  for (int i = 0; i < 2; i++) {
    for (int j = 0; j < 2; j++) {
      const char *mode = j ? "w+x" : "wx";
      FILE *stream = dp_fopen(FILES[i], mode);
      check(!stream && errno == EEXIST, "fopen refuses exclusive creation", FILES[i]);
      if (stream) fclose(stream);
      stream = fopen("/dev/null", "r");
      if (!stream) exit(2);
      int old = fileno(stream);
      FILE *out = dp_freopen(FILES[i], mode, stream);
      check(!out && errno == EEXIST, "freopen refuses exclusive creation", FILES[i]);
      if (out) fclose(out);
      else check(fcntl(old, F_GETFD) == -1 && errno == EBADF, "failed freopen closes its stream", FILES[i]);
    }
    for (int j = 0; j < 2; j++) {
      int flags = O_RDONLY | (j ? O_TRUNC : O_CREAT | O_EXCL), ok = 1;
      for (int k = 0; k < 4; k++) {
        const char *p = k < 2 ? FILES[i] : strrchr(FILES[i], '/') + 1;
        if (k >= 2 && fchdir(k == 2 ? dir : cwd)) exit(2);  // only relative open needs the proc cwd
        errno = 0;
        int fd = k & 1 ? dp_openat(dir, p, flags, 0600) : dp_open(p, flags, 0600);
        if (fd >= 0 || errno != (j ? EACCES : EEXIST)) ok = 0;
        if (fd >= 0) close(fd);
      }
      check(ok, j ? "open and openat refuse truncation" : "open and openat refuse exclusive creation", FILES[i]);
    }
  }
  close(cwd);
  close(dir);
}

static const char *volatile handler_file;
static atomic_int opened, bad, done;
static int interrupted;
static int look(void) {
  char text[256];
  int fd = opened & 1 ? dp_openat(AT_FDCWD, handler_file, O_RDONLY | O_CLOEXEC) : dp_open(handler_file, O_RDONLY | O_CLOEXEC);
  ssize_t n = fd < 0 ? -1 : read(fd, text, sizeof text);
  if (fd >= 0) close(fd);
  return n > 32 && memchr(text, '-', 32);
}
static void on_signal(int signal) {
  (void)signal;
  int was = errno;
  if (!look()) bad++;
  opened++;
  errno = was;
}
static const char *const INTERRUPTED[] = {"malloc", "an open of /proc/self/status", "the naming of the app's folders", "another open of it"};
static void *be_interrupted(void *folder) {
  void *kept[64] = {0};
  char *names[2][OWN_MAX] = {{folder, "/tmp"}, {"/usr", "/etc"}};
  for (unsigned i = 0; !done; i++) {
    if (interrupted == 0) free(kept[i % 64]), kept[i % 64] = malloc(16 + i * 37 % 40000);
    if (interrupted == 1) close(dp_open("/proc/self/status", O_RDONLY | O_CLOEXEC));
    if (interrupted == 2) pthread_mutex_lock(&proc_lock), own_set(names[i & 1]), pthread_mutex_unlock(&proc_lock);
    if (interrupted == 3 && !look()) bad++;
  }
  for (int i = 0; i < 64; i++) free(kept[i]);
  return NULL;
}
static void handlers(char *folder) {
  struct sigaction act = {.sa_handler = on_signal, .sa_flags = SA_RESTART};
  sigaction(SIGUSR1, &act, NULL);
  for (interrupted = 0; interrupted < 4; interrupted++) {
    for (int i = 0; i < 2; i++) {
      char name[128], detail[64];
      int times = i ? 40 : 700;
      handler_file = FILES[i];
      opened = bad = done = 0;
      snprintf(name, sizeof name, "%s in a handler that interrupts %s", FILES[i], INTERRUPTED[interrupted]);
      pthread_t t;
      pthread_create(&t, NULL, be_interrupted, folder);
      for (int k = 0; k < times; k++) {
        int before = opened;
        pthread_kill(t, SIGUSR1);
        for (int waited = 0; opened == before; waited++) {
          if (waited == 50000) check(0, name, "no answer: its thread is stuck"), _exit(1);
          usleep(100);
        }
      }
      done = 1;
      pthread_join(t, NULL);
      snprintf(detail, sizeof detail, "%d opens, %d bad", (int)opened, (int)bad);
      check(!bad, name, detail);
    }
  }
}

int main(int argc, char **argv) {
  if (argc != 2 || !realpath(argv[1], proc_root)) return fprintf(stderr, "usage: native-maps-check FOLDER\n"), 2;
  char *folder = strdup(proc_root);
  strlcat(proc_root, "/proc-files", sizeof proc_root);
  proc_root_len = strlen(proc_root);
  proc_on = 1;
  private_writes(folder);
  elf_replaced();
  open_flags();
  direct_replaced();
  split_neighbour();
  scratch_pages();
  remapped(folder, 0);
  remapped(folder, 1);
  folder_reads();
  lazy_paths(folder);
  handlers(folder);
  DIR *d = opendir(proc_root);
  int left = 0;
  for (struct dirent *e; d && (e = readdir(d));) left += !strncmp(e->d_name, "open.", 5);
  check(d && !left, "no text's file is left", "");
  return failed;
}
