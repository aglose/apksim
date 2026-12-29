package dev.apksim.art;

import dev.apksim.video.ContainerWriter;
import java.io.IOException;

/** Seek within a duplicated, writable guest descriptor without changing its owner's position. */
final class MediaOutput implements ContainerWriter.Output {
  private final GuestFiles.Cursor file;
  private int at;

  private MediaOutput(Vm vm, Vm.Obj fd) throws IOException {
    if (!(fd.data instanceof GuestFiles.Cursor original) || !original.write || original.status.enabled)
      throw new IOException("A writable, seekable media descriptor is required");
    synchronized (vm.storage) { file = vm.storage.new Cursor(original, false); }
  }

  private int position(long size) throws IOException {
    if (size < 0 || size > GuestFiles.LIMIT) throw new IOException("Media file is too large");
    return (int) size;
  }
  public void setLength(long size) throws IOException { file.resize(position(size)); }
  public void seek(long pos) throws IOException { at = position(pos); }
  public void write(byte[] bytes) throws IOException {
    int end = position((long) at + bytes.length);
    file.write(at, bytes, 0, bytes.length);
    at = end;
  }
  public void close() { file.close(); }

  static Object call(Vm vm, String key, Object[] a) {
    Vm.Obj self = (Vm.Obj) a[0];
    ContainerWriter writer = (ContainerWriter) self.data;
    try {
      switch (key.substring(0, key.indexOf('('))) {
        case "open" -> self.data = new ContainerWriter(new MediaOutput(vm, (Vm.Obj) a[1]), (int) a[2] == 2);
        case "track" -> {
          Object[] buffers = (Object[]) a[4];
          byte[][] csd = new byte[buffers.length][];
          for (int i = 0; i < buffers.length; i++) csd[i] = (byte[]) buffers[i];
          return writer.add((String) a[1], (int) a[2], (int) a[3], csd);
        }
        case "begin" -> writer.start((int) a[1], (String) a[2]);
        case "sample" -> writer.write((int) a[1], (byte[]) a[2], (long) a[3], (int) a[5]);
        case "finish" -> writer.stop();
        case "dispose" -> { if (writer != null) writer.close(); self.data = null; }
        default -> throw new UnsupportedOperationException("MediaMuxer." + key);
      }
      return null;
    } catch (IOException e) {
      throw new Vm.Thrown(writer == null ? e : new IllegalStateException("MediaMuxer." + key, e));
    } catch (IllegalArgumentException | IllegalStateException e) { throw new Vm.Thrown(e); }
  }
}
