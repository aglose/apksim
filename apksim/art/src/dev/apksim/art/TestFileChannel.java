package dev.apksim.art;

import java.io.Closeable;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.MappedByteBuffer;
import java.nio.channels.*;
import java.util.Collections;
import java.util.Set;
import java.util.WeakHashMap;

/** A stream's view of a Test Storage file. Never give the guest the underlying channel, even
 * through a fluent method or FileLock.channel(). Duplicates share the position and lock table. */
final class TestFileChannel extends FileChannel {
  static final class File {
    final boolean read, write;
    final Set<FileLock> locks = Collections.newSetFromMap(new WeakHashMap<>());
    File(boolean read, boolean write) { this.read = read; this.write = write; }
  }

  private final Descriptors.Fd fd;
  private final Closeable stream;
  private final boolean input;

  TestFileChannel(Descriptors.Fd fd, Closeable stream, boolean input) {
    this.fd = fd;
    this.stream = stream; // keeps the adopting ParcelFileDescriptor alive
    this.input = input;
  }

  private FileChannel open() throws ClosedChannelException {
    if (!isOpen() || fd.closed || !fd.host.isOpen()) throw new ClosedChannelException();
    return fd.host;
  }

  private FileChannel access(boolean write) throws IOException {
    FileChannel host = open();
    if (write && (input || !fd.testFile.write)) throw new NonWritableChannelException();
    if (!write && (!input || !fd.testFile.read)) throw new NonReadableChannelException();
    return host;
  }

  @Override public int read(ByteBuffer dst) throws IOException { return access(false).read(dst); }
  @Override public int read(ByteBuffer dst, long at) throws IOException { return access(false).read(dst, at); }
  @Override public long read(ByteBuffer[] dst, int off, int len) throws IOException { return access(false).read(dst, off, len); }
  @Override public int write(ByteBuffer src) throws IOException { return access(true).write(src); }
  @Override public int write(ByteBuffer src, long at) throws IOException { return access(true).write(src, at); }
  @Override public long write(ByteBuffer[] src, int off, int len) throws IOException { return access(true).write(src, off, len); }
  @Override public long position() throws IOException { return open().position(); }
  @Override public FileChannel position(long at) throws IOException { open().position(at); return this; }
  @Override public long size() throws IOException { return open().size(); }
  @Override public FileChannel truncate(long size) throws IOException { access(true).truncate(size); return this; }
  @Override public void force(boolean metaData) throws IOException { open().force(metaData); }

  @Override public long transferTo(long at, long count, WritableByteChannel target) throws IOException {
    return access(false).transferTo(at, count, target);
  }
  @Override public long transferFrom(ReadableByteChannel source, long at, long count) throws IOException {
    return access(true).transferFrom(source, at, count);
  }

  @Override public MappedByteBuffer map(MapMode mode, long at, long size) throws IOException {
    access(false);
    if (mode != MapMode.READ_ONLY) throw new NonWritableChannelException();
    if (at < 0 || size < 0 || size > Integer.MAX_VALUE) throw new IllegalArgumentException();
    if (at > size() - size) throw new IOException("mapping extends past end of file");
    return GuestChannel.snapshot(this, mode, at, size);
  }

  // As with guest files, lock only within the guest. A test must not take a host OS lock.
  @Override public FileLock lock(long at, long length, boolean shared) throws IOException {
    return tryLock(at, length, shared);
  }

  @Override public FileLock tryLock(long at, long length, boolean shared) throws IOException {
    synchronized (fd.testFile) {
      access(!shared);
      for (FileLock held : fd.testFile.locks) if (held.overlaps(at, length)) throw new OverlappingFileLockException();
      FileLock lock = new FileLock(this, at, length, shared) {
        @Override public boolean isValid() {
          synchronized (fd.testFile) { return isOpen() && fd.testFile.locks.contains(this); }
        }
        @Override public void release() throws IOException {
          synchronized (fd.testFile) { open(); fd.testFile.locks.remove(this); }
        }
      };
      fd.testFile.locks.add(lock);
      return lock;
    }
  }

  @Override protected void implCloseChannel() throws IOException {
    synchronized (fd.testFile) { fd.testFile.locks.removeIf(lock -> lock.channel() == this); }
    if (!fd.closed) stream.close();
  }
}
