package android.system;

import java.io.FileDescriptor;
import java.io.InterruptedIOException;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.SocketAddress;
import java.nio.ByteBuffer;
import java.util.Objects;

/**
 * System calls on the app's own files, pipes and process. The natives answer in the kernel's way: a result, or the
 * negative number of an error. What the engine has no counterpart for (sockets, mappings, links, other programs) says so.
 */
public final class Os {
  private Os() {}

  private static native int open(String path, int flags, int mode, FileDescriptor into);
  private static native int make(String path, int mode);
  private static native int delete(String path);
  private static native int move(String from, String to);
  private static native int allowed(String path, int mode);
  private static native int permissions(String path, FileDescriptor fd, int mode);
  private static native int status(String path, FileDescriptor fd, long[] out, boolean follow);
  private static native int doSymlink(String from, String to);
  private static native int doMkfifo(String path, int mode);
  private static native int transfer(FileDescriptor fd, byte[] bytes, int at, int count, long position, boolean write);
  private static native long seek(FileDescriptor fd, long offset, int whence);
  private static native int resize(FileDescriptor fd, long size, boolean allocate);
  private static native int state(FileDescriptor fd, int events);
  private static native int copy(FileDescriptor from, FileDescriptor into);
  private static native FileDescriptor doDup2(FileDescriptor from, int number);
  private static native int fcntl(FileDescriptor fd, int command, int argument);
  private static native long doMmap(long address, long byteCount, int prot, int flags, FileDescriptor fd, long offset);
  private static native int doMunmap(long address, long byteCount);
  private static native int doMsync(long address, long byteCount, int flags);
  private static native int doMlock(long address, long byteCount);
  private static native int doMunlock(long address, long byteCount);
  private static native int doMincore(long address, long byteCount, byte[] vector);
  private static native int pipe(FileDescriptor read, FileDescriptor write);
  private static native int memory(FileDescriptor into);
  private static native int end(FileDescriptor fd);
  private static native int flags(FileDescriptor fd);
  private static native int setFlags(FileDescriptor fd, int flags);
  private static native String link(String path);
  private static native String variable(String name, String value, boolean change);
  private static native String[] variables();
  private static native String[] names();
  private static native int signal(int pid, int signal);

  private static long check(String function, long result) throws ErrnoException {
    if (result < 0) throw new ErrnoException(function, (int) -result);
    return result;
  }

  private static RuntimeException missing(String function) { return new UnsupportedOperationException("android.system.Os." + function); }

  // Files

  public static FileDescriptor open(String path, int flags, int mode) throws ErrnoException {
    FileDescriptor fd = new FileDescriptor();
    check("open", open(Objects.requireNonNull(path), flags, mode, fd));
    return fd;
  }
  public static void close(FileDescriptor fd) throws ErrnoException { check("close", end(Objects.requireNonNull(fd))); }
  public static void mkdir(String path, int mode) throws ErrnoException { check("mkdir", make(Objects.requireNonNull(path), mode)); }
  public static void remove(String path) throws ErrnoException { check("remove", delete(Objects.requireNonNull(path))); }
  /** @hide */
  public static void unlink(String path) throws ErrnoException { check("unlink", delete(Objects.requireNonNull(path))); }
  public static void rename(String from, String to) throws ErrnoException { check("rename", move(Objects.requireNonNull(from), Objects.requireNonNull(to))); }
  public static boolean access(String path, int mode) throws ErrnoException { check("access", allowed(Objects.requireNonNull(path), mode)); return true; }
  public static void chmod(String path, int mode) throws ErrnoException { check("chmod", permissions(Objects.requireNonNull(path), null, mode)); }
  public static void fchmod(FileDescriptor fd, int mode) throws ErrnoException { check("fchmod", permissions(null, fd, mode)); }
  public static void chown(String path, int uid, int gid) throws ErrnoException { owner("chown", stat(path), uid, gid); }
  public static void lchown(String path, int uid, int gid) throws ErrnoException { owner("lchown", stat(path), uid, gid); }
  public static void fchown(FileDescriptor fd, int uid, int gid) throws ErrnoException { owner("fchown", fstat(fd), uid, gid); }
  private static void owner(String function, StructStat file, int uid, int gid) throws ErrnoException {
    if (uid != -1 && uid != file.st_uid || gid != -1 && gid != file.st_gid) throw new ErrnoException(function, OsConstants.EPERM);
  }

  public static StructStat stat(String path) throws ErrnoException { return status("stat", Objects.requireNonNull(path), null, true); }
  public static StructStat lstat(String path) throws ErrnoException { return status("lstat", Objects.requireNonNull(path), null, false); }
  public static StructStat fstat(FileDescriptor fd) throws ErrnoException { return status("fstat", null, fd, true); }
  private static StructStat status(String function, String path, FileDescriptor fd, boolean follow) throws ErrnoException {
    long[] v = new long[9]; // device, node, mode, owner, size, read, written, changed (in milliseconds), links
    check(function, status(path, fd, v, follow));
    return new StructStat(v[0], v[1], (int) v[2], v[8], (int) v[3], (int) v[3], 0, v[4],
        time(v[5]), time(v[6]), time(v[7]), 4096, (v[4] + 4095) / 4096 * 8);
  }
  private static StructTimespec time(long millis) { return new StructTimespec(Math.floorDiv(millis, 1000L), Math.floorMod(millis, 1000L) * 1000000L); }

  public static StructStatVfs statvfs(String path) throws ErrnoException { check("statvfs", status(Objects.requireNonNull(path), null, new long[9], true)); return volume(path); }
  public static StructStatVfs fstatvfs(FileDescriptor fd) throws ErrnoException { check("fstatvfs", status(null, fd, new long[9], true)); return volume("/data"); }
  private static StructStatVfs volume(String path) {
    android.os.StatFs v = new android.os.StatFs(path);
    long nodes = v.getBlockCountLong() / 4;
    return new StructStatVfs(v.getBlockSizeLong(), v.getBlockSizeLong(), v.getBlockCountLong(), v.getFreeBlocksLong(), v.getAvailableBlocksLong(),
        nodes, nodes / 2, nodes / 2, 0, OsConstants.ST_NOSUID | OsConstants.ST_NODEV | OsConstants.ST_NOATIME, 255);
  }

  public static String readlink(String path) throws ErrnoException {
    String to = link(Objects.requireNonNull(path));
    if (to != null) return to;
    check("readlink", status(path, null, new long[9], false));
    throw new ErrnoException("readlink", OsConstants.EINVAL); // there, and not a link
  }
  // SELinux keeps apps from making hard links.
  public static void link(String from, String to) throws ErrnoException { stat(from); throw new ErrnoException("link", OsConstants.EACCES); }
  public static void symlink(String from, String to) throws ErrnoException { check("symlink", doSymlink(Objects.requireNonNull(from), Objects.requireNonNull(to))); }
  public static void mkfifo(String path, int mode) throws ErrnoException { check("mkfifo", doMkfifo(Objects.requireNonNull(path), mode)); }
  private static native int attribute(String function, String path, String name, byte[] value, int flags, Object[] out);

  public static byte[] getxattr(String path, String name) throws ErrnoException {
    Object[] out = new Object[1];
    check("getxattr", attribute("getxattr", Objects.requireNonNull(path), Objects.requireNonNull(name), null, 0, out));
    return (byte[]) out[0];
  }
  public static String[] listxattr(String path) throws ErrnoException {
    Object[] out = new Object[1];
    check("listxattr", attribute("listxattr", Objects.requireNonNull(path), null, null, 0, out));
    return (String[]) out[0];
  }
  public static void setxattr(String path, String name, byte[] value, int flags) throws ErrnoException {
    check("setxattr", attribute("setxattr", Objects.requireNonNull(path), Objects.requireNonNull(name),
        Objects.requireNonNull(value), flags, null));
  }
  public static void removexattr(String path, String name) throws ErrnoException {
    check("removexattr", attribute("removexattr", Objects.requireNonNull(path), Objects.requireNonNull(name), null, 0, null));
  }

  // Descriptors

  private static int move(String function, FileDescriptor fd, byte[] b, int at, int count, long position, boolean write) throws ErrnoException, InterruptedIOException {
    Objects.requireNonNull(b);
    if ((at | count) < 0 || at > b.length - count) throw new ArrayIndexOutOfBoundsException("length=" + b.length + "; regionStart=" + at + "; regionLength=" + count);
    int result = transfer(fd, b, at, count, position, write);
    if (result == -OsConstants.EINTR) throw new InterruptedIOException(function + " interrupted");
    return (int) check(function, result);
  }
  private static int move(String function, FileDescriptor fd, ByteBuffer b, long position, boolean write) throws ErrnoException, InterruptedIOException {
    int count = b.remaining(), done;
    if (b.hasArray()) done = move(function, fd, b.array(), b.arrayOffset() + b.position(), count, position, write);
    else {
      if (!write && b.isReadOnly()) throw new java.nio.ReadOnlyBufferException();
      byte[] copy = new byte[count];
      if (write) b.duplicate().get(copy);
      done = move(function, fd, copy, 0, count, position, write);
      if (!write) b.duplicate().put(copy, 0, done);
    }
    b.position(b.position() + done);
    return done;
  }
  private static long offset(String function, long offset) throws ErrnoException {
    if (offset < 0) throw new ErrnoException(function, OsConstants.EINVAL);
    return offset;
  }
  public static int read(FileDescriptor fd, byte[] bytes, int byteOffset, int byteCount) throws ErrnoException, InterruptedIOException { return move("read", fd, bytes, byteOffset, byteCount, -1, false); }
  public static int read(FileDescriptor fd, ByteBuffer buffer) throws ErrnoException, InterruptedIOException { return move("read", fd, buffer, -1, false); }
  public static int pread(FileDescriptor fd, byte[] bytes, int byteOffset, int byteCount, long offset) throws ErrnoException, InterruptedIOException { return move("pread", fd, bytes, byteOffset, byteCount, offset("pread", offset), false); }
  public static int pread(FileDescriptor fd, ByteBuffer buffer, long offset) throws ErrnoException, InterruptedIOException { return move("pread", fd, buffer, offset("pread", offset), false); }
  public static int write(FileDescriptor fd, byte[] bytes, int byteOffset, int byteCount) throws ErrnoException, InterruptedIOException { return move("write", fd, bytes, byteOffset, byteCount, -1, true); }
  public static int write(FileDescriptor fd, ByteBuffer buffer) throws ErrnoException, InterruptedIOException { return move("write", fd, buffer, -1, true); }
  public static int pwrite(FileDescriptor fd, byte[] bytes, int byteOffset, int byteCount, long offset) throws ErrnoException, InterruptedIOException { return move("pwrite", fd, bytes, byteOffset, byteCount, offset("pwrite", offset), true); }
  public static int pwrite(FileDescriptor fd, ByteBuffer buffer, long offset) throws ErrnoException, InterruptedIOException { return move("pwrite", fd, buffer, offset("pwrite", offset), true); }
  public static int readv(FileDescriptor fd, Object[] buffers, int[] offsets, int[] counts) throws ErrnoException, InterruptedIOException { return vector("readv", fd, buffers, offsets, counts, false); }
  public static int writev(FileDescriptor fd, Object[] buffers, int[] offsets, int[] counts) throws ErrnoException, InterruptedIOException { return vector("writev", fd, buffers, offsets, counts, true); }
  private static int vector(String function, FileDescriptor fd, Object[] buffers, int[] offsets, int[] counts, boolean write) throws ErrnoException, InterruptedIOException {
    // PIPE_BUF applies to the complete writev, including mixed byte arrays and direct buffers.
    if (write && buffers.length > 1) {
      long length = 0;
      for (int i = 0; i < buffers.length; i++) {
        if (counts[i] < 0) throw new ArrayIndexOutOfBoundsException(counts[i]);
        length += counts[i];
      }
      if (length <= 4096) {
        byte[] bytes = new byte[(int) length];
        int at = 0;
        for (int i = 0; i < buffers.length; i++) {
          if (buffers[i] instanceof byte[] b) System.arraycopy(b, offsets[i], bytes, at, counts[i]);
          else {
            ByteBuffer part = ((ByteBuffer) buffers[i]).duplicate();
            part.limit(offsets[i] + counts[i]).position(offsets[i]);
            part.get(bytes, at, counts[i]);
          }
          at += counts[i];
        }
        return move(function, fd, bytes, 0, bytes.length, -1, true);
      }
    }
    int all = 0;
    for (int i = 0; i < buffers.length; i++) {
      int done;
      try {
        if (buffers[i] instanceof byte[]) done = move(function, fd, (byte[]) buffers[i], offsets[i], counts[i], -1, write);
        else {
          ByteBuffer part = ((ByteBuffer) buffers[i]).duplicate();
          part.limit(offsets[i] + counts[i]).position(offsets[i]);
          done = move(function, fd, part, -1, write);
        }
      } catch (ErrnoException e) {
        if (all > 0 && e.errno == OsConstants.EAGAIN) break;
        throw e;
      }
      all += done;
      if (done < counts[i]) break;
    }
    return all;
  }
  public static long sendfile(FileDescriptor out, FileDescriptor in, Int64Ref offset, long count) throws ErrnoException {
    byte[] part = new byte[(int) Math.min(count, 65536)];
    long done = 0;
    while (done < count) {
      int got = transfer(in, part, 0, (int) Math.min(part.length, count - done), offset == null ? -1 : offset.value, false);
      if (got < 0 && done > 0) break;
      check("sendfile", got);
      if (got == 0) break;
      int sent = transfer(out, part, 0, got, -1, true);
      if (sent < got && offset == null) seek(in, Math.max(0, sent) - got, OsConstants.SEEK_CUR);
      if (sent < 0 && done > 0) break;
      check("sendfile", sent);
      if (offset != null) offset.value += sent;
      done += sent;
      if (sent < got) break;
    }
    return done;
  }
  public static long lseek(FileDescriptor fd, long offset, int whence) throws ErrnoException { return check("lseek", seek(fd, offset, whence)); }
  public static void ftruncate(FileDescriptor fd, long length) throws ErrnoException { check("ftruncate", resize(fd, length, false)); }
  public static void posix_fallocate(FileDescriptor fd, long offset, long length) throws ErrnoException {
    if (offset < 0 || length <= 0) throw new ErrnoException("posix_fallocate", OsConstants.EINVAL);
    check("posix_fallocate", resize(fd, offset + length, true));
  }
  // Contents are in this process already, so there is no later write to wait for.
  public static void fsync(FileDescriptor fd) throws ErrnoException { check("fsync", state(fd, 0)); }
  public static void fdatasync(FileDescriptor fd) throws ErrnoException { check("fdatasync", state(fd, 0)); }
  public static FileDescriptor dup(FileDescriptor fd) throws ErrnoException {
    FileDescriptor copy = new FileDescriptor();
    check("dup", copy(fd, copy));
    return copy;
  }
  public static FileDescriptor dup2(FileDescriptor fd, int number) throws ErrnoException {
    FileDescriptor out = doDup2(Objects.requireNonNull(fd), number);
    if (out == null) throw new ErrnoException("dup2", OsConstants.EBADF);
    return out;
  }
  public static FileDescriptor[] pipe() throws ErrnoException {
    FileDescriptor[] ends = {new FileDescriptor(), new FileDescriptor()};
    check("pipe", pipe(ends[0], ends[1]));
    return ends;
  }
  public static FileDescriptor memfd_create(String name, int flags) throws ErrnoException {
    Objects.requireNonNull(name);
    FileDescriptor fd = new FileDescriptor();
    check("memfd_create", memory(fd));
    return fd;
  }
  public static int fcntlInt(FileDescriptor fd, int command, int argument) throws ErrnoException {
    if (command == OsConstants.F_SETFL) return (int) check("fcntl", setFlags(fd, argument));
    if (command == OsConstants.F_GETFL) return (int) check("fcntl", flags(fd));
    return (int) check("fcntl", fcntl(fd, command, argument));
  }
  public static boolean isatty(FileDescriptor fd) { return false; }
  public static void tcdrain(FileDescriptor fd) throws ErrnoException { check("tcdrain", state(fd, 0)); throw new ErrnoException("tcdrain", OsConstants.ENOTTY); }
  public static void tcsendbreak(FileDescriptor fd, int duration) throws ErrnoException { check("tcsendbreak", state(fd, 0)); throw new ErrnoException("tcsendbreak", OsConstants.ENOTTY); }

  public static int poll(StructPollfd[] fds, int timeoutMs) throws ErrnoException {
    long end = System.nanoTime() + timeoutMs * 1000000L;
    while (true) {
      int ready = 0;
      for (StructPollfd p : fds) {
        if (p == null) continue;
        int now = p.fd == null ? 0 : state(p.fd, p.events);
        p.revents = (short) (now < 0 ? OsConstants.POLLNVAL : now);
        if (p.revents != 0) ready++;
      }
      if (ready > 0 || timeoutMs >= 0 && System.nanoTime() >= end) return ready;
      try { Thread.sleep(2); }
      catch (InterruptedException e) { throw new ErrnoException("poll", OsConstants.EINTR); }
    }
  }

  // The process

  public static native int getpid();
  public static native int gettid();
  public static native int getuid();
  public static int geteuid() { return getuid(); }
  public static int getgid() { return getuid(); }
  public static int getegid() { return getuid(); }
  public static int getppid() { return 700; } // the zygote's, which no app can see more of
  private static void identity(String function, int id) throws ErrnoException { if (id != getuid()) throw new ErrnoException(function, OsConstants.EPERM); }
  public static void setuid(int uid) throws ErrnoException { identity("setuid", uid); }
  public static void setgid(int gid) throws ErrnoException { identity("setgid", gid); }
  public static void seteuid(int uid) throws ErrnoException { identity("seteuid", uid); }
  public static void setegid(int gid) throws ErrnoException { identity("setegid", gid); }
  public static int setsid() throws ErrnoException { throw missing("setsid"); }
  public static void kill(int pid, int signal) throws ErrnoException { check("kill", signal(pid, signal)); }
  public static void execv(String filename, String[] argv) throws ErrnoException { throw missing("execv"); }
  public static void execve(String filename, String[] argv, String[] envp) throws ErrnoException { throw missing("execve"); }
  public static int prctl(int option, long a, long b, long c, long d) throws ErrnoException {
    if (option == OsConstants.PR_GET_DUMPABLE) return 1;
    if (option == OsConstants.PR_SET_DUMPABLE || option == OsConstants.PR_SET_NO_NEW_PRIVS) return 0; // no debugger and no other program to keep out
    throw missing("prctl " + option);
  }
  private static int mask = 077;
  public static synchronized int umask(int next) {
    if ((next & 0777) != next) throw new IllegalArgumentException("Invalid umask: " + next);
    int before = mask;
    mask = next;
    mask(next);
    return before;
  }
  private static native void mask(int mask);

  public static String getenv(String name) { return variable(Objects.requireNonNull(name), null, false); }
  public static void setenv(String name, String value, boolean overwrite) throws ErrnoException {
    Objects.requireNonNull(name);
    Objects.requireNonNull(value);
    if (name.isEmpty() || name.indexOf('=') >= 0) throw new ErrnoException("setenv", OsConstants.EINVAL);
    if (overwrite || getenv(name) == null) variable(name, value, true);
  }
  public static void unsetenv(String name) throws ErrnoException {
    Objects.requireNonNull(name);
    if (name.isEmpty() || name.indexOf('=') >= 0) throw new ErrnoException("unsetenv", OsConstants.EINVAL);
    variable(name, null, true);
  }
  /** -1 for what this system does not have or limit. */
  public static long sysconf(int name) { return configuration(name); }
  private static native long configuration(int name);
  public static String[] environ() { return variables(); }

  public static StructUtsname uname() {
    String[] n = names();
    return new StructUtsname(n[0], n[1], n[2], n[3], n[4]);
  }

  public static String strerror(int errno) { return OsConstants.errnoText(errno); }
  public static String gai_strerror(int error) {
    switch (error) {
      case 0: return "Success";
      case OsConstants.EAI_AGAIN: return "Temporary failure in name resolution";
      case OsConstants.EAI_BADFLAGS: return "Invalid value for ai_flags";
      case OsConstants.EAI_FAIL: return "Non-recoverable failure in name resolution";
      case OsConstants.EAI_FAMILY: return "ai_family not supported";
      case OsConstants.EAI_MEMORY: return "Memory allocation failure";
      case OsConstants.EAI_NODATA: return "No address associated with hostname";
      case OsConstants.EAI_NONAME: return "hostname nor servname provided, or not known";
      case OsConstants.EAI_SERVICE: return "servname not supported for ai_socktype";
      case OsConstants.EAI_SOCKTYPE: return "ai_socktype not supported";
      case OsConstants.EAI_SYSTEM: return "System error returned in errno";
      default: return "Unknown error";
    }
  }
  public static String strsignal(int signal) {
    String[] names = {"Hangup", "Interrupt", "Quit", "Illegal instruction", "Trap", "Aborted", "Bus error", "Floating point exception", "Killed",
        "User signal 1", "Segmentation fault", "User signal 2", "Broken pipe", "Alarm clock", "Terminated", "Stack fault", "Child exited", "Continue",
        "Stopped (signal)", "Stopped", "Stopped (tty input)", "Stopped (tty output)", "Urgent I/O condition", "CPU time limit exceeded",
        "File size limit exceeded", "Virtual timer expired", "Profiling timer expired", "Window size changed", "I/O possible", "Power failure", "Bad system call"};
    return signal > 0 && signal <= names.length ? names[signal - 1] : signal >= 32 && signal <= 64 ? "Real-time signal " + (signal - 32) : "Unknown signal " + signal;
  }

  // Sockets have no descriptor of their own here: java.net and the native C library have them.

  public static int if_nametoindex(String name) {
    try {
      java.net.NetworkInterface found = java.net.NetworkInterface.getByName(name);
      return found == null ? 0 : found.getIndex();
    } catch (java.net.SocketException e) { return 0; }
  }
  public static String if_indextoname(int index) {
    try {
      java.net.NetworkInterface found = index <= 0 ? null : java.net.NetworkInterface.getByIndex(index);
      return found == null ? null : found.getName();
    } catch (java.net.SocketException e) { return null; }
  }
  public static InetAddress inet_pton(int family, String address) {
    boolean four = family == OsConstants.AF_INET;
    if (!four && family != OsConstants.AF_INET6) return null;
    if (four ? !address.matches("(\\d{1,3}\\.){3}\\d{1,3}") : address.indexOf(':') < 0 || !address.matches("[0-9a-fA-F:.]+")) return null;
    try { return InetAddress.getByName(address); } catch (java.net.UnknownHostException e) { return null; }
  }
  public static FileDescriptor socket(int domain, int type, int protocol) throws ErrnoException { throw missing("socket"); }
  public static void socketpair(int domain, int type, int protocol, FileDescriptor a, FileDescriptor b) throws ErrnoException { throw missing("socketpair"); }
  public static FileDescriptor accept(FileDescriptor fd, InetSocketAddress peer) throws ErrnoException, java.net.SocketException { throw missing("accept"); }
  public static void bind(FileDescriptor fd, InetAddress address, int port) throws ErrnoException, java.net.SocketException { throw missing("bind"); }
  public static void bind(FileDescriptor fd, SocketAddress address) throws ErrnoException, java.net.SocketException { throw missing("bind"); }
  public static void connect(FileDescriptor fd, InetAddress address, int port) throws ErrnoException, java.net.SocketException { throw missing("connect"); }
  public static void connect(FileDescriptor fd, SocketAddress address) throws ErrnoException, java.net.SocketException { throw missing("connect"); }
  public static void listen(FileDescriptor fd, int backlog) throws ErrnoException { throw missing("listen"); }
  public static void shutdown(FileDescriptor fd, int how) throws ErrnoException { throw missing("shutdown"); }
  public static SocketAddress getsockname(FileDescriptor fd) throws ErrnoException { throw missing("getsockname"); }
  public static SocketAddress getpeername(FileDescriptor fd) throws ErrnoException { throw missing("getpeername"); }
  public static void setsockoptInt(FileDescriptor fd, int level, int option, int value) throws ErrnoException { throw missing("setsockoptInt"); }
  public static void setsockoptTimeval(FileDescriptor fd, int level, int option, StructTimeval value) throws ErrnoException { throw missing("setsockoptTimeval"); }
  public static StructTimeval getsockoptTimeval(FileDescriptor fd, int level, int option) throws ErrnoException { throw missing("getsockoptTimeval"); }

  // Guest virtual mappings backed by Java heap arrays and accessible via sun.misc.Unsafe.

  public static long mmap(long address, long byteCount, int prot, int flags, FileDescriptor fd, long offset) throws ErrnoException {
    return check("mmap", doMmap(address, byteCount, prot, flags, fd, offset));
  }
  public static void munmap(long address, long byteCount) throws ErrnoException { check("munmap", doMunmap(address, byteCount)); }
  public static void msync(long address, long byteCount, int flags) throws ErrnoException { check("msync", doMsync(address, byteCount, flags)); }
  public static void mlock(long address, long byteCount) throws ErrnoException { check("mlock", doMlock(address, byteCount)); }
  public static void munlock(long address, long byteCount) throws ErrnoException { check("munlock", doMunlock(address, byteCount)); }
  public static void mincore(long address, long byteCount, byte[] vector) throws ErrnoException { check("mincore", doMincore(address, byteCount, vector)); }
}
