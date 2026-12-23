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
 * ParcelFileDescriptor (the shadow below, which SimRunner adds outside test runs) marks the Parcel item it writes with
 * where the file is: its path, the mode it was opened in and its offset. When {@link RemoteBinders} sends a marked
 * item, the other app opens the file again by that path at that offset and puts it in its own files in transit under
 * a number of its own, so Robolectric's ParcelFileDescriptor.CREATOR there reads a working descriptor. Inside one app
 * nothing changes: the item keeps its number.
 *
 * <p>Reopening by path rather than handing over the descriptor itself (SCM_RIGHTS) works because every app's sandbox may
 * read the others' files (the launcher's sandbox limits writes to the state folder, which holds every app's data), and
 * because Robolectric's pipes are files too. What differs from a device: the two apps' offsets move apart after the
 * hand-over, and a file deleted while open (a temporary file unlinked at once) cannot be reopened, so it is refused.
 * A ParcelFileDescriptor made from a bare FileDescriptor (fromFd, adoptFd, dup(FileDescriptor)) is not carried either: the
 * other app gets one that cannot be read. A bare Parcel.writeFileDescriptor is not carried.
 */
final class RemoteFds {
  /** Where a marked item's file is, and whether the writer closed its own descriptor (PARCELABLE_WRITE_RETURN_VALUE). */
  record Ref(String path, String mode, long position, boolean returned) {}

  /** A file that cannot cross (deleted while open, closed): refused when it would go to another app, not before. */
  private static final Ref UNREADABLE = new Ref(null, null, 0, false);

  /**
   * One made from a bare descriptor: the other app is given no file, and the duplicate put in transit for a reader here
   * ({@link #send}) is closed once the item was sent.
   */
  static final Ref NONE = new Ref(null, null, 0, true);

  /** Marked Parcel items (ShadowParcel's FakeEncodedItem, which compares by identity) and their files. */
  private static final Map<Object, Ref> marked = Collections.synchronizedMap(new WeakHashMap<>());
  /** The files this app opened for another app's descriptors, by path: their descriptors may be handed on again. */
  private static final Map<RandomAccessFile, Ref> opened = Collections.synchronizedMap(new WeakHashMap<>());
  /**
   * The numbers of descriptors sent to another app as arguments: the other app opened its own, so when the sender
   * closes its descriptor, the file is closed rather than kept in transit for a reader here that will never come.
   */
  private static final java.util.Set<Integer> sentAway = java.util.concurrent.ConcurrentHashMap.newKeySet();

  private static Field file, origFile, origMode, lazyFileId, transit, nextFileId, fdNumber, pledged, closed, listener, handler;

  private RemoteFds() {}

  private static synchronized void reflect() throws ReflectiveOperationException {
    if (fdNumber != null) return;
    Class<?> s = ShadowParcelFileDescriptor.class;
    file = field(s, "file");
    origFile = field(s, "origFile");
    origMode = field(s, "origMode");
    lazyFileId = field(s, "lazyFileId");
    transit = field(s, "filesInTransitById");
    nextFileId = field(s, "NEXT_FILE_ID");
    pledged = field(s, "fileIdPledgedOnClose");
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

  /** Running instances only (SimRunner adds it outside test runs): marks the item writeToParcel writes. */
  @Implements(ParcelFileDescriptor.class)
  public static class ShadowSharedParcelFileDescriptor extends LocalSockets.ShadowSimParcelFileDescriptor {
    @Implementation
    @Override
    protected void writeToParcel(Parcel out, int flags) {
      int at = out.dataPosition();
      Ref ref;
      try {
        ref = describe(this, (flags & android.os.Parcelable.PARCELABLE_WRITE_RETURN_VALUE) != 0);
      } catch (Throwable e) {
        ref = UNREADABLE;  // fine in this app; refused if it goes to another
      }
      super.writeToParcel(out, flags);
      if (ref != null) RemoteBinders.mark(out, at, ref);
    }

    @Implementation
    @Override
    protected void close() throws IOException {
      try {
        reflect();
        int id = pledged.getInt(this);
        if (id != 0 && sentAway.remove(id)) pledged.setInt(this, 0);  // closes the file itself (see sentAway)
      } catch (ReflectiveOperationException ignored) {
        // Kept in transit, as Robolectric does.
      }
      super.close();
    }
  }

  private static Ref describe(ShadowParcelFileDescriptor s, boolean returned) throws ReflectiveOperationException, IOException {
    reflect();
    RandomAccessFile f = (RandomAccessFile) file.get(s);
    if (f == null) {
      int lazy = lazyFileId.getInt(s);
      if (lazy != 0) f = transit().get(lazy);  // read from a Parcel and not opened yet: its file waits in transit
    }
    if (f == null) return fromDescriptor(s) ? NONE : null;
    File orig = (File) origFile.get(s);
    Ref from = opened.get(f);
    if (orig == null && from != null) return new Ref(from.path(), from.mode(), f.getFilePointer(), returned);
    String path = orig != null ? orig.getAbsolutePath() : pathOf(f.getFD());
    String mode;
    if (orig != null) {
      int m = origMode.getInt(s);
      mode = (m & ParcelFileDescriptor.MODE_CREATE) == 0
          && (m & ParcelFileDescriptor.MODE_READ_WRITE) == ParcelFileDescriptor.MODE_READ_ONLY ? "r" : "rw";
    } else {
      mode = Files.isWritable(Path.of(path)) ? "rw" : "r";
    }
    return new Ref(path, mode, f.getFilePointer(), returned);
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
    try {
      return !hasFile(s) && !closed(s) && lazyFileId.getInt(s) == 0;
    } catch (IllegalAccessException e) {
      throw new IllegalStateException(e);
    }
  }

  /** Puts a duplicate of [fd] in transit for the reader of the number answered: [last], if it was not read yet. */
  static int send(FileDescriptor fd, int last) throws IOException {
    try {
      if (last != 0 && transit().containsKey(last)) return last;
      RandomAccessFile copy = Descriptors.dupAsFile(fd);
      int id = ((AtomicInteger) nextFileId.get(null)).incrementAndGet();
      transit().put(id, copy);
      return id;
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException(e);
    }
  }

  /** A duplicate of one that has a file, which can go into a Parcel and to another app as [s] can. */
  static ParcelFileDescriptor dup(ShadowParcelFileDescriptor s) throws IOException {
    try {
      reflect();
      RandomAccessFile f = (RandomAccessFile) file.get(s);
      RandomAccessFile copy = Descriptors.dupAsFile(f.getFD());
      ParcelFileDescriptor out = new ParcelFileDescriptor(new FileDescriptor());  // as Robolectric's open makes one
      ShadowParcelFileDescriptor o = org.robolectric.shadow.api.Shadow.extract(out);
      file.set(o, copy);
      origFile.set(o, origFile.get(s));
      origMode.setInt(o, origMode.getInt(s));
      Ref from = opened.get(f);
      if (from != null) opened.put(copy, from);
      return out;
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException(e);
    }
  }

  /** Whether a Parcel holds this one's file, which moves to its reader when this one is closed. */
  static boolean inParcel(ShadowParcelFileDescriptor s) {
    try {
      reflect();
      return pledged.getInt(s) != 0 && file.get(s) != null;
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

  /** The item's file, if it is a marked one. */
  static Ref marked(Object item) {
    return marked.get(item);
  }

  static void mark(Object item, Ref ref) {
    marked.put(item, ref);
  }

  /**
   * After a marked item went to another app. An argument's descriptor is closed for real when its sender closes it
   * (sentAway). A descriptor its writer closed as a return value (an AIDL method's
   * returned ParcelFileDescriptor) was waiting in transit for a reader here that will never come, so it is closed, as
   * a device's binder driver closes the sender's descriptor once the other process has its own.
   */
  static void sent(Ref ref, Object value) {
    if (!(value instanceof Integer id)) return;
    if (!ref.returned()) {
      sentAway.add(id);
      return;
    }
    try {
      RandomAccessFile f = transit().remove(id);
      if (f != null) f.close();
    } catch (ReflectiveOperationException | IOException ignored) {
      // Left open: it goes with the app.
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
      opened.put(f, new Ref(path, mode, 0, false));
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
