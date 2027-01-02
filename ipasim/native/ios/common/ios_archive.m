// Shared iOS bundle inspector (Mach-O + Info.plist), zip-slip-safe archive
// extraction, Beam data container packer/unpacker, and safe posix_spawn runner.
// Uses only macOS + Mac Catalyst compatible APIs (posix_spawn, Foundation, Mach-O).
#import "ios_archive.h"

#import <Foundation/Foundation.h>

#include <TargetConditionals.h>
#include <crt_externs.h>
#include <dirent.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <libkern/OSByteOrder.h>
#include <limits.h>
#include <mach-o/fat.h>
#include <mach-o/loader.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#ifndef PLATFORM_MACOS
#define PLATFORM_MACOS 1
#endif
#ifndef PLATFORM_IOS
#define PLATFORM_IOS 2
#endif
#ifndef PLATFORM_MACCATALYST
#define PLATFORM_MACCATALYST 6
#endif
#ifndef PLATFORM_IOSSIMULATOR
#define PLATFORM_IOSSIMULATOR 7
#endif

#define APKSIM_MAX_SPAWN_OUTPUT (4u * 1024u * 1024u)
#define APKSIM_MAX_FAT_ARCHES 64u
#define APKSIM_MAX_ZIP_SYMLINKS 4096u
// These walks recurse on control connection threads, whose stacks are 512 KB on macOS.
#define APKSIM_MAX_DEPTH 72u

static void set_err(char *buf, size_t cap, const char *fmt, ...) __attribute__((format(printf, 3, 4)));
static void set_err(char *buf, size_t cap, const char *fmt, ...) {
  if (!buf || cap == 0) return;
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(buf, cap, fmt, ap);
  va_end(ap);
}

static int64_t mono_ms(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (int64_t)ts.tv_sec * 1000LL + (int64_t)(ts.tv_nsec / 1000000L);
}

static int mkdir_p_local(const char *path, mode_t mode) {
  char tmp[1024];
  size_t len = strlen(path);
  if (len == 0 || len >= sizeof(tmp)) return -1;
  memcpy(tmp, path, len + 1);
  for (char *p = tmp + 1; *p; p++) {
    if (*p == '/') {
      *p = '\0';
      if (mkdir(tmp, mode) != 0 && errno != EEXIST) return -1;
      *p = '/';
    }
  }
  if (mkdir(tmp, mode) != 0 && errno != EEXIST) return -1;
  return 0;
}

// ---- Safe posix_spawn runner (no shell!) ----

int apksim_spawn_run(const char *const *argv,
                     const char *const *envp,
                     const char *cwd,
                     int timeout_ms,
                     bool merge_stderr,
                     char **out_text,
                     size_t *out_len,
                     ApksimSpawnEnd *end) {
  ApksimSpawnEnd unused;
  if (!end) end = &unused;
  memset(end, 0, sizeof(*end));
  if (out_text) *out_text = NULL;
  if (out_len) *out_len = 0;
  if (!argv || !argv[0]) {
    end->spawn_errno = EINVAL;
    return -1;
  }

  int pipefd[2] = {-1, -1};
  bool capture = (out_text != NULL);
  if (capture) {
    if (pipe(pipefd) != 0) {
      end->spawn_errno = errno;
      return -1;
    }
    fcntl(pipefd[0], F_SETFD, FD_CLOEXEC);
    fcntl(pipefd[1], F_SETFD, FD_CLOEXEC);
    fcntl(pipefd[0], F_SETFL, O_NONBLOCK);
  }

  posix_spawn_file_actions_t actions;
  posix_spawn_file_actions_init(&actions);

  int devnull_in = open("/dev/null", O_RDONLY);
  if (devnull_in >= 0) {
    posix_spawn_file_actions_adddup2(&actions, devnull_in, STDIN_FILENO);
    posix_spawn_file_actions_addclose(&actions, devnull_in);
  }

  if (capture) {
    posix_spawn_file_actions_addclose(&actions, pipefd[0]);
    posix_spawn_file_actions_adddup2(&actions, pipefd[1], STDOUT_FILENO);
    if (merge_stderr) {
      posix_spawn_file_actions_adddup2(&actions, pipefd[1], STDERR_FILENO);
    }
    posix_spawn_file_actions_addclose(&actions, pipefd[1]);
  }

  if (cwd && cwd[0]) {
    typedef int (*addchdir_fn_t)(posix_spawn_file_actions_t *, const char *);
    addchdir_fn_t addchdir = (addchdir_fn_t)dlsym(RTLD_DEFAULT, "posix_spawn_file_actions_addchdir");
    if (!addchdir) {
      addchdir = (addchdir_fn_t)dlsym(RTLD_DEFAULT, "posix_spawn_file_actions_addchdir_np");
    }
    if (addchdir) {
      addchdir(&actions, cwd);
    }
  }

  char *const *use_env = envp ? (char *const *)envp : *_NSGetEnviron();
  pid_t pid = -1;
  int rc = posix_spawnp(&pid, argv[0], &actions, NULL, (char *const *)argv, use_env);

  posix_spawn_file_actions_destroy(&actions);
  if (devnull_in >= 0) close(devnull_in);
  if (capture) close(pipefd[1]);

  if (rc != 0 || pid <= 0) {
    end->spawn_errno = rc != 0 ? rc : EAGAIN;
    if (capture) close(pipefd[0]);
    return -1;
  }

  size_t cap = capture ? 4096u : 0u;
  size_t len = 0;
  char *buf = capture ? (char *)malloc(cap) : NULL;
  if (capture && !buf) {
    end->spawn_errno = ENOMEM;
    close(pipefd[0]);
    kill(pid, SIGKILL);
    int st = 0;
    while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
    return -1;
  }
  if (buf) buf[0] = '\0';

  int64_t deadline = (timeout_ms > 0) ? (mono_ms() + (int64_t)timeout_ms) : 0;
  bool timed_out = false;
  bool pipe_open = capture;
  int status = 0;
  bool reaped = false;

  while (pipe_open || !reaped) {
    if (!reaped) {
      pid_t w = waitpid(pid, &status, (pipe_open || deadline > 0) ? WNOHANG : 0);
      if (w == pid) {
        reaped = true;
      } else if (w < 0 && errno != EINTR) {
        reaped = true;
        status = -1;
      }
    }

    if (pipe_open) {
      struct pollfd pfd;
      pfd.fd = pipefd[0];
      pfd.events = POLLIN;
      int wait_ms = 50;
      if (deadline > 0) {
        int64_t rem = deadline - mono_ms();
        if (rem <= 0) {
          timed_out = true;
          break;
        }
        if (rem < wait_ms) wait_ms = (int)rem;
      }
      int pr = poll(&pfd, 1, reaped ? 0 : wait_ms);
      if (pr > 0) {
        for (;;) {
          char tmp[4096];
          ssize_t n = read(pipefd[0], tmp, sizeof(tmp));
          if (n > 0) {
            if (len < APKSIM_MAX_SPAWN_OUTPUT) {
              size_t take = (size_t)n;
              if (len + take > APKSIM_MAX_SPAWN_OUTPUT) take = APKSIM_MAX_SPAWN_OUTPUT - len;
              if (len + take + 1 > cap) {
                size_t ncap = cap * 2;
                while (ncap < len + take + 1) ncap *= 2;
                char *grown = (char *)realloc(buf, ncap);
                if (grown) {
                  buf = grown;
                  cap = ncap;
                } else {
                  take = 0;
                }
              }
              if (take > 0) {
                memcpy(buf + len, tmp, take);
                len += take;
                buf[len] = '\0';
              }
            }
          } else if (n == 0) {
            pipe_open = false;
            break;
          } else {
            if (errno == EINTR) continue;
            if (errno == EAGAIN || errno == EWOULDBLOCK) break;
            pipe_open = false;
            break;
          }
        }
      } else if (reaped) {
        pipe_open = false;
      }
    } else if (!reaped) {
      if (deadline > 0 && mono_ms() >= deadline) {
        timed_out = true;
        break;
      }
      usleep(10000);
    }
  }

  if (capture) close(pipefd[0]);

  if (timed_out && !reaped) {
    kill(pid, SIGTERM);
    usleep(50000);
    if (waitpid(pid, &status, WNOHANG) == 0) {
      kill(pid, SIGKILL);
      while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
    }
    end->timeout_ms = timeout_ms;
  }

  if (out_text) *out_text = buf;
  if (out_len) *out_len = len;
  if (end->timeout_ms > 0) return -1;
  if (WIFEXITED(status)) {
    end->status = WEXITSTATUS(status);
    return end->status;
  }
  end->signal = WIFSIGNALED(status) ? WTERMSIG(status) : 0;
  end->spawn_errno = end->signal ? 0 : ECHILD;
  return -1;
}

int apksim_spawn_exec(const char *const *argv,
                      const char *const *envp,
                      const char *cwd,
                      int timeout_ms,
                      bool merge_stderr,
                      char **out_text,
                      size_t *out_len) {
  ApksimSpawnEnd end;
  int rc = apksim_spawn_run(argv, envp, cwd, timeout_ms, merge_stderr, out_text, out_len, &end);
  if (end.timeout_ms > 0) {
    if (out_text) {
      free(*out_text);
      *out_text = NULL;
    }
    if (out_len) *out_len = 0;
  }
  return rc;
}

// Every run of white space as one space, none at the ends. Writes the bytes [from, to) of that, without a UTF-8 character
// that either end cuts, and returns how many; with out NULL it returns the length of the whole.
static size_t one_line(const char *said, char *out, size_t from, size_t to, size_t total) {
  size_t n = 0, written = 0;
  bool gap = false, started = false;
  for (const char *p = said ? said : ""; *p; p++) {
    if (strchr(" \t\r\n", *p)) {
      gap = n > 0;
      continue;
    }
    for (int space = gap ? 1 : 0; space >= 0; space--, n++) {
      char c = space ? ' ' : *p;
      if (!out || n < from || n >= to) continue;
      if (!started && ((unsigned char)c & 0xC0) == 0x80) continue;
      started = true;
      out[written++] = c;
    }
    gap = false;
  }
  if (!out) return n;
  if (to < total) {  // a character cut at the end
    size_t k = written;
    while (k > 0 && ((unsigned char)out[k - 1] & 0xC0) == 0x80) k--;
    unsigned char lead = k > 0 ? (unsigned char)out[k - 1] : 0;
    size_t want = lead >= 0xF0 ? 4 : lead >= 0xE0 ? 3 : lead >= 0xC0 ? 2 : 1;
    if (k > 0 && written - (k - 1) < want) written = k - 1;
  }
  return written;
}

void apksim_spawn_describe(const ApksimSpawnEnd *end, const char *said, char *buf, size_t cap) {
  if (!end || !buf || cap == 0) return;
  if (end->spawn_errno != 0) {
    set_err(buf, cap, "could not run: %s", strerror(end->spawn_errno));
  } else if (end->timeout_ms > 0) {
    set_err(buf, cap, "no answer in %.3g s", (double)end->timeout_ms / 1000.0);
  } else if (end->signal != 0) {
    set_err(buf, cap, "killed by signal %d", end->signal);
  } else {
    set_err(buf, cap, "exit status %d", end->status);
  }
  size_t total = one_line(said, NULL, 0, 0, 0);
  size_t at = strlen(buf);
  if (total == 0) {
    set_err(buf + at, cap - at, ", and it said nothing");
    return;
  }
  set_err(buf + at, cap - at, ": ");
  at = strlen(buf);
  size_t room = cap - at - 1;
  if (total <= room) {
    at += one_line(said, buf + at, 0, total, total);
  } else if (room > 16) {
    // Progress comes before what it stopped at, so the end gets three quarters.
    static const char gap[] = " ... ";
    size_t head = (room - (sizeof(gap) - 1)) / 4;
    size_t tail = room - (sizeof(gap) - 1) - head;
    at += one_line(said, buf + at, 0, head, total);
    memcpy(buf + at, gap, sizeof(gap) - 1);
    at += sizeof(gap) - 1;
    at += one_line(said, buf + at, total - tail, total, total);
  }
  buf[at] = '\0';
}

// ---- Recursive Removal (Never Follows Symlinks) ----

bool apksim_remove_tree(const char *path) {
  if (!path || !path[0]) return false;
  struct stat st;
  if (lstat(path, &st) != 0) return errno == ENOENT;
  if (!S_ISDIR(st.st_mode)) {
    return unlink(path) == 0;
  }
  // An archive can carry folders its extractor recreates without owner rwx; nothing inside could be unlinked.
  if ((st.st_mode & 0700) != 0700) (void)chmod(path, 0700);
  DIR *d = opendir(path);
  if (!d) return false;
  bool ok = true;
  struct dirent *ent;
  while ((ent = readdir(d)) != NULL) {
    if (strcmp(ent->d_name, ".") == 0 || strcmp(ent->d_name, "..") == 0) continue;
    char child[PATH_MAX];
    int n = snprintf(child, sizeof(child), "%s/%s", path, ent->d_name);
    if (n <= 0 || (size_t)n >= sizeof(child)) {
      ok = false;
      continue;
    }
    if (!apksim_remove_tree(child)) ok = false;
  }
  closedir(d);
  if (rmdir(path) != 0) ok = false;
  return ok;
}

// ---- Mach-O Inspector ----

static bool pread_exact(int fd, void *buf, size_t n, uint64_t off) {
  uint8_t *p = (uint8_t *)buf;
  size_t done = 0;
  while (done < n) {
    ssize_t r = pread(fd, p + done, n - done, (off_t)(off + done));
    if (r < 0) {
      if (errno == EINTR) continue;
      return false;
    }
    if (r == 0) return false;
    done += (size_t)r;
  }
  return true;
}

static inline uint32_t maybe_swap32(uint32_t v, bool swap) {
  return swap ? OSSwapInt32(v) : v;
}

static void format_packed_version(uint32_t v, char *out, size_t cap) {
  unsigned int major = (v >> 16) & 0xffffu;
  unsigned int minor = (v >> 8) & 0xffu;
  unsigned int patch = v & 0xffu;
  if (patch > 0) {
    snprintf(out, cap, "%u.%u.%u", major, minor, patch);
  } else {
    snprintf(out, cap, "%u.%u", major, minor);
  }
}

static bool inspect_macho_slice(int fd, uint64_t file_size, uint64_t slice_off, uint64_t slice_size,
                                ApksimMachoInfo *info) {
  if (slice_off > file_size || slice_size > file_size - slice_off) return false;
  if (slice_size < sizeof(struct mach_header)) return false;

  uint32_t magic = 0;
  if (!pread_exact(fd, &magic, sizeof(magic), slice_off)) return false;

  bool is64 = false;
  bool swap = false;
  if (magic == MH_MAGIC_64) {
    is64 = true;
  } else if (magic == MH_CIGAM_64) {
    is64 = true;
    swap = true;
  } else if (magic == MH_MAGIC) {
    is64 = false;
  } else if (magic == MH_CIGAM) {
    is64 = false;
    swap = true;
  } else {
    return false;
  }

  uint32_t cputype = 0;
  uint32_t ncmds = 0;
  uint32_t sizeofcmds = 0;
  uint64_t cmds_off = 0;

  if (is64) {
    if (slice_size < sizeof(struct mach_header_64)) return false;
    struct mach_header_64 hdr;
    if (!pread_exact(fd, &hdr, sizeof(hdr), slice_off)) return false;
    cputype = maybe_swap32((uint32_t)hdr.cputype, swap);
    ncmds = maybe_swap32(hdr.ncmds, swap);
    sizeofcmds = maybe_swap32(hdr.sizeofcmds, swap);
    cmds_off = slice_off + sizeof(struct mach_header_64);
  } else {
    struct mach_header hdr;
    if (!pread_exact(fd, &hdr, sizeof(hdr), slice_off)) return false;
    cputype = maybe_swap32((uint32_t)hdr.cputype, swap);
    ncmds = maybe_swap32(hdr.ncmds, swap);
    sizeofcmds = maybe_swap32(hdr.sizeofcmds, swap);
    cmds_off = slice_off + sizeof(struct mach_header);
  }

  uint64_t cmds_end = cmds_off + (uint64_t)sizeofcmds;
  if (cmds_end > slice_off + slice_size || ncmds > 4096u) return false;

  if (cputype == (uint32_t)CPU_TYPE_ARM64) info->has_arm64 = true;
  else if (cputype == (uint32_t)CPU_TYPE_X86_64) info->has_x86_64 = true;
  else if (cputype == (uint32_t)CPU_TYPE_ARM) info->has_armv7 = true;
  else if (cputype == (uint32_t)CPU_TYPE_I386) info->has_i386 = true;

  uint64_t cur = cmds_off;
  ApksimIosPlatform slice_plat = APKSIM_IOS_PLATFORM_UNKNOWN;

  for (uint32_t i = 0; i < ncmds; i++) {
    if (cur + sizeof(struct load_command) > cmds_end) break;
    struct load_command lc;
    if (!pread_exact(fd, &lc, sizeof(lc), cur)) break;
    uint32_t cmd = maybe_swap32(lc.cmd, swap);
    uint32_t cmdsize = maybe_swap32(lc.cmdsize, swap);
    if (cmdsize < sizeof(struct load_command) || cur + cmdsize > cmds_end) break;

    if (cmd == LC_BUILD_VERSION && cmdsize >= sizeof(struct build_version_command)) {
      struct build_version_command bvc;
      if (pread_exact(fd, &bvc, sizeof(bvc), cur)) {
        uint32_t plat = maybe_swap32(bvc.platform, swap);
        uint32_t minos = maybe_swap32(bvc.minos, swap);
        if (plat == PLATFORM_IOSSIMULATOR) {
          slice_plat = APKSIM_IOS_PLATFORM_SIMULATOR;
          info->has_simulator_slice = true;
        } else if (plat == PLATFORM_IOS) {
          slice_plat = APKSIM_IOS_PLATFORM_DEVICE;
          info->has_device_slice = true;
        } else if (plat == PLATFORM_MACCATALYST) {
          slice_plat = APKSIM_IOS_PLATFORM_MACCATALYST;
        } else if (plat == PLATFORM_MACOS) {
          slice_plat = APKSIM_IOS_PLATFORM_MACOS;
        }
        if (minos != 0 && info->min_os_version[0] == '\0') {
          format_packed_version(minos, info->min_os_version, sizeof(info->min_os_version));
        }
      }
    } else if (cmd == LC_VERSION_MIN_IPHONEOS && cmdsize >= sizeof(struct version_min_command)) {
      struct version_min_command vmc;
      if (pread_exact(fd, &vmc, sizeof(vmc), cur)) {
        uint32_t ver = maybe_swap32(vmc.version, swap);
        if (slice_plat == APKSIM_IOS_PLATFORM_UNKNOWN) {
          if (cputype == (uint32_t)CPU_TYPE_X86_64 || cputype == (uint32_t)CPU_TYPE_I386) {
            slice_plat = APKSIM_IOS_PLATFORM_SIMULATOR;
            info->has_simulator_slice = true;
          } else {
            slice_plat = APKSIM_IOS_PLATFORM_DEVICE;
            info->has_device_slice = true;
          }
        }
        if (ver != 0 && info->min_os_version[0] == '\0') {
          format_packed_version(ver, info->min_os_version, sizeof(info->min_os_version));
        }
      }
    } else if (cmd == LC_ENCRYPTION_INFO && cmdsize >= sizeof(struct encryption_info_command)) {
      struct encryption_info_command eic;
      if (pread_exact(fd, &eic, sizeof(eic), cur)) {
        if (maybe_swap32(eic.cryptid, swap) != 0) info->is_encrypted = true;
      }
    } else if (cmd == LC_ENCRYPTION_INFO_64 && cmdsize >= sizeof(struct encryption_info_command_64)) {
      struct encryption_info_command_64 eic;
      if (pread_exact(fd, &eic, sizeof(eic), cur)) {
        if (maybe_swap32(eic.cryptid, swap) != 0) info->is_encrypted = true;
      }
    }

    cur += cmdsize;
  }

  if (info->platform == APKSIM_IOS_PLATFORM_UNKNOWN && slice_plat != APKSIM_IOS_PLATFORM_UNKNOWN) {
    info->platform = slice_plat;
  }
  return true;
}

bool apksim_inspect_macho(const char *exec_path, ApksimMachoInfo *out_info) {
  if (!out_info) return false;
  memset(out_info, 0, sizeof(*out_info));
  if (!exec_path || !exec_path[0]) {
    set_err(out_info->error, sizeof(out_info->error), "empty executable path");
    return false;
  }

  int fd = open(exec_path, O_RDONLY);
  if (fd < 0) {
    set_err(out_info->error, sizeof(out_info->error), "cannot open executable: %s", strerror(errno));
    return false;
  }
  struct stat st;
  if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size < 16) {
    close(fd);
    set_err(out_info->error, sizeof(out_info->error), "executable is not a valid regular file");
    return false;
  }
  uint64_t file_size = (uint64_t)st.st_size;

  uint32_t magic = 0;
  if (!pread_exact(fd, &magic, sizeof(magic), 0)) {
    close(fd);
    set_err(out_info->error, sizeof(out_info->error), "failed reading Mach-O header");
    return false;
  }

  bool ok = false;
  bool swap = magic == FAT_CIGAM || magic == FAT_CIGAM_64;  // big-endian, as lipo writes them
  if (magic == FAT_MAGIC || magic == FAT_CIGAM) {
    struct fat_header fh;
    if (pread_exact(fd, &fh, sizeof(fh), 0)) {
      uint32_t nfat = maybe_swap32(fh.nfat_arch, swap);
      if (nfat > 0 && nfat <= APKSIM_MAX_FAT_ARCHES) {
        out_info->is_universal = true;
        for (uint32_t i = 0; i < nfat; i++) {
          struct fat_arch fa;
          uint64_t arch_off = sizeof(struct fat_header) + (uint64_t)i * sizeof(struct fat_arch);
          if (!pread_exact(fd, &fa, sizeof(fa), arch_off)) break;
          uint64_t off = maybe_swap32(fa.offset, swap);
          uint64_t sz = maybe_swap32(fa.size, swap);
          if (inspect_macho_slice(fd, file_size, off, sz, out_info)) ok = true;
        }
      }
    }
  } else if (magic == FAT_MAGIC_64 || magic == FAT_CIGAM_64) {
    struct fat_header fh;
    if (pread_exact(fd, &fh, sizeof(fh), 0)) {
      uint32_t nfat = maybe_swap32(fh.nfat_arch, swap);
      if (nfat > 0 && nfat <= APKSIM_MAX_FAT_ARCHES) {
        out_info->is_universal = true;
        for (uint32_t i = 0; i < nfat; i++) {
          struct fat_arch_64 fa;
          uint64_t arch_off = sizeof(struct fat_header) + (uint64_t)i * sizeof(struct fat_arch_64);
          if (!pread_exact(fd, &fa, sizeof(fa), arch_off)) break;
          uint64_t off = swap ? OSSwapInt64(fa.offset) : fa.offset;
          uint64_t sz = swap ? OSSwapInt64(fa.size) : fa.size;
          if (inspect_macho_slice(fd, file_size, off, sz, out_info)) ok = true;
        }
      }
    }
  } else {
    ok = inspect_macho_slice(fd, file_size, 0, file_size, out_info);
  }

  close(fd);
  if (!ok) {
    set_err(out_info->error, sizeof(out_info->error), "unrecognized or corrupt Mach-O binary");
    return false;
  }

  if (out_info->has_simulator_slice) {
    out_info->platform = APKSIM_IOS_PLATFORM_SIMULATOR;
  } else if (out_info->has_device_slice) {
    out_info->platform = APKSIM_IOS_PLATFORM_DEVICE;
  }
  out_info->valid = true;
  return true;
}

// ---- Info.plist Reader ----

static void copy_nsstring(id obj, char *dst, size_t cap) {
  if (!dst || cap == 0) return;
  dst[0] = '\0';
  if (![obj isKindOfClass:[NSString class]]) return;
  const char *s = [(NSString *)obj UTF8String];
  if (s) snprintf(dst, cap, "%s", s);
}

bool apksim_read_app_info(const char *app_bundle_path, ApksimIosAppInfo *out_info) {
  if (!out_info) return false;
  memset(out_info, 0, sizeof(*out_info));
  if (!app_bundle_path || !app_bundle_path[0]) {
    set_err(out_info->error, sizeof(out_info->error), "empty app bundle path");
    return false;
  }

  @autoreleasepool {
    char resolved[PATH_MAX];
    if (realpath(app_bundle_path, resolved)) {
      snprintf(out_info->app_bundle_path, sizeof(out_info->app_bundle_path), "%s", resolved);
    } else {
      snprintf(out_info->app_bundle_path, sizeof(out_info->app_bundle_path), "%s", app_bundle_path);
    }

    NSString *bundlePath = [NSString stringWithUTF8String:out_info->app_bundle_path];
    NSString *plistPath = [bundlePath stringByAppendingPathComponent:@"Info.plist"];
    NSData *plistData = [NSData dataWithContentsOfFile:plistPath];
    if (!plistData) {
      set_err(out_info->error, sizeof(out_info->error), "missing Info.plist in %s", out_info->app_bundle_path);
      return false;
    }

    NSError *err = nil;
    id plistObj = [NSPropertyListSerialization propertyListWithData:plistData
                                                            options:NSPropertyListImmutable
                                                             format:NULL
                                                              error:&err];
    if (![plistObj isKindOfClass:[NSDictionary class]]) {
      set_err(out_info->error, sizeof(out_info->error), "invalid Info.plist: %s",
              err ? [[err localizedDescription] UTF8String] : "not a dictionary");
      return false;
    }

    NSDictionary *dict = (NSDictionary *)plistObj;
    copy_nsstring(dict[@"CFBundleIdentifier"], out_info->bundle_id, sizeof(out_info->bundle_id));
    copy_nsstring(dict[@"CFBundleDisplayName"], out_info->display_name, sizeof(out_info->display_name));
    if (out_info->display_name[0] == '\0') {
      copy_nsstring(dict[@"CFBundleName"], out_info->display_name, sizeof(out_info->display_name));
    }
    copy_nsstring(dict[@"CFBundleExecutable"], out_info->executable_name, sizeof(out_info->executable_name));
    copy_nsstring(dict[@"CFBundleShortVersionString"], out_info->short_version, sizeof(out_info->short_version));
    copy_nsstring(dict[@"CFBundleVersion"], out_info->bundle_version, sizeof(out_info->bundle_version));
    copy_nsstring(dict[@"MinimumOSVersion"], out_info->min_os_version, sizeof(out_info->min_os_version));
    copy_nsstring(dict[@"DTPlatformName"], out_info->platform_name, sizeof(out_info->platform_name));

    for (NSString *key in dict) {  // each of them for a device too (~ipad); UILaunchToFullScreenByDefaultOnMac is not one
      if (![key isKindOfClass:[NSString class]]) continue;
      if ([key hasPrefix:@"UILaunchScreen"] || [key hasPrefix:@"UILaunchStoryboard"] || [key hasPrefix:@"UILaunchImage"])
        out_info->has_launch_screen = true;
    }

    if (out_info->bundle_id[0] == '\0') {
      set_err(out_info->error, sizeof(out_info->error), "Info.plist missing CFBundleIdentifier");
      return false;
    }
    // It becomes a simctl argument, a launch.info line and part of a `stats` reply.
    bool id_ok = out_info->bundle_id[0] != '-';
    for (const char *c = out_info->bundle_id; *c; c++) {
      if ((unsigned char)*c <= ' ' || *c == 0x7f) id_ok = false;
    }
    if (!id_ok) {
      set_err(out_info->error, sizeof(out_info->error), "invalid CFBundleIdentifier in Info.plist");
      return false;
    }
    if (out_info->executable_name[0] == '\0') {
      set_err(out_info->error, sizeof(out_info->error), "Info.plist missing CFBundleExecutable");
      return false;
    }

    // Reject path traversal in CFBundleExecutable.
    if (strchr(out_info->executable_name, '/') != NULL ||
        strcmp(out_info->executable_name, "..") == 0) {
      set_err(out_info->error, sizeof(out_info->error), "unsafe CFBundleExecutable name");
      return false;
    }

    snprintf(out_info->executable_path, sizeof(out_info->executable_path),
             "%s/%s", out_info->app_bundle_path, out_info->executable_name);

    if (!apksim_inspect_macho(out_info->executable_path, &out_info->macho)) {
      set_err(out_info->error, sizeof(out_info->error), "%s", out_info->macho.error);
      return false;
    }

    // Fallback platform classification from DTPlatformName if Mach-O lacked LC_BUILD_VERSION.
    if (out_info->macho.platform == APKSIM_IOS_PLATFORM_UNKNOWN) {
      if (strcmp(out_info->platform_name, "iphonesimulator") == 0) {
        out_info->macho.platform = APKSIM_IOS_PLATFORM_SIMULATOR;
        out_info->macho.has_simulator_slice = true;
      } else if (strcmp(out_info->platform_name, "iphoneos") == 0) {
        out_info->macho.platform = APKSIM_IOS_PLATFORM_DEVICE;
        out_info->macho.has_device_slice = true;
      }
    }

    if (out_info->min_os_version[0] == '\0' && out_info->macho.min_os_version[0] != '\0') {
      snprintf(out_info->min_os_version, sizeof(out_info->min_os_version), "%s", out_info->macho.min_os_version);
    }

    // Recommended backend classification matching docs/internals/ios-protocol.md section 6.
    if (out_info->macho.is_encrypted) {
      snprintf(out_info->recommended_backend, sizeof(out_info->recommended_backend), "unsupported");
      snprintf(out_info->unsupported_reason, sizeof(out_info->unsupported_reason),
               "FairPlay-encrypted App Store binary (cryptid != 0)");
    } else if (out_info->macho.has_simulator_slice) {
      snprintf(out_info->recommended_backend, sizeof(out_info->recommended_backend), "coresim");
    } else if (out_info->macho.has_device_slice && out_info->macho.has_arm64) {
      snprintf(out_info->recommended_backend, sizeof(out_info->recommended_backend), "uikitmac");
    } else {
      snprintf(out_info->recommended_backend, sizeof(out_info->recommended_backend), "unsupported");
      if (!out_info->macho.has_arm64 && !out_info->macho.has_x86_64) {
        snprintf(out_info->unsupported_reason, sizeof(out_info->unsupported_reason),
                 "32-bit-only iOS binary (no arm64 or x86_64 slice)");
      } else {
        snprintf(out_info->unsupported_reason, sizeof(out_info->unsupported_reason),
                 "unsupported Mach-O platform (expected iOS simulator or unencrypted arm64 iOS device build)");
      }
    }

    out_info->valid = true;
    return true;
  }
}

// ---- Pure-C ZIP Central Directory Validator (Zip-Slip + Symlink Escape Guard) ----

static inline uint16_t rd_le16(const uint8_t *p) {
  return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}

static inline uint32_t rd_le32(const uint8_t *p) {
  return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static inline uint64_t rd_le64(const uint8_t *p) {
  return (uint64_t)rd_le32(p) | ((uint64_t)rd_le32(p + 4) << 32);
}

static bool is_safe_archive_entry_path(const char *name, size_t len) {
  if (len == 0) return false;
  if (memchr(name, '\0', len) != NULL) return false;
  if (name[0] == '/' || name[0] == '\\') return false;
  if (len >= 2 && name[1] == ':') return false;  // drive prefix
  for (size_t i = 0; i < len; i++) {
    if (name[i] == '\\') return false;
  }
  size_t seg_start = 0;
  for (size_t i = 0; i <= len; i++) {
    if (i == len || name[i] == '/') {
      size_t seg_len = i - seg_start;
      if (seg_len == 2 && name[seg_start] == '.' && name[seg_start + 1] == '.') {
        return false;
      }
      seg_start = i + 1;
    }
  }
  return true;
}

// The name as the file system sees it: no empty or "." segments, ASCII case folded (APFS ignores case).
// Writes at most len + 1 bytes to out.
static void fold_entry_path(const char *name, size_t len, char *out) {
  size_t o = 0, i = 0;
  while (i < len) {
    size_t e = i;
    while (e < len && name[e] != '/') e++;
    if (e > i && !(e - i == 1 && name[i] == '.')) {
      if (o > 0) out[o++] = '/';
      for (size_t k = i; k < e; k++) {
        char c = name[k];
        out[o++] = (c >= 'A' && c <= 'Z') ? (char)(c + ('a' - 'A')) : c;
      }
    }
    i = e + 1;
  }
  out[o] = '\0';
}

// unzip extracts under the name in an Info-ZIP Unicode Path field (0x7075) in place of the header's.
static bool unicode_path_agrees(const char *name, size_t name_len, const uint8_t *extra, size_t extra_len) {
  size_t p = 0;
  while (p + 4 <= extra_len) {
    size_t sz = rd_le16(extra + p + 2);
    if (sz > extra_len - p - 4) break;
    if (rd_le16(extra + p) == 0x7075u && sz >= 5) {
      const char *u = (const char *)(extra + p + 9);
      size_t ul = sz - 5;
      if (ul != name_len || memcmp(u, name, ul) != 0) {
        bool ascii = true;
        for (size_t i = 0; i < name_len; i++) {
          if ((unsigned char)name[i] >= 0x80) ascii = false;
        }
        if (ascii || !is_safe_archive_entry_path(u, ul)) return false;
      }
    }
    p += 4 + sz;
  }
  return true;
}

bool apksim_validate_zip(const char *zip_path, char *err_buf, size_t err_cap) {
  if (!zip_path || !zip_path[0]) {
    set_err(err_buf, err_cap, "empty zip path");
    return false;
  }
  int fd = open(zip_path, O_RDONLY);
  if (fd < 0) {
    set_err(err_buf, err_cap, "cannot open archive %s: %s", zip_path, strerror(errno));
    return false;
  }
  struct stat st;
  if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size < 22) {
    close(fd);
    set_err(err_buf, err_cap, "not a valid ZIP archive: %s", zip_path);
    return false;
  }
  uint64_t fsize = (uint64_t)st.st_size;

  size_t tail_len = (fsize > 65557u) ? 65557u : (size_t)fsize;
  uint64_t tail_off = fsize - (uint64_t)tail_len;
  uint8_t *tail = (uint8_t *)malloc(tail_len);
  if (!tail || !pread_exact(fd, tail, tail_len, tail_off)) {
    free(tail);
    close(fd);
    set_err(err_buf, err_cap, "failed reading ZIP trailer");
    return false;
  }

  // Locate End of Central Directory (PK\x05\x06). The last one must be it: unzip uses that one whatever its
  // comment length says, so an earlier match would validate a different directory from the one extracted.
  int64_t eocd_rel = -1;
  for (int64_t i = (int64_t)tail_len - 22; i >= 0; i--) {
    if (rd_le32(tail + i) == 0x06054b50u) {
      uint16_t comment_len = rd_le16(tail + i + 20);
      if ((size_t)i + 22u + comment_len == tail_len) eocd_rel = i;
      break;
    }
  }
  if (eocd_rel < 0) {
    free(tail);
    close(fd);
    set_err(err_buf, err_cap, "ZIP End-of-Central-Directory signature not found");
    return false;
  }

  uint64_t eocd_abs = tail_off + (uint64_t)eocd_rel;
  uint64_t total_entries = rd_le16(tail + eocd_rel + 10);
  uint64_t cd_size = rd_le32(tail + eocd_rel + 12);
  uint64_t cd_off = rd_le32(tail + eocd_rel + 16);

  // Handle ZIP64 EOCD Locator (20 bytes immediately preceding EOCD).
  if ((cd_size == 0xffffffffu || cd_off == 0xffffffffu || total_entries == 0xffffu) && eocd_abs >= 20) {
    uint8_t loc[20];
    if (pread_exact(fd, loc, sizeof(loc), eocd_abs - 20) && rd_le32(loc) == 0x07064b50u) {
      uint64_t z64_off = rd_le64(loc + 8);
      uint8_t z64[56];
      if (z64_off + sizeof(z64) <= fsize && pread_exact(fd, z64, sizeof(z64), z64_off) &&
          rd_le32(z64) == 0x06064b50u) {
        total_entries = rd_le64(z64 + 32);
        cd_size = rd_le64(z64 + 40);
        cd_off = rd_le64(z64 + 48);
      }
    }
  }
  free(tail);

  if (cd_off > fsize || cd_size > fsize - cd_off || cd_size > (256u * 1024u * 1024u)) {
    close(fd);
    set_err(err_buf, err_cap, "corrupt ZIP Central Directory bounds");
    return false;
  }

  uint8_t *cd = (uint8_t *)malloc((size_t)cd_size);
  if (!cd || !pread_exact(fd, cd, (size_t)cd_size, cd_off)) {
    free(cd);
    close(fd);
    set_err(err_buf, err_cap, "failed reading ZIP Central Directory");
    return false;
  }
  close(fd);

  // Pass 1: validate every entry name and collect symlink entry paths.
  size_t sym_count = 0, sym_cap = 0;
  char **symlinks = NULL;
  bool ok = true;

  size_t pos = 0;
  uint64_t seen = 0;
  while (pos + 46 <= cd_size) {
    if (rd_le32(cd + pos) != 0x02014b50u) {
      set_err(err_buf, err_cap, "invalid ZIP Central Directory entry signature");
      ok = false;
      break;
    }
    uint16_t name_len = rd_le16(cd + pos + 28);
    uint16_t extra_len = rd_le16(cd + pos + 30);
    uint16_t comment_len = rd_le16(cd + pos + 32);
    uint32_t ext_attr = rd_le32(cd + pos + 38);
    if (pos + 46u + name_len + extra_len + comment_len > cd_size) {
      set_err(err_buf, err_cap, "truncated ZIP Central Directory entry");
      ok = false;
      break;
    }

    const char *name = (const char *)(cd + pos + 46);
    if (!is_safe_archive_entry_path(name, name_len)) {
      set_err(err_buf, err_cap, "unsafe path in ZIP archive (zip-slip rejected)");
      ok = false;
      break;
    }
    unsigned segments = 1;
    for (size_t i = 0; i + 1 < name_len; i++) {
      if (name[i] == '/') segments++;
    }
    if (segments > APKSIM_MAX_DEPTH) {
      set_err(err_buf, err_cap, "folders nested too deep in ZIP archive");
      ok = false;
      break;
    }

    if (!unicode_path_agrees(name, name_len, cd + pos + 46 + name_len, extra_len)) {
      set_err(err_buf, err_cap, "ZIP entry has two different names (rejected)");
      ok = false;
      break;
    }
    if (rd_le16(cd + pos + 8) & 1u) {  // unzip would ask for the password on the terminal, and wait
      set_err(err_buf, err_cap, "ZIP archive is password-protected");
      ok = false;
      break;
    }

    uint32_t mode = (ext_attr >> 16) & 0170000u;
    if (mode == 0120000u) {
      if (sym_count == APKSIM_MAX_ZIP_SYMLINKS) {
        set_err(err_buf, err_cap, "too many symlinks in ZIP archive");
        ok = false;
        break;
      }
      if (sym_count == sym_cap) {
        size_t ncap = sym_cap ? sym_cap * 2 : 16;
        char **grown = (char **)realloc(symlinks, ncap * sizeof(char *));
        if (!grown) {
          ok = false;
          set_err(err_buf, err_cap, "out of memory validating ZIP symlinks");
          break;
        }
        symlinks = grown;
        sym_cap = ncap;
      }
      char *copy = (char *)malloc((size_t)name_len + 1);
      if (!copy) {
        ok = false;
        set_err(err_buf, err_cap, "out of memory");
        break;
      }
      fold_entry_path(name, name_len, copy);
      symlinks[sym_count++] = copy;
    }

    pos += 46u + name_len + extra_len + comment_len;
    seen++;
  }

  // Pass 2: if any symlinks exist, verify no other entry writes through a symlink prefix.
  char *folded = (ok && sym_count > 0) ? (char *)malloc(65536) : NULL;
  if (ok && sym_count > 0 && !folded) {
    set_err(err_buf, err_cap, "out of memory");
    ok = false;
  }
  if (ok && sym_count > 0) {
    pos = 0;
    while (pos + 46 <= cd_size) {
      uint16_t name_len = rd_le16(cd + pos + 28);
      uint16_t extra_len = rd_le16(cd + pos + 30);
      uint16_t comment_len = rd_le16(cd + pos + 32);
      fold_entry_path((const char *)(cd + pos + 46), name_len, folded);
      size_t fl = strlen(folded);
      for (size_t s = 0; s < sym_count; s++) {
        size_t sl = strlen(symlinks[s]);
        if (sl > 0 && fl > sl && memcmp(folded, symlinks[s], sl) == 0 && folded[sl] == '/') {
          set_err(err_buf, err_cap, "ZIP entry traverses through symlink '%s' (rejected)", symlinks[s]);
          ok = false;
          break;
        }
      }
      if (!ok) break;
      pos += 46u + name_len + extra_len + comment_len;
    }
  }

  if (ok && seen == 0) {
    set_err(err_buf, err_cap, "ZIP archive contains no entries");
    ok = false;
  }

  for (size_t s = 0; s < sym_count; s++) free(symlinks[s]);
  free(symlinks);
  free(folded);
  free(cd);
  return ok;
}

// Verifies every symlink under dir resolves strictly inside root_real (no symlink escapes).
static bool verify_symlinks_contained(const char *dir, const char *root_real, size_t root_len,
                                      char *err_buf, size_t err_cap) {
  DIR *d = opendir(dir);
  if (!d) {
    set_err(err_buf, err_cap, "unreadable folder in archive: %s", strerror(errno));
    return false;
  }
  bool ok = true;
  struct dirent *ent;
  while (ok && (ent = readdir(d)) != NULL) {
    if (strcmp(ent->d_name, ".") == 0 || strcmp(ent->d_name, "..") == 0) continue;
    char child[PATH_MAX];
    int n = snprintf(child, sizeof(child), "%s/%s", dir, ent->d_name);
    if (n <= 0 || (size_t)n >= sizeof(child)) {
      set_err(err_buf, err_cap, "extracted path exceeds PATH_MAX");
      ok = false;
      break;
    }
    struct stat st;
    if (lstat(child, &st) != 0) continue;
    if (S_ISLNK(st.st_mode)) {
      char link_target[PATH_MAX];
      ssize_t ll = readlink(child, link_target, sizeof(link_target) - 1);
      if (ll < 0) {
        set_err(err_buf, err_cap, "unreadable symlink in archive");
        ok = false;
        break;
      }
      link_target[ll] = '\0';
      if (link_target[0] == '/') {
        set_err(err_buf, err_cap, "absolute symlink '%s' -> '%s' rejected", child, link_target);
        ok = false;
        break;
      }
      // Resolve target with realpath if it exists, or lexically resolve parent + target.
      char resolved[PATH_MAX];
      if (realpath(child, resolved)) {
        bool inside = (strncmp(resolved, root_real, root_len) == 0 &&
                       (resolved[root_len] == '\0' || resolved[root_len] == '/'));
        if (!inside) {
          set_err(err_buf, err_cap, "escaping symlink '%s' -> '%s' rejected", child, resolved);
          ok = false;
          break;
        }
      } else {
        // Broken symlink: verify lexical depth from root cannot go negative. ".." after a named segment is refused:
        // that segment may be a symlink itself, which makes the lexical depth wrong.
        char dir_real[PATH_MAX];
        if (!realpath(dir, dir_real)) {
          ok = false;
          break;
        }
        int depth = 0;
        if (strlen(dir_real) > root_len) {
          for (const char *p = dir_real + root_len; *p; p++) {
            if (*p == '/') depth++;
          }
        }
        bool named = false;
        const char *seg = link_target;
        while (*seg) {
          const char *slash = strchr(seg, '/');
          size_t slen = slash ? (size_t)(slash - seg) : strlen(seg);
          if (slen == 2 && seg[0] == '.' && seg[1] == '.') {
            depth--;
            if (depth < 0 || named) {
              set_err(err_buf, err_cap, "escaping broken symlink '%s' -> '%s' rejected", child, link_target);
              ok = false;
              break;
            }
          } else if (slen > 0 && !(slen == 1 && seg[0] == '.')) {
            depth++;
            named = true;
          }
          if (!slash) break;
          seg = slash + 1;
        }
      }
    } else if (S_ISDIR(st.st_mode)) {
      ok = verify_symlinks_contained(child, root_real, root_len, err_buf, err_cap);
    }
  }
  closedir(d);
  return ok;
}

bool apksim_safe_unzip(const char *zip_path,
                       const char *dest_dir,
                       char *err_buf,
                       size_t err_cap) {
  if (!apksim_validate_zip(zip_path, err_buf, err_cap)) return false;
  if (!dest_dir || !dest_dir[0]) {
    set_err(err_buf, err_cap, "empty destination directory");
    return false;
  }

  if (mkdir_p_local(dest_dir, 0700) != 0) {
    set_err(err_buf, err_cap, "failed creating extraction directory %s: %s", dest_dir, strerror(errno));
    return false;
  }

  char safe_zip[PATH_MAX];
  char safe_dest[PATH_MAX];
  char alias[PATH_MAX] = {0};
  const char *zip_arg = zip_path;
  const char *dest_arg = dest_dir;
  if (strpbrk(zip_path, "*?[\\") != NULL) {
    // unzip reads its archive argument as a pattern, with no way to quote it: "App[1].ipa" opens a neighbouring
    // "App1.ipa". It gets a link with a plain name instead.
    char real_zip[PATH_MAX];
    int an = snprintf(alias, sizeof(alias), "%s.src-%ld.zip", dest_dir, (long)getpid());
    if (an <= 0 || (size_t)an >= sizeof(alias) || !realpath(zip_path, real_zip)) {
      set_err(err_buf, err_cap, "cannot resolve archive %s", zip_path);
      apksim_remove_tree(dest_dir);
      return false;
    }
    (void)unlink(alias);
    if (symlink(real_zip, alias) != 0) {
      set_err(err_buf, err_cap, "cannot link archive %s: %s", zip_path, strerror(errno));
      apksim_remove_tree(dest_dir);
      return false;
    }
    zip_arg = alias;
  }
  if (zip_arg[0] == '-') {
    snprintf(safe_zip, sizeof(safe_zip), "./%s", zip_arg);
    zip_arg = safe_zip;
  }
  if (dest_dir[0] == '-') {
    snprintf(safe_dest, sizeof(safe_dest), "./%s", dest_dir);
    dest_arg = safe_dest;
  }

  const char *argv[] = {"/usr/bin/unzip", "-q", "-o", zip_arg, "-d", dest_arg, NULL};
  char *out = NULL;
  ApksimSpawnEnd end;
  int rc = apksim_spawn_run(argv, NULL, NULL, 120000, true, &out, NULL, &end);
  if (alias[0]) (void)unlink(alias);
  if (rc != 0) {
    char why[384];
    apksim_spawn_describe(&end, out, why, sizeof(why));
    set_err(err_buf, err_cap, "unzip failed: %s", why);
    free(out);
    apksim_remove_tree(dest_dir);
    return false;
  }
  free(out);

  char root_real[PATH_MAX];
  if (!realpath(dest_dir, root_real)) {
    set_err(err_buf, err_cap, "failed resolving extraction directory");
    apksim_remove_tree(dest_dir);
    return false;
  }
  if (!verify_symlinks_contained(root_real, root_real, strlen(root_real), err_buf, err_cap)) {
    apksim_remove_tree(dest_dir);
    return false;
  }
  return true;
}

// ---- Bundle Locator & Unpacker ----

// Sets `out_path` to the <Name>.app/ with an Info.plist in `dir` that sorts before what it holds already, whatever
// order the folder lists them in. scripts/ios_archive.py, which picks the backend, chooses the same one.
static void find_app_in_dir(const char *dir, char *out_path, size_t out_cap) {
  DIR *d = opendir(dir);
  if (!d) return;
  struct dirent *ent;
  while ((ent = readdir(d)) != NULL) {
    if (strcmp(ent->d_name, "__MACOSX") == 0) continue;
    size_t nl = strlen(ent->d_name);
    if (nl <= 4 || strcmp(ent->d_name + nl - 4, ".app") != 0) continue;
    char cand[PATH_MAX];
    int n = snprintf(cand, sizeof(cand), "%s/%s", dir, ent->d_name);
    if (n <= 0 || (size_t)n + sizeof("/Info.plist") > sizeof(cand) || (size_t)n + 2 > out_cap) continue;
    struct stat st;
    if (lstat(cand, &st) != 0 || !S_ISDIR(st.st_mode)) continue;
    memcpy(cand + n, "/Info.plist", sizeof("/Info.plist"));
    if (stat(cand, &st) != 0) continue;
    cand[n + 1] = '\0';
    if (!out_path[0] || strcmp(cand, out_path) < 0) snprintf(out_path, out_cap, "%s", cand);
  }
  closedir(d);
}

bool apksim_unpack_ios_bundle(const char *input_path,
                              const char *work_dir,
                              ApksimIosAppInfo *out_info) {
  if (!out_info) return false;
  memset(out_info, 0, sizeof(*out_info));
  if (!input_path || !input_path[0]) {
    set_err(out_info->error, sizeof(out_info->error), "empty input path");
    return false;
  }

  struct stat st;
  if (stat(input_path, &st) != 0) {
    set_err(out_info->error, sizeof(out_info->error), "cannot access %s: %s", input_path, strerror(errno));
    return false;
  }

  if (S_ISDIR(st.st_mode)) {
    return apksim_read_app_info(input_path, out_info);
  }

  if (!work_dir || !work_dir[0]) {
    set_err(out_info->error, sizeof(out_info->error), "work_dir required to unpack archive");
    return false;
  }

  // Extract into a clean subdirectory so stale bundles never collide.
  char extract_dir[PATH_MAX];
  snprintf(extract_dir, sizeof(extract_dir), "%s/bundle", work_dir);
  apksim_remove_tree(extract_dir);

  char err[256] = {0};
  if (!apksim_safe_unzip(input_path, extract_dir, err, sizeof(err))) {
    set_err(out_info->error, sizeof(out_info->error), "%s", err);
    return false;
  }

  char app_path[PATH_MAX] = {0};
  // 1. Payload/<Name>.app (.ipa)
  size_t input_len = strlen(input_path);
  if (input_len > 4 && strcasecmp(input_path + input_len - 4, ".ipa") == 0) {
    char payload_dir[PATH_MAX];
    snprintf(payload_dir, sizeof(payload_dir), "%s/Payload", extract_dir);
    find_app_in_dir(payload_dir, app_path, sizeof(app_path));
  }
  // 2. Top-level <Name>.app (.app.zip)
  if (!app_path[0]) find_app_in_dir(extract_dir, app_path, sizeof(app_path));
  // 3. One directory deep (<Wrapper>/<Name>.app)
  if (!app_path[0]) {
    DIR *d = opendir(extract_dir);
    if (d) {
      struct dirent *ent;
      while ((ent = readdir(d)) != NULL) {
        if (ent->d_name[0] == '.' || strcmp(ent->d_name, "__MACOSX") == 0) continue;
        char sub[PATH_MAX];
        snprintf(sub, sizeof(sub), "%s/%s", extract_dir, ent->d_name);
        struct stat sst;
        if (lstat(sub, &sst) == 0 && S_ISDIR(sst.st_mode)) {
          find_app_in_dir(sub, app_path, sizeof(app_path));
        }
      }
      closedir(d);
    }
  }

  if (!app_path[0]) {
    set_err(out_info->error, sizeof(out_info->error), "no .app bundle found inside %s", input_path);
    return false;
  }
  app_path[strlen(app_path) - 1] = '\0';
  return apksim_read_app_info(app_path, out_info);
}

// ---- Beam Data Container Packer / Unpacker (ZIP) ----

// Not inlined: its buffer would otherwise be in every frame of copy_tree_safe's recursion.
static __attribute__((noinline)) bool copy_file_contents(const char *src, const char *dst, mode_t mode) {
  int in_fd = open(src, O_RDONLY);
  if (in_fd < 0) return true;  // gone meanwhile, or not readable: left out
  int out_fd = open(dst, O_WRONLY | O_CREAT | O_TRUNC, mode);
  if (out_fd < 0) {
    int err = errno;
    close(in_fd);
    errno = err;
    return false;
  }
  bool ok = true;
  int err = 0;
  uint8_t buf[32768];
  for (;;) {
    ssize_t n = read(in_fd, buf, sizeof(buf));
    if (n < 0 && errno == EINTR) continue;
    if (n == 0) break;
    size_t off = 0;
    while (n > 0 && off < (size_t)n) {
      ssize_t w = write(out_fd, buf + off, (size_t)n - off);
      if (w < 0 && errno == EINTR) continue;
      if (w <= 0) break;
      off += (size_t)w;
    }
    if (n < 0 || off < (size_t)n) {
      err = errno;
      ok = false;
      break;
    }
  }
  if (close(out_fd) != 0 && ok) {
    err = errno;
    ok = false;
  }
  close(in_fd);
  if (!ok) errno = err;
  return ok;
}

// Omits symlinks that are absolute or escape the root.
static __attribute__((noinline)) bool copy_contained_symlink(const char *src, const char *dst,
                                                             const char *root_real, size_t root_len) {
  char target[PATH_MAX];
  ssize_t tl = readlink(src, target, sizeof(target) - 1);
  if (tl <= 0 || target[0] == '/') return true;
  target[tl] = '\0';
  char resolved[PATH_MAX];
  if (!realpath(src, resolved)) return true;
  bool inside = (strncmp(resolved, root_real, root_len) == 0 &&
                 (resolved[root_len] == '\0' || resolved[root_len] == '/'));
  if (!inside) return true;
  return symlink(target, dst) == 0 || errno == EEXIST;
}

// Skips what it cannot read or must not follow; false (with errno) when something could not be written in full.
static bool copy_tree_safe(const char *src_dir, const char *dst_dir,
                           const char *src_root_real, size_t src_root_len,
                           bool skip_caches, unsigned depth) {
  struct stat st;
  if (lstat(src_dir, &st) != 0 || !S_ISDIR(st.st_mode)) return true;
  if (depth + 2 > APKSIM_MAX_DEPTH) {  // a file in here has depth + 2 path segments
    errno = ENAMETOOLONG;
    return false;
  }
  if (mkdir_p_local(dst_dir, 0700) != 0) return false;

  DIR *d = opendir(src_dir);
  if (!d) return true;
  int err = 0;
  struct dirent *ent;
  while ((ent = readdir(d)) != NULL) {
    if (strcmp(ent->d_name, ".") == 0 || strcmp(ent->d_name, "..") == 0) continue;
    if (skip_caches &&
        (strcmp(ent->d_name, "Caches") == 0 ||
         strcmp(ent->d_name, "SplashBoard") == 0 ||
         strcmp(ent->d_name, "Saved Application State") == 0)) {
      continue;
    }

    char spath[PATH_MAX], dpath[PATH_MAX];
    int sn = snprintf(spath, sizeof(spath), "%s/%s", src_dir, ent->d_name);
    int dn = snprintf(dpath, sizeof(dpath), "%s/%s", dst_dir, ent->d_name);
    if (sn <= 0 || (size_t)sn >= sizeof(spath) || dn <= 0 || (size_t)dn >= sizeof(dpath)) {
      err = ENAMETOOLONG;
      continue;
    }

    struct stat cst;
    if (lstat(spath, &cst) != 0) continue;
    bool ok = true;
    if (S_ISLNK(cst.st_mode)) {
      ok = copy_contained_symlink(spath, dpath, src_root_real, src_root_len);
    } else if (S_ISDIR(cst.st_mode)) {
      ok = copy_tree_safe(spath, dpath, src_root_real, src_root_len, false, depth + 1);
    } else if (S_ISREG(cst.st_mode)) {
      ok = copy_file_contents(spath, dpath, cst.st_mode & 0777);
    }
    if (!ok) err = errno ? errno : EIO;
  }
  closedir(d);
  errno = err;
  return err == 0;
}

bool apksim_pack_container(const char *container_dir,
                           const char *out_zip_path,
                           uint64_t *out_bytes,
                           char *err_buf,
                           size_t err_cap) {
  if (out_bytes) *out_bytes = 0;
  if (!container_dir || !container_dir[0] || !out_zip_path || !out_zip_path[0]) {
    set_err(err_buf, err_cap, "missing container or output path");
    return false;
  }

  char root_real[PATH_MAX];
  if (!realpath(container_dir, root_real)) {
    set_err(err_buf, err_cap, "container directory not found: %s", container_dir);
    return false;
  }

  // Stage safe container subdirectories (Documents, Library sans transient caches, tmp)
  // into a private temp dir so escaping symlinks and caches are excluded cleanly.
  char stage_tmpl[] = "/tmp/apksim-export-XXXXXX";
  char *stage = mkdtemp(stage_tmpl);
  if (!stage) {
    set_err(err_buf, err_cap, "failed creating export staging dir");
    return false;
  }

  size_t rlen = strlen(root_real);
  const char *subdirs[3] = {"Documents", "Library", "tmp"};
  for (int i = 0; i < 3; i++) {
    char src[PATH_MAX], dst[PATH_MAX];
    snprintf(src, sizeof(src), "%s/%s", root_real, subdirs[i]);
    snprintf(dst, sizeof(dst), "%s/%s", stage, subdirs[i]);
    if (mkdir_p_local(dst, 0700) != 0 ||
        !copy_tree_safe(src, dst, root_real, rlen, strcmp(subdirs[i], "Library") == 0, 0)) {
      set_err(err_buf, err_cap, "failed copying %s for export: %s", subdirs[i], strerror(errno));
      apksim_remove_tree(stage);
      return false;
    }
  }

  char abs_out[PATH_MAX];
  if (out_zip_path[0] == '/') {
    snprintf(abs_out, sizeof(abs_out), "%s", out_zip_path);
  } else {
    char cwd_buf[PATH_MAX];
    if (!getcwd(cwd_buf, sizeof(cwd_buf))) {
      apksim_remove_tree(stage);
      set_err(err_buf, err_cap, "failed resolving current working directory");
      return false;
    }
    int an = snprintf(abs_out, sizeof(abs_out), "%s/%s", cwd_buf, out_zip_path);
    if (an <= 0 || (size_t)an >= sizeof(abs_out)) {
      apksim_remove_tree(stage);
      set_err(err_buf, err_cap, "output archive path exceeds PATH_MAX");
      return false;
    }
  }

  char tmp_zip[PATH_MAX];
  int tn = snprintf(tmp_zip, sizeof(tmp_zip), "%s.tmp.%ld.zip", abs_out, (long)getpid());
  if (tn <= 0 || (size_t)tn >= sizeof(tmp_zip)) {
    apksim_remove_tree(stage);
    set_err(err_buf, err_cap, "temporary archive path exceeds PATH_MAX");
    return false;
  }
  unlink(tmp_zip);

  const char *argv[] = {"/usr/bin/zip", "-r", "-y", "-q", tmp_zip, "Documents", "Library", "tmp", NULL};
  char *out = NULL;
  ApksimSpawnEnd end;
  int rc = apksim_spawn_run(argv, NULL, stage, 120000, true, &out, NULL, &end);
  apksim_remove_tree(stage);
  if (rc != 0) {
    char why[384];
    apksim_spawn_describe(&end, out, why, sizeof(why));
    set_err(err_buf, err_cap, "zip pack failed: %s", why);
    free(out);
    unlink(tmp_zip);
    return false;
  }
  free(out);

  struct stat zst;
  if (stat(tmp_zip, &zst) != 0) {
    set_err(err_buf, err_cap, "packed archive missing");
    unlink(tmp_zip);
    return false;
  }
  if (rename(tmp_zip, abs_out) != 0) {
    set_err(err_buf, err_cap, "failed moving archive into place: %s", strerror(errno));
    unlink(tmp_zip);
    return false;
  }
  if (out_bytes) *out_bytes = (uint64_t)zst.st_size;
  return true;
}

bool apksim_unpack_container(const char *zip_path,
                             const char *container_dir,
                             char *err_buf,
                             size_t err_cap) {
  if (!zip_path || !zip_path[0] || !container_dir || !container_dir[0]) {
    set_err(err_buf, err_cap, "missing archive or container path");
    return false;
  }

  char stage_tmpl[] = "/tmp/apksim-import-XXXXXX";
  char *stage = mkdtemp(stage_tmpl);
  if (!stage) {
    set_err(err_buf, err_cap, "failed creating import staging dir");
    return false;
  }

  if (!apksim_safe_unzip(zip_path, stage, err_buf, err_cap)) {
    apksim_remove_tree(stage);
    return false;
  }

  char stage_real[PATH_MAX];
  if (!realpath(stage, stage_real)) {
    apksim_remove_tree(stage);
    set_err(err_buf, err_cap, "failed resolving staging dir");
    return false;
  }

  if (mkdir_p_local(container_dir, 0700) != 0) {
    apksim_remove_tree(stage);
    set_err(err_buf, err_cap, "failed creating container dir");
    return false;
  }

  // Replace Documents, Library, tmp safely from the validated staging directory.
  const char *subdirs[3] = {"Documents", "Library", "tmp"};
  size_t slen = strlen(stage_real);
  char src[3][PATH_MAX];
  bool have[3], any = false;
  for (int i = 0; i < 3; i++) {
    struct stat sst;
    int n = snprintf(src[i], sizeof(src[i]), "%s/%s", stage_real, subdirs[i]);
    have[i] = n > 0 && (size_t)n < sizeof(src[i]) && lstat(src[i], &sst) == 0 && S_ISDIR(sst.st_mode);
    any = any || have[i];
  }
  if (!any) {
    apksim_remove_tree(stage);
    set_err(err_buf, err_cap, "not an app container archive (no Documents, Library or tmp)");
    return false;
  }

  // Copied in full beside the folders it replaces, then swapped in by rename: a full disk must leave the old data.
  char incoming[PATH_MAX];
  int in = snprintf(incoming, sizeof(incoming), "%s/.apksim-import-XXXXXX", container_dir);
  if (in <= 0 || (size_t)in >= sizeof(incoming) || !mkdtemp(incoming)) {
    set_err(err_buf, err_cap, "failed creating import dir in the app container: %s", strerror(errno));
    apksim_remove_tree(stage);
    return false;
  }
  char fresh[3][PATH_MAX] = {{0}}, live[3][PATH_MAX], old[3][PATH_MAX];
  bool ok = true;
  for (int i = 0; ok && i < 3; i++) {
    int fn = snprintf(fresh[i], sizeof(fresh[i]), "%s/%s", incoming, subdirs[i]);
    int on = snprintf(old[i], sizeof(old[i]), "%s/old-%s", incoming, subdirs[i]);
    int ln = snprintf(live[i], sizeof(live[i]), "%s/%s", container_dir, subdirs[i]);
    if (fn <= 0 || (size_t)fn >= sizeof(fresh[i]) || on <= 0 || (size_t)on >= sizeof(old[i]) ||
        ln <= 0 || (size_t)ln >= sizeof(live[i])) {
      errno = ENAMETOOLONG;
      ok = false;
    } else {
      ok = mkdir_p_local(fresh[i], 0700) == 0 &&
           (!have[i] || copy_tree_safe(src[i], fresh[i], stage_real, slen, false, 0));
    }
    if (!ok) set_err(err_buf, err_cap, "failed copying %s into the app container: %s", subdirs[i], strerror(errno));
  }
  apksim_remove_tree(stage);

  bool moved[3] = {false, false, false};
  for (int i = 0; ok && i < 3; i++) {
    moved[i] = rename(live[i], old[i]) == 0;
    ok = (moved[i] || errno == ENOENT) && rename(fresh[i], live[i]) == 0;
    if (ok) continue;
    set_err(err_buf, err_cap, "failed replacing %s in the app container: %s", subdirs[i], strerror(errno));
    for (int k = i; k >= 0; k--) {
      if (k < i) (void)rename(live[k], fresh[k]);
      if (moved[k]) (void)rename(old[k], live[k]);
    }
  }
  if (!ok) {
    // Never the old-* folders: one is still here only if it could not be put back.
    for (int i = 0; i < 3; i++) (void)apksim_remove_tree(fresh[i]);
    (void)rmdir(incoming);
    return false;
  }
  (void)apksim_remove_tree(incoming);

  // The archive leaves the caches out; iOS always gives an app these folders.
  const char *always[2] = {"Library/Caches", "Library/Preferences"};
  for (int i = 0; i < 2; i++) {
    char dst[PATH_MAX];
    int n = snprintf(dst, sizeof(dst), "%s/%s", container_dir, always[i]);
    if (n > 0 && (size_t)n < sizeof(dst)) (void)mkdir_p_local(dst, 0700);
  }
  return true;
}
