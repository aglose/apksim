// The shared loader reserves an arena, commits each image, relocates it and seals
// its code before calling constructors. Never give a Windows page both W and X.
#pragma once
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <io.h>
#include <fcntl.h>
#include <errno.h>
#include <stdlib.h>
#include <stdio.h>

// Paths supplied by JNI are UTF-8. The CRT narrow functions use a local code page.
static wchar_t *win_path(const char *name) {
  int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, name, -1, NULL, 0);
  if (!n) { errno = EINVAL; return NULL; }
  wchar_t *s = malloc(n * sizeof(*s));
  if (s) MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, name, -1, s, n);
  return s;
}

static int win_read(const char *name) {
  wchar_t *s = win_path(name);
  int fd = s ? _wopen(s, _O_RDONLY | _O_BINARY) : -1;
  free(s);
  return fd;
}

static int win_access(const char *name, int mode) {
  wchar_t *s = win_path(name);
  int result = s ? _waccess(s, mode) : -1;
  free(s);
  return result;
}

#define ELF_CALL __attribute__((sysv_abi))
#define PROT_NONE 0
#define PROT_READ 1
#define PROT_WRITE 2
#define PROT_EXEC 4
#define MAP_PRIVATE 1
#define MAP_ANON 2
#define MAP_FIXED 4
#define MAP_FAILED ((void *)-1)
#define dprintf(fd, ...) fprintf(stderr, __VA_ARGS__)

static void *mmap(void *base, size_t bytes, int prot, int flags, int fd, size_t offset) {
  if (fd >= 0) {
    HANDLE mapping = CreateFileMappingW((HANDLE)_get_osfhandle(fd), NULL, PAGE_READONLY, 0, 0, NULL);
    if (!mapping) return MAP_FAILED;
    void *file = MapViewOfFile(mapping, FILE_MAP_READ, 0, 0, bytes);
    CloseHandle(mapping);
    return file ? file : MAP_FAILED;
  }
  if ((flags & MAP_FIXED) && !prot) return VirtualFree(base, bytes, MEM_DECOMMIT) ? base : MAP_FAILED;
  void *p = VirtualAlloc(base, bytes, base ? MEM_COMMIT : MEM_RESERVE, base ? PAGE_READWRITE : PAGE_NOACCESS);
  return p ? p : MAP_FAILED;
}
static void munmap(void *p, size_t len) { UnmapViewOfFile(p); }

static int mprotect(void *p, size_t n, int prot) {
  if (prot == (PROT_READ | PROT_WRITE)) return VirtualAlloc(p, n, MEM_COMMIT, PAGE_READWRITE) ? 0 : -1;
  if (prot & PROT_WRITE) return -1;
  DWORD old;
  if (!VirtualProtect(p, n, (prot & PROT_EXEC) ? PAGE_EXECUTE_READ : PAGE_READONLY, &old)) return -1;
  return (prot & PROT_EXEC) && !FlushInstructionCache(GetCurrentProcess(), p, n) ? -1 : 0;
}
static char *win_strndup(const char *name, size_t n) {
  size_t size = strnlen(name, n);
  char *s = malloc(size + 1);
  if (s) { memcpy(s, name, size); s[size] = 0; }
  return s;
}
#define strndup win_strndup

// Android clang reads the per-process stack guard through the Linux thread
// pointer. FS has no corresponding slot on Win64. Keep a fresh randomized
// guard on a private read-only page beside each image. Convert only the
// absolute FS:40 load/compare encodings to equal-size RIP-relative forms.
#include <bcrypt.h>
static int win_guard(void *page, size_t len) {
  if (BCryptGenRandom(NULL, page, sizeof(uint64_t), BCRYPT_USE_SYSTEM_PREFERRED_RNG)) return -1;
  return mprotect(page, len, PROT_READ);
}
static void win_stack_loads(uint8_t *code, size_t len, uintptr_t guard) {
  for (size_t i=0; i+9<=len; i++) {
    uint8_t *p = code+i;
    if (p[0]!=0x64 || (p[1]!=0x48 && p[1]!=0x4c) ||
        (p[2]!=0x8b && p[2]!=0x33 && p[2]!=0x2b && p[2]!=0x3b) ||
        (p[3]&0xc7)!=0x04 || p[4]!=0x25 || p[5]!=40 || p[6] || p[7] || p[8]) continue;
    int32_t rel = guard - (uintptr_t)(p+9);
    p[4] = (p[3] & 0x38) | 5;
    p[3] = p[2];
    p[2] = p[1];
    p[0] = p[1] = 0x90;
    memcpy(p+5,&rel,sizeof rel);
    i+=8;
  }
}
