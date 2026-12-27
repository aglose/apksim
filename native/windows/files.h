// Flutter's Skia uses Android's font catalog even on the desktop. Resolve it
// relative to the loaded runtime, independently of the process working directory.
static const char *device_path(const char *path, char translated[4096]) {
  const char *file;
  if (!strcmp(path,"/system/etc/fonts.xml")) file = "fonts.xml";
  else if (!strncmp(path,"/system/fonts/",14)) file = path+14;
  else return path;
  if (strpbrk(file,"/\\:") || !strcmp(file,"..")) return path;
  HMODULE module;
  if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                          (LPCWSTR)device_path, &module)) return path;
  DWORD n = GetModuleFileNameA(module, translated, 4096);
  if (!n || n >= 4096) return path;
  char *base = strrchr(translated,'\\');
  if (!base || (base-translated)+strlen(file)+9 >= 4096) return path;
  strcpy(base+1,"fonts\\");
  strcat(base+1,file);
  return translated;
}
static char *GUEST B(getenv)(const char *name) {
  if (!strcmp(name,"ANDROID_ROOT")) return "/system";
  return getenv(name);
}
static int GUEST B(access)(const char *s, int mode) {
  char path[4096];
  return result(_access(device_path(s,path), mode & 6));
}

// Windows CRT file numbers are process-local, as are our Android descriptors.
static int GUEST B(open)(const char *s, int flags, int mode) {
  // Android clients may poll /dev/random before reading /dev/urandom.
  if (!strcmp(s,"/dev/random") || !strcmp(s,"/dev/urandom")) {
    if (flags & 3) return failure(EACCES);
    AcquireSRWLockExclusive(&fd_lock);
    return result(fd_done(fd_new(RANDOM_DEVICE,flags),0));
  }
  int f = _O_BINARY | (flags & 3);
  if (flags & 64) f |= _O_CREAT;
  if (flags & 128) f |= _O_EXCL;
  if (flags & 512) f |= _O_TRUNC;
  if (flags & 1024) f |= _O_APPEND;
  char path[4096];
  return result(_open(device_path(s,path), f, _S_IREAD | _S_IWRITE));
}
static int GUEST B(__open_2)(const char *s, int flags) { return b_open(s, flags, 0); }
static int GUEST B(creat)(const char *s, int mode) { return b_open(s, 64 | 512 | 1, mode); }
static int GUEST B(openat)(int at, const char *s, int flags, int mode) {
  if (at != -100 && s[0] != '/' && !strchr(s,':')) return failure(EBADF);
  return b_open(s, flags, mode);
}
static int GUEST B(__openat_2)(int at, const char *s, int flags) { return b_openat(at,s,flags,0); }
static int64_t GUEST B(read)(int fd, void *buf, size_t n) { return result(win_read(fd, buf, n)); }
static int64_t GUEST B(write)(int fd, const void *buf, size_t n) { return result(win_write(fd, buf, n)); }
static int64_t GUEST B(pread)(int fd, void *buf, size_t n, int64_t off) {
  HANDLE h = (HANDLE)_get_osfhandle(fd);
  if (h == INVALID_HANDLE_VALUE) return failure(EBADF);
  OVERLAPPED ov = {.Offset = off, .OffsetHigh = off >> 32};
  DWORD got;
  if (ReadFile(h, buf, min(n,INT_MAX), &got, &ov)) return got;
  return GetLastError() == ERROR_HANDLE_EOF ? 0 : failure(EIO);
}
static int64_t GUEST B(__read_chk)(int fd, void *buf, size_t n, size_t cap) { check_size(n, cap); return b_read(fd,buf,n); }
static int64_t GUEST B(__pread_chk)(int fd, void *buf, size_t n, int64_t off, size_t cap) { check_size(n,cap); return b_pread(fd,buf,n,off); }
static int64_t GUEST B(__write_chk)(int fd, const void *buf, size_t n, size_t cap) { check_size(n,cap); return b_write(fd,buf,n); }
static int GUEST B(ftruncate)(int fd, int64_t len) { int e = _chsize_s(fd, len); return e ? failure(e) : 0; }
static int GUEST B(ftruncate64)(int fd, int64_t len) { return b_ftruncate(fd,len); }
static int GUEST B(truncate)(const char *s, int64_t len) {
  int fd = b_open(s, 1, 0);
  if (fd < 0) return -1;
  int rc = b_ftruncate(fd, len);
  _close(fd);
  return rc;
}
static int GUEST B(fcntl)(int fd, int op, int arg) {
  if (fd >= FD_BASE) return result(win_fcntl(fd, op, arg));
  if (op == 0 || op == 1030) return result(_dup(fd));
  if (op == 1 || op == 3) return 0;
  if (op == 2) return SetHandleInformation((HANDLE)_get_osfhandle(fd),HANDLE_FLAG_INHERIT,arg&1?0:HANDLE_FLAG_INHERIT) ? 0 : failure(EBADF);
  return failure(EINVAL);
}
typedef struct {
  uint64_t dev, ino, links;
  uint32_t mode, uid, gid, pad;
  uint64_t rdev, size, blksize, blocks;
  Time atime, mtime, ctime;
  uint64_t reserved[3];
} AndroidStat;
static int stat_out(int rc, struct _stat64 *s, AndroidStat *out) {
  if (rc) return failure(errno);
  *out = (AndroidStat){.dev=s->st_dev, .ino=s->st_ino, .links=s->st_nlink, .mode=s->st_mode, .size=s->st_size,
     .uid=10000, .gid=10000, .blksize=4096, .blocks=(s->st_size+511)/512,
     .atime={s->st_atime}, .mtime={s->st_mtime}, .ctime={s->st_ctime}};
  return 0;
}
static int GUEST B(stat)(const char *s, AndroidStat *out) { char path[4096]; struct _stat64 st; return stat_out(_stat64(device_path(s,path), &st), &st, out); }
// Dart reads this procfs symlink at startup. Use the actual JVM image path.
static int image_path(char *buf, int cap) {
  wchar_t name[32768];
  DWORD n = GetModuleFileNameW(NULL, name, 32768);
  if (!n || n >= 32768) return failure(36);
  int bytes = WideCharToMultiByte(CP_UTF8,0,name,n,buf,cap,NULL,NULL);
  if (!bytes) return failure(36);
  for (int i=0; i<bytes; i++) if (buf[i] == '\\') buf[i] = '/';
  return bytes;
}
static int GUEST B(lstat)(const char *s, AndroidStat *out) {
  if (strcmp(s, "/proc/self/exe")) return b_stat(s,out);
  char path[4096];
  int n = image_path(path,sizeof path);
  if (n < 0) return -1;
  *out = (AndroidStat){.links=1, .mode=0120777, .uid=10000, .gid=10000, .size=n, .blksize=4096};
  return 0;
}
static int GUEST B(fstat)(int fd, AndroidStat *out) { struct _stat64 st; return stat_out(_fstat64(fd, &st), &st, out); }
static int GUEST B(fstatat)(int at, const char *s, AndroidStat *out, int flags) {
  return at == -100 || *s == '/' || strchr(s, ':') ? b_stat(s,out) : failure(EBADF);
}
static char *GUEST B(realpath)(const char *s, char *out) {
  char path[4096];
  if (!_fullpath(path,s,sizeof path) || _access(path,0)) { failure(ENOENT); return NULL; }
  return out ? strcpy(out,path) : b_strdup(path);
}
static int GUEST B(unlinkat)(int at, const char *s, int flags) {
  if (at != -100 && *s != '/' && !strchr(s, ':')) return failure(EBADF);
  return result(flags & 512 ? _rmdir(s) : _unlink(s));
}
static int GUEST B(mkdirat)(int at, const char *s, int mode) {
  return at == -100 || *s == '/' || strchr(s, ':') ? result(_mkdir(s)) : failure(EBADF);
}
static int64_t GUEST B(readlink)(const char *s, char *buf, size_t cap) {
  if (strcmp(s, "/proc/self/exe") || !cap) return failure(EINVAL);
  char path[4096];
  int n = image_path(path,sizeof path);
  if (n < 0) return -1;
  size_t len = min(cap,(size_t)n);
  memcpy(buf,path,len);
  return len;
}
static int64_t GUEST B(__readlink_chk)(const char *s, char *buf, size_t cap, size_t room) { check_size(cap,room); return b_readlink(s,buf,cap); }
static int64_t GUEST B(pathconf)(const char *path, int name) { return 4096; }
static char *GUEST B(dirname)(char *s) {
  char *end = strrchr(s, '/');
  if (!end) return ".";
  end[end == s] = 0;
  return s;
}
static char *GUEST B(basename)(char *s) { char *end = strrchr(s,'/'); return end ? end + 1 : s; }
#include <dirent.h>
typedef struct { uint64_t ino, off; uint16_t len; uint8_t type; char name[256]; } AndroidDirent;
typedef struct { DIR *dir; AndroidDirent entry; } AndroidDir;
static AndroidDir *GUEST B(opendir)(const char *path) {
  DIR *dir = opendir(path);
  if (!dir) { failure(errno); return NULL; }
  AndroidDir *d = calloc(1,sizeof *d);
  if (d) d->dir = dir; else closedir(dir);
  return d;
}
static int GUEST B(closedir)(AndroidDir *d) { int rc = closedir(d->dir); free(d); return rc; }
static void GUEST B(rewinddir)(AndroidDir *d) { rewinddir(d->dir); }
static AndroidDirent *GUEST B(readdir)(AndroidDir *d) {
  struct dirent *entry = readdir(d->dir);
  if (!entry) return NULL;
  d->entry.ino = ++d->entry.off;
  d->entry.len = sizeof d->entry;
  strlcpy(d->entry.name,entry->d_name,sizeof d->entry.name);
  return &d->entry;
}
static void *GUEST B(fdopendir)(int fd) { failure(EBADF); return NULL; }
static void *GUEST B(popen)(const char *cmd, const char *mode) { failure(EPERM); return NULL; }
static int GUEST B(dup)(int fd) { return b_fcntl(fd,0,0); }
static char *GUEST B(getcwd)(char *buf, size_t size) {
  int allocate = !buf;
  if (allocate && !size) size = 4096;
  if (allocate) buf = b_malloc(size);
  if (!buf || !size || !_getcwd(buf,min(size,INT_MAX))) {
    failure(!size ? EINVAL : !buf ? ENOMEM : errno);
    if (allocate) b_free(buf);
    return NULL;
  }
  return buf;
}

// Windows enforces byte-range locks even on ordinary reads and writes.
// Reserve a byte beyond EOF for advisory flock, shared by all apksim JVMs.
static int GUEST B(flock)(int fd, int operation) {
  HANDLE file = (HANDLE)_get_osfhandle(fd);
  if (file == INVALID_HANDLE_VALUE) return failure(EBADF);
  OVERLAPPED at = {.OffsetHigh = 4096};
  int kind = operation & ~4;
  if (kind != 1 && kind != 2 && kind != 8) return failure(EINVAL);
  // flock replaces a previous lock held through the same handle.
  if (!UnlockFileEx(file,0,1,0,&at)) {
    DWORD e = GetLastError();
    // Wine reports a lock violation on an unlocked range.
    if (e != ERROR_NOT_LOCKED && e != ERROR_LOCK_VIOLATION) return failure(EIO);
  }
  if (kind == 8) return 0;
  DWORD flags = (kind == 2 ? LOCKFILE_EXCLUSIVE_LOCK : 0) | ((operation&4) ? LOCKFILE_FAIL_IMMEDIATELY : 0);
  if (LockFileEx(file,flags,0,1,0,&at)) return 0;
  return failure(GetLastError() == ERROR_LOCK_VIOLATION ? EAGAIN : EIO);
}
