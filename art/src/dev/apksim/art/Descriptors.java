package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.lang.ref.ReferenceQueue;
import java.lang.ref.WeakReference;
import java.nio.channels.Channels;
import java.nio.channels.FileChannel;
import java.nio.file.Files;
import java.nio.file.Path;
import static java.nio.file.LinkOption.NOFOLLOW_LINKS;
import java.nio.file.StandardOpenOption;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Objects;

/** ParcelFileDescriptor, AssetFileDescriptor and pipes. Descriptor numbers are private to the guest. */
final class Descriptors {
  static final String PFD = "Landroid/os/ParcelFileDescriptor;", ASSET = "Landroid/content/res/AssetFileDescriptor;";
  private static final String S = "Ljava/lang/String;", FD = "Ljava/io/FileDescriptor;", FILE = "Ljava/io/File;";
  private static final String IN = "Ljava/io/FileInputStream;", OUT = "Ljava/io/FileOutputStream;";
  static final int CREATE = 0x08000000, READ = 0x10000000, WRITE = 0x20000000, TRUNCATE = 0x04000000, APPEND = 0x02000000;

  /** One open number for a guest file, Test Storage channel, pipe end or guest socket. */
  static final class Fd {
    final int number;
    final Obj file;
    final String path;
    final End input;
    final FileChannel host;
    TestFileChannel.File testFile; // shared by duplicates
    java.util.Set<TestFileChannel> testViews; // owned by this number, guarded by the descriptor
    ArmLooper socket;
    Fd(int number, ArmLooper socket) {
      this(number, null, "socket:", null);
      this.socket = socket;
    }
    volatile boolean closed;
    boolean cloexec = true;
    Object handler, listener;
    boolean nativeFile;
    ArmFiles.Open description; // shared file position and status flags, also for translated libc
    private volatile Adoption owner;
    private Handle handle;
    void checkOpen() throws IOException { if (closed) throw new IOException("Stream Closed"); }
    synchronized Handle handle() {
      if (handle == null) handle = new Handle(this);
      return handle;
    }
    synchronized void invalidate() {
      closed = true;
      owner = null;
      if (handle != null) handle.data = "";
    }
    int[] uses = {1}; // shared by duplicates, the last one closes the file
    Fd(int number, Obj file, String path, End end) { this(number, file, path, end, null); }
    Fd(int number, Obj file, String path, End end, FileChannel host) {
      this.number = number; this.file = file; this.path = path; this.input = end; this.host = host;
    }
  }
  /** One Java FileDescriptor per number, even when two numbers have the same cursor. */
  static final class Handle extends Obj {
    final Fd owner;
    Handle(Fd fd) {
      super(FD);
      owner = fd;
      data = fd.closed ? "" : fd.file != null ? fd.file.data : fd.input != null ? fd.input : fd;
    }
  }

  /** An end of a pipe. */
  interface End extends java.io.Closeable {
    boolean open();
    int available();
    End copy();
  }
  private record Asset(Obj parcel, long start, long length, Obj extras) {}

  /** A bare number lives until native close. Once adopted it lives only as long as its Java owner.
   * Drain on guest calls so a host cleanup thread never calls into a VM. A stale reference cannot
   * close a detached descriptor or a new file that reused its number. */
  private static final class Adoption extends WeakReference<Obj> {
    final Fd fd;
    Adoption(Obj owner, Fd fd, ReferenceQueue<Obj> queue) {
      super(owner, queue);
      this.fd = fd;
    }
  }
  private final ReferenceQueue<Obj> abandoned = new ReferenceQueue<>();

  void reap(Vm vm) {
    for (Adoption a; (a = (Adoption) abandoned.poll()) != null; )
      if (a.fd.owner == a) close(vm, a.fd);
  }

  private final Map<Integer, Fd> open = new LinkedHashMap<>();
  private final FdNumbers numbers;
  private int nativeFiles;
  private Descriptors(Vm vm) { numbers = FdNumbers.of(vm); }

  static Descriptors of(Vm vm) { return vm.state(Descriptors.class, Descriptors::new); }

  synchronized Fd get(int number) { return open.get(number); }

  synchronized int[] openFileFds() {
    int[] tmp = new int[open.size()];
    int n = 0;
    for (Fd fd : open.values()) {
      if (!fd.closed && fd.file != null) tmp[n++] = fd.number;
    }
    return java.util.Arrays.copyOf(tmp, n);
  }

  synchronized String[] openNumbers() {
    java.util.List<String> list = new java.util.ArrayList<>(open.size() + 3);
    list.add("0"); list.add("1"); list.add("2");
    for (int n : open.keySet()) if (n > 2) list.add(Integer.toString(n));
    return list.toArray(new String[0]);
  }

  /** Allocate a registered descriptor number for a Java FileDescriptor (F_DUPFD, F_DUPFD_CLOEXEC, dup2). */
  synchronized Fd registerJavaDup(Vm vm, Object from, int target, int minimum, boolean cloexec) throws IOException {
    Obj file = null;
    End end = null;
    String path = "fd:";
    FileChannel host = null;
    int mode = 0;
    if (from instanceof Fd f) {
      if (f.closed) return null;
      if (target >= 0 && target == f.number) return f;
      int num = target >= 0 ? target : numbers.take(minimum);
      if (target >= 0) {
        Fd existing = open.get(target);
        if (existing != null) close(vm, existing);
        numbers.claim(target);
      }
      Fd copy = copy(f, num, false);
      copy.cloexec = cloexec;
      open.put(num, copy);
      return copy;
    } else if (from instanceof GuestFiles.Cursor c) {
      if (!c.open()) return null;
      Obj access = vm.allocate("Ljava/io/RandomAccessFile;");
      access.data = vm.storage.cursor(c);
      file = access;
      path = c.path == null ? "anon:" : c.path;
      mode = mode(c);
    } else if (from instanceof End e) {
      if (!e.open()) return null;
      end = e.copy();
    } else {
      return null;
    }
    int num;
    if (target >= 0) {
      Fd existing = open.get(target);
      if (existing != null) close(vm, existing);
      numbers.claim(target);
      num = target;
    } else {
      num = numbers.take(minimum);
    }
    Fd fd = new Fd(num, file, path, end, host);
    fd.cloexec = cloexec;
    if (file != null) {
      int flags = (mode & WRITE) == 0 ? 0 : (mode & READ) == 0 ? 1 : 2;
      fd.description = new ArmFiles.Open(file, null, flags | ((mode & APPEND) != 0 ? 0x400 : 0) | (cloexec ? 0x80000 : 0));
    }
    open.put(num, fd);
    return fd;
  }

  /** A test that leaks a descriptor cannot keep a host file open in the worker's next guest. */
  void closeTestFiles() {
    java.util.List<Fd> files;
    synchronized (this) {
      files = open.values().stream().filter(fd -> fd.host != null).toList();
      for (Fd fd : files) fd.invalidate();
    }
    for (Fd fd : files) {
      GuestFiles.invalidateChannels(fd);
      try { fd.host.close(); } catch (IOException ignored) {}
    }
  }

  private int next() {
    if (open.size() - nativeFiles >= 1024) throw new Vm.Thrown(new FileNotFoundException("open failed: EMFILE (Too many open files)"));
    return numbers.take();
  }

  private synchronized Fd add(Obj file, String path, End end, FileChannel host, int mode) {
    Fd fd = new Fd(next(), file, path, end, host);
    if (host != null) fd.testFile = new TestFileChannel.File((mode & READ) != 0, (mode & WRITE) != 0);
    if (file != null) {
      int flags = (mode & WRITE) == 0 ? 0 : (mode & READ) == 0 ? 1 : 2;
      fd.description = new ArmFiles.Open(file, null, flags | ((mode & APPEND) != 0 ? 0x400 : 0) | 0x80000);
    }
    open.put(fd.number, fd);
    return fd;
  }

  /** Host-backed file descriptor, used solely for Test Storage outputs under --test-outputs. */
  static Obj openHostFile(Vm vm, Path file, int mode) {
    var options = new java.util.HashSet<java.nio.file.OpenOption>();
    options.add(NOFOLLOW_LINKS);
    if ((mode & READ) != 0) options.add(StandardOpenOption.READ);
    if ((mode & WRITE) != 0) options.add(StandardOpenOption.WRITE);
    if ((mode & CREATE) != 0) options.add(StandardOpenOption.CREATE);
    if ((mode & TRUNCATE) != 0) options.add(StandardOpenOption.TRUNCATE_EXISTING);
    if ((mode & APPEND) != 0) options.add(StandardOpenOption.APPEND);
    try {
      if (Files.exists(file, NOFOLLOW_LINKS)) {
        if (!Files.isRegularFile(file, NOFOLLOW_LINKS) || !file.toRealPath().equals(file))
          throw new IOException("not a regular test file");
        if (file.getFileSystem().supportedFileAttributeViews().contains("unix")
            && !Integer.valueOf(1).equals(Files.getAttribute(file, "unix:nlink", NOFOLLOW_LINKS)))
          throw new IOException("linked test file");
      }
      FileChannel channel = FileChannel.open(file, options);
      try {
        return peer(of(vm).add(null, file.getFileName().toString(), null, channel, mode));
      } catch (RuntimeException failure) {
        channel.close();
        throw failure;
      }
    } catch (IOException e) {
      throw new Vm.Thrown(new FileNotFoundException(file.getFileName() + ": " + e.getMessage()));
    }
  }

  static Object hostStream(Vm vm, Fd fd, boolean write) {
    // Keep the adopting parcel alive while a stream opened through getFileDescriptor uses it.
    Adoption owner = fd.owner;
    Obj parcel = owner == null ? null : owner.get();
    return stream(vm, parcel == null ? peer(fd) : parcel, write).data;
  }

  synchronized boolean nativeFull() { return nativeFiles >= 4096; }

  /** Native opens use their own quota but install the very same guest descriptors as Java. */
  synchronized int addNative(Obj file, int flags) {
    if (nativeFull()) return -1;
    GuestFiles.Cursor cursor = (GuestFiles.Cursor) file.data;
    Fd fd = new Fd(numbers.take(), file, cursor.path, null);
    fd.description = new ArmFiles.Open(file, null, flags);
    fd.nativeFile = true;
    nativeFiles++;
    open.put(fd.number, fd);
    return fd.number;
  }

  private static Fd copy(Fd from, int number, boolean detach) {
    Fd copy = new Fd(number, from.file, from.path, from.input == null || detach ? from.input : from.input.copy(), from.host);
    copy.description = from.description;
    copy.testFile = from.testFile;
    if (from.input == null) {
      copy.uses = from.uses;
      if (!detach) copy.uses[0]++;
    }
    return copy;
  }

  private Obj duplicate(Fd from) {
    if (from.socket != null) {
      synchronized (from.socket) {
        if (!from.closed) return peer(from.socket.socketDescriptor(from.number, true));
        throw new Vm.Thrown(new IOException("dup failed: EBADF (Bad file descriptor)"));
      }
    }
    return duplicateFile(from);
  }

  private synchronized Obj duplicateFile(Fd from) {
    if (from.closed) throw new Vm.Thrown(new IOException("dup failed: EBADF (Bad file descriptor)"));
    Fd copy = copy(from, next(), false);
    open.put(copy.number, copy);
    return peer(copy);
  }

  synchronized int duplicateNative(Fd from, int to, int minimum) {
    if (from.closed || nativeFull()) return -1;
    if (to < 0) to = numbers.take(minimum);
    else numbers.claim(to);
    Fd copy = copy(from, to, false);
    copy.nativeFile = true;
    nativeFiles++;
    open.put(to, copy);
    return to;
  }

  /** A reference without a number, for a Unix domain message in flight. Null if it is closed. */
  synchronized ArmUnix.Held hold(Vm vm, Fd from) {
    if (from.closed) return null;
    Fd kept = copy(from, -1, false);
    return new ArmUnix.Held() {
      @Override public int install(boolean cloexec) {
        synchronized (Descriptors.this) {
          if (nativeFull()) return -24;
          Fd fd = copy(kept, numbers.take(), false);
          fd.cloexec = cloexec;
          fd.nativeFile = true;
          nativeFiles++;
          open.put(fd.number, fd);
          numbers.cloexec(fd.number, cloexec);
          return fd.number;
        }
      }
      @Override public void drop() {
        boolean last;
        synchronized (Descriptors.this) { last = --kept.uses[0] == 0; }
        if (last) closeFile(vm, kept);
      }
    };
  }

  /** Wrappers share their Java owner. Detach invalidates all of them, leaving the number open. */
  private synchronized void detach(Fd from) {
    if (from.closed) throw new Vm.Thrown(new IllegalStateException("Already closed"));
    Fd bare = copy(from, from.number, true);
    bare.nativeFile = from.nativeFile;
    from.invalidate();
    open.put(bare.number, bare);
  }

  private static Obj peer(Fd fd) {
    Obj out = new Obj(PFD);
    out.data = fd;
    return out;
  }

  static Obj open(Vm vm, Object file, int mode) {
    return open(vm, file, mode, -1);
  }

  static void onClose(Obj parcel, Runnable hook) {
    if (parcel != null && parcel.data instanceof Fd fd && fd.file != null && fd.file.data instanceof GuestFiles.Cursor c) {
      c.onClose = hook;
    }
  }

  /** Reopen an existing file without repeating creation or truncation. Append is a property of every
   * write, independent of the sender's current offset. */
  static Obj reopen(Vm vm, Object file, int mode, long offset) throws IOException {
    if (offset < 0) throw new IOException("Invalid seek");
    return open(vm, file, mode & (READ | WRITE | APPEND), offset);
  }

  private static Obj open(Vm vm, Object file, int mode, long offset) {
    String path = vm.storage.pathOf(file);
    boolean write = (mode & WRITE) != 0;
    if (!write && (mode & READ) == 0) throw new Vm.Thrown(new IllegalArgumentException("Must specify MODE_READ_ONLY, MODE_WRITE_ONLY, or MODE_READ_WRITE"));
    if ((!write || (mode & CREATE) == 0) && (int) vm.call(file, "exists", "()Z") == 0)
      throw new Vm.Thrown(new FileNotFoundException(path + ": open failed: ENOENT (No such file or directory)"));
    Obj access = vm.allocate("Ljava/io/RandomAccessFile;");
    try {
      access.data = vm.storage.descriptor(path, (mode & READ) != 0, write, (mode & APPEND) != 0, (mode & TRUNCATE) != 0, offset);
    } catch (IOException e) { throw new Vm.Thrown(e); }
    return registerFile(vm, access, path, mode);
  }

  private static Obj registerFile(Vm vm, Obj access, String path, int mode) {
    Fd fd;
    try {
      fd = of(vm).add(access, path, null, null, mode);
    } catch (RuntimeException | Error failure) {
      // No registered descriptor will close this cursor if the table is full.
      ((GuestFiles.Cursor) access.data).close();
      throw failure;
    }
    return peer(fd);
  }

  /** Binder snapshots the current status, including F_SETFL through any duplicate. */
  static int mode(GuestFiles.Cursor c) {
    return (c.read ? READ : 0) | (c.write ? WRITE : 0) | (c.status.enabled ? APPEND : 0);
  }

  private static int mode(String mode) {
    return switch (mode) {
      case "r" -> READ;
      case "w", "wt" -> WRITE | CREATE | TRUNCATE;
      case "wa" -> WRITE | CREATE | APPEND;
      case "rw" -> READ | WRITE | CREATE;
      case "rwt" -> READ | WRITE | CREATE | TRUNCATE;
      default -> throw new Vm.Thrown(new IllegalArgumentException("Bad mode '" + mode + "'"));
    };
  }

  static int parse(String mode) { return mode(mode); }

  static final class WouldBlock extends IOException {
    WouldBlock() { super("EAGAIN (Resource temporarily unavailable)"); }
  }

  /** Bytes written at one end and read at the other, in the guest only. */
  static final class Pipe {
    private final byte[] buffer;
    Pipe() { this(65536); }
    Pipe(int capacity) { buffer = new byte[capacity]; }
    private int from, size;
    private boolean writerClosed, readerClosed;
    private int readers, writers;
    // The two ends have distinct open file descriptions. Duplicates of one end share its flags.
    private volatile boolean nonblockingRead, nonblockingWrite;

    synchronized int read(byte[] to, int at, int count, boolean relay) throws IOException {
      if (count == 0) return 0;
      if (!relay && nonblockingRead && size == 0 && !writerClosed) throw new WouldBlock();
      try { while (size == 0 && !writerClosed) wait(); }
      catch (InterruptedException e) { throw new java.io.InterruptedIOException(); }
      if (size == 0) return -1;
      int n = Math.min(count, Math.min(size, buffer.length - from));
      System.arraycopy(buffer, from, to, at, n);
      from = (from + n) % buffer.length;
      size -= n;
      notifyAll();
      return n;
    }

    synchronized int write(byte[] bytes, int at, int count, boolean relay) throws IOException {
      if (!relay && nonblockingWrite && count > 0 && !readerClosed) {
        int room = buffer.length - size;
        // Linux PIPE_BUF is 4096. A short nonblocking write either fits in full or writes nothing.
        if (room == 0 || count <= 4096 && count > room) throw new WouldBlock();
        count = Math.min(room, count);
      }
      int total = count;
      while (count > 0) {
        try { while (size == buffer.length && !readerClosed) wait(); }
        catch (InterruptedException e) { throw new java.io.InterruptedIOException(); }
        if (readerClosed) throw new IOException("write failed: EPIPE (Broken pipe)");
        int end = (from + size) % buffer.length, n = Math.min(count, Math.min(buffer.length - size, buffer.length - end));
        System.arraycopy(bytes, at, buffer, end, n);
        size += n;
        at += n;
        count -= n;
        notifyAll();
      }
      return total;
    }

    synchronized void close(boolean reader) {
      if (reader) readerClosed |= --readers == 0;
      else writerClosed |= --writers == 0;
      notifyAll();
    }
    synchronized int available() { return size == 0 && writerClosed ? -1 : size; }
  }

  /** Backing bytes and protection bits shared across SharedMemory, its Parcel copies, and Os.mmap. */
  static final class SharedRegion {
    final byte[] bytes;
    volatile int protection = 7; // PROT_READ | PROT_WRITE | PROT_EXEC
    SharedRegion(int size) { bytes = new byte[size]; }
    int size() { return bytes.length; }
    int seals() { return 0x06 | ((protection & 2) == 0 ? 0x10 : 0); }
  }

  /** One open FileDescriptor view of a SharedRegion. Closing it does not affect duplicates. */
  static final class SharedBlock implements End {
    final SharedRegion region;
    final byte[] bytes;
    volatile int protection;
    private volatile boolean open = true;
    SharedBlock(SharedRegion region) {
      this.region = region;
      this.bytes = region.bytes;
      this.protection = region.protection;
    }
    int size() { return region.size(); }
    int seals() { return region.seals(); }
    int protection() { return region.protection; }
    boolean setProtect(int prot) {
      synchronized (region) {
        if ((prot & ~region.protection) != 0) return false;
        region.protection = prot;
        this.protection = prot;
        return true;
      }
    }
    @Override public boolean open() { return open; }
    @Override public int available() { return open ? region.size() : 0; }
    @Override public End copy() { return new SharedBlock(region); }
    @Override public void close() { open = false; }
  }

  static Obj wrapShared(Vm vm, SharedRegion region) {
    return peer(of(vm).add(null, "memfd:shared", new SharedBlock(region), null, READ | WRITE));
  }

  static final class Source extends InputStream implements End {
    final Pipe pipe;
    private boolean closed;
    Source(Pipe pipe) { this.pipe = pipe; synchronized (pipe) { pipe.readers++; pipe.readerClosed = false; } }
    @Override public boolean open() { return !closed; }
    @Override public End copy() { return new Source(pipe); }
    boolean nonblocking() { return pipe.nonblockingRead; }
    void nonblocking(boolean enabled) { pipe.nonblockingRead = enabled; }
    @Override public int read() throws IOException { byte[] one = new byte[1]; return read(one, 0, 1) < 0 ? -1 : one[0] & 255; }
    @Override public int read(byte[] to, int at, int count) throws IOException { return pipe.read(to, at, count, false); }
    int relayRead(byte[] bytes) throws IOException { return pipe.read(bytes, 0, bytes.length, true); }
    @Override public int available() { return Math.max(0, pipe.available()); }
    boolean ended() { return pipe.available() < 0; }
    @Override public void close() { if (!closed) { closed = true; pipe.close(true); } }
  }

  static final class Sink extends OutputStream implements End {
    final Pipe pipe;
    private boolean closed;
    Sink(Pipe pipe) { this.pipe = pipe; synchronized (pipe) { pipe.writers++; pipe.writerClosed = false; } }
    @Override public boolean open() { return !closed; }
    @Override public End copy() { return new Sink(pipe); }
    boolean nonblocking() { return pipe.nonblockingWrite; }
    void nonblocking(boolean enabled) { pipe.nonblockingWrite = enabled; }
    @Override public int available() { synchronized (pipe) { return pipe.readerClosed ? -1 : pipe.buffer.length - pipe.size; } }
    @Override public void write(int value) throws IOException { write(new byte[]{(byte) value}, 0, 1); }
    int transfer(byte[] from, int at, int count) throws IOException { return pipe.write(from, at, count, false); }
    void relayWrite(byte[] bytes, int count) throws IOException { pipe.write(bytes, 0, count, true); }
    @Override public void write(byte[] from, int at, int count) throws IOException {
      if (transfer(from, at, count) != count) throw new WouldBlock();
    }
    @Override public void close() { if (!closed) { closed = true; pipe.close(false); } }
  }

  /** Read/write FIFO descriptor opened with O_RDWR. */
  static final class Duplex implements End {
    final Pipe pipe;
    final Source source;
    final Sink sink;
    private boolean closed;
    Duplex(Pipe pipe) {
      this.pipe = pipe;
      this.source = new Source(pipe);
      this.sink = new Sink(pipe);
    }
    @Override public boolean open() { return !closed; }
    @Override public int available() { return source.available(); }
    @Override public End copy() { return new Duplex(pipe); }
    boolean nonblocking() { return source.nonblocking() || sink.nonblocking(); }
    void nonblocking(boolean enabled) { source.nonblocking(enabled); sink.nonblocking(enabled); }
    @Override public void close() throws IOException {
      if (!closed) { closed = true; source.close(); sink.close(); }
    }
  }

  private static Fd fd(Object parcel) {
    if (!(((Obj) Objects.requireNonNull(parcel)).data instanceof Fd fd) || fd.closed) throw new Vm.Thrown(new IllegalStateException("Already closed"));
    return fd;
  }

  /** A java.io stream over an open descriptor. Closing the stream closes the descriptor. */
  static Obj stream(Vm vm, Object parcel, boolean write) {
    Obj out = new Obj(write ? OUT : IN);
    attach(vm, out, parcel, write, 0, -1);
    return out;
  }

  private static void attach(Vm vm, Obj stream, Object parcel, boolean write, long start, long length) {
    Fd fd = fd(parcel);
    Object host;
    if (fd.socket != null) {
      if (start > 0) throw new Vm.Thrown(new IOException("Cannot seek a socket"));
      host = fd.socket.net.stream(fd, write);
    } else if (fd.input != null) {
      if (write != fd.input instanceof Sink) throw new Vm.Thrown(new IllegalStateException(write ? "read end" : "write end"));
      host = fd.input;
    } else if (fd.host != null) {
      try {
        if (start > 0) fd.host.position(start);
      } catch (IOException e) { throw new Vm.Thrown(e); }
      host = write ? Channels.newOutputStream(fd.host) : Channels.newInputStream(fd.host);
    } else {
      if (start > 0) vm.call(fd.file, "seek", "(J)V", start);
      host = vm.storage.stream(fd.file, write);
    }
    Runnable close = () -> close(vm, (Obj) parcel);
    stream.data = write ? new ParcelOutput((OutputStream) host, fd, close)
        : new ParcelInput((InputStream) host, fd, close, length);
  }

  /** Copies all of an open file, whose position stays where it is. A pipe or a socket has none. */
  static void copy(Vm vm, Object parcel, java.nio.file.Path to) throws IOException {
    Fd fd = fd(parcel);
    if (fd.host != null) {
      try (FileChannel out = FileChannel.open(to, java.nio.file.StandardOpenOption.WRITE)) {
        for (long at = 0, size = fd.host.size(); at < size; ) {
          long n = fd.host.transferTo(at, size - at, out);
          if (n <= 0) throw new java.io.EOFException(fd.path);
          at += n;
        }
      }
    } else if (fd.file != null) {
      Object at = vm.call(fd.file, "getFilePointer", "()J");
      vm.call(fd.file, "seek", "(J)V", 0L);
      try (OutputStream out = java.nio.file.Files.newOutputStream(to)) {
        ((InputStream) vm.storage.stream(fd.file, false)).transferTo(out);
      } finally {
        vm.call(fd.file, "seek", "(J)V", at);
      }
    } else throw new IOException("No file: " + fd.path);
  }

  /** FileInputStream.getFD() and FileOutputStream.getFD() return only the guest handle. */
  static Fd descriptor(Object data) {
    return data instanceof ParcelInput in ? in.fd : data instanceof ParcelOutput out ? out.fd : null;
  }

  private static final class ParcelOutput extends java.io.FilterOutputStream {
    final Fd fd;
    final Runnable close;
    ParcelOutput(OutputStream out, Fd fd, Runnable close) {
      super(out);
      this.fd = fd;
      this.close = close;
    }
    @Override public void write(int value) throws IOException { fd.checkOpen(); out.write(value); }
    @Override public void write(byte[] b, int at, int n) throws IOException { fd.checkOpen(); out.write(b, at, n); }
    @Override public void close() { close.run(); }
  }

  private static final class ParcelInput extends java.io.FilterInputStream {
    final Fd fd;
    final Runnable close;
    long left;
    ParcelInput(InputStream in, Fd fd, Runnable close, long length) {
      super(in);
      this.fd = fd;
      this.close = close;
      left = length < 0 ? Long.MAX_VALUE : length;
    }
    @Override public int read() throws IOException {
      fd.checkOpen();
      if (left <= 0) return -1;
      int value = in.read();
      if (value >= 0) left--;
      return value;
    }
    @Override public int read(byte[] b, int at, int n) throws IOException {
      fd.checkOpen();
      if (left <= 0) return n == 0 ? 0 : -1;
      int count = in.read(b, at, (int) Math.min(n, left));
      if (count > 0) left -= count;
      return count;
    }
    @Override public long skip(long n) throws IOException { fd.checkOpen(); long skipped = in.skip(Math.min(n, left)); left -= skipped; return skipped; }
    @Override public int available() throws IOException { fd.checkOpen(); return (int) Math.min(left, in.available()); }
    @Override public void close() { close.run(); }
  }

  /** close(2) of a number that native code was given. False if it is not one of these. */
  static boolean close(Vm vm, int number) {
    Fd fd = of(vm).get(number);
    if (fd == null) return false;
    return close(vm, fd);
  }

  static void close(Vm vm, Obj parcel) {
    if (parcel.data instanceof Fd fd) close(vm, fd);
  }

  static boolean close(Vm vm, Fd fd) {
    if (fd.socket != null) {
      if (!fd.socket.releaseSocket(fd, false)) return false;
      notifyListener(vm, fd, false);
      return true;
    }
    Descriptors table = of(vm);
    boolean last;
    synchronized (table) {
      if (fd.closed || !table.open.remove(fd.number, fd)) return false;
      fd.invalidate();
      if (fd.nativeFile) table.nativeFiles--;
      table.numbers.free(fd.number);
      last = --fd.uses[0] == 0;
    }
    GuestFiles.invalidateChannels(fd);
    if (last) closeFile(vm, fd);
    notifyListener(vm, fd, false);
    return true;
  }

  private static void closeFile(Vm vm, Fd fd) {
    if (fd.file != null) vm.call(fd.file, "close", "()V");
    else try { if (fd.host != null) fd.host.close(); else fd.input.close(); }
    catch (IOException e) { throw new Vm.Thrown(e); }
  }

  private static void notifyListener(Vm vm, Fd fd, boolean detached) {
    if (fd.listener == null) return;
    Object error = detached ? Platform.error(vm, "Landroid/os/ParcelFileDescriptor$FileDescriptorDetachedException;", "Already detached").value : null;
    Tasks.post(vm, fd.handler, () -> vm.call(fd.listener, "onClose", "(Ljava/io/IOException;)V", error));
  }

  /** Completed guest shell output. Allow a large dump to be read without blocking its own producer. */
  static Obj output(Vm vm, byte[] bytes) throws IOException {
    Pipe pipe = new Pipe(Math.max(1, bytes.length));
    Source source = new Source(pipe);
    try (Sink sink = new Sink(pipe)) { sink.write(bytes); }
    return wrapEnd(vm, source);
  }

  static End[] pipe() {
    Pipe pipe = new Pipe();
    return new End[]{new Source(pipe), new Sink(pipe)};
  }

  static Obj wrapEnd(Vm vm, End end) {
    try {
      return peer(of(vm).add(null, "pipe:", end, null, 0));
    } catch (RuntimeException | Error failure) {
      // copy() already counts the endpoint. An unregistered writer would prevent EOF.
      try { end.close(); } catch (IOException e) { failure.addSuppressed(e); }
      throw failure;
    }
  }

  static Obj[] pipeObjects(Vm vm) {
    Object ends = pipe(vm);
    return new Obj[]{(Obj) Interpreter.arrayGet(ends, 0), (Obj) Interpreter.arrayGet(ends, 1)};
  }

  static InputStream hostInputStream(Vm vm, Obj parcel) {
    Obj stream = stream(vm, parcel, false);
    return (InputStream) stream.data;
  }

  static OutputStream hostOutputStream(Vm vm, Obj parcel) {
    Obj stream = stream(vm, parcel, true);
    return (OutputStream) stream.data;
  }

  static boolean isClosed(Obj parcel) {
    return !(parcel.data instanceof Fd fd) || fd.closed;
  }

  private static Object pipe(Vm vm) {
    Pipe pipe = new Pipe();
    Object ends = Interpreter.newArray(vm, "[" + PFD, 2);
    Obj reader = wrapEnd(vm, new Source(pipe));
    try {
      Interpreter.arrayPut(vm, ends, 0, reader);
      Interpreter.arrayPut(vm, ends, 1, wrapEnd(vm, new Sink(pipe)));
    } catch (RuntimeException | Error failure) {
      release(vm, reader);
      throw failure;
    }
    return ends;
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (owner.equals(ASSET)) return asset(vm, method, self, a);
    if (!owner.equals(PFD)) {
      boolean write = owner.contains("OutputStream");
      if (method.startsWith("<init>(L") && a.length == 1) {
        if (owner.startsWith(ASSET.substring(0, ASSET.length() - 1))) {
          Asset asset = (Asset) ((Obj) a[0]).data;
          attach(vm, self, asset.parcel, write, asset.start, asset.length);
        } else attach(vm, self, a[0], write, 0, -1);
        return null;
      }
      int open = method.indexOf('(');
      return vm.callback(write ? OUT : IN, self, method.substring(0, open), method.substring(open), a);
    }
    of(vm).reap(vm);
    switch (method) {
      case "open(" + FILE + "I)" + PFD -> { return open(vm, Objects.requireNonNull(a[0]), (int) a[1]); }
      case "open(" + FILE + "ILandroid/os/Handler;Landroid/os/ParcelFileDescriptor$OnCloseListener;)" + PFD -> {
        Obj made = open(vm, Objects.requireNonNull(a[0]), (int) a[1]);
        Fd fd = (Fd) made.data;
        fd.handler = a[2];
        fd.listener = a[3];
        return made;
      }
      case "wrap(" + PFD + "Landroid/os/Handler;Landroid/os/ParcelFileDescriptor$OnCloseListener;)" + PFD -> {
        Fd fd = fd(a[0]);
        fd.handler = a[1];
        fd.listener = a[2];
        Obj wrapper = peer(fd);
        Beans.set(wrapper, "@wrapped", a[0]);
        return wrapper;
      }
      case "parseMode(" + S + ")I" -> { return mode((String) a[0]); }
      case "createPipe()[" + PFD, "createReliablePipe()[" + PFD -> { return pipe(vm); }
      case "adoptFd(I)" + PFD, "fromFd(I)" + PFD -> {
        int number = (int) a[0];
        boolean copy = method.startsWith("fromFd");
        Fd fd = of(vm).get(number);
        if (fd != null && copy) return of(vm).duplicate(fd);
        if (fd == null && vm.natives.started() != null) fd = vm.natives.started().libc.looper.socketDescriptor(number, copy);
        if (fd == null) throw new Vm.Thrown(new IOException("Bad file descriptor " + number));
        Obj made = peer(fd);
        if (!copy) fd.owner = new Adoption(made, fd, of(vm).abandoned);
        return made;
      }
      case "dup(" + FD + ")" + PFD -> {
        Obj handle = (Obj) Objects.requireNonNull(a[0]);
        if (handle instanceof Handle h) return of(vm).duplicate(h.owner);
        Object from = handle.data;
        try {
          if (from instanceof Fd f && f.host != null && !f.closed) return of(vm).duplicate(f);
          if (from instanceof End end && end.open()) return wrapEnd(vm, end.copy());
          if (from instanceof GuestFiles.Cursor c && c.open()) {
            Obj access = vm.allocate("Ljava/io/RandomAccessFile;");
            access.data = vm.storage.cursor(c);
            return registerFile(vm, access, c.path, mode(c));
          }
        } catch (IOException closed) { throw new Vm.Thrown(closed); }
        throw new Vm.Thrown(new IOException("dup failed: EBADF (Bad file descriptor)"));
      }
      case "<init>(" + PFD + ")V" -> { self.data = fd(a[0]); Beans.set(self, "@wrapped", a[0]); return null; }
    }
    if (self == null) return Platform.MISSING;
    switch (method) {
      case "getFd()I" -> { return fd(self).number; }
      case "detachFd()I" -> {
        Fd from = fd(self);
        int number = from.number;
        if (from.socket == null) {
          of(vm).detach(from);
          GuestFiles.invalidateChannels(from);
        } else if (!from.socket.releaseSocket(from, true)) throw new Vm.Thrown(new IllegalStateException("Already closed"));
        notifyListener(vm, from, true);
        return number;
      }
      case "close()V" -> { close(vm, self); return null; }
      case "closeWithError(" + S + ")V" -> { close(vm, self); return null; }
      case "checkError()V" -> { return null; }
      case "canDetectErrors()Z" -> { return 0; }
      case "getStatSize()J" -> {
        Fd f = fd(self);
        if (f.host != null) {
          try { return f.host.size(); } catch (IOException e) { return -1L; }
        }
        return f.file == null ? -1L : vm.call(f.file, "length", "()J");
      }
      case "getFileDescriptor()" + FD -> { return ((Fd) self.data).handle(); }
      case "dup()" + PFD -> { return of(vm).duplicate((Fd) self.data); }
      case "describeContents()I" -> { return 1; }
      case "toString()" + S -> { return "{ParcelFileDescriptor: " + (self.data instanceof Fd fd ? fd.path : "closed") + "}"; }
    }
    return Platform.MISSING;
  }

  /** A ParcelFileDescriptor or an AssetFileDescriptor with a descriptor of its own. */
  static Obj duplicate(Vm vm, Obj of) {
    if (!(of.data instanceof Asset a)) return (Obj) vm.call(of, "dup", "()" + PFD);
    Obj out = new Obj(ASSET);
    out.data = new Asset(duplicate(vm, a.parcel), a.start, a.length, a.extras);
    return out;
  }

  static void release(Vm vm, Obj of) { close(vm, of.data instanceof Asset a ? a.parcel : of); }

  static Obj asset(Obj parcel, long start, long length) {
    if (parcel == null) return null;
    Obj out = new Obj(ASSET);
    out.data = new Asset(parcel, start, length, null);
    return out;
  }

  private static Object asset(Vm vm, String method, Obj self, Object[] a) {
    if (method.equals("<init>(" + PFD + "JJ)V") || method.equals("<init>(" + PFD + "JJLandroid/os/Bundle;)V")) {
      if (a[0] == null) throw new Vm.Thrown(new IllegalArgumentException("fd must not be null"));
      self.data = new Asset((Obj) a[0], (long) a[1], (long) a[2], a.length > 3 ? (Obj) a[3] : null);
      return null;
    }
    if (self == null || !(self.data instanceof Asset asset)) return Platform.MISSING;
    return switch (method) {
      case "getParcelFileDescriptor()" + PFD -> asset.parcel;
      case "getFileDescriptor()" + FD -> vm.call(asset.parcel, "getFileDescriptor", "()" + FD);
      case "getExtras()Landroid/os/Bundle;" -> asset.extras;
      case "getStartOffset()J" -> asset.start;
      case "getDeclaredLength()J" -> asset.length;
      case "getLength()J" -> {
        if (asset.length >= 0) yield asset.length;
        long size = (long) vm.call(asset.parcel, "getStatSize", "()J");
        yield size < 0 ? -1L : size;
      }
      case "createInputStream()" + IN -> {
        Obj in = new Obj(IN);
        attach(vm, in, asset.parcel, false, asset.start, asset.length);
        yield in;
      }
      case "createOutputStream()" + OUT -> stream(vm, asset.parcel, true);
      case "close()V" -> { close(vm, asset.parcel); yield null; }
      case "describeContents()I" -> 1;
      default -> Platform.MISSING;
    };
  }

  static final String JAVA = "Ljava/io/FileDescriptor;";
  /** A number assigned to an empty descriptor is only a guest field. It never grants access to a host or guest file. */
  static void number(Obj descriptor, int number) {
    if (descriptor instanceof Handle || !(descriptor.data == null || "".equals(descriptor.data) || descriptor.data instanceof Integer))
      throw new Vm.Thrown(new IllegalStateException("FileDescriptor is already in use"));
    descriptor.data = number == -1 ? "" : Integer.valueOf(number);
  }

  /** FileDescriptor.descriptor, a hidden field that native libraries read. */
  static int number(Vm vm, Obj descriptor) {
    if (descriptor instanceof Handle h) return h.owner.closed ? -1 : h.owner.number;
    Object data = descriptor.data;
    if (data == null || data.equals("")) return -1;
    if (data instanceof Integer number) return number;
    if (data instanceof Fd fd) return fd.closed ? -1 : fd.number;
    if (data instanceof String standard) return java.util.List.of("in", "out", "err").indexOf(standard);
    Descriptors all = of(vm);
    synchronized (all) {
      for (Fd fd : all.open.values()) if (fd.input == data || fd.file != null && fd.file.data == data) return fd.number;
    }
    throw new UnsupportedOperationException(JAVA + ".descriptor of a stream opened by path");
  }
}
