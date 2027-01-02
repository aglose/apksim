// Linked into irelativecheck as a dylib so dyld interposes the loader's mprotect calls.
#include "elfmaps.h"
#include <errno.h>
#include <sys/mman.h>

// Refuse the first read-only range after the code was made executable (the earlier one is the stack guard).
ElfMaps apksim_elf_maps;
int refuse;
static int executable;
static int protect(void *addr, size_t len, int prot) {
  if (refuse && (prot & PROT_EXEC)) executable = 1;
  if (refuse && executable && prot == PROT_READ) {
    refuse = 0;
    errno = EACCES;
    return -1;
  }
  return mprotect(addr, len, prot);
}
__attribute__((used, section("__DATA,__interpose"))) static const struct {
  const void *replacement, *original;
} hook = {protect, mprotect};
