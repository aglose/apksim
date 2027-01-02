// What elfloader.c tells devicepaths.c of each library it has loaded, for /proc/self/maps and smaps (issue 1095). macOS only.
#pragma once
#include <stdatomic.h>
#include <stdint.h>

/** A program header of a 64-bit ELF file. */
typedef struct { uint32_t type, flags; uint64_t offset, vaddr, paddr, filesz, memsz, align; } ElfPhdr;

/** An anonymous copy or privately patched file mapping. The offset is in its VM object. */
typedef struct ElfBacking {
  const struct ElfBacking *next;
  uintptr_t start, end;
  uint64_t offset;
  uint32_t object;
  int file;
} ElfBacking;

/** One loaded library. Written before it is published and never changed or freed after, so it is read without a lock. */
typedef struct ElfMap {
  const struct ElfMap *next;
  uintptr_t base, end;
  uint64_t dev, ino;
  const char *path;
  const ElfPhdr *phdr;  // where the loader put things: moved data at its new address
  int phnum;
  const ElfBacking *backings;
} ElfMap;

/** The newest loaded library: a variable of libdevicepaths.dylib, which the loader finds by its name ("apksim_elf_maps"). */
typedef const ElfMap *_Atomic ElfMaps;
