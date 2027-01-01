package android.util;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.IOException;
import java.util.Arrays;

public class AtomicFile {
  private final File base, next;
  public AtomicFile(File base) { this.base = base; next = new File(base.getPath() + ".new"); }
  public File getBaseFile() { return base; }
  public void delete() { base.delete(); next.delete(); }
  public FileOutputStream startWrite() throws IOException {
    try { return new FileOutputStream(next); }
    catch (FileNotFoundException e) {
      File parent = next.getParentFile();
      if (parent == null || !parent.mkdirs()) throw new IOException("Failed to create directory for " + next);
      return new FileOutputStream(next);
    }
  }
  public void finishWrite(FileOutputStream out) {
    if (out == null) return;
    close(out);
    if (!next.renameTo(base)) Log.e("AtomicFile", "Failed to rename " + next + " to " + base);
  }
  public void failWrite(FileOutputStream out) {
    if (out == null) return;
    close(out);
    if (!next.delete()) Log.e("AtomicFile", "Failed to delete new file " + next);
  }
  private static void close(FileOutputStream out) {
    try { out.close(); } catch (IOException e) { Log.e("AtomicFile", "Failed to close file output stream", e); }
  }
  public FileInputStream openRead() throws FileNotFoundException {
    if (next.exists()) next.delete(); // A write that never finished.
    return new FileInputStream(base);
  }
  public long getLastModifiedTime() { return base.lastModified(); }
  public byte[] readFully() throws IOException {
    try (FileInputStream in = openRead()) {
      byte[] data = new byte[Math.max(1, in.available())];
      int n = 0;
      for (int read; (read = in.read(data, n, data.length - n)) > 0;) {
        n += read;
        if (n == data.length) data = Arrays.copyOf(data, n + Math.max(1, in.available()));
      }
      return Arrays.copyOf(data, n);
    }
  }
}
