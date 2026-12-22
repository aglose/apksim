package dev.apksim;

import android.net.Credentials;
import android.net.LocalServerSocket;
import android.net.LocalSocket;
import android.net.LocalSocketAddress;
import android.system.OsConstants;
import android.system.StructPollfd;
import java.io.FileDescriptor;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.nio.channels.SelectionKey;
import java.nio.channels.Selector;
import java.nio.channels.ServerSocketChannel;
import java.nio.channels.SocketChannel;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.shadows.ShadowLinux;

/**
 * android.net.LocalServerSocket and LocalSocket (Unix domain sockets, usually in Linux's abstract namespace) for
 * code in this process, and for `adb forward tcp:N localabstract:NAME`. Robolectric has none: its LocalSocketImpl
 * fails at the first native call. A name is bound to a loopback TCP port that only this process knows; abstract,
 * reserved and file-system names share one table, since nothing else here is listening. A server's descriptor can be
 * polled (Os.poll) for a waiting connection, as the Android CLI's layout server does before each accept.
 */
public final class LocalSockets {
  private static final Map<String, Server> BOUND = new ConcurrentHashMap<>();
  private static final Map<FileDescriptor, Server> BY_FD = new ConcurrentHashMap<>();
  /** Local ports of connections made for adb forwards: their peer is the shell user, as adbd's are on a device. */
  private static final Set<Integer> FROM_ADB = ConcurrentHashMap.newKeySet();
  private static final int SHELL_UID = 2000;

  private LocalSockets() {}

  /** A bound name: a non-blocking loopback channel, with a selector for polling it. */
  static final class Server {
    final String name;
    final ServerSocketChannel channel;
    final Selector selector;
    final FileDescriptor fd = new FileDescriptor();

    Server(String name) throws IOException {
      this.name = name;
      channel = ServerSocketChannel.open();
      channel.bind(new InetSocketAddress(InetAddress.getLoopbackAddress(), 0), 50);
      channel.configureBlocking(false);
      selector = Selector.open();
      channel.register(selector, SelectionKey.OP_ACCEPT);
    }

    int port() throws IOException {
      return ((InetSocketAddress) channel.getLocalAddress()).getPort();
    }

    /** Whether a connection is waiting, after waiting up to timeoutMs for one (-1: for ever, 0: not at all). */
    synchronized boolean ready(int timeoutMs) throws IOException {
      if (!channel.isOpen()) return false;
      int n = timeoutMs == 0 ? selector.selectNow() : selector.select(Math.max(0, timeoutMs));
      selector.selectedKeys().clear();
      return n > 0;
    }

    Socket accept() throws IOException {
      while (true) {
        SocketChannel c = channel.accept();
        if (c != null) {
          c.configureBlocking(true);
          Socket s = c.socket();
          s.setTcpNoDelay(true);
          return s;
        }
        if (!channel.isOpen()) throw new IOException("socket closed");
        ready(-1);
      }
    }

    void close() throws IOException {
      BOUND.remove(name, this);
      BY_FD.remove(fd);
      channel.close();
      selector.close();
    }
  }

  static Server listen(String name) throws IOException {
    Server s = new Server(name);
    if (BOUND.putIfAbsent(name, s) != null) {
      s.channel.close();
      s.selector.close();
      throw new IOException("Address already in use: " + name);
    }
    BY_FD.put(s.fd, s);
    return s;
  }

  /** A connection to the socket bound to NAME, or an IOException as connect() gives when nothing listens. */
  static Socket connect(String name, boolean fromAdb) throws IOException {
    Server s = BOUND.get(name);
    if (s == null || !s.channel.isOpen()) throw new IOException("Connection refused: no local socket named " + name);
    // Bound first, so the port is marked before the server can accept the connection and ask who it is from.
    Socket c = new Socket();
    c.bind(new InetSocketAddress(InetAddress.getLoopbackAddress(), 0));
    int port = c.getLocalPort();
    if (fromAdb) FROM_ADB.add(port);
    try {
      c.connect(new InetSocketAddress(InetAddress.getLoopbackAddress(), s.port()));
    } catch (IOException e) {
      FROM_ADB.remove(port);
      c.close();
      throw e;
    }
    c.setTcpNoDelay(true);
    return c;
  }

  @Implements(LocalServerSocket.class)
  public static class ShadowSimLocalServerSocket {
    private Server server;

    @Implementation
    protected void __constructor__(String name) throws IOException {
      server = listen(name);
    }

    @Implementation
    protected void __constructor__(FileDescriptor fd) throws IOException {
      throw new IOException("apksim: a LocalServerSocket on an inherited descriptor is not supported");
    }

    @Implementation
    protected LocalSocketAddress getLocalSocketAddress() {
      return new LocalSocketAddress(server.name);
    }

    @Implementation
    protected LocalSocket accept() throws IOException {
      Socket c = server.accept();
      LocalSocket s = new LocalSocket();
      ShadowSimLocalSocket shadow = Shadow.extract(s);
      shadow.attach(c, FROM_ADB.remove(c.getPort()));
      return s;
    }

    @Implementation
    protected FileDescriptor getFileDescriptor() {
      return server.fd;
    }

    @Implementation
    protected void close() throws IOException {
      server.close();
    }
  }

  @Implements(LocalSocket.class)
  public static class ShadowSimLocalSocket {
    private Socket socket;
    private boolean shellPeer;
    private boolean closed;

    void attach(Socket s, boolean shell) {
      socket = s;
      shellPeer = shell;
    }

    @Implementation
    protected void connect(LocalSocketAddress endpoint) throws IOException {
      if (socket != null) throw new IOException("already connected");
      socket = LocalSockets.connect(endpoint.getName(), false);
    }

    @Implementation
    protected void connect(LocalSocketAddress endpoint, int timeout) throws IOException {
      connect(endpoint);
    }

    @Implementation
    protected void bind(LocalSocketAddress bindpoint) throws IOException {
      throw new IOException("apksim: binding a client LocalSocket is not supported");
    }

    private Socket open() throws IOException {
      if (socket == null) throw new IOException("socket not connected");
      return socket;
    }

    @Implementation
    protected InputStream getInputStream() throws IOException {
      return open().getInputStream();
    }

    @Implementation
    protected OutputStream getOutputStream() throws IOException {
      return open().getOutputStream();
    }

    /** adb's connections come from the shell user (2000), as through adbd; the app's own from the app. */
    @Implementation
    protected Credentials getPeerCredentials() {
      int uid = shellPeer ? SHELL_UID : android.os.Process.myUid();
      return new Credentials(android.os.Process.myPid(), uid, uid);
    }

    @Implementation
    protected void close() throws IOException {
      closed = true;
      if (socket != null) socket.close();
    }

    @Implementation
    protected void shutdownInput() throws IOException {
      open().shutdownInput();
    }

    @Implementation
    protected void shutdownOutput() throws IOException {
      open().shutdownOutput();
    }

    @Implementation
    protected boolean isConnected() {
      return socket != null && socket.isConnected();
    }

    @Implementation
    protected boolean isClosed() {
      return closed;
    }

    @Implementation
    protected boolean isBound() {
      return socket != null;
    }

    @Implementation
    protected boolean isInputShutdown() {
      return socket != null && socket.isInputShutdown();
    }

    @Implementation
    protected boolean isOutputShutdown() {
      return socket != null && socket.isOutputShutdown();
    }

    @Implementation
    protected void setSoTimeout(int n) throws IOException {
      open().setSoTimeout(n);
    }

    @Implementation
    protected int getSoTimeout() throws IOException {
      return open().getSoTimeout();
    }

    @Implementation
    protected void setReceiveBufferSize(int size) {}

    @Implementation
    protected void setSendBufferSize(int n) {}

    @Implementation
    protected FileDescriptor getFileDescriptor() {
      return null;
    }
  }

  /**
   * Os.poll on a LocalServerSocket's descriptor: readable once a connection waits. Other descriptors keep what
   * Robolectric gives, and a mix waits on the servers only.
   */
  @Implements(className = "libcore.io.Linux", isInAndroidSdk = false, minSdk = 26)
  public static class ShadowSimLinux extends ShadowLinux {
    @org.robolectric.annotation.RealObject private Object self;

    /** Os.getpid: as Process.myPid (it answered 0). */
    @Implementation
    protected int getpid() {
      return android.os.Process.myPid();
    }

    /** Os.gettid: as Process.myTid (it answered 0). */
    @Implementation
    protected int gettid() {
      return android.os.Process.myTid();
    }

    /** Os.readlink, which answered null: how an app asks where a descriptor's path in /proc/self/fd leads. */
    @Implementation
    protected String readlink(String path) throws android.system.ErrnoException {
      try {
        return java.nio.file.Files.readSymbolicLink(java.nio.file.Path.of(path)).toString();
      } catch (IOException e) {
        throw errno("readlink", e);
      }
    }

    private static android.system.ErrnoException errno(String call, IOException e) {
      return new android.system.ErrnoException(call, switch (e) {
        case java.nio.file.NotLinkException x -> OsConstants.EINVAL;
        case java.nio.file.NoSuchFileException x -> OsConstants.ENOENT;
        case java.nio.file.AccessDeniedException x -> OsConstants.EACCES;
        default -> OsConstants.EIO;
      });
    }

    /**
     * Os.stat and Os.lstat in /proc say what native code's do. Robolectric's ask java.io.File, for which a descriptor's
     * path in /proc/self/fd is no link, and a pipe's is nothing at all.
     */
    @Implementation
    public android.system.StructStat stat(String path) throws android.system.ErrnoException {
      return inProc(path) ? procStat("stat", path) : FileAttributes.owned(super.stat(path), path);  // lstat's too, which asks this one
    }

    @Implementation
    protected android.system.StructStat lstat(String path) throws android.system.ErrnoException {
      return inProc(path) ? procStat("lstat", path, java.nio.file.LinkOption.NOFOLLOW_LINKS) : super.lstat(path);
    }

    private static boolean inProc(String path) {
      return path != null && (path.equals("/proc") || path.startsWith("/proc/"));
    }

    private static android.system.StructStat procStat(String call, String path, java.nio.file.LinkOption... links) throws android.system.ErrnoException {
      try {
        java.util.Map<String, Object> a = java.nio.file.Files.readAttributes(java.nio.file.Path.of(path), "unix:*", links);
        int owner = path.matches("/proc/(self|\\d+)(/.*)?") ? android.os.Process.myUid() : 0;  // the host's user is the app here
        long size = (Long) a.get("size");
        return new android.system.StructStat((Long) a.get("dev"), (Long) a.get("ino"), (Integer) a.get("mode"), (Integer) a.get("nlink"), owner, owner,
            (Long) a.get("rdev"), size, seconds(a, "lastAccessTime"), seconds(a, "lastModifiedTime"), seconds(a, "ctime"), 4096, (size + 511) / 512);
      } catch (IOException e) {
        throw errno(call, e);
      }
    }

    private static long seconds(java.util.Map<String, Object> attributes, String name) {
      return ((java.nio.file.attribute.FileTime) attributes.get(name)).to(java.util.concurrent.TimeUnit.SECONDS);
    }

    // Os.getuid and the like: as Process.myUid, and as stat tells of the app's files (they answered 0, which is root).
    // An app's group has its uid's number.
    @Implementation
    protected int getuid() {
      return android.os.Process.myUid();
    }

    @Implementation
    protected int geteuid() {
      return android.os.Process.myUid();
    }

    @Implementation
    protected int getgid() {
      return android.os.Process.myUid();
    }

    @Implementation
    protected int getegid() {
      return android.os.Process.myUid();
    }

    /** Robolectric's own poll, for descriptors that are not a LocalServerSocket's. */
    private int original(StructPollfd[] fds, int timeoutMs) throws android.system.ErrnoException {
      try {
        java.lang.reflect.Method m = self.getClass().getDeclaredMethod("$$robo$$libcore_io_Linux$poll", StructPollfd[].class, int.class);
        m.setAccessible(true);
        return (int) m.invoke(self, fds, timeoutMs);
      } catch (java.lang.reflect.InvocationTargetException e) {
        if (e.getCause() instanceof android.system.ErrnoException x) throw x;
        if (e.getCause() instanceof RuntimeException r) throw r;
        if (e.getCause() instanceof Error r) throw r;
        throw new IllegalStateException(e.getCause());
      } catch (ReflectiveOperationException e) {
        throw new IllegalStateException(e);
      }
    }

    /**
     * Os.chmod: the owner's rwx bits of the mode go to the host file; its group and other bits stay as they are, and
     * setuid, setgid and sticky are ignored. A missing file is ENOENT, as on a device. Robolectric left it with no
     * shadow (a no-op), so an app that copied a file and set its permissions read them back unchanged. On a device
     * group and other keep other apps out; here they belong to the host's users and tools reading the slot (ctl.py, a
     * container's mounted volume, CI): ContextImpl's 0771 applied whole made a root container's slot unlistable for
     * the host user.
     */
    @Implementation
    protected void chmod(String path, int mode) throws android.system.ErrnoException {
      applyMode(path, mode);
    }

    /** Os.fchmod: {@link #chmod} of the file the descriptor has open; what is no file with a path (a pipe, a deleted file) keeps its mode. */
    @Implementation
    protected void fchmod(FileDescriptor fd, int mode) throws android.system.ErrnoException {
      requireValid(fd, "fchmod");
      String path;
      try {
        path = Descriptors.path(fd);
      } catch (IOException e) {
        return;
      }
      applyMode(path, mode);
    }

    // Who owns a file, and its extended attributes: FileAttributes.
    @Implementation
    @Override
    protected android.system.StructStat fstat(FileDescriptor fd) throws android.system.ErrnoException {
      android.system.StructStat s = super.fstat(fd);
      return fd != null && fd.valid() ? FileAttributes.owned(s, fd) : s;
    }

    @Implementation
    protected void chown(String path, int uid, int gid) throws android.system.ErrnoException {
      FileAttributes.chown("chown", path, uid, gid);
    }

    @Implementation
    protected void lchown(String path, int uid, int gid) throws android.system.ErrnoException {
      FileAttributes.chown("lchown", path, uid, gid, java.nio.file.LinkOption.NOFOLLOW_LINKS);
    }

    @Implementation
    protected void fchown(FileDescriptor fd, int uid, int gid) throws android.system.ErrnoException {
      requireValid(fd, "fchown");
      FileAttributes.requireOwnIds("fchown", uid, gid);
    }

    @Implementation
    protected byte[] getxattr(String path, String name) throws android.system.ErrnoException {
      return FileAttributes.get(path, name);
    }

    @Implementation
    protected String[] listxattr(String path) throws android.system.ErrnoException {
      return FileAttributes.list(path);
    }

    @Implementation
    protected void removexattr(String path, String name) throws android.system.ErrnoException {
      FileAttributes.remove(path, name);
    }

    @Implementation
    protected void setxattr(String path, String name, byte[] value, int flags) throws android.system.ErrnoException {
      FileAttributes.set(path, name, value, flags);
    }

    private static void requireValid(FileDescriptor fd, String fn) throws android.system.ErrnoException {
      if (fd == null || !fd.valid()) throw new android.system.ErrnoException(fn, OsConstants.EBADF);
    }

    @Implementation
    protected long lseek(FileDescriptor fd, long offset, int whence) throws android.system.ErrnoException {
      return doLseek(fd, offset, whence);
    }

    static long doLseek(FileDescriptor fd, long offset, int whence) throws android.system.ErrnoException {
      requireValid(fd, "lseek");
      try {
        java.nio.channels.FileChannel ch = new java.io.FileInputStream(fd).getChannel();
        long target;
        if (whence == OsConstants.SEEK_SET) {
          target = offset;
        } else if (whence == OsConstants.SEEK_CUR) {
          target = ch.position() + offset;
        } else if (whence == OsConstants.SEEK_END) {
          target = ch.size() + offset;
        } else {
          throw new android.system.ErrnoException("lseek", OsConstants.EINVAL);
        }
        if (target < 0) throw new android.system.ErrnoException("lseek", OsConstants.EINVAL);
        ch.position(target);
        return ch.position();
      } catch (android.system.ErrnoException e) {
        throw e;
      } catch (IOException e) {
        throw new android.system.ErrnoException("lseek", OsConstants.EIO, e);
      }
    }

    @Implementation
    protected void ftruncate(FileDescriptor fd, long length) throws android.system.ErrnoException {
      requireValid(fd, "ftruncate");
      if (length < 0) throw new android.system.ErrnoException("ftruncate", OsConstants.EINVAL);
      try {
        java.nio.channels.FileChannel ch = new java.io.FileOutputStream(fd).getChannel();
        long size = ch.size();
        if (length <= size) {
          ch.truncate(length);
        } else {
          long pos = ch.position();
          ch.write(java.nio.ByteBuffer.wrap(new byte[] {0}), length - 1);
          ch.position(pos);
        }
      } catch (IOException e) {
        throw new android.system.ErrnoException("ftruncate", OsConstants.EIO, e);
      }
    }

    @Implementation
    protected void fsync(FileDescriptor fd) throws android.system.ErrnoException {
      requireValid(fd, "fsync");
      try {
        new java.io.FileOutputStream(fd).getChannel().force(true);
      } catch (IOException e) {
        throw new android.system.ErrnoException("fsync", OsConstants.EIO, e);
      }
    }

    @Implementation
    protected void fdatasync(FileDescriptor fd) throws android.system.ErrnoException {
      requireValid(fd, "fdatasync");
      try {
        new java.io.FileOutputStream(fd).getChannel().force(false);
      } catch (IOException e) {
        throw new android.system.ErrnoException("fdatasync", OsConstants.EIO, e);
      }
    }

    @Implementation
    protected int read(FileDescriptor fd, java.nio.ByteBuffer buffer)
        throws android.system.ErrnoException, java.io.InterruptedIOException {
      requireValid(fd, "read");
      try {
        int n = new java.io.FileInputStream(fd).getChannel().read(buffer);
        return Math.max(0, n);
      } catch (java.nio.channels.AsynchronousCloseException e) {
        throw new java.io.InterruptedIOException(e.getMessage());
      } catch (IOException e) {
        throw new android.system.ErrnoException("read", OsConstants.EIO, e);
      }
    }

    @Implementation
    protected int read(FileDescriptor fd, byte[] bytes, int byteOffset, int byteCount)
        throws android.system.ErrnoException, java.io.InterruptedIOException {
      return read(fd, java.nio.ByteBuffer.wrap(bytes, byteOffset, byteCount));
    }

    @Implementation
    protected int write(FileDescriptor fd, java.nio.ByteBuffer buffer)
        throws android.system.ErrnoException, java.io.InterruptedIOException {
      requireValid(fd, "write");
      try {
        return new java.io.FileOutputStream(fd).getChannel().write(buffer);
      } catch (java.nio.channels.AsynchronousCloseException e) {
        throw new java.io.InterruptedIOException(e.getMessage());
      } catch (IOException e) {
        throw new android.system.ErrnoException("write", OsConstants.EIO, e);
      }
    }

    @Implementation
    protected int write(FileDescriptor fd, byte[] bytes, int byteOffset, int byteCount)
        throws android.system.ErrnoException, java.io.InterruptedIOException {
      return write(fd, java.nio.ByteBuffer.wrap(bytes, byteOffset, byteCount));
    }

    @Implementation
    protected int pread(FileDescriptor fd, java.nio.ByteBuffer buffer, long offset)
        throws android.system.ErrnoException, java.io.InterruptedIOException {
      requireValid(fd, "pread");
      if (offset < 0) throw new android.system.ErrnoException("pread", OsConstants.EINVAL);
      try {
        int n = new java.io.FileInputStream(fd).getChannel().read(buffer, offset);
        return Math.max(0, n);
      } catch (java.nio.channels.AsynchronousCloseException e) {
        throw new java.io.InterruptedIOException(e.getMessage());
      } catch (IOException e) {
        throw new android.system.ErrnoException("pread", OsConstants.EIO, e);
      }
    }

    @Implementation
    @Override
    protected int pread(FileDescriptor fd, byte[] bytes, int byteOffset, int byteCount, long offset)
        throws android.system.ErrnoException, java.io.InterruptedIOException {
      return pread(fd, java.nio.ByteBuffer.wrap(bytes, byteOffset, byteCount), offset);
    }

    @Implementation
    protected int pwrite(FileDescriptor fd, java.nio.ByteBuffer buffer, long offset)
        throws android.system.ErrnoException, java.io.InterruptedIOException {
      requireValid(fd, "pwrite");
      if (offset < 0) throw new android.system.ErrnoException("pwrite", OsConstants.EINVAL);
      try {
        return new java.io.FileOutputStream(fd).getChannel().write(buffer, offset);
      } catch (java.nio.channels.AsynchronousCloseException e) {
        throw new java.io.InterruptedIOException(e.getMessage());
      } catch (IOException e) {
        throw new android.system.ErrnoException("pwrite", OsConstants.EIO, e);
      }
    }

    @Implementation
    protected int pwrite(FileDescriptor fd, byte[] bytes, int byteOffset, int byteCount, long offset)
        throws android.system.ErrnoException, java.io.InterruptedIOException {
      return pwrite(fd, java.nio.ByteBuffer.wrap(bytes, byteOffset, byteCount), offset);
    }

    public static void applyMode(String path, int mode) throws android.system.ErrnoException {
      java.nio.file.attribute.PosixFilePermission[] all = java.nio.file.attribute.PosixFilePermission.values();
      // PosixFilePermission order: OWNER_READ .. OTHERS_EXECUTE, most significant mode bit first (0..2: the owner's).
      try {
        java.nio.file.Path p = java.nio.file.Path.of(path);
        Set<java.nio.file.attribute.PosixFilePermission> set = java.util.EnumSet.noneOf(java.nio.file.attribute.PosixFilePermission.class);
        for (java.nio.file.attribute.PosixFilePermission q : java.nio.file.Files.getPosixFilePermissions(p)) {
          if (q.ordinal() >= 3) set.add(q);
        }
        for (int i = 0; i < 3; i++) {
          if ((mode & (0400 >> i)) != 0) set.add(all[i]);
        }
        java.nio.file.Files.setPosixFilePermissions(p, set);
      } catch (java.nio.file.NoSuchFileException e) {
        throw new android.system.ErrnoException("chmod", OsConstants.ENOENT);
      } catch (java.nio.file.AccessDeniedException e) {
        throw new android.system.ErrnoException("chmod", OsConstants.EPERM);
      } catch (IOException | UnsupportedOperationException e) {
        throw new android.system.ErrnoException("chmod", OsConstants.EIO);
      }
    }

    @Implementation
    protected int poll(StructPollfd[] fds, int timeoutMs) throws android.system.ErrnoException {
      boolean any = false;
      for (StructPollfd p : fds) any |= p.fd != null && BY_FD.containsKey(p.fd);
      if (!any) return original(fds, timeoutMs);
      long end = timeoutMs < 0 ? Long.MAX_VALUE : System.nanoTime() + timeoutMs * 1_000_000L;
      while (true) {
        int ready = 0;
        int ours = 0;
        for (StructPollfd p : fds) {
          p.revents = 0;
          Server s = p.fd == null ? null : BY_FD.get(p.fd);
          if (s == null) continue;
          ours++;
          try {
            if (!s.channel.isOpen()) {
              p.revents = (short) OsConstants.POLLNVAL;
              ready++;
            } else if ((p.events & OsConstants.POLLIN) != 0 && s.ready(0)) {
              p.revents = (short) OsConstants.POLLIN;
              ready++;
            }
          } catch (IOException e) {
            p.revents = (short) OsConstants.POLLERR;
            ready++;
          }
        }
        if (ready > 0 || ours == 0) return ready;
        long left = end - System.nanoTime();
        if (left <= 0) return 0;
        // One server waits on its selector; several take turns in short slices.
        int slice = (int) Math.min(ours == 1 ? Integer.MAX_VALUE : 20, Math.max(1, left / 1_000_000L));
        for (StructPollfd p : fds) {
          Server s = p.fd == null ? null : BY_FD.get(p.fd);
          if (s == null) continue;
          try {
            if (s.ready(timeoutMs < 0 && ours == 1 ? -1 : slice)) break;
          } catch (IOException e) {
            break;
          }
          if (ours == 1) break;
        }
      }
    }
  }

  /**
   * Robolectric's ShadowOs intercepts Os.lseek before it reaches libcore.io.Linux and records the offset in an
   * in-memory map without moving the real descriptor. Replace it so Os.lseek moves the actual file descriptor while
   * keeping the values a test gave ShadowOs.setSysconfValue; without one, sysconf answers what a device's does for the
   * names an app reads /proc or sizes thread pools and caches with. Native code's are bionic.c's (s_sysconf).
   */
  @Implements(android.system.Os.class)
  public static class ShadowSimOs {
    @Implementation
    protected static long sysconf(int name) {
      long set = org.robolectric.util.ReflectionHelpers.callStaticMethod(
          org.robolectric.shadows.ShadowOs.class, "sysconf",
          org.robolectric.util.ReflectionHelpers.ClassParameter.from(int.class, name));
      if (set != -1) return set;
      // Robolectric knows none, and -1 for the clock ticks of /proc/self/stat or the page size of statm turns a sum negative.
      if (name == OsConstants._SC_CLK_TCK) return 100;
      if (name == OsConstants._SC_PAGESIZE || name == OsConstants._SC_PAGE_SIZE) return hostPage();
      if (name == OsConstants._SC_NPROCESSORS_CONF || name == OsConstants._SC_NPROCESSORS_ONLN) {
        return Runtime.getRuntime().availableProcessors();
      }
      // The memory getMemoryInfo and /proc/meminfo tell of.
      if (name == OsConstants._SC_PHYS_PAGES) return ShadowSimActivityManager.memory()[0] / hostPage();
      if (name == OsConstants._SC_AVPHYS_PAGES) return ShadowSimActivityManager.memory()[2] / hostPage();
      return set;
    }

    /** The size the JVM maps memory in, the host's: 16 KB on Apple Silicon. */
    private static long hostPage() {
      try {
        Class<?> unsafe = Class.forName("sun.misc.Unsafe");
        java.lang.reflect.Field f = unsafe.getDeclaredField("theUnsafe");
        f.setAccessible(true);
        return (int) unsafe.getMethod("pageSize").invoke(f.get(null));
      } catch (ReflectiveOperationException e) {
        return 4096;
      }
    }

    @Implementation
    protected static long lseek(FileDescriptor fd, long offset, int whence) throws android.system.ErrnoException {
      return ShadowSimLinux.doLseek(fd, offset, whence);
    }
  }

  /**
   * ParcelFileDescriptor on Robolectric's: its mFd is empty when Robolectric opened the file (the real descriptor lives
   * on a RandomAccessFile, which getFileDescriptor() gives), and only a ParcelFileDescriptor made from a descriptor or
   * a number (adoptFd, fromFd) has a real mFd. So seekTo, which passes mFd to Os.lseek, goes through
   * getFileDescriptor() (BlobStoreManager.Session.openWrite too), and so do the calls that hand the number over
   * ({@link Descriptors}): detachFd gives the caller the number itself, still open whatever happens to this object;
   * adoptFd and fromFd own theirs, which close and the collector close.
   */
  @Implements(android.os.ParcelFileDescriptor.class)
  public static class ShadowSimParcelFileDescriptor extends org.robolectric.shadows.ShadowParcelFileDescriptor {
    @org.robolectric.annotation.RealObject private android.os.ParcelFileDescriptor pfd;

    @Implementation
    protected long seekTo(long pos) throws IOException {
      try {
        return ShadowSimLinux.doLseek(getFileDescriptor(), pos, OsConstants.SEEK_SET);
      } catch (android.system.ErrnoException e) {
        throw e.rethrowAsIOException();
      }
    }

    @Implementation
    protected static android.os.ParcelFileDescriptor adoptFd(int fd) {
      return new android.os.ParcelFileDescriptor(Descriptors.owning(fd));
    }

    @Implementation
    protected static android.os.ParcelFileDescriptor fromFd(int fd) throws IOException {
      return adoptFd(Descriptors.dup(fd));
    }

    /**
     * [pfd]'s descriptor under a listener, told on [handler]'s thread at the close. The framework's own goes through a
     * socket pair the closer writes to, which there is none of here; Robolectric's open keeps the two the same way.
     */
    @Implementation
    protected static android.os.ParcelFileDescriptor wrap(android.os.ParcelFileDescriptor pfd, android.os.Handler handler,
        android.os.ParcelFileDescriptor.OnCloseListener listener) throws IOException {
      if (handler == null) throw new IllegalArgumentException("Handler must not be null");
      if (listener == null) throw new IllegalArgumentException("Listener must not be null");
      android.os.ParcelFileDescriptor out = adoptFd(pfd.detachFd());
      RemoteFds.tell(Shadow.extract(out), handler, listener);
      return out;
    }

    /** The one this one wraps (ContentResolver's are such), which the framework asks for everything. */
    private android.os.ParcelFileDescriptor wrapped() {
      return org.robolectric.util.ReflectionHelpers.getField(pfd, "mWrapped");
    }

    @Implementation
    @Override
    protected int getFd() {
      android.os.ParcelFileDescriptor inner = wrapped();
      if (inner != null) return inner.getFd();
      if (RemoteFds.closed(this)) throw new IllegalStateException("Already closed");
      return Descriptors.number(getFileDescriptor());
    }

    @Implementation
    @Override
    protected long getStatSize() {
      android.os.ParcelFileDescriptor inner = wrapped();
      if (inner != null) return inner.getStatSize();
      FileDescriptor fd = getFileDescriptor();
      if (RemoteFds.hasFile(this)) return super.getStatSize();
      try {
        java.nio.channels.FileChannel ch = new java.io.FileInputStream(fd).getChannel();
        ch.position();  // fails for a pipe or a socket, which has no size
        return ch.size();
      } catch (IOException e) {
        return -1;
      }
    }

    /**
     * A descriptor of its own for the same open file, so with its offset. Robolectric's opens the path again, or, for one
     * it has no path of (ContentResolver's, one read from a Parcel), wraps this one, which then closes with the copy.
     */
    @Implementation
    @Override
    protected android.os.ParcelFileDescriptor dup() throws IOException {
      android.os.ParcelFileDescriptor inner = wrapped();
      if (inner != null) return inner.dup();
      FileDescriptor fd = getFileDescriptor();
      return RemoteFds.hasFile(this) ? RemoteFds.dup(this) : dup(fd);
    }

    /** Robolectric's gives a descriptor of a copy of the file's content, so what was written to it was lost. */
    @Implementation
    protected static android.os.ParcelFileDescriptor dup(FileDescriptor fd) throws IOException {
      return adoptFd(Descriptors.dup(fd));
    }

    @Implementation
    protected int detachFd() {
      android.os.ParcelFileDescriptor inner = wrapped();
      if (inner != null) return inner.detachFd();
      if (RemoteFds.closed(this)) throw new IllegalStateException("Already closed");
      FileDescriptor fd = getFileDescriptor();
      try {
        int number = RemoteFds.inParcel(this) ? Descriptors.takeLeavingCopy(fd) : Descriptors.take(fd);
        RemoteFds.closesWith(this, new android.os.ParcelFileDescriptor.FileDescriptorDetachedException());
        close();
        return number;
      } catch (IOException e) {
        throw new IllegalStateException(e);
      }
    }

    /**
     * Where the framework closes the descriptor a ParcelFileDescriptor was made with, in close and in finalize. Its own
     * way there ends in Os.close, which Robolectric leaves out, so an adopted number stayed open for good.
     */
    @Implementation
    protected static void closeInternal(FileDescriptor fd) {
      if (!Descriptors.closeOwned(fd)) libcore.io.IoUtils.closeQuietly(fd);
    }
  }
}
