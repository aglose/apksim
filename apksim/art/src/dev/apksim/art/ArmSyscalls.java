package dev.apksim.art;

import java.util.HashMap;
import java.util.Map;

/**
 * Linux system calls made with SVC or syscall(), as Go's runtime and some allocators do. Most are the C library's
 * function of the same shape, whose -1 and errno become the kernel's negative number. The rest are here or in ArmLibc.
 */
final class ArmSyscalls {
  private static final Map<Integer, String> NAMES = new HashMap<>();
  static {
    for (String line : """
        5 setxattr 6 lsetxattr 7 fsetxattr 8 getxattr 9 lgetxattr 10 fgetxattr
        11 listxattr 12 llistxattr 13 flistxattr 14 removexattr 15 lremovexattr 16 fremovexattr
        17 getcwd 19 eventfd 20 epoll_create1 21 epoll_ctl 22 epoll_pwait 23 dup 24 dup3 25 fcntl 26 inotify_init1
        27 inotify_add_watch 28 inotify_rm_watch 29 ioctl 32 flock 34 mkdirat 35 unlinkat 36 symlinkat 38 renameat
        43 statfs 44 fstatfs 45 truncate 46 ftruncate 47 fallocate 48 faccessat 49 chdir 50 fchdir 52 fchmod 53 fchmodat 55 fchown
        56 openat 57 close 59 pipe2 62 lseek 63 read 64 write 65 readv 66 writev 67 pread64 68 pwrite64 71 sendfile
        73 ppoll 78 readlinkat 79 fstatat 80 fstat 82 fsync 83 fdatasync 85 timerfd_create 86 timerfd_settime
        87 timerfd_gettime 88 utimensat 101 nanosleep 113 clock_gettime 114 clock_getres 115 clock_nanosleep
        118 sched_setparam 119 sched_setscheduler 120 sched_getscheduler 121 sched_getparam 127 sched_rr_get_interval 129 kill 131 tgkill
        132 sigaltstack 140 setpriority 141 getpriority
        143 setregid 144 setgid 145 setreuid 146 setuid 147 setresuid 148 getresuid 149 setresgid 150 getresgid 151 setfsuid 152 setfsgid
        153 times 156 getsid 160 uname 163 getrlimit 164 setrlimit
        165 getrusage 166 umask 167 prctl 169 gettimeofday 173 getppid 179 sysinfo 198 socket 199 socketpair 200 bind
        201 listen 202 accept 203 connect 204 getsockname 205 getpeername 206 sendto 207 recvfrom 208 setsockopt
        209 getsockopt 210 shutdown 211 sendmsg 212 recvmsg 216 mremap 222 mmap 227 msync 228 mlock 229 munlock
        232 mincore 233 madvise 242 accept4 243 recvmmsg 269 sendmmsg 279 memfd_create 285 copy_file_range""".strip().split("\\s+(?=\\d+ [a-z])")) {
      String[] f = line.trim().split(" ");
      NAMES.put(Integer.parseInt(f[0]), f[1]);
    }
  }

  private final ArmRuntime rt;
  private final ArmLibc libc;
  ArmSyscalls(ArmRuntime rt, ArmLibc libc) { this.rt = rt; this.libc = libc; }

  /** Arguments are in x0 to x5. The answer is not negative, or the negative error. */
  long call(ArmCpu cpu, ArmRuntime.State s, long number) {
    long[] x = cpu.x;
    switch ((int) number) {
      case 220, 435 -> {
        long flags = number == 220 ? x[0] : rt.mem.read(x[0], 8);
        if ((flags & 0x10000) == 0) return -13; // another process, which fork() refuses the same way
        throw new UnsupportedOperationException("ARM64 system call clone: threads come from pthread_create");
      }
      case 74 -> { // signalfd4, which has the size of the mask before the flags
        if (x[2] != 8) return -22;
        x[2] = x[3];
        return library("signalfd", cpu, s);
      }
      case 93 -> throw new UnsupportedOperationException("ARM64 system call exit of one thread");
      case 94 -> { return library("exit", cpu, s); }
      case 61 -> { return libc.files.entries((int) x[0], x[1], x[2]); }
      case 98 -> { return libc.sync.futex(x[0], (int) x[1], (int) x[2], x[3], x[4], (int) x[5], s.tid); }
      case 107, 108, 110, 111 -> { return libc.time.timer((int) number, x); }
      case 130 -> { x[2] = x[1]; x[1] = x[0]; return library("tgkill", cpu, s); }
      case 134 -> { return action(cpu, s); }
      case 135 -> {
        if (rt.host != null) return library("sigprocmask", cpu, s);
        if (x[3] != 8) return -22;
        try {
          // The kernel copies the mask before it checks how. Bionic validates how first.
          if (x[1] != 0 && ((int) x[0] < 0 || (int) x[0] > 2)) {
            rt.mem.read(x[1], 8);
            return -22;
          }
          return library("sigprocmask", cpu, s);
        } catch (ArmMemory.Fault badAddress) { return -14; }
      }
      case 136 -> { return x[1] == 8 ? library("sigpending", cpu, s) : -22; }
      case 137 -> { return x[3] == 8 ? library("sigtimedwait", cpu, s) : -22; }
      case 240 -> { // rt_tgsigqueueinfo
        if ((int) x[0] != ProcessHandle.current().pid()) return -1;
        long target = rt.signals.pthread((int) x[1]);
        if (target == 0) return -3;
        if (x[3] == 0) return -14;
        return -rt.signals.send(target, (int) x[2], new ArmSignals.ThreadEvent((int) rt.mem.read(x[3] + 8, 4), rt.mem.read(x[3] + 24, 8)));
      }
      case 178 -> { return s.tid; } // a handler can be running on behalf of another thread
      case 261 -> { return library("prlimit64", cpu, s); }
      case 270, 271 -> { return ArmPosix.processVm(rt, cpu, s, (int) number == 271); }
      case 276 -> { return (int) x[4] != 0 ? -22 : library("renameat", cpu, s); }
      default -> {}
    }
    String name = NAMES.get((int) number);
    if (name == null) return libc.syscall(number, x);
    long buffer = x[0], result = library(name, cpu, s);
    if (number == 115) return -result; // clock_nanosleep returns the error number directly
    if (number == 141 && result > -38) return 20 - result; // from 1 for the most urgent, so never an error
    // The kernel counts the bytes of the path, the C library gives the buffer back.
    return number == 17 && result == buffer ? rt.mem.string(buffer, 4096).getBytes(java.nio.charset.StandardCharsets.UTF_8).length + 1 : result;
  }

  private long library(String name, ArmCpu cpu, ArmRuntime.State s) {
    ArmImport f = libc.bind(name);
    if (f == null) return -38; // ENOSYS, as an older kernel says
    long errno = cpu.tls + 96, before = rt.mem.read(errno, 4);
    long result = f.call(cpu, s);
    boolean pointer = name.equals("getcwd");
    if (pointer ? result == 0 : result == -1) result = -rt.mem.read(errno, 4);
    rt.mem.write(errno, 4, before);
    return result;
  }

  /** The kernel's struct has the handler first and the mask last. */
  private long action(ArmCpu cpu, ArmRuntime.State s) {
    ArmMemory mem = rt.mem;
    long[] x = cpu.x;
    long set = x[1], old = x[2], own = mem.allocate(64);
    try {
      if (set != 0) {
        mem.write(own, 4, mem.read(set + 8, 4));
        mem.write(own + 8, 8, mem.read(set, 8));
        mem.write(own + 16, 8, mem.read(set + 24, 8));
        x[1] = own;
      }
      if (old != 0) x[2] = own + 32;
      long result = library("sigaction", cpu, s);
      if (old != 0 && result == 0) {
        mem.write(old, 8, mem.read(own + 40, 8));
        mem.write(old + 8, 8, mem.read(own + 32, 4));
        mem.write(old + 16, 8, 0);
        mem.write(old + 24, 8, mem.read(own + 48, 8));
      }
      return result;
    } finally { mem.free(own); }
  }
}
