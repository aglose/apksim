// Standalone macOS runner. Keep a loader fault out of the instrumentation JVM.
#include "elfloader.h"
#include <dlfcn.h>
#include <unistd.h>
int main(int argc, char **argv) {
  if (argc != 3) return 2;
  void *lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
  if (!lib) { fprintf(stderr, "%s\n", dlerror()); return 2; }
  Module *(*load)(const char *, char *, size_t) = dlsym(lib, "elf_load");
  void *(*find)(Module *, const char *) = dlsym(lib, "elf_find");
  if (!load || !find) return 2;
  char err[1024] = {0};
  Module *m = load(argv[2], err, sizeof err);
  if (!m) { fprintf(stderr, "%s\n", err); return 1; }
  long (*early)(void) = find(m, "early"), (*late)(void) = find(m, "late");
  if (!early || !late || (uintptr_t)late - (uintptr_t)early < (128UL << 20)) return 2;
  long (*install)(void *) = find(m, "install");
  if (!install || install(early) || m->on_segv != (void *)early || install(NULL) || m->on_segv) {
    fprintf(stderr, "early signal registration or reset failed\n");
    return 1;
  }
  return early() != getpid() || late() != getpid();
}
