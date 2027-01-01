package dev.apksim.art;

import java.util.Set;

/**
 * Who answers a library's import when its code runs natively. What reaches outside the app is the engine's, as for
 * interpreted code: files, sockets, descriptors and stdio, windows and GL, the log, properties and the app's identity. So
 * the app sees the same storage and network either way. What works on the caller's memory and threads is the native C
 * library's (native/bionic.c): strings, mathematics, malloc, pthread, clocks, signals and dlopen.
 */
final class HostImports {
  private HostImports() {}
  enum Kind { ENGINE, NATIVE, NONE }

  /** Both have these. The engine's work on its own kind of thread, heap or library. */
  private static final Set<String> NATIVE = Set.of(("""
      malloc calloc realloc reallocarray free cfree sdallocx malloc_usable_size posix_memalign memalign aligned_alloc valloc
      mallopt malloc_trim mremap mprotect madvise posix_madvise mlock munlock mincore qsort qsort_r bsearch abs labs llabs
      imaxabs div ldiv lldiv imaxdiv rand random lrand48 srand srandom srand48 drand48 rand_r arc4random arc4random_uniform
      arc4random_buf getrandom getentropy __errno __get_h_errno sched_yield sched_getaffinity sched_setaffinity __sched_cpucount
      sched_get_priority_max sched_get_priority_min sched_getcpu sched_getscheduler sched_setscheduler getpid gettid
      setpriority getpriority getrusage getcpu process_vm_readv process_vm_writev sysconf getpagesize getauxval syscall prctl sigaction sigaction64 signal bsd_signal sysv_signal
      sigfillset sigemptyset sigaddset sigdelset sigismember sigprocmask sigprocmask64 pthread_sigmask pthread_sigmask64
      sigpending sigpending64 sigwait sigwait64 sigwaitinfo sigwaitinfo64 sigtimedwait sigtimedwait64
      sigaltstack raise kill tgkill pthread_kill sigsuspend sigsuspend64 __libc_current_sigrtmin __libc_current_sigrtmax
      __ctype_get_mb_cur_max newlocale duplocale uselocale freelocale setlocale localeconv dlopen android_dlopen_ext dlsym
      dlvsym dlclose dlerror dladdr dl_iterate_phdr __apksim_tlsdesc __cxa_atexit __cxa_finalize __register_atfork atexit
      pthread_atfork at_quick_exit clock_gettime clock_getres time gettimeofday clock difftime nanosleep clock_nanosleep
      usleep sleep sprintf vsprintf snprintf vsnprintf __sprintf_chk __vsprintf_chk __snprintf_chk __vsnprintf_chk asprintf
      vasprintf sscanf vsscanf __cmsg_nxthdr __FD_SET_chk __FD_CLR_chk __FD_ISSET_chk mbstowcs wcstombs""").strip().split("\\s+"));

  /**
   * The native C library has these and the engine has not: they take a FILE or a descriptor, which are the engine's, or
   * read the Mac's files, network and users. Missing, as for interpreted code.
   */
  private static final Set<String> NONE = Set.of(("""
      __fbufsize __flbf __fpending __fpurge __freadable __freading __fsetlocking __fwritable __fwriting _flushlbf
      clearerr_unlocked fflush_unlocked fgetc_unlocked fgetln fgetpos fgetpos64 fgets_unlocked fgetws fileno_unlocked
      fmemopen fpurge fputc_unlocked fputws freopen64 fsetpos fsetpos64 ftrylockfile funopen fwide fwprintf fwscanf
      getchar_unlocked gets getwchar open_memstream open_wmemstream putchar_unlocked putwchar scanf setbuffer tmpfile64
      vfwprintf vfwscanf vscanf vwprintf vwscanf wprintf wscanf endmntent getmntent getmntent_r setmntent hasmntopt
      __getcwd_chk __ppoll_chk __pwrite64_chk __readlinkat_chk __umask_chk acct creat64 epoll_pwait2 fallocate64 fchownat
      fexecve fstatvfs64 ftok ftw ftw64 futimes futimesat getpt glob globfree linkat lockf lockf64 login_tty lutimes mkfifo
      mkfifoat mknod mknodat mkostemp64 mkostemps mkostemps64 mkstemp64 mkstemps64 mktemp nftw nftw64 pidfd_getfd pidfd_open
      pidfd_send_signal posix_fallocate64 posix_openpt preadv2 preadv64v2 ptsname pwritev2 pwritev64v2 readahead
      readdir64_r readdir_r renameat2 scandir scandir64 scandirat scandirat64 seekdir telldir signalfd signalfd64 statx sync
      sync_file_range syncfs tcdrain tcflow tcflush tcgetsid tcsendbreak tee tempnam tmpnam truncate64 ttyname ttyname_r
      vmsplice catopen catclose catgets utmpname setutent endutent getutent _Fork clone daemon execle execvpe err errx verr
      verrx error error_at_line reboot swapon swapoff sethostname setdomainname getdomainname settimeofday clock_settime
      clock_adjtime adjtimex shmat shmctl shmdt shmget msgctl msgget msgrcv msgsnd semget semop semtimedop semctl getlogin
      getlogin_r getpwnam getpwnam_r getgrgid getgrgid_r getgrnam getgrnam_r getgrouplist getgroups initgroups prlimit
      prlimit64 brk sbrk ctermid setfsuid setfsgid setns unshare setpgrp gethostbyaddr gethostbyaddr_r gethostbyname
      gethostbyname2 gethostbyname2_r gethostbyname_r gethostent sethostent endhostent getnetbyaddr getnetbyname getnetent
      setnetent endnetent getprotobyname getprotobynumber getprotoent setprotoent endprotoent getservbyname getservbyport
      getservent setservent endservent if_nameindex if_freenameindex res_init res_mkquery __res_ninit __res_nclose
      __res_randomid bindresvport klogctl quotactl umount init_module delete_module capget capset personality
      process_madvise sem_open sem_close sem_unlink clearenv""").strip().split("\\s+"));

  static Kind of(String name, ArmLibc libc) {
    if (libc.data(name)) return Kind.ENGINE;
    if (NATIVE.contains(name) || name.startsWith("pthread_") || name.startsWith("sem_") || libc.pure(name)) return Kind.NATIVE;
    if (libc.bind(name) != null) return Kind.ENGINE;
    return NONE.contains(name) || name.startsWith("gz") ? Kind.NONE : Kind.NATIVE;
  }

  /** Whether the engine's version of a native function works without the engine's own threads, heap or libraries. */
  static boolean either(String name, ArmLibc libc) {
    return !NONE.contains(name) && !NATIVE.contains(name) && !name.startsWith("pthread_") && !name.startsWith("sem_")
        && !ArmJump.is(name) && !libc.sync.has(name) && libc.bind(name) != null;
  }
}
