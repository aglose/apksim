package dev.apksim.art;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.MappedByteBuffer;
import java.nio.channels.*;
import java.util.List;

/** FileChannel over an open guest file. The library's own channel, stream and lock code works with it. */
final class GuestChannel extends FileChannel {
  private final GuestFiles.Cursor file;
  private final boolean readable;

  GuestChannel(GuestFiles.Cursor file, boolean readable) { this.file = file; this.readable = readable; }

  static final class Lock extends FileLock {
    private boolean released;
    Lock(GuestChannel channel, long position, long size, boolean shared) { super(channel, position, size, shared); }
    @Override public boolean isValid() { return !released && ((GuestChannel) channel()).file.locks().contains(this); }
    @Override public void release() throws IOException {
      if (!channel().isOpen()) throw new ClosedChannelException();
      synchronized (((GuestChannel) channel()).file.lock()) {
        released = true;
        ((GuestChannel) channel()).file.locks().remove(this);
      }
    }
  }

  private void check(boolean write) throws IOException {
    if (!isOpen() || !file.open()) throw new ClosedChannelException();
    if (write && !file.write) throw new NonWritableChannelException();
    if (!write && !readable) throw new NonReadableChannelException();
  }

  private static long offset(long position) {
    if (position < 0) throw new IllegalArgumentException("negative position");
    return position;
  }

  @Override public int read(ByteBuffer dst, long position) throws IOException {
    check(false);
    byte[] bytes = new byte[Math.min(dst.remaining(), 1 << 16)];
    int total = 0;
    while (dst.hasRemaining()) {
      int count = file.read(offset(position + total), bytes, 0, Math.min(bytes.length, dst.remaining()));
      if (count < 0) return total == 0 ? -1 : total;
      dst.put(bytes, 0, count);
      total += count;
    }
    return total;
  }

  @Override public int write(ByteBuffer src, long position) throws IOException {
    check(true);
    byte[] bytes = new byte[src.remaining()];
    src.get(bytes);
    file.write(offset(position), bytes, 0, bytes.length);
    return bytes.length;
  }

  @Override public int read(ByteBuffer dst) throws IOException {
    synchronized (file.lock()) {
      int count = read(dst, file.place[0]);
      if (count > 0) file.place[0] += count;
      return count;
    }
  }

  @Override public int write(ByteBuffer src) throws IOException {
    synchronized (file.lock()) {
      check(true);
      byte[] bytes = new byte[src.remaining()];
      src.get(bytes);
      file.output.write(bytes);
      return bytes.length;
    }
  }

  @Override public long read(ByteBuffer[] dsts, int offset, int length) throws IOException {
    long total = 0;
    for (ByteBuffer dst : List.of(dsts).subList(offset, offset + length)) {
      int count = read(dst);
      if (count < 0) return total == 0 ? -1 : total;
      total += count;
      if (dst.hasRemaining()) break;
    }
    return total;
  }

  @Override public long write(ByteBuffer[] srcs, int offset, int length) throws IOException {
    long total = 0;
    for (ByteBuffer src : List.of(srcs).subList(offset, offset + length)) total += write(src);
    return total;
  }

  @Override public long position() throws IOException { open(); return file.place[0]; }
  @Override public FileChannel position(long next) throws IOException { open(); file.place[0] = offset(next); return this; }
  @Override public long size() throws IOException { open(); return file.size(); }
  private void open() throws IOException { if (!isOpen() || !file.open()) throw new ClosedChannelException(); }

  @Override public FileChannel truncate(long size) throws IOException {
    check(true);
    if (size < 0) throw new IllegalArgumentException("negative size");
    if (size < file.size()) file.resize(size);
    if (file.place[0] > size) file.place[0] = size;
    return this;
  }

  @Override public void force(boolean metaData) throws IOException { open(); } // written through already

  @Override public long transferTo(long position, long count, WritableByteChannel target) throws IOException {
    check(false);
    long total = 0;
    ByteBuffer buffer = ByteBuffer.allocate(1 << 16);
    while (total < count) {
      buffer.clear().limit((int) Math.min(buffer.capacity(), count - total));
      if (read(buffer, position + total) <= 0) break;
      buffer.flip();
      while (buffer.hasRemaining()) total += target.write(buffer);
    }
    return total;
  }

  @Override public long transferFrom(ReadableByteChannel src, long position, long count) throws IOException {
    check(true);
    if (position > file.size()) return 0;
    long total = 0;
    ByteBuffer buffer = ByteBuffer.allocate(1 << 16);
    while (total < count) {
      buffer.clear().limit((int) Math.min(buffer.capacity(), count - total));
      if (src.read(buffer) <= 0) break;
      buffer.flip();
      total += write(buffer, position + total);
    }
    return total;
  }

  /**
   * A snapshot in a host temporary file, since only the JDK can create a MappedByteBuffer. Fine for the usual
   * read-only assets and models. Writing through a shared mapping would not reach the guest file.
   */
  @Override public MappedByteBuffer map(MapMode mode, long position, long size) throws IOException {
    if (mode == MapMode.READ_WRITE) throw new UnsupportedOperationException("FileChannel.map READ_WRITE");
    check(false);
    if (size > Integer.MAX_VALUE) throw new IllegalArgumentException("Size exceeds Integer.MAX_VALUE");
    return snapshot(this, mode, position, size);
  }

  static MappedByteBuffer snapshot(FileChannel source, MapMode mode, long position, long size) throws IOException {
    java.nio.file.Path temp = java.nio.file.Files.createTempFile("apksim-art-", ".map");
    try (FileChannel copy = FileChannel.open(temp, java.nio.file.StandardOpenOption.READ, java.nio.file.StandardOpenOption.WRITE)) {
      source.transferTo(position, size, copy);
      if (copy.size() < size) throw new IOException("Channel not open for writing - cannot extend file to required size");
      return copy.map(mode, 0, size);
    } finally {
      // Windows refuses to delete a mapped file, so it goes when the process ends.
      if (!temp.toFile().delete()) temp.toFile().deleteOnExit();
    }
  }

  @Override public FileLock lock(long position, long size, boolean shared) throws IOException { return tryLock(position, size, shared); }

  // No other process exists. Within one, Android and the JDK both refuse an overlapping lock.
  @Override public FileLock tryLock(long position, long size, boolean shared) throws IOException {
    synchronized (file.lock()) {
      check(!shared);
      for (FileLock held : file.locks()) if (held.overlaps(position, size)) throw new OverlappingFileLockException();
      Lock lock = new Lock(this, position, size, shared);
      file.locks().add(lock);
      return lock;
    }
  }

  @Override protected void implCloseChannel() { file.close(); }
}
