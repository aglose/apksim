package dev.apksim.art;

import java.io.FileNotFoundException;
import java.io.IOException;
import java.io.UncheckedIOException;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.Consumer;

/**
 * The app's files for its other processes. The default process keeps them ({@link GuestFiles}), and another asks it for
 * each look, read and write, so both see one state of a file. An open file there is a number here, so it stays the same
 * file when its name goes. SQLite databases are host files that each process's library opens itself.
 */
final class ProcessFiles {
  private static final int INFO = 1, LIST = 2, MAKE = 3, DELETE = 4, RENAME = 5, MODE = 6, TIME = 7, OPEN = 8, STAT = 9,
      READ = 10, WRITE = 11, RESIZE = 12, CLOSE = 13, DATABASE = 14;
  private static final int DONE = 0, NOT_FOUND = 1, FAILED = 2;
  /** The most bytes in one call, far below what a frame may hold. */
  private static final int CHUNK = 1 << 20;

  private record Open(GuestFiles.Cursor cursor, int pid) {}

  private final Vm vm;
  private final ArtProcesses processes;
  private final Map<Integer, Open> open = new ConcurrentHashMap<>();
  private final AtomicInteger numbers = new AtomicInteger();

  ProcessFiles(Vm vm, ArtProcesses processes) { this.vm = vm; this.processes = processes; }

  // ---------------------------------------------------------------- asked by another process

  private Parcels ask(int op, Consumer<Parcels> write) throws IOException {
    Parcels reply = processes.askFiles(p -> { p.writeInt(op); write.accept(p); });
    int status = reply.readInt();
    if (status == DONE) return reply;
    String message = reply.readString();
    throw status == NOT_FOUND ? new FileNotFoundException(message) : new IOException(message);
  }

  private Parcels askPath(int op, String path, Consumer<Parcels> write) {
    try { return ask(op, p -> { p.writeString(path); write.accept(p); }); }
    catch (IOException e) { throw new UncheckedIOException(e); }
  }

  private static GuestFiles.Info readInfo(Parcels p) {
    return p.readInt() == 0 ? null : new GuestFiles.Info(p.readInt() != 0, p.readLong(), p.readLong(), p.readLong(), p.readLong(), p.readInt(), p.readInt() != 0);
  }

  GuestFiles.Info info(String path) { return readInfo(askPath(INFO, path, p -> {})); }
  String[] list(String path) { return askPath(LIST, path, p -> {}).readStrings(vm); }
  boolean make(String path, boolean folder, boolean parents) {
    return askPath(MAKE, path, p -> { p.writeInt(folder ? 1 : 0); p.writeInt(parents ? 1 : 0); }).readInt() != 0;
  }
  boolean delete(String path) { return askPath(DELETE, path, p -> {}).readInt() != 0; }
  boolean rename(String from, String to) { return askPath(RENAME, from, p -> p.writeString(to)).readInt() != 0; }
  boolean mode(String path, int mode) { return askPath(MODE, path, p -> p.writeInt(mode)).readInt() != 0; }
  boolean modified(String path, long time) { return askPath(TIME, path, p -> p.writeLong(time)).readInt() != 0; }
  Path database(String path, boolean create) {
    String host = askPath(DATABASE, path, p -> p.writeInt(create ? 1 : 0)).readString();
    return host == null ? null : Path.of(host);
  }

  int open(String path, boolean write, boolean truncate) throws IOException {
    return ask(OPEN, p -> { p.writeString(path); p.writeInt((write ? 1 : 0) | (truncate ? 2 : 0)); }).readInt();
  }
  GuestFiles.Info stat(int file) throws IOException { return readInfo(ask(STAT, p -> p.writeInt(file))); }
  /** At most CHUNK bytes, as a read may give fewer than it is asked for. -1 at the end. */
  int read(int file, long at, byte[] to, int off, int len) throws IOException {
    byte[] got = ask(READ, p -> { p.writeInt(file); p.writeLong(at); p.writeInt(Math.min(len, CHUNK)); }).readRawBytes();
    if (got == null) return -1;
    System.arraycopy(got, 0, to, off, got.length);
    return got.length;
  }
  long write(int file, long at, byte[] from, int off, int len, boolean append) throws IOException {
    long end = at;
    for (int done = 0; done < len; done += CHUNK) {
      int start = done, count = Math.min(CHUNK, len - done);
      end = ask(WRITE, p -> {
        p.writeInt(file);
        p.writeLong(append ? -1 : at + start); // F_SETFL can change append after OPEN
        p.writeRawBytes(Arrays.copyOfRange(from, off + start, off + start + count));
      }).readLong();
    }
    return end;
  }
  void resize(int file, long size) throws IOException { ask(RESIZE, p -> { p.writeInt(file); p.writeLong(size); }); }
  void close(int file) {
    try { ask(CLOSE, p -> p.writeInt(file)); }
    catch (IOException ignored) {} // It has no buffer to lose.
  }

  // ---------------------------------------------------------------- answered by the default process

  void serve(Parcels data, Parcels reply, int pid) {
    int start = reply.position();
    reply.writeInt(DONE);
    try {
      answer(data, reply, pid);
    } catch (IOException e) {
      fail(reply, start, e);
    } catch (Vm.Thrown e) {
      if (e.value instanceof IOException io) fail(reply, start, io);
      else throw e;
    }
  }

  private static void fail(Parcels reply, int start, IOException e) {
    reply.setPosition(start);
    reply.writeInt(e instanceof FileNotFoundException ? NOT_FOUND : FAILED);
    reply.writeString(e.getMessage());
  }

  private GuestFiles.Cursor cursor(int file) throws IOException {
    Open o = open.get(file);
    if (o == null) throw new IOException("Stream Closed");
    return o.cursor;
  }

  private static void writeInfo(Parcels p, GuestFiles.Info i) {
    p.writeInt(i == null ? 0 : 1);
    if (i == null) return;
    p.writeInt(i.folder() ? 1 : 0);
    p.writeLong(i.size());
    p.writeLong(i.modified());
    p.writeLong(i.created());
    p.writeLong(i.id());
    p.writeInt(i.mode());
    p.writeInt(i.own() ? 1 : 0);
  }

  private void answer(Parcels in, Parcels out, int pid) throws IOException {
    GuestFiles files = vm.storage;
    int op = in.readInt();
    switch (op) {
      case INFO -> writeInfo(out, files.info(in.readString()));
      case LIST -> out.writeStrings(files.children(in.readString()));
      case MAKE -> out.writeInt(files.create(in.readString(), in.readInt() != 0, in.readInt() != 0) ? 1 : 0);
      case DELETE -> out.writeInt(files.remove(in.readString()) ? 1 : 0);
      case RENAME -> out.writeInt(files.move(in.readString(), in.readString()) ? 1 : 0);
      case MODE -> out.writeInt(files.mode(in.readString(), in.readInt()) ? 1 : 0);
      case TIME -> out.writeInt(files.modified(in.readString(), in.readLong()) ? 1 : 0);
      case DATABASE -> {
        Path host = files.database(in.readString(), in.readInt() != 0);
        out.writeString(host == null ? null : host.toString());
      }
      case OPEN -> {
        String path = in.readString();
        int how = in.readInt();
        int number = numbers.incrementAndGet();
        open.put(number, new Open(files.cursor(path, (how & 1) != 0, false, (how & 2) != 0), pid));
        out.writeInt(number);
      }
      case STAT -> writeInfo(out, files.info(cursor(in.readInt())));
      case READ -> {
        GuestFiles.Cursor c = cursor(in.readInt());
        long at = in.readLong();
        byte[] to = new byte[Math.min(in.readInt(), CHUNK)];
        int count = c.read(at, to, 0, to.length);
        out.writeRawBytes(count < 0 ? null : count == to.length ? to : Arrays.copyOf(to, count));
      }
      case WRITE -> {
        GuestFiles.Cursor c = cursor(in.readInt());
        long at = in.readLong();
        byte[] from = in.readRawBytes();
        synchronized (files) { out.writeLong(c.write(at == -1 ? c.size() : at, from, 0, from.length)); } // O_APPEND: whoever else writes
      }
      case RESIZE -> cursor(in.readInt()).resize(in.readLong());
      case CLOSE -> {
        Open o = open.remove(in.readInt());
        if (o != null) o.cursor.close();
      }
      default -> throw new IOException("file operation " + op);
    }
  }

  /** The process PID ended, and with it what it had open. */
  void gone(int pid) {
    for (var e : open.entrySet()) if (e.getValue().pid == pid && open.remove(e.getKey(), e.getValue())) e.getValue().cursor.close();
  }
}
