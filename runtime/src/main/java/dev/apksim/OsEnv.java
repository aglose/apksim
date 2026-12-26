package dev.apksim;

import android.system.ErrnoException;
import android.system.OsConstants;
import java.lang.foreign.Arena;
import java.lang.foreign.FunctionDescriptor;
import java.lang.foreign.Linker;
import java.lang.foreign.MemorySegment;
import java.lang.foreign.ValueLayout;
import java.lang.invoke.MethodHandle;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;

/**
 * android.system.Os's environment calls (LocalSockets.ShadowSimLinux): getenv, setenv, unsetenv and environ, over the
 * host C library's process environment. All four had no shadow and answered null or did nothing.
 *
 * <p>POSIX environment mutation is not thread-safe with concurrent reads (setenv/unsetenv may reallocate {@code environ}),
 * so Java calls serialize on {@link #LOCK} and copy strings out before releasing it.
 */
final class OsEnv {
  private OsEnv() {}

  private static final Object LOCK = new Object();
  private static final MethodHandle GETENV = Linker.nativeLinker().downcallHandle(
      Libc.symbol("getenv"), FunctionDescriptor.of(ValueLayout.ADDRESS, ValueLayout.ADDRESS));
  /** On macOS, {@code char ***_NSGetEnviron(void)}; on Linux, {@link #ENVIRON} holds {@code &environ}. */
  private static final MethodHandle NS_GET_ENVIRON = HostOs.MAC
      ? Linker.nativeLinker().downcallHandle(Libc.symbol("_NSGetEnviron"), FunctionDescriptor.of(ValueLayout.ADDRESS))
      : null;
  private static final MemorySegment ENVIRON = HostOs.MAC
      ? null
      : Libc.symbol("environ").reinterpret(ValueLayout.ADDRESS.byteSize());

  static String getenv(String name) {
    Objects.requireNonNull(name, "name == null");
    if (invalidName(name)) return null;
    synchronized (LOCK) {
      try (Arena arena = Arena.ofConfined()) {
        MemorySegment value = (MemorySegment) GETENV.invokeExact(arena.allocateFrom(name));
        return value.address() == 0 ? null : value.reinterpret(Long.MAX_VALUE).getString(0);
      } catch (RuntimeException | Error e) {
        throw e;
      } catch (Throwable e) {
        throw new IllegalStateException(e);
      }
    }
  }

  static void setenv(String name, String value, boolean overwrite) throws ErrnoException {
    Objects.requireNonNull(name, "name == null");
    Objects.requireNonNull(value, "value == null");
    if (invalidName(name)) throw new ErrnoException("setenv", OsConstants.EINVAL);
    synchronized (LOCK) {
      Libc.call("setenv", name, value, overwrite ? 1 : 0);
    }
  }

  static void unsetenv(String name) throws ErrnoException {
    Objects.requireNonNull(name, "name == null");
    if (invalidName(name)) throw new ErrnoException("unsetenv", OsConstants.EINVAL);
    synchronized (LOCK) {
      Libc.call("unsetenv", name);
    }
  }

  static String[] environ() {
    synchronized (LOCK) {
      MemorySegment envp = environPointer();
      if (envp.address() == 0) return new String[0];
      MemorySegment table = envp.reinterpret(Long.MAX_VALUE);
      List<String> out = new ArrayList<>();
      for (long i = 0; ; i++) {
        MemorySegment entry = table.getAtIndex(ValueLayout.ADDRESS, i);
        if (entry.address() == 0) break;
        out.add(entry.reinterpret(Long.MAX_VALUE).getString(0));
      }
      return out.toArray(new String[0]);
    }
  }

  private static boolean invalidName(String name) {
    return name.isEmpty() || name.indexOf('=') >= 0 || name.indexOf('\0') >= 0;
  }

  private static MemorySegment environPointer() {
    if (!HostOs.MAC) return ENVIRON.get(ValueLayout.ADDRESS, 0);
    try {
      MemorySegment slot = (MemorySegment) NS_GET_ENVIRON.invokeExact();
      return slot.address() == 0 ? MemorySegment.NULL
          : slot.reinterpret(ValueLayout.ADDRESS.byteSize()).get(ValueLayout.ADDRESS, 0);
    } catch (RuntimeException | Error e) {
      throw e;
    } catch (Throwable e) {
      throw new IllegalStateException(e);
    }
  }
}
