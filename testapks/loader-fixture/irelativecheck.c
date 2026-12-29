// Standalone macOS runner. Keep a loader fault out of the instrumentation JVM.
#include "elfloader.h"
#include <dlfcn.h>
#include <unistd.h>

extern ElfMaps apksim_elf_maps;
extern int refuse;

int main(int argc, char **argv) {
  if (argc != 3 && argc != 4) return 2;
  void *lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
  if (!lib) { fprintf(stderr, "%s\n", dlerror()); return 2; }
  Module *(*load)(const char *, char *, size_t) = dlsym(lib, "elf_load");
  void *(*find)(Module *, const char *) = dlsym(lib, "elf_find");
  if (!load || !find) return 2;
  char err[1024] = {0};
  if (argc == 4) {
    refuse = 1;
    if (load(argv[2], err, sizeof err) || refuse || !strstr(err, "constants read-only") || atomic_load(&apksim_elf_maps)) {
      fprintf(stderr, "failed protection did not prevent publication: %s\n", err);
      return 1;
    }
  }
  Module *m = load(argv[2], err, sizeof err);
  if (!m) { fprintf(stderr, "%s\n", err); return 1; }
  if (argc == 4 && atomic_load(&apksim_elf_maps) != &m->map) return 1;
  long (*check)(void) = find(m, "check");
  return !check || check() != 23;
}
