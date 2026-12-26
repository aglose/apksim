package dev.apksim;

import android.system.ErrnoException;
import java.lang.foreign.Arena;
import java.lang.foreign.FunctionDescriptor;
import java.lang.foreign.Linker;
import java.lang.foreign.MemoryLayout;
import java.lang.foreign.MemorySegment;
import java.lang.foreign.ValueLayout;
import java.lang.invoke.MethodHandle;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/**
 * The host's C library, for what android.system.Os asks and the JDK has no call for. The flags and errors an app uses are
 * Linux's, as OsConstants has them, and a Mac's have other numbers: they are translated here (native/bionic.c does it for
 * native code). A path goes through native/devicepaths.c as the JDK's own do. A function is looked up at its first call:
 * no launch waits for one.
 */
final class Libc {
  private Libc() {}

  private static final Map<String, MethodHandle> FUNCTIONS = new ConcurrentHashMap<>();

  /**
   * [name]'s answer, an ErrnoException when that is -1. Arguments are Integer, Long, String (a path) and MemorySegment,
   * of the same types at each call of a function.
   */
  static int call(String name, Object... args) throws ErrnoException {
    return (int) invoke(name, ValueLayout.JAVA_INT, args);
  }

  /** {@link #call} of a function that answers a pointer or a long. */
  static long callLong(String name, Object... args) throws ErrnoException {
    return invoke(name, ValueLayout.JAVA_LONG, args);
  }

  private static long invoke(String name, MemoryLayout answer, Object[] args) throws ErrnoException {
    MethodHandle f = FUNCTIONS.computeIfAbsent(name, n -> function(n, answer, args));
    try (Arena arena = Arena.ofConfined()) {
      Object[] all = new Object[args.length + 1];
      MemorySegment state = arena.allocate(ValueLayout.JAVA_INT);
      all[0] = state;
      for (int i = 0; i < args.length; i++) all[i + 1] = args[i] instanceof String s ? arena.allocateFrom(s) : args[i];
      while (true) {
        long r = (long) f.invokeExact(all);
        if (r != -1) return r;
        int errno = state.get(ValueLayout.JAVA_INT, 0);
        if (errno != EINTR || name.equals("close")) throw new ErrnoException(name, android(errno));
      }
    } catch (ErrnoException | RuntimeException | Error e) {
      throw e;
    } catch (Throwable e) {
      throw new IllegalStateException(e);
    }
  }

  private static MethodHandle function(String name, MemoryLayout answer, Object[] args) {
    MemoryLayout[] types = new MemoryLayout[args.length];
    for (int i = 0; i < types.length; i++) {
      types[i] = args[i] instanceof Integer ? ValueLayout.JAVA_INT : args[i] instanceof Long ? ValueLayout.JAVA_LONG : ValueLayout.ADDRESS;
    }
    Linker l = Linker.nativeLinker();
    Linker.Option errno = Linker.Option.captureCallState("errno");
    boolean variadic = name.equals("open") || name.equals("fcntl");  // which a Mac passes on the stack from the third argument
    MethodHandle f = l.downcallHandle(find(l, name), FunctionDescriptor.of(answer, types),
        variadic ? new Linker.Option[] {errno, Linker.Option.firstVariadicArg(2)} : new Linker.Option[] {errno});
    return f.asSpreader(Object[].class, types.length + 1).asType(java.lang.invoke.MethodType.methodType(long.class, Object[].class));
  }

  /** Looks up a symbol (function or global variable) in the process's C library. */
  static MemorySegment symbol(String name) {
    return find(Linker.nativeLinker(), name);
  }

  /**
   * Linux's linker asks libc by its handle, which passes over what LD_PRELOAD put in front of it (devicepaths.c), so there
   * dlsym is asked for the process's own (RTLD_DEFAULT, 0). A Mac's interposing reaches a handle's too.
   */
  private static MemorySegment find(Linker l, String name) {
    MemorySegment own = l.defaultLookup().find(name).orElseThrow();
    if (HostOs.MAC) return own;
    try (Arena arena = Arena.ofConfined()) {
      MethodHandle dlsym = l.downcallHandle(l.defaultLookup().find("dlsym").orElseThrow(),
          FunctionDescriptor.of(ValueLayout.ADDRESS, ValueLayout.ADDRESS, ValueLayout.ADDRESS));
      MemorySegment first = (MemorySegment) dlsym.invokeExact(MemorySegment.NULL, arena.allocateFrom(name));
      return first.address() != 0 ? first : own;
    } catch (Throwable e) {
      throw new IllegalStateException(e);
    }
  }

  // ---------------------------------------------------------------- numbers

  private static final int EINTR = 4;  // on both

  /** The host's error number as Linux's. */
  static int android(int errno) {
    if (!HostOs.MAC) return errno;
    if (errno >= 38 && errno <= 61) return errno + 50;  // sockets', in one order: ENOTSOCK to ECONNREFUSED
    return switch (errno) {
      case 11 -> 35;  // EDEADLK
      case 35 -> 11;  // EAGAIN
      case 36 -> 115;  // EINPROGRESS
      case 37 -> 114;  // EALREADY
      case 62 -> 40;  // ELOOP
      case 63 -> 36;  // ENAMETOOLONG
      case 65 -> 113;  // EHOSTUNREACH
      case 66 -> 39;  // ENOTEMPTY
      case 69 -> 122;  // EDQUOT
      case 70 -> 116;  // ESTALE
      case 77 -> 37;  // ENOLCK
      case 78 -> 38;  // ENOSYS
      case 84 -> 75;  // EOVERFLOW
      case 89 -> 125;  // ECANCELED
      case 92 -> 84;  // EILSEQ
      case 102 -> 95;  // EOPNOTSUPP
      default -> errno <= 34 ? errno : 5;  // EIO
    };
  }

  /** open's flags: OsConstants' (x86's of Linux), a Mac's, arm64 Linux's. A Mac has no O_DIRECT, which is only a wish. */
  private static final int[][] OPEN = {
      {3, 3, 3}, {0100, 0x200, 0100} /* O_CREAT */, {0200, 0x800, 0200} /* O_EXCL */, {0400, 0x20000, 0400} /* O_NOCTTY */,
      {01000, 0x400, 01000} /* O_TRUNC */, {02000, 0x8, 02000} /* O_APPEND */, {04000, 0x4, 04000} /* O_NONBLOCK */,
      {010000, 0x400000, 010000} /* O_DSYNC */, {04000000, 0x80, 04000000} /* the rest of O_SYNC */,
      {040000, 0, 0200000} /* O_DIRECT */, {0200000, 0x100000, 040000} /* O_DIRECTORY */, {0400000, 0x100, 0100000} /* O_NOFOLLOW */,
      {02000000, 0x1000000, 02000000} /* O_CLOEXEC */};
  private static final int HOST = HostOs.MAC ? 1 : HostOs.apkAbi().equals("x86_64") ? 0 : 2;

  static int openFlags(int android) {
    return translate(OPEN, android, 0, HOST);
  }

  /** What fcntl(F_GETFL) answers, in OsConstants' numbers. */
  static int androidOpenFlags(int host) {
    return translate(OPEN, host, HOST, 0);
  }

  /** mmap's flags. A Mac has no MAP_POPULATE and the like, which are only wishes. */
  static int mapFlags(int android) {
    if (!HostOs.MAC) return android;
    int kind = (android & 3) == 3 ? 1 : android & 3;  // MAP_SHARED_VALIDATE
    return kind | android & 0x10 /* MAP_FIXED */ | ((android & 0x20) != 0 ? 0x1000 : 0) /* MAP_ANONYMOUS */
        | ((android & 0x4000) != 0 ? 0x40 : 0) /* MAP_NORESERVE */;
  }

  private static int translate(int[][] table, int flags, int from, int to) {
    int out = 0;
    for (int[] row : table) out |= row[0] == 3 ? flags & 3 : (flags & row[from]) != 0 ? row[to] : 0;
    return out;
  }
}
