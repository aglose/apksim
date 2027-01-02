package dev.apksim.art;

import dev.apksim.video.ContainerReader;
import java.io.IOException;
import java.nio.ByteBuffer;

/** A dup of a guest file descriptor or a guest MediaDataSource, never a host path. */
final class MediaSamples {
  private GuestFiles.Cursor cursor;
  private Object source;
  private ContainerReader reader;

  ContainerReader reader() { return reader; }

  private void open(Vm vm, Vm.Obj fd, long offset, long length, Object data) throws IOException {
    if (reader != null) throw new IllegalStateException("A data source is already open");
    if (data != null) {
      long size = (long) vm.call(data, "getSize", "()J");
      if (size < 0 || size > GuestFiles.LIMIT) throw new IOException("Invalid media source length");
      reader = new ContainerReader(new ContainerReader.Input() {
        public long length() { return size; }
        public int read(long pos, byte[] bytes, int start, int count) throws IOException {
          if (pos < 0 || pos >= size) return -1;
          count = (int) Math.min(size - pos, count);
          int n = (int) vm.call(data, "readAt", "(J[BII)I", pos, bytes, start, count);
          if (n > count) throw new IOException("MediaDataSource returned too many bytes");
          return n;
        }
      });
      source = data;
      return;
    }
    if (fd == null || !(fd.data instanceof GuestFiles.Cursor original) || !original.read || offset < 0 || length < 0)
      throw new IOException("Invalid media descriptor or range");
    synchronized (vm.storage) { cursor = vm.storage.new Cursor(original); }
    try {
      long size = Math.min(cursor.size() - offset, length);
      if (size <= 0) throw new IOException("Empty media source");
      reader = new ContainerReader(new ContainerReader.Input() {
        public long length() { return size; }
        public int read(long pos, byte[] bytes, int start, int count) throws IOException {
          if (pos < 0 || pos >= size) return -1;
          return cursor.read(offset + pos, bytes, start, (int) Math.min(count, size - pos));
        }
      });
    } finally {
      if (reader == null) { cursor.close(); cursor = null; }
    }
  }

  static Object call(Vm vm, String key, Object[] a) {
    Vm.Obj self = (Vm.Obj) a[0];
    synchronized (self) {
      if (self.data == null) self.data = new MediaSamples();
      MediaSamples media = (MediaSamples) self.data;
      try { return media.invoke(vm, key.substring(0, key.indexOf('(')), a); }
      catch (IOException | IllegalArgumentException | IllegalStateException | java.nio.ReadOnlyBufferException e) { throw new Vm.Thrown(e); }
    }
  }

  private Object invoke(Vm vm, String name, Object[] a) throws IOException {
    switch (name) {
      case "open" -> { open(vm, (Vm.Obj) a[1], (long) a[2], (long) a[4], a[6]); return null; }
      case "release" -> {
        reader = null;
        if (cursor != null) { cursor.close(); cursor = null; }
        Object old = source;
        source = null;
        if (old != null) vm.call(old, "close", "()V");
        return null;
      }
      case "metadata" -> { return reader == null ? null : reader.metadata((int) a[1]); }
      case "frameIndex" -> { return reader == null ? -1 : reader.frameIndex((long) a[1], (int) a[3]); }
      case "frames" -> {
        if (reader == null) throw new IllegalStateException("No media source");
        return reader.frames((int) a[1], (int) a[2], (int[]) a[3]);
      }
      case "getTrackCount" -> { return reader == null ? 0 : reader.count(); }
      case "getTrackFormat" -> {
        if (reader == null) throw new IllegalArgumentException("No tracks");
        var fields = reader.format((int) a[1]);
        Object format = vm.construct("Landroid/media/MediaFormat;", "()V");
        fields.forEach((k, v) -> {
          if (v instanceof String) vm.call(format, "setString", "(Ljava/lang/String;Ljava/lang/String;)V", k, v);
          else if (v instanceof Integer) vm.call(format, "setInteger", "(Ljava/lang/String;I)V", k, v);
          else if (v instanceof Long) vm.call(format, "setLong", "(Ljava/lang/String;J)V", k, v);
          else vm.call(format, "setByteBuffer", "(Ljava/lang/String;Ljava/nio/ByteBuffer;)V", k, v);
        });
        return format;
      }
      case "selectTrack", "unselectTrack" -> {
        if (reader == null) throw new IllegalArgumentException("No tracks");
        reader.select((int) a[1], name.equals("selectTrack"));
        return null;
      }
      case "seekTo" -> { if (reader != null) reader.seek((long) a[1], (int) a[3]); return null; }
      case "advance" -> { return reader != null && reader.advance() ? 1 : 0; }
      case "getSampleTrackIndex" -> { return reader == null ? -1 : reader.current(); }
      case "getSampleTime" -> { return reader == null ? -1L : reader.time(); }
      case "getSampleFlags" -> { return reader == null ? -1 : reader.flags(); }
      case "getSampleSize" -> {
        try { return reader == null ? -1L : reader.size(); } catch (IOException truncated) { return -1L; }
      }
      case "readSampleData" -> {
        try { return reader == null ? -1 : reader.read((ByteBuffer) a[1], (int) a[2]); } catch (IOException truncated) { return -1; }
      }
      default -> throw new UnsupportedOperationException("MediaExtractor." + name);
    }
  }
}
