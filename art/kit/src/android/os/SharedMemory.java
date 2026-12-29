package android.os;

import android.system.ErrnoException;
import android.system.OsConstants;
import java.io.Closeable;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.util.Collections;
import java.util.IdentityHashMap;
import java.util.Objects;
import java.util.Set;

/** Memory that parts of the app share, backed by a guest descriptor so Parcel, getFdDup and Os.mmap share one region. */
public final class SharedMemory implements Parcelable, Closeable {
  private static final Set<ByteBuffer> MAPPED = Collections.synchronizedSet(Collections.newSetFromMap(new IdentityHashMap<>()));
  private ParcelFileDescriptor pfd;

  private static native ParcelFileDescriptor createFd(int size);
  private static native boolean isSharedFd(ParcelFileDescriptor fd);
  private static native byte[] bytesFd(ParcelFileDescriptor fd);
  private static native int protectFd(ParcelFileDescriptor fd);
  private static native boolean setProtectFd(ParcelFileDescriptor fd, int prot);

  private SharedMemory(ParcelFileDescriptor pfd) { this.pfd = pfd; }

  public static SharedMemory create(String name, int size) throws ErrnoException {
    if (size <= 0) throw new IllegalArgumentException("Size must be greater than zero");
    return new SharedMemory(createFd(size));
  }

  public static SharedMemory fromFileDescriptor(ParcelFileDescriptor fd) {
    Objects.requireNonNull(fd);
    if (!isSharedFd(fd)) throw new IllegalArgumentException("FileDescriptor is not a SharedMemory");
    return new SharedMemory(fd);
  }

  private ParcelFileDescriptor open() {
    if (pfd == null) throw new IllegalStateException("Shared memory is closed");
    return pfd;
  }

  /** @hide */
  public ParcelFileDescriptor getFdDup() throws IOException { return open().dup(); }

  public boolean setProtect(int prot) {
    ParcelFileDescriptor fd = open();
    if ((prot & ~7) != 0) throw new IllegalArgumentException("Invalid prot value");
    return setProtectFd(fd, prot);
  }

  public int getSize() {
    byte[] bytes = bytesFd(open());
    return bytes == null ? 0 : bytes.length;
  }

  public ByteBuffer mapReadWrite() throws ErrnoException { return map(OsConstants.PROT_READ | OsConstants.PROT_WRITE, 0, getSize()); }
  public ByteBuffer mapReadOnly() throws ErrnoException { return map(OsConstants.PROT_READ, 0, getSize()); }

  public ByteBuffer map(int prot, int offset, int length) throws ErrnoException {
    ParcelFileDescriptor fd = open();
    if ((prot & ~7) != 0) throw new IllegalArgumentException("Invalid prot value");
    byte[] bytes = bytesFd(fd);
    if (bytes == null) throw new IllegalStateException("Shared memory is closed");
    if (offset < 0 || length <= 0 || offset + length > bytes.length) throw new IllegalArgumentException("Invalid offset or length");
    if ((prot & ~protectFd(fd)) != 0) throw new ErrnoException("mmap", OsConstants.EPERM);
    ByteBuffer view = ByteBuffer.wrap(bytes, offset, length).slice();
    if ((prot & OsConstants.PROT_WRITE) == 0) view = view.asReadOnlyBuffer();
    MAPPED.add(view);
    return view;
  }

  public static void unmap(ByteBuffer buffer) { if (!MAPPED.remove(buffer)) throw new IllegalArgumentException("ByteBuffer wasn't created by #map(int, int, int)"); }

  @Override public void close() {
    ParcelFileDescriptor closing = pfd;
    pfd = null;
    if (closing != null) {
      try { closing.close(); } catch (IOException ignored) {}
    }
  }

  @Override public int describeContents() { return CONTENTS_FILE_DESCRIPTOR; }
  @Override public void writeToParcel(Parcel dest, int flags) { open().writeToParcel(dest, flags); }

  public static final Parcelable.Creator<SharedMemory> CREATOR = new Parcelable.Creator<>() {
    @Override public SharedMemory createFromParcel(Parcel in) {
      return new SharedMemory(ParcelFileDescriptor.CREATOR.createFromParcel(in));
    }
    @Override public SharedMemory[] newArray(int size) { return new SharedMemory[size]; }
  };
}
