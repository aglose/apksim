package dev.apksim.art;

import dev.apksim.DataSeeds;
import dev.apksim.SdcardSeeds;
import java.io.*;
import java.nio.channels.Channels;
import java.nio.channels.FileChannel;
import java.nio.channels.FileLock;
import java.nio.file.*;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.zip.CRC32C;
import java.util.zip.CheckedInputStream;
import java.util.zip.CheckedOutputStream;

import static java.nio.file.LinkOption.NOFOLLOW_LINKS;
import static java.nio.file.StandardOpenOption.*;

/** An opt-in ART slot is one atomically replaced image, never a directory tree supplied by the guest.
 * Take it before application startup. Close after guest threads stop and before database file cleanup. */
final class DataSlot implements AutoCloseable {
  private static final int MAGIC = 0x41525401, WITH_SETTINGS = 0x41525402;
  static final int MAX_SETTINGS = 4096, MAX_SETTING_BYTES = 4 << 20;
  private static final Set<Path> claimed = new HashSet<>();
  private Vm vm;
  private final Path path;
  private final FileLock lock;
  private boolean closed;

  private DataSlot(Vm vm, Path path, FileLock lock) {
    this.vm = vm;
    this.path = path;
    this.lock = lock;
  }

  private static Path directory(Path parent, String child) throws IOException {
    Path path = parent.resolve(child);
    try { Files.createDirectory(path); } catch (FileAlreadyExistsException exists) {
      if (!Files.isDirectory(path, NOFOLLOW_LINKS) || !path.toRealPath().equals(path))
        throw new IOException("invalid ART data slot directory " + path);
    }
    return path;
  }

  static DataSlot open(Vm vm, String slots, boolean fresh) throws IOException {
    if (slots.equals("instance") || !slots.matches("[a-z][a-z0-9]{0,15}"))
      throw new IllegalArgumentException("bad --data-slots name: " + slots);
    String pkg = vm.framework.context.pkg;
    if (!pkg.matches("[a-zA-Z0-9_]+(?:[.][a-zA-Z0-9_]+)*")) throw new IOException("invalid package for ART data slot");
    String state = System.getProperty("apksim.state");
    if (state == null || state.isBlank()) throw new IOException("--data-slots needs the launcher state directory");
    Path root = Files.createDirectories(Path.of(state)).toRealPath();
    Path folder = directory(directory(directory(root, "cache"), "art-data"), "pkg-" + pkg);
    for (int i = 0; i < 1024; i++) {
      String name = slots + "-" + i;
      Path path = folder.resolve(name + ".bin");
      // Reopening and closing the lock file in this JVM could drop a process-wide lock.
      synchronized (claimed) { if (!claimed.add(path)) continue; }
      boolean taken = false;
      FileChannel channel = null;
      try {
        Path marker = folder.resolve(name + ".lock");
        regular(marker);
        channel = FileChannel.open(marker, CREATE, WRITE, NOFOLLOW_LINKS);
        FileLock lock = channel.tryLock();
        if (lock == null) continue;
        DataSlot slot = new DataSlot(vm, path, lock);
        if (regular(path)) {
          if (fresh) Files.delete(path);
          else slot.restore();
        }
        vm.framework.context.preferenceFiles = true;
        taken = true;
        return slot;
      } finally {
        if (!taken) {
          try { if (channel != null) channel.close(); }
          finally { synchronized (claimed) { claimed.remove(path); } }
        }
      }
    }
    throw new IOException("no free ART data slot");
  }

  private static boolean regular(Path path) throws IOException {
    if (Files.notExists(path, NOFOLLOW_LINKS)) return false;
    if (!Files.isRegularFile(path, NOFOLLOW_LINKS)) throw new IOException("invalid ART slot file " + path);
    return true;
  }

  private void restore() throws IOException {
    try (InputStream in = new BufferedInputStream(Files.newInputStream(path, READ, NOFOLLOW_LINKS))) { read(vm, in); }
  }

  /** The image that save() or copy() wrote. */
  static void read(Vm vm, InputStream image) throws IOException {
    CRC32C checksum = new CRC32C();
    try (DataInputStream in = new DataInputStream(new CheckedInputStream(image, checksum))) {
      int format = in.readInt();
      if (format != MAGIC && format != WITH_SETTINGS) throw new IOException("unknown ART data slot format");
      vm.storage.restore(in);
      var settings = new java.util.HashMap<String, String>();
      if (format == WITH_SETTINGS) {
        int count = in.readInt(), remaining = MAX_SETTING_BYTES;
        if (count < 0 || count > MAX_SETTINGS) throw new IOException("invalid ART slot settings count");
        for (int i = 0; i < count; i++) {
          String key = in.readUTF();
          int length = in.readInt();
          remaining -= key.length();
          if (length < 0 || length > remaining) throw new IOException("invalid ART slot setting");
          remaining -= length;
          byte[] bytes = new byte[length];
          in.readFully(bytes);
          if (settings.put(key, new String(bytes, java.nio.charset.StandardCharsets.UTF_8)) != null)
            throw new IOException("duplicate ART slot setting");
        }
      }
      long expected = checksum.getValue();
      if (in.readLong() != expected || in.read() != -1) throw new IOException("corrupt ART data slot");
      DeviceSettings.restore(vm, settings);
    }
  }

  private void save() throws IOException {
    // The Mac sandbox grants the named slots only, including while an image is being written.
    Path tmp = Files.createTempFile(path.getParent(), path.getFileName() + "-", ".tmp");
    try {
      try (FileChannel file = FileChannel.open(tmp, WRITE, NOFOLLOW_LINKS);
           OutputStream out = new BufferedOutputStream(Channels.newOutputStream(file))) {
        write(vm, out, null);
        file.force(true);
      }
      // An open channel can read an unlinked database even after shutdown removed
      // its WAL. Publish only if cleanup has not started, atomically with that check.
      synchronized (vm.framework.database) {
        vm.framework.database.checkActive();
        Files.move(tmp, path, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
      }
    } finally {
      Files.deleteIfExists(tmp);
    }
  }

  /** copies: see GuestFiles.save. */
  private static void write(Vm vm, OutputStream image, java.util.Map<Path, Path> copies) throws IOException {
    CRC32C checksum = new CRC32C();
    DataOutputStream out = new DataOutputStream(new CheckedOutputStream(image, checksum));
    var settings = DeviceSettings.persistent(vm);
    // Keep the original image format for slots without saved settings.
    out.writeInt(settings.isEmpty() ? MAGIC : WITH_SETTINGS);
    vm.storage.save(out, copies);
    if (!settings.isEmpty()) {
      if (settings.size() > MAX_SETTINGS) throw new IOException("too many ART slot settings");
      out.writeInt(settings.size());
      int remaining = MAX_SETTING_BYTES;
      for (var entry : settings.entrySet()) {
        byte[] bytes = entry.getValue().getBytes(java.nio.charset.StandardCharsets.UTF_8);
        remaining -= entry.getKey().length();
        if (bytes.length > remaining) throw new IOException("ART slot settings too large");
        remaining -= bytes.length;
        out.writeUTF(entry.getKey());
        out.writeInt(bytes.length);
        out.write(bytes);
      }
    }
    out.writeLong(checksum.getValue());
    out.flush();
  }

  /** The image of an app that goes on: its databases are open, so each is copied first, as of one commit. */
  static void copy(Vm vm, OutputStream out) throws IOException {
    Path folder = Files.createTempDirectory("apksim-data-");
    var copies = new java.util.HashMap<Path, Path>();
    try {
      for (Path host : vm.storage.databaseFiles()) {
        Path to = folder.resolve(copies.size() + ".db");
        Database.copy(vm.storage, host, to);
        copies.put(host, to);
      }
      write(vm, out, copies);
    } finally {
      try (var files = Files.list(folder)) { for (Path file : files.toList()) Files.deleteIfExists(file); }
      Files.deleteIfExists(folder);
    }
  }

  /** Keep the exact slot reserved until the next guest has restored it. */
  void park() throws IOException {
    try {
      if (vm.processes != null) vm.processes.beforeSave();
      vm.framework.database.closeConnections();
      save();
    } finally {
      // Never retry a failed checkpoint after the guest has removed its SQLite files.
      vm = null;
    }
  }

  void resume(Vm next) throws IOException {
    vm = next;
    try { restore(); }
    catch (Throwable failure) { vm = null; throw failure; }
    vm.framework.context.preferenceFiles = true;
  }

  /** Release the reservation without touching guest files, including after a failed shutdown. */
  synchronized void release() throws IOException {
    if (closed) return;
    closed = true;
    vm = null;
    try { lock.channel().close(); }
    finally { synchronized (claimed) { claimed.remove(path); } }
  }

  @Override public synchronized void close() throws IOException {
    if (closed) return;
    try { if (vm != null) park(); }
    finally { release(); }
  }

  /** Use the default engine's path validation, decoding and shared limits. Paths here are guest-only. */
  static void seed(Vm vm, List<String> data, List<String> sdcard) throws IOException {
    if (data.size() + sdcard.size() > SdcardSeeds.COUNT_MAX) throw new IOException("too many file seeds");
    var internal = data.stream().map(DataSeeds::parse).toList();
    var external = sdcard.stream().map(SdcardSeeds::parse).toList();
    int size = 0;
    for (var file : internal) size += file.bytes().length;
    for (var file : external) size += file.bytes().length;
    if (size > SdcardSeeds.TOTAL_MAX) throw new IOException("file seeds exceed 72 KB in all");
    String base = "/data/user/0/" + vm.framework.context.pkg + "/";
    for (var file : internal) inside(vm, "--data-file", base, file.path());
    for (var file : external) inside(vm, "--sdcard-file", "/storage/emulated/0/", file.path());
    for (var file : internal) {
      for (String stale : DataSeeds.stale(file.path())) vm.storage.remove(base + stale);
      write(vm, base + file.path(), file.bytes());
      if (file.path().startsWith("shared_prefs/")) vm.framework.context.preferenceFiles = true;
    }
    for (var file : external) {
      String target = "/storage/emulated/0/" + file.path();
      write(vm, target, file.bytes());
      vm.storage.setAttr(target, "apksim.pushed", new byte[]{1});
    }
  }

  /** Never through a link that the app left in its slot, as on the default engine. */
  private static void inside(Vm vm, String option, String base, String path) throws IOException {
    for (int end = 0; end >= 0;) {
      end = path.indexOf('/', end + 1);
      if (vm.storage.readlink(base + (end < 0 ? path : path.substring(0, end))) != null)
        throw new IOException(option + " " + path + ": leads through a symbolic link");
    }
  }

  private static void write(Vm vm, String path, byte[] bytes) throws IOException {
    vm.storage.directory(path.substring(0, path.lastIndexOf('/')));
    try (OutputStream out = vm.storage.create(path)) { out.write(bytes); }
  }
}
