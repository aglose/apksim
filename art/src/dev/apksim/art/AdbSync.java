package dev.apksim.art;

import java.io.*;
import java.nio.ByteBuffer;
import java.util.UUID;
import static java.nio.ByteOrder.LITTLE_ENDIAN;
import static java.nio.charset.StandardCharsets.UTF_8;

/** The v1 adb sync service. All paths are guest keys, never host paths. */
final class AdbSync {
  private static final int MAX = 64 << 10;
  private static final String TMP = "/data/local/tmp", PERFETTO = "/data/misc/perfetto-traces", ROOT = "/data/user/0/adb";
  // A separate map keeps adb's staging area out of the app's view, its file observers and saved slots.
  private final GuestFiles scratch;
  private volatile Vm vm;
  AdbSync(Vm vm) {
    this.vm = vm;
    scratch = new GuestFiles(vm, "adb");
  }

  void attach(Vm next) { this.vm = next; }

  // Release spilled files on shutdown, even if the VM is retained. Parents follow their children.
  void close() {
    synchronized (scratch) {
      var paths = new java.util.ArrayList<String>();
      paths.add(ROOT);
      for (int i = 0; i < paths.size(); i++) {
        String parent = paths.get(i);
        String[] children = scratch.children(parent);
        if (children != null) for (String name : children) paths.add(parent + "/" + name);
      }
      for (int i = paths.size() - 1; i > 0; i--) scratch.remove(paths.get(i));
    }
  }

  record Location(GuestFiles files, String path) {
    GuestFiles.Info info() { return files.info(path); }
    InputStream open() throws IOException { return files.open(path); }
    OutputStream create() throws IOException { return files.create(path); }
    String[] children() { return files.children(path); }
    boolean mkdir(boolean parents) { return files.create(path, true, parents); }
    boolean remove() { return files.remove(path); }
  }

  static Location resolve(Vm vm, String raw, AdbSync transport) throws IOException {
    if (raw.length() > 1024 || raw.indexOf(0) >= 0) throw new IOException("invalid path");
    String path = raw.replaceAll("/+", "/");
    if (path.endsWith("/")) path = path.substring(0, path.length() - 1);
    for (String part : path.split("/"))
      if (part.equals("..") || part.equals(".")) throw new IOException("invalid path component");
    if (path.equals("/sdcard") || path.startsWith("/sdcard/")
        || path.equals("/storage/emulated/0") || path.startsWith("/storage/emulated/0/"))
      return new Location(vm.storage, path);
    if (transport != null && (path.equals(TMP) || path.startsWith(TMP + "/")))
      return new Location(transport.scratch, ROOT + path.substring(TMP.length()));
    if (transport != null && (path.equals(PERFETTO) || path.startsWith(PERFETTO + "/")))
      return new Location(transport.scratch, ROOT + "/perfetto-traces" + path.substring(PERFETTO.length()));
    throw new IOException("path outside adb storage");
  }

  private static byte[] message(String id, int... fields) {
    ByteBuffer buf = ByteBuffer.allocate(4 + fields.length * 4).order(LITTLE_ENDIAN);
    buf.put(id.getBytes(UTF_8));
    for (int field : fields) buf.putInt(field);
    return buf.array();
  }

  private static int mode(GuestFiles.Info info) { return (info.folder() ? 0040000 : 0100000) | info.mode(); }
  private static int time(GuestFiles.Info info) { return (int) (info.modified() / 1000); }
  private static String id(DataInputStream in) throws IOException {
    byte[] id = new byte[4];
    in.readFully(id);
    return new String(id, UTF_8);
  }

  void serve(InputStream input, OutputStream out) throws IOException {
    DataInputStream in = new DataInputStream(input);
    byte[] bytes = new byte[MAX];
    try {
      while (true) {
        String cmd = id(in);
        int length = Integer.reverseBytes(in.readInt());
        if (cmd.equals("QUIT")) return;
        if (length < 0 || length > 1024) throw new IOException("invalid sync path length");
        in.readFully(bytes, 0, length);
        String arg = UTF_8.newDecoder().decode(ByteBuffer.wrap(bytes, 0, length)).toString();
        int comma = cmd.equals("SEND") ? arg.lastIndexOf(',') : -1;
        if (comma >= 0 && !arg.substring(comma + 1).matches("[0-9]+")) throw new IOException("invalid sync mode");
        Location location = resolve(vm, comma == -1 ? arg : arg.substring(0, comma), this);
        GuestFiles files = location.files;
        String path = location.path;
        switch (cmd) {
          case "STAT" -> {
            GuestFiles.Info info = location.info();
            out.write(info == null ? message("STAT", 0, 0, 0)
                : message("STAT", mode(info), (int) info.size(), time(info)));
          }
          case "LIST" -> {
            String[] names = location.children();
            if (names == null) throw new IOException("not a directory");
            for (String name : names) {
              GuestFiles.Info info = files.info(path + "/" + name);
              if (info == null) continue;
              byte[] encoded = name.getBytes(UTF_8);
              out.write(message("DENT", mode(info), (int) info.size(), time(info), encoded.length));
              out.write(encoded);
            }
            out.write(message("DONE", 0, 0, 0, 0));
          }
          case "RECV" -> {
            try (InputStream from = location.open()) {
              int n;
              while ((n = from.readNBytes(bytes, 0, bytes.length)) > 0) {
                out.write(message("DATA", n));
                out.write(bytes, 0, n);
              }
            }
            out.write(message("DONE", 0));
          }
          case "SEND" -> {
            if (!files.mayWrite(path)) throw new IOException("read-only path");
            for (int i = path.indexOf('/', 1); i >= 0; i = path.indexOf('/', i + 1)) {
              String dir = path.substring(0, i);
              if (files.info(dir) == null && !files.create(dir, true)) throw new IOException("cannot create directory");
            }
            // Interrupted or malformed pushes leave the old contents intact.
            String tmp = path.substring(0, path.lastIndexOf('/') + 1) + "." + UUID.randomUUID() + ".adbpush";
            if (!files.create(tmp, false)) throw new IOException("cannot create temporary file");
            try {
              try (OutputStream file = files.create(tmp)) {
                while (true) {
                  String key = id(in);
                  int n = Integer.reverseBytes(in.readInt());
                  if (key.equals("DONE")) {
                    files.modified(tmp, Integer.toUnsignedLong(n) * 1000);
                    break;
                  }
                  if (!key.equals("DATA") || n < 0 || n > MAX) throw new IOException("invalid sync block");
                  in.readFully(bytes, 0, n);
                  file.write(bytes, 0, n);
                }
              }
              if (!files.move(tmp, path)) throw new IOException("cannot replace destination");
              if (files == vm.storage) files.setAttr(path, "apksim.pushed", new byte[]{1});
            } finally { files.remove(tmp); }
            out.write(message("OKAY", 0));
          }
          default -> throw new IOException("unknown sync request");
        }
      }
    } catch (EOFException ignored) { // client disconnected
    } catch (IOException failure) {
      byte[] error = String.valueOf(failure.getMessage()).getBytes(UTF_8);
      out.write(message("FAIL", error.length));
      out.write(error);
    }
  }
}
