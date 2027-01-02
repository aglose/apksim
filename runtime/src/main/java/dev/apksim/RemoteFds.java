package dev.apksim;

import android.os.Parcel;
import android.os.ParcelFileDescriptor;
import java.io.File;
import java.io.FileDescriptor;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.lang.foreign.Arena;
import java.lang.foreign.FunctionDescriptor;
import java.lang.foreign.Linker;
import java.lang.foreign.MemorySegment;
import java.lang.foreign.ValueLayout;
import java.lang.invoke.MethodHandle;
import java.lang.reflect.Field;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Collections;
import java.util.Map;
import java.util.WeakHashMap;
import java.util.concurrent.atomic.AtomicInteger;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowParcelFileDescriptor;

/**
 * ParcelFileDescriptors across apps (docs/multi-app.md phase 4): what the binder driver does when a Parcel with a file
 * descriptor goes to another process, which gets a descriptor of its own for the same open file.
 *
 * <p>Robolectric's ParcelFileDescriptor writes a number into the Parcel that only its own process can turn back into a
 * file (its "files in transit"), and that number cannot be told apart from any other int. So a running instance's
 * ParcelFileDescriptor (the shadow below, which SimRunner adds outside test runs) marks the int it writes with
 * where the file is: its path, the mode it was opened in and its offset. When {@link RemoteBinders} sends a marked
 * int, the other app opens the file again by that path at that offset and puts it in its own files in transit under
 * a number of its own, so Robolectric's ParcelFileDescriptor.CREATOR there reads a working descriptor. Inside one app
 * nothing changes: the int keeps its number.
 *
 * <p>Reopening by path rather than handing over the descriptor itself (SCM_RIGHTS) works because every app's sandbox may
 * read the others' files (the launcher's sandbox limits writes to the state folder, which holds every app's data), and
 * because a pipe made beside other apps is a file too (LocalSockets' createPipe). What differs from a device: the two
 * apps' offsets move apart after the hand-over, and without a registered {@link DescriptorTransport} that has a channel
 * for the peer, a file deleted while open (a temporary file unlinked at once) or a ParcelFileDescriptor made from a bare
 * FileDescriptor (fromFd, adoptFd, dup(FileDescriptor)) cannot be reopened by path and is refused at encoding (when a
 * channel is present, {@link RemoteBinders} sends the live transit descriptor out-of-band instead). A bare
 * Parcel.writeFileDescriptor is not carried.
 */
final class RemoteFds {
  /** Where a marked int's file is. */
  record Ref(String path, String mode, long position) {}

  /** A file that cannot cross (closed): refused when it would go to another app, not before. */
  private static final Ref UNREADABLE = new Ref(null, null, 0);

  /** An open file deleted from disk while open: refused unless a {@link DescriptorTransport} carries it. */
  static final Ref UNLINKED = new Ref(null, null, 0);

  /**
   * One made from a bare descriptor. Close the duplicate put in transit for a reader here
   * ({@link #send}) even when refusing to send it.
   */
  static final Ref NONE = new Ref(null, null, 0);

  /** The files this app opened for another app's descriptors, by path: their descriptors may be handed on again. */
  private static final Map<RandomAccessFile, Ref> opened = Collections.synchronizedMap(new WeakHashMap<>());

  private static Field file, origFile, origMode, transit, nextFileId, fdNumber, closed, listener, handler;

  private RemoteFds() {}

  private static synchronized void reflect() throws ReflectiveOperationException {
    if (fdNumber != null) return;
    Class<?> s = ShadowParcelFileDescriptor.class;
    file = field(s, "file");
    origFile = field(s, "origFile");
    origMode = field(s, "origMode");
    transit = field(s, "filesInTransitById");
    nextFileId = field(s, "NEXT_FILE_ID");
    closed = field(s, "closed");
    listener = field(s, "onCloseListener");
    handler = field(s, "handler");
    fdNumber = field(FileDescriptor.class, "fd");
  }

  private static Field field(Class<?> c, String name) throws NoSuchFieldException {
    Field f = c.getDeclaredField(name);
    f.setAccessible(true);
    return f;
  }

  @SuppressWarnings("unchecked")
  private static Map<Integer, RandomAccessFile> transit() throws ReflectiveOperationException {
    reflect();
    return (Map<Integer, RandomAccessFile>) transit.get(null);
  }

  /** Running instances only (SimRunner adds it outside test runs): marks the int writeToParcel writes. */
  @Implements(ParcelFileDescriptor.class)
  public static class ShadowSharedParcelFileDescriptor extends LocalSockets.ShadowSimParcelFileDescriptor {
    @Implementation
    @Override
    protected void writeToParcel(Parcel out, int flags) {
      int at = out.dataPosition();
      Ref ref;
      try {
        ref = describe(this);
      } catch (Throwable e) {
        ref = UNREADABLE;  // fine in this app; refused if it goes to another
      }
      super.writeToParcel(out, flags);
      if (ref != null) ShadowSimParcel.buffer(out).mark(at, ref);
    }
  }

  private static Ref describe(ShadowParcelFileDescriptor s) throws ReflectiveOperationException, IOException {
    reflect();
    if (closed.getBoolean(s)) return UNREADABLE;
    RandomAccessFile f = (RandomAccessFile) file.get(s);
    if (f == null) return fromDescriptor(s) ? NONE : null;
    if (fdNumber.getInt(f.getFD()) < 0) return UNREADABLE;
    File orig = (File) origFile.get(s);
    Ref from = opened.get(f);
    if (orig == null && from != null) return new Ref(from.path(), from.mode(), f.getFilePointer());
    String path;
    if (orig != null) {
      path = orig.getAbsolutePath();
    } else {
      try {
        path = pathOf(f.getFD());
      } catch (IOException e) {
        return UNLINKED;
      }
    }
    String mode;
    if (orig != null) {
      int m = origMode.getInt(s);
      mode = (m & ParcelFileDescriptor.MODE_CREATE) == 0
          && (m & ParcelFileDescriptor.MODE_READ_WRITE) == ParcelFileDescriptor.MODE_READ_ONLY ? "r" : "rw";
    } else {
      mode = Files.isWritable(Path.of(path)) ? "rw" : "r";
    }
    return new Ref(path, mode, f.getFilePointer());
  }

  // ---------------------------------------------------------------- Robolectric's private state, for LocalSockets' shadow

  static boolean closed(ShadowParcelFileDescriptor s) {
    try {
      reflect();
      return closed.getBoolean(s);
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException(e);
    }
  }

  /** Whether Robolectric opened the file: it has none for a ParcelFileDescriptor made from a descriptor or its number. */
  static boolean hasFile(ShadowParcelFileDescriptor s) {
    try {
      reflect();
      return file.get(s) != null;
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException(e);
    }
  }

  /** Whether it was made from a descriptor or its number, and so has no file for Robolectric's Parcels. */
  static boolean fromDescriptor(ShadowParcelFileDescriptor s) {
    return !hasFile(s) && !closed(s);
  }

  /** Each write needs its own duplicate. Another thread may send the same descriptor before either call transacts. */
  static int send(ShadowParcelFileDescriptor s, FileDescriptor fd) throws IOException {
    try {
      reflect();
      RandomAccessFile copy = copy((RandomAccessFile) file.get(s), fd);
      int id = ((AtomicInteger) nextFileId.get(null)).incrementAndGet();
      transit().put(id, copy);
      return id;
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException(e);
    }
  }

  /** A file of its own for [fd], which is [f]'s or, when that is null, a bare one. */
  private static RandomAccessFile copy(RandomAccessFile f, FileDescriptor fd) throws IOException {
    RandomAccessFile copy = Descriptors.dupAsFile(fd);
    Ref from = f == null ? null : opened.get(f);
    if (from != null) opened.put(copy, from);
    return copy;
  }

  /** A pipe of the host's, its reading end first. */
  static ParcelFileDescriptor[] pipe() throws IOException {
    try {
      FileDescriptor[] ends = OsFiles.pipe2(android.system.OsConstants.O_CLOEXEC);
      return new ParcelFileDescriptor[] {new ParcelFileDescriptor(ends[0]), new ParcelFileDescriptor(ends[1])};
    } catch (android.system.ErrnoException e) {
      throw e.rethrowAsIOException();
    }
  }

  /** A duplicate of one that has a file, which can go into a Parcel and to another app as [s] can. */
  static ParcelFileDescriptor dup(ShadowParcelFileDescriptor s) throws IOException {
    try {
      reflect();
      RandomAccessFile f = (RandomAccessFile) file.get(s);
      RandomAccessFile copy = copy(f, f.getFD());
      ParcelFileDescriptor out = new ParcelFileDescriptor(new FileDescriptor());  // as Robolectric's open makes one
      ShadowParcelFileDescriptor o = org.robolectric.shadow.api.Shadow.extract(out);
      file.set(o, copy);
      origFile.set(o, origFile.get(s));
      origMode.setInt(o, origMode.getInt(s));
      return out;
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException(e);
    }
  }

  /** Has the close tell [l] on [h]'s thread. */
  static void tell(ShadowParcelFileDescriptor s, android.os.Handler h, ParcelFileDescriptor.OnCloseListener l) {
    try {
      reflect();
      handler.set(s, h);
      listener.set(s, l);
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException(e);
    }
  }

  /** What the close listener is told at the close, which Robolectric makes null (no error). */
  static void closesWith(ShadowParcelFileDescriptor s, IOException error) {
    try {
      reflect();
      ParcelFileDescriptor.OnCloseListener l = (ParcelFileDescriptor.OnCloseListener) listener.get(s);
      if (l != null) listener.set(s, (ParcelFileDescriptor.OnCloseListener) none -> l.onClose(error));
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException(e);
    }
  }

  /**
   * Discarded Parcel data, or encoded for another app (including a refusal). If CREATOR already
   * claimed the duplicate it is no longer in transit and belongs to that reader.
   */
  static void sent(int id) {
    try {
      RandomAccessFile f = transit().remove(id);
      if (f != null) f.close();
    } catch (ReflectiveOperationException | IOException ignored) {
      // Left open: it goes with the app.
    }
  }

  /** The OS file descriptor number of a live transit duplicate, or -1 if absent or closed. */
  static int fdOfTransit(int id) throws IOException {
    try {
      reflect();
      RandomAccessFile f = transit().get(id);
      if (f == null) return -1;
      return fdNumber.getInt(f.getFD());
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException(e);
    }
  }

  /** Takes ownership of a raw OS file descriptor received out-of-band and places a duplicate in transit. */
  static int adopt(int rawFd) throws IOException {
    FileDescriptor raw = Descriptors.owning(rawFd);
    try {
      reflect();
      RandomAccessFile copy = Descriptors.dupAsFile(raw);
      int id = ((AtomicInteger) nextFileId.get(null)).incrementAndGet();
      transit().put(id, copy);
      return id;
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException(e);
    } finally {
      Descriptors.close(raw);
    }
  }

  /** In the receiving app: opens a file another app passed and returns the number Robolectric's CREATOR reads here. */
  static int open(String path, String mode, long position) throws IOException {
    if (!Files.exists(Path.of(path))) throw new IOException("the file another app passed is gone: " + path);
    RandomAccessFile f = new RandomAccessFile(path, mode);
    try {
      f.seek(position);
      reflect();
      int id = ((AtomicInteger) nextFileId.get(null)).incrementAndGet();
      opened.put(f, new Ref(path, mode, 0));
      transit().put(id, f);
      return id;
    } catch (ReflectiveOperationException | IOException | RuntimeException e) {
      f.close();
      throw e instanceof IOException io ? io : new IOException(e);
    }
  }

  // ---------------------------------------------------------------- a descriptor's path

  private static MethodHandle fcntl;

  /** The path of the file an open descriptor reads: /proc on Linux, fcntl(F_GETPATH) on macOS. */
  static String pathOf(FileDescriptor fd) throws IOException, ReflectiveOperationException {
    reflect();
    int n = fdNumber.getInt(fd);
    if (n < 0) throw new IOException("a closed descriptor");
    if (!HostOs.MAC) {  // a Mac's /proc is the app's view (devicepaths.c), with device paths
      String p = Files.readSymbolicLink(Path.of("/proc/self/fd/" + n)).toString();
      if (p.endsWith(" (deleted)") || !p.startsWith("/")) throw new IOException("not a file another app can open: " + p);
      return p;
    }
    synchronized (RemoteFds.class) {
      if (fcntl == null) {
        Linker l = Linker.nativeLinker();
        fcntl = l.downcallHandle(l.defaultLookup().find("fcntl").orElseThrow(),
            FunctionDescriptor.of(ValueLayout.JAVA_INT, ValueLayout.JAVA_INT, ValueLayout.JAVA_INT, ValueLayout.ADDRESS),
            Linker.Option.firstVariadicArg(2));
      }
    }
    try (Arena a = Arena.ofConfined()) {
      MemorySegment buf = a.allocate(1024);  // MAXPATHLEN
      int r = (int) fcntl.invokeExact(n, 50 /* F_GETPATH */, buf);
      if (r == -1) throw new IOException("fcntl(F_GETPATH) failed for descriptor " + n);
      return buf.getString(0);
    } catch (IOException e) {
      throw e;
    } catch (Throwable e) {
      throw new IOException(e);
    }
  }
}
