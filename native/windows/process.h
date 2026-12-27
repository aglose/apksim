// The x64 NDK uses two 64-bit fields in timespec and timeval. Winpthreads'
// tv_nsec is a Windows long and must not leave the high word uninitialized.
typedef struct { int64_t sec, sub; } Time;
static int GUEST B(clock_gettime)(int id, Time *out) {
  struct timespec ts = {0};
  if (clock_gettime(id == 0 || id == 5 ? CLOCK_REALTIME : CLOCK_MONOTONIC, &ts)) return failure(EINVAL);
  *out = (Time){ts.tv_sec, ts.tv_nsec};
  return 0;
}
static int GUEST B(gettimeofday)(Time *out, void *zone) {
  int rc = b_clock_gettime(0, out);
  out->sub /= 1000;
  return rc;
}
static int GUEST B(nanosleep)(const Time *delay, Time *remain) {
  struct timespec ts = {delay->sec, delay->sub}, left = {0};
  int rc = nanosleep(&ts, &left);
  if (remain) *remain = (Time){left.tv_sec, left.tv_nsec};
  return result(rc);
}
static struct tm *GUEST B(localtime_r)(const time_t *t, struct tm *out) {
  memset(out, 0, 56);
  return localtime_s(out, t) ? NULL : out;
}
static struct tm *GUEST B(gmtime_r)(const time_t *t, struct tm *out) {
  memset(out, 0, 56);
  return gmtime_s(out, t) ? NULL : out;
}
static char *GUEST B(ctime_r)(const time_t *t, char *buf) { return ctime_s(buf,26,t) ? NULL : buf; }
static int GUEST B(getpagesize)(void) { return 4096; }
static int64_t GUEST B(sysconf)(int id) {
  switch (id) {
    case 0x27: case 0x28: return 4096;
    case 0x60: case 0x61: return GetActiveProcessorCount(ALL_PROCESSOR_GROUPS);
    case 0x62: case 0x63: {
      MEMORYSTATUSEX s = {.dwLength = sizeof s};
      GlobalMemoryStatusEx(&s);
      return (id == 0x62 ? s.ullTotalPhys : s.ullAvailPhys) / 4096;
    }
    case 5: return 4096;
    default: return failure(EINVAL);
  }
}
static int GUEST B(getuid)(void) { return 10000; }
static int GUEST B(geteuid)(void) { return 10000; }
static int GUEST B(uname)(char fields[6][65]) {
  memset(fields, 0, 6*65);
  strcpy(fields[0], "Linux");
  strcpy(fields[1], "localhost");
  strcpy(fields[2], "6.1.0-android");
  strcpy(fields[4], "x86_64");
  return 0;
}
static int GUEST B(getrusage)(int who, void *buf) {
  FILETIME created, exited, system, user;
  BOOL ok = who == 1 ? GetThreadTimes(GetCurrentThread(), &created, &exited, &system, &user)
                     : GetProcessTimes(GetCurrentProcess(), &created, &exited, &system, &user);
  if (!ok) return failure(EINVAL);
  memset(buf, 0, 144);
  uint64_t us = (((uint64_t)user.dwHighDateTime << 32) | user.dwLowDateTime)/10;
  uint64_t sys = (((uint64_t)system.dwHighDateTime << 32) | system.dwLowDateTime)/10;
  ((Time *)buf)[0] = (Time){us/1000000, us%1000000};
  ((Time *)buf)[1] = (Time){sys/1000000, sys%1000000};
  return 0;
}
static int GUEST B(accept4)(int fd, struct sockaddr *addr, unsigned *size, int flags);
static int GUEST B(syscall)(int64_t call, uintptr_t a, uintptr_t b, uintptr_t c, uintptr_t d, uintptr_t e, uintptr_t f) {
  switch (call) {
    case 39: return _getpid();
    case 186: return GetCurrentThreadId();
    case 228: return b_clock_gettime(a, (Time *)b);
    // Dart's Android socket listener also calls accept4 via the x86_64 syscall number.
    case 288: return b_accept4((int)a, (struct sockaddr *)b, (unsigned *)c, (int)d);
    case 318: return b <= INT_MAX && !BCryptGenRandom(NULL, (void *)a, b, BCRYPT_USE_SYSTEM_PREFERRED_RNG) ? b : failure(EIO);
    case 202: { // futex wait / wake on process-local Android state
      int op = b & 127;
      if (op == 1 || op == 10) {
        if (c == 1) WakeByAddressSingle((void *)a);
        else WakeByAddressAll((void *)a);
        return 0;
      }
      if (op != 0 && op != 9) return failure(38);
      if (*(volatile int *)a != (int)c) return failure(EAGAIN);
      DWORD ms = INFINITE;
      if (d) {
        Time deadline = *(Time *)d;
        Time now = {0};
        if (op == 9) b_clock_gettime((b & 256) ? 0 : 1, &now);
        int64_t delay = (deadline.sec - now.sec)*1000 + (deadline.sub - now.sub + 999999)/1000000;
        ms = delay <= 0 ? 0 : delay >= INFINITE ? INFINITE : (DWORD)delay;
      }
      return WaitOnAddress((void *)a, &c, 4, ms) ? 0 : failure(110);
    }
    default: return failure(38);
  }
}
static int GUEST B(prctl)(int opt, char *arg) {
  if (opt == 15) return pthread_setname_np(pthread_self(), arg);
  if (opt == 16) return pthread_getname_np(pthread_self(), arg, 16);
  return failure(EINVAL);
}
static int GUEST B(getrlimit)(int what, uint64_t *limits) {
  limits[0] = limits[1] = what == 7 ? 2048 : UINT64_MAX;
  return 0;
}
static int GUEST B(sigemptyset)(uint64_t *set) { *set = 0; return 0; }
static int GUEST B(sigfillset)(uint64_t *set) { *set = UINT64_MAX; return 0; }
static int GUEST B(sigaddset)(uint64_t *set, int sig) {
  if (sig < 1 || sig > 64) return failure(EINVAL);
  *set |= UINT64_C(1) << (sig-1); return 0;
}
static int GUEST B(sigdelset)(uint64_t *set, int sig) {
  if (sig < 1 || sig > 64) return failure(EINVAL);
  *set &= ~(UINT64_C(1) << (sig-1)); return 0;
}
static __thread uint64_t signal_mask;
static int GUEST B(pthread_sigmask)(int how, uint64_t *set, uint64_t *old) {
  if (old) *old = signal_mask;
  if (set) signal_mask = how == 0 ? signal_mask | *set : how == 1 ? signal_mask & ~*set : *set;
  return 0;
}
static int GUEST B(__libc_current_sigrtmin)(void) { return 35; }
static int GUEST B(setpriority)(int type, int pid, int value) {
  if (type != 0 || (pid && pid != GetCurrentThreadId())) return failure(EPERM);
  return SetThreadPriority(GetCurrentThread(), value > 0 ? -1 : value < 0 ? 1 : 0) ? 0 : failure(EPERM);
}
// Refuse guest attempts to replace JVM signal handlers or spawn host processes.
static int64_t GUEST unavailable(void) { return failure(38); }
