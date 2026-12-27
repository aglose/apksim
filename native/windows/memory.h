// The guest must be able to free a posix_memalign result using ordinary free.
// Retain the allocation base and length for all alignment classes.
typedef struct { void *base; size_t length; } Allocation;
static int GUEST B(posix_memalign)(void **out, size_t align, size_t len) {
  if (align < sizeof(void *) || (align & (align - 1))) return EINVAL;
  if (len > SIZE_MAX - align - sizeof(Allocation)) return ENOMEM;
  void *p = malloc(len + align + sizeof(Allocation));
  if (!p) return ENOMEM;
  uintptr_t addr = ((uintptr_t)p + sizeof(Allocation) + align - 1) & -align;
  ((Allocation *)addr)[-1] = (Allocation){p, len};
  *out = (void *)addr;
  return 0;
}
static void *GUEST B(memalign)(size_t align, size_t len) {
  void *p;
  int rc = b_posix_memalign(&p, align, len);
  if (rc) { failure(rc); return NULL; }
  return p;
}
static void *GUEST B(malloc)(size_t n) { return b_memalign(16, n); }
static size_t GUEST B(malloc_usable_size)(void *p) { return p ? ((Allocation *)p)[-1].length : 0; }
static void GUEST B(free)(void *p) { if (p) free(((Allocation *)p)[-1].base); }
static void *GUEST B(calloc)(size_t n, size_t size) {
  if (size && n > SIZE_MAX / size) { failure(ENOMEM); return NULL; }
  void *p = b_malloc(n * size);
  return p ? memset(p, 0, n * size) : NULL;
}
static void *GUEST B(realloc)(void *p, size_t n) {
  void *q = b_malloc(n);
  if (p && q) {
    size_t old = b_malloc_usable_size(p);
    memcpy(q, p, old < n ? old : n);
    b_free(p);
  }
  return q;
}
static char *GUEST B(strndup)(const char *s, size_t n) {
  size_t len = strnlen(s, n);
  char *p = b_malloc(len + 1);
  if (p) { memcpy(p, s, len); p[len] = 0; }
  return p;
}
static char *GUEST B(strdup)(const char *s) { return b_strndup(s, strlen(s)); }
static void check_size(size_t n, size_t room) { if (n > room) b___stack_chk_fail(); }
static void *GUEST B(__memcpy_chk)(void *d, const void *s, size_t n, size_t cap) { check_size(n, cap); return memcpy(d, s, n); }
static void *GUEST B(__memmove_chk)(void *d, const void *s, size_t n, size_t cap) { check_size(n, cap); return memmove(d, s, n); }
static void *GUEST B(__memset_chk)(void *d, int c, size_t n, size_t cap) { check_size(n, cap); return memset(d, c, n); }
static size_t GUEST B(__strlen_chk)(const char *s, size_t cap) { size_t n = strnlen(s, cap); if (n == cap) b___stack_chk_fail(); return n; }
static char *GUEST B(__strchr_chk)(const char *s, int c, size_t cap) { b___strlen_chk(s, cap); return strchr(s,c); }
static char *GUEST B(__strcpy_chk)(char *d, const char *s, size_t cap) { b___strlen_chk(s, cap); return strcpy(d, s); }
static char *GUEST B(__strncpy_chk)(char *d, const char *s, size_t n, size_t cap) { check_size(n, cap); return strncpy(d, s, n); }
static char *GUEST B(__strncpy_chk2)(char *d, const char *s, size_t n, size_t cap, size_t src) {
  if (n > src) b___strlen_chk(s, src);
  return b___strncpy_chk(d, s, n, cap);
}
static char *GUEST B(__strncat_chk)(char *d, const char *s, size_t n, size_t cap) {
  check_size(strnlen(s, n) + 1, cap - b___strlen_chk(d, cap));
  return strncat(d, s, n);
}
static char *GUEST B(__strcat_chk)(char *d, const char *s, size_t cap) { return b___strncat_chk(d, s, strlen(s), cap); }

static DWORD protection(int prot) {
  if (prot & 4) return prot & 2 ? 0 : PAGE_EXECUTE_READ;
  return prot & 2 ? PAGE_READWRITE : prot & 1 ? PAGE_READONLY : PAGE_NOACCESS;
}
static int GUEST B(mprotect)(void *p, size_t n, int prot) {
  DWORD old, flags = protection(prot);
  if (!flags) return failure(EACCES);
  if (VirtualProtect(p, n, flags, &old)) return 0;
  return VirtualAlloc(p, n, MEM_COMMIT, flags) ? 0 : failure(ENOMEM);
}
typedef struct SharedView {
  struct SharedView *next;
  void *base, *address;
  size_t length;
} SharedView;
static SRWLOCK views_lock = SRWLOCK_INIT;
static SharedView *views;

static int GUEST B(munmap)(void *p, size_t n) {
  MEMORY_BASIC_INFORMATION info;
  if (!VirtualQuery(p, &info, sizeof info)) return failure(EINVAL);
  if (info.Type == MEM_MAPPED) {
    // Windows can only release an entire view. Never drop the remainder
    // on a partial unmap of a shared file.
    AcquireSRWLockExclusive(&views_lock);
    SharedView **it = &views;
    while (*it && (*it)->address != p) it = &(*it)->next;
    SharedView *v = *it;
    int ok = v && n == v->length && UnmapViewOfFile(v->base);
    if (ok) { *it = v->next; free(v); }
    ReleaseSRWLockExclusive(&views_lock);
    return ok ? 0 : failure(EINVAL);
  }
  if (info.AllocationBase == p && info.RegionSize <= n) {
    MEMORY_BASIC_INFORMATION after;
    if (!VirtualQuery((char *)p + n, &after, sizeof after) || after.AllocationBase != p)
      return VirtualFree(p, 0, MEM_RELEASE) ? 0 : failure(EINVAL);
  }
  return VirtualFree(p, n, MEM_DECOMMIT) ? 0 : failure(EINVAL);
}
static void *GUEST B(mmap)(void *p, size_t n, int prot, int flags, int fd, int64_t offset) {
  int fixed = flags & 16, file = !(flags & 32);
  DWORD mode = protection(prot);
  if (!mode || !n) { failure(EINVAL); return (void *)-1; }
  if (file && (flags & 1)) {
    // MAP_SHARED is the storage behind MMKV. A private ReadFile copy would
    // discard every write when the view is released.
    if (fixed || (prot&4) || offset < 0 || (offset&4095)) { failure(EINVAL); return (void *)-1; }
    HANDLE h = (HANDLE)_get_osfhandle(fd);
    if (h == INVALID_HANDLE_VALUE) { failure(EBADF); return (void *)-1; }
    SYSTEM_INFO si;
    GetSystemInfo(&si);
    size_t delta = (uint64_t)offset % si.dwAllocationGranularity;
    if (n > SIZE_MAX-delta) { failure(EINVAL); return (void *)-1; }
    uint64_t aligned = offset-delta;
    HANDLE mapping = CreateFileMappingW(h,NULL,(prot&2) ? PAGE_READWRITE : PAGE_READONLY,0,0,NULL);
    if (!mapping) { failure(EACCES); return (void *)-1; }
    char *base = MapViewOfFile(mapping,(prot&2) ? FILE_MAP_WRITE : FILE_MAP_READ,aligned>>32,(DWORD)aligned,n+delta);
    CloseHandle(mapping);
    if (!base) { failure(ENOMEM); return (void *)-1; }
    if (!prot && b_mprotect(base+delta,n,0)) { UnmapViewOfFile(base); return (void *)-1; }
    SharedView *v = malloc(sizeof *v);
    if (!v) { UnmapViewOfFile(base); failure(ENOMEM); return (void *)-1; }
    AcquireSRWLockExclusive(&views_lock);
    *v = (SharedView){views,base,base+delta,n};
    views = v;
    ReleaseSRWLockExclusive(&views_lock);
    return base+delta;
  }
  DWORD alloc = MEM_RESERVE | (mode == PAGE_NOACCESS && !file ? 0 : MEM_COMMIT);
  void *q = NULL;
  if (fixed && p) {
    if (VirtualFree(p, n, MEM_DECOMMIT)) q = VirtualAlloc(p, n, MEM_COMMIT, file ? PAGE_READWRITE : mode);
  }
  if (!q) q = VirtualAlloc(p, n, alloc, file ? PAGE_READWRITE : mode);
  if (!q && !fixed && p) q = VirtualAlloc(NULL, n, alloc, file ? PAGE_READWRITE : mode);
  if (!q) { failure(ENOMEM); return (void *)-1; }
  if (file) {
    HANDLE h = (HANDLE)_get_osfhandle(fd);
    OVERLAPPED ov = {.Offset = (DWORD)offset, .OffsetHigh = (DWORD)(offset >> 32)};
    DWORD got;
    if (h == INVALID_HANDLE_VALUE || n > UINT32_MAX || !ReadFile(h, q, n, &got, &ov) || b_mprotect(q, n, prot)) {
      b_munmap(q, n);
      failure(EIO);
      return (void *)-1;
    }
  }
  return q;
}
static void *GUEST B(mmap64)(void *p, size_t n, int prot, int flags, int fd, int64_t offset) { return b_mmap(p,n,prot,flags,fd,offset); }
static int GUEST B(madvise)(void *p, size_t n, int advice) {
  if (advice == 4 && !VirtualFree(p, n, MEM_DECOMMIT)) return failure(EINVAL);
  if (advice == 4 && !VirtualAlloc(p, n, MEM_COMMIT, PAGE_READWRITE)) return failure(ENOMEM);
  return 0;
}
static int GUEST B(posix_madvise)(void *p, size_t n, int advice) { return 0; }
static int GUEST B(mlock)(void *p, size_t n) { return VirtualLock(p,n) ? 0 : failure(ENOMEM); }
static int GUEST B(munlock)(void *p, size_t n) { return VirtualUnlock(p,n) ? 0 : failure(EINVAL); }

static int GUEST B(msync)(void *p, size_t n, int flags) {
  if (((uintptr_t)p&4095) || (flags&~7) || (flags&5)==5) return failure(EINVAL);
  return FlushViewOfFile(p,n) ? 0 : failure(EIO);
}
