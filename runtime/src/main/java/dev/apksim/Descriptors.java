package dev.apksim;

import java.io.FileDescriptor;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.lang.foreign.FunctionDescriptor;
import java.lang.foreign.Linker;
import java.lang.foreign.ValueLayout;
import java.lang.invoke.MethodHandle;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.nio.channels.FileChannel;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowIoUtils;

/**
 * An open descriptor's file, its number and who closes it, for code outside this package too (the media stand-ins open
 * the file again for themselves).
 *
 * <p>On a device java.io.FileDescriptor has ART's own methods for the number and its owner (getInt$, setInt$, release$,
 * getOwnerId$, setOwnerId$, isSocket$), which the JDK's class lacks. Robolectric stands in for the first three where
 * framework code calls them; code that calls another ends in a NoSuchMethodError, so each framework method that does
 * and can run here has a shadow (scripts/stub-census.java fails for the next one). The owner is what the JDK has for it:
 * a FileDescriptor whose number the JDK closes, with the object or explicitly, has a cleanup, and one that merely names
 * a number (Parcel.readFileDescriptor) has none.
 */
public final class Descriptors {
  private Descriptors() {}

  private static final Field FD;
  private static final Field CLEANUP;
  private static final Method SET;
  private static final Method CLOSE;
  private static final Method REGISTER;

  static {
    try {
      FD = FileDescriptor.class.getDeclaredField("fd");
      FD.setAccessible(true);
      CLEANUP = FileDescriptor.class.getDeclaredField("cleanup");
      CLEANUP.setAccessible(true);
      SET = FileDescriptor.class.getDeclaredMethod("set", int.class);
      SET.setAccessible(true);
      CLOSE = FileDescriptor.class.getDeclaredMethod("close");
      CLOSE.setAccessible(true);
      REGISTER = Class.forName("java.io.FileCleanable").getDeclaredMethod("register", FileDescriptor.class);
      REGISTER.setAccessible(true);
    } catch (ReflectiveOperationException e) {
      throw new ExceptionInInitializerError(e);
    }
  }

  /** The path of the file [fd] has open; IOException when it has none (closed, unlinked, a pipe). */
  public static String path(FileDescriptor fd) throws IOException {
    try {
      String p = RemoteFds.pathOf(fd);
      if (!java.nio.file.Files.isRegularFile(java.nio.file.Path.of(p))) throw new IOException("not a file: " + p);
      return p;
    } catch (ReflectiveOperationException e) {
      throw new IOException(e);
    }
  }

  /** The descriptor's number, -1 when closed or taken. */
  static int number(FileDescriptor fd) {
    try {
      return FD.getInt(fd);
    } catch (IllegalAccessException e) {
      throw new IllegalStateException(e);
    }
  }

  /**
   * The descriptor's number, which is the caller's to close from here on: [fd] names nothing any more, and neither
   * closing it (or the stream it came from) nor collecting it closes the file. -1 when it was closed already.
   */
  static int take(FileDescriptor fd) {
    synchronized (fd) {
      int n = number(fd);
      set(fd, -1);  // drops the JDK's cleanup with the number
      return n;
    }
  }

  /** {@link #take}, with [fd] left owning a duplicate: for a file something else will still read through it. */
  static int takeLeavingCopy(FileDescriptor fd) throws IOException {
    synchronized (fd) {
      int copy = dup(number(fd));
      int n = take(fd);
      own(fd, copy);
      return n;
    }
  }

  /** A FileDescriptor that owns the number: closed with {@link #closeOwned}, or when nothing refers to it. */
  static FileDescriptor owning(int number) {
    FileDescriptor fd = new FileDescriptor();
    if (number >= 0) own(fd, number);
    return fd;
  }

  private static void own(FileDescriptor fd, int number) {
    set(fd, number);
    try {
      REGISTER.invoke(null, fd);
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException(e);
    }
  }

  private static void set(FileDescriptor fd, int number) {
    try {
      SET.invoke(fd, number);
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException(e);
    }
  }

  /** Closes the file if [fd] owns its number; false when it only names it. */
  static boolean closeOwned(FileDescriptor fd) {
    if (fd == null) return false;
    synchronized (fd) {  // as the JDK's own close and set do: a number is closed once
      try {
        if (!fd.valid() || CLEANUP.get(fd) == null) return false;
        CLOSE.invoke(fd);  // not by a stream of our own: a stream over fd may be closing it right now
      } catch (java.lang.reflect.InvocationTargetException ignored) {
        // An IOException: closed all the same, as close(2) does, and the framework ignores it here too.
      } catch (IllegalAccessException e) {
        throw new IllegalStateException(e);
      }
      return true;
    }
  }

  /** {@link #dup(int)} of what [fd] has open; IOException when it is closed. */
  static int dup(FileDescriptor fd) throws IOException {
    synchronized (fd) {  // not closed, and its number not another file's, meanwhile
      return dup(number(fd));
    }
  }

  /** {@link #dup(FileDescriptor)} as a RandomAccessFile, which has no constructor for a descriptor: one opened on nothing gets it. */
  static java.io.RandomAccessFile dupAsFile(FileDescriptor fd) throws IOException {
    java.io.RandomAccessFile f = new java.io.RandomAccessFile("/dev/null", "rw");
    closeOwned(f.getFD());
    own(f.getFD(), dup(fd));
    return f;
  }

  /** Channels over the app's own [fd], for one call. */
  static FileChannel reads(FileDescriptor fd) {
    return uninterruptible(new FileInputStream(fd).getChannel());
  }

  static FileChannel writes(FileDescriptor fd) {
    return uninterruptible(new FileOutputStream(fd).getChannel());
  }

  private static Method uninterruptible;

  /** [ch], which would close its file when its thread is interrupted: a system call goes on, and the descriptor is the app's. */
  static FileChannel uninterruptible(FileChannel ch) {
    try {
      if (uninterruptible == null) {
        Method m = Class.forName("sun.nio.ch.FileChannelImpl").getMethod("setUninterruptible");
        m.setAccessible(true);
        uninterruptible = m;
      }
      uninterruptible.invoke(ch);
      return ch;
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException(e);
    }
  }

  private static MethodHandle fcntl;

  /** A new number for the same open file, sharing its offset. */
  static int dup(int number) throws IOException {
    boolean mac = System.getProperty("os.name").startsWith("Mac");
    int copy;
    try {
      synchronized (Descriptors.class) {
        if (fcntl == null) {
          Linker l = Linker.nativeLinker();
          fcntl = l.downcallHandle(l.defaultLookup().find("fcntl").orElseThrow(),
              FunctionDescriptor.of(ValueLayout.JAVA_INT, ValueLayout.JAVA_INT, ValueLayout.JAVA_INT, ValueLayout.JAVA_INT),
              Linker.Option.firstVariadicArg(2));
        }
      }
      copy = (int) fcntl.invokeExact(number, mac ? 67 : 1030 /* F_DUPFD_CLOEXEC */, 0);
    } catch (Throwable e) {
      throw new IOException(e);
    }
    if (copy < 0) throw new IOException("fcntl(F_DUPFD_CLOEXEC) failed for descriptor " + number);
    return copy;
  }

  /** IoUtils.acquireRawFd asks ART who owns the descriptor (getOwnerId$, fdsan's tag); here nobody is tagged. */
  @Implements(className = "libcore.io.IoUtils", isInAndroidSdk = false)
  public static class ShadowSimIoUtils extends ShadowIoUtils {
    @Implementation
    protected static int acquireRawFd(FileDescriptor fd) {
      return take(fd);
    }
  }
}
