package dev.apksim;

import android.system.ErrnoException;
import android.system.Int64Ref;
import android.system.OsConstants;
import android.system.StructStat;
import android.system.StructStatVfs;
import android.system.StructTimespec;
import java.io.FileDescriptor;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.lang.foreign.Arena;
import java.lang.foreign.MemorySegment;
import java.lang.foreign.ValueLayout;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.file.AccessMode;
import java.nio.file.Files;
import java.nio.file.InvalidPathException;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.attribute.FileTime;
import java.time.Instant;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;

/**
 * android.system.Os's calls on files (LocalSockets.ShadowSimLinux; issue 1170): each does what the system call of its name
 * does, or throws its errno. Most had no shadow of libcore.io.Linux and answered as if done, and Robolectric's stat, fstat
 * and open looked at neither the file's type, the descriptor nor the flags.
 *
 * <p>The JDK's calls where it has one that is the system call (a stat at each launch, rename, mkdir), so an app that starts
 * with them waits for no foreign function; {@link Libc} for the rest. What stays the host's: the group and other
 * permission bits (LocalSockets.ShadowSimLinux.chmod), and the owner, which is the app or root ({@link FileAttributes}).
 */
final class OsFiles {
  private OsFiles() {}

  private static Path path(String call, String path) throws ErrnoException {
    try {
      if (!path.isEmpty()) return Path.of(path);  // which takes "" for the folder the process is in
    } catch (InvalidPathException e) {
      // no such name
    }
    throw new ErrnoException(call, OsConstants.ENOENT);
  }

  // ---------------------------------------------------------------- what a file is

  static StructStat stat(String call, String path, LinkOption... links) throws ErrnoException {
    Path p = path(call, path);
    boolean folder = path.endsWith("/");  // Path drops it: what a link leads to is meant, and has to be a folder
    StructStat s = stat(call, p, FileAttributes.owner(p), folder ? new LinkOption[0] : links);
    if (folder && !OsConstants.S_ISDIR(s.st_mode)) throw new ErrnoException(call, OsConstants.ENOTDIR);
    return s;
  }

  static StructStat fstat(FileDescriptor fd) throws ErrnoException {
    int n = number("fstat", fd);
    if (HostOs.MAC && !DevicePaths.servesProc()) return hostFstat(fd, n);
    Path p = Path.of("/proc/self/fd/" + n);  // the kernel's path of a descriptor, which on a Mac is devicepaths.c's
    try {
      return stat("fstat", p, FileAttributes.owner(fd));
    } catch (ErrnoException e) {
      throw e.errno == OsConstants.ENOENT ? new ErrnoException("fstat", OsConstants.EBADF) : e;
    }
  }

  /** A Mac's own fstat, for one without the /proc of devicepaths.c: a stat of its /dev/fd tells of another device and mode. */
  private static StructStat hostFstat(FileDescriptor fd, int n) throws ErrnoException {
    try (Arena arena = Arena.ofConfined()) {
      MemorySegment s = arena.allocate(256, 8);  // struct stat
      Libc.call("fstat", n, s);
      int owner = FileAttributes.owner(fd);
      StructTimespec[] t = new StructTimespec[3];  // st_atimespec, st_mtimespec, st_ctimespec
      for (int i = 0; i < 3; i++) t[i] = new StructTimespec(s.get(ValueLayout.JAVA_LONG, 32 + 16 * i), s.get(ValueLayout.JAVA_LONG, 40 + 16 * i));
      return new StructStat(s.get(ValueLayout.JAVA_INT, 0), s.get(ValueLayout.JAVA_LONG, 8), s.get(ValueLayout.JAVA_CHAR, 4),
          s.get(ValueLayout.JAVA_CHAR, 6), owner, owner, s.get(ValueLayout.JAVA_INT, 24), s.get(ValueLayout.JAVA_LONG, 96),
          t[0], t[1], t[2], 4096, s.get(ValueLayout.JAVA_LONG, 104));
    }
  }

  /** What StructStat needs, by name: "*" looks up the names of the owner and the group too. */
  private static final String ATTRIBUTES = "unix:dev,ino,mode,nlink,rdev,size,lastAccessTime,lastModifiedTime,ctime";

  private static StructStat stat(String call, Path p, int owner, LinkOption... links) throws ErrnoException {
    try {
      if (HostOs.WINDOWS) {
        // No unix attribute view on NTFS. Give Android the file type and effective owner access.
        var a = Files.readAttributes(p, java.nio.file.attribute.BasicFileAttributes.class, links);
        int type = a.isSymbolicLink() ? OsConstants.S_IFLNK : a.isDirectory() ? OsConstants.S_IFDIR : OsConstants.S_IFREG;
        int mode = type | (Files.isReadable(p) ? 0444 : 0) | (Files.isWritable(p) ? 0200 : 0)
            | (a.isDirectory() || Files.isExecutable(p) ? 0111 : 0);
        Object key = a.fileKey() != null ? a.fileKey() : p.toAbsolutePath().normalize();
        return new StructStat(1, Integer.toUnsignedLong(key.hashCode()), mode, 1, owner, owner, 0, a.size(),
            time(a.lastAccessTime()), time(a.lastModifiedTime()), time(a.creationTime()), 4096, (a.size() + 511) / 512);
      }
      Map<String, Object> a = Files.readAttributes(p, ATTRIBUTES, links);
      long size = (Long) a.get("size");
      // The JDK does not tell the blocks: a sparse file looks full.
      return new StructStat((Long) a.get("dev"), (Long) a.get("ino"), (Integer) a.get("mode"), (Integer) a.get("nlink"), owner, owner,
          (Long) a.get("rdev"), size, time(a, "lastAccessTime"), time(a, "lastModifiedTime"), time(a, "ctime"), 4096, (size + 511) / 512);
    } catch (IOException e) {
      throw Errnos.of(call, e);
    }
  }

  private static StructTimespec time(Map<String, Object> attributes, String name) {
    return time((FileTime) attributes.get(name));
  }

  private static StructTimespec time(FileTime value) {
    Instant t = value.toInstant();
    return new StructTimespec(t.getEpochSecond(), t.getNano());
  }

  /** The bits of the owner too, or of others for a file of the system's: the Linux image's process may be root, whom nothing is refused. */
  static boolean access(String path, int mode) throws ErrnoException {
    if ((mode & ~7) != 0) throw new ErrnoException("access", OsConstants.EINVAL);
    StructStat s = stat("access", path);
    int bits = s.st_uid == 0 ? s.st_mode : s.st_mode >> 6;
    if ((mode & ~bits & 7) != 0) throw new ErrnoException("access", OsConstants.EACCES);
    List<AccessMode> modes = new ArrayList<>(3);
    if ((mode & OsConstants.R_OK) != 0) modes.add(AccessMode.READ);
    if ((mode & OsConstants.W_OK) != 0) modes.add(AccessMode.WRITE);
    if ((mode & OsConstants.X_OK) != 0) modes.add(AccessMode.EXECUTE);
    Path p = Path.of(path);
    try {
      p.getFileSystem().provider().checkAccess(p, modes.toArray(new AccessMode[0]));
    } catch (IOException e) {
      throw Errnos.of("access", e);
    }
    return true;
  }

  static StructStatVfs statvfs(String path) throws ErrnoException {
    if (HostOs.WINDOWS) {
      try {
        var disk = Files.getFileStore(path("statvfs", path));
        return new StructStatVfs(4096, 4096, disk.getTotalSpace() / 4096, disk.getUnallocatedSpace() / 4096,
            disk.getUsableSpace() / 4096, 0, 0, 0, 0, disk.isReadOnly() ? 1 : 0, 255);
      } catch (IOException e) {
        throw Errnos.of("statvfs", e);
      }
    }
    return beamed(statvfs("statvfs", HostOs.MAC ? "statfs" : "statvfs", path));
  }

  static StructStatVfs fstatvfs(FileDescriptor fd) throws ErrnoException {
    return beamed(statvfs("fstatvfs", HostOs.MAC ? "fstatfs" : "fstatvfs", number("fstatvfs", fd)));
  }

  /** A beamed app is told of the disk StatFs tells it of, not of the visitor's (ShadowSimStatFs). */
  private static StructStatVfs beamed(StructStatVfs s) {
    if (!BeamSandbox.ON) return s;
    long all = ShadowSimStatFs.BEAM_TOTAL, free = all / 2;
    return new StructStatVfs(4096, 4096, all, free, free, all, free, free, 0, s.f_flag, s.f_namemax);
  }

  private static StructStatVfs statvfs(String call, String host, Object file) throws ErrnoException {
    try (Arena arena = Arena.ofConfined()) {
      MemorySegment s = arena.allocate(4096, 8);
      Libc.call(host, file, s);
      if (!HostOs.MAC) {
        long[] f = s.asSlice(0, 11 * 8).toArray(ValueLayout.JAVA_LONG);  // struct statvfs, in StructStatVfs' order
        return new StructStatVfs(f[0], f[1], f[2], f[3], f[4], f[5], f[6], f[7], f[8], f[9], f[10]);
      }
      // A Mac's statvfs counts blocks in 32 bits, so its struct statfs, as native/bionic_sys.c reads it (to_statvfs).
      long size = Integer.toUnsignedLong(s.get(ValueLayout.JAVA_INT, 0));
      long[] n = s.asSlice(8, 6 * 8).toArray(ValueLayout.JAVA_LONG);  // f_blocks, f_bfree, f_bavail, f_files, f_ffree, f_fsid
      int mount = s.get(ValueLayout.JAVA_INT, 64);  // f_flags
      long flags = (mount & 1) | ((mount & 8) != 0 ? OsConstants.ST_NOSUID : 0) | ((mount & 0x10) != 0 ? OsConstants.ST_NODEV : 0)
          | ((mount & 4) != 0 ? OsConstants.ST_NOEXEC : 0);
      return new StructStatVfs(size, size, n[0], n[1], n[2], n[3], n[4], n[4], n[5], flags, 255);
    } catch (ErrnoException e) {
      throw new ErrnoException(call, e.errno);
    }
  }

  // ---------------------------------------------------------------- names

  static FileDescriptor open(String path, int flags, int mode) throws ErrnoException {
    if (path.startsWith("/proc/") && (flags & OsConstants.O_ACCMODE) == OsConstants.O_RDONLY) {
      try {
        return new RandomAccessFile(path, "r").getFD();  // the JDK's opens get Java's clock there (devicepaths.c from_java)
      } catch (IOException e) {
        // a folder, or the errno below
      }
    }
    return Descriptors.owning(Libc.call("open", path, Libc.openFlags(flags), made(mode)));
  }

  static void mkfifo(String path, int mode) throws ErrnoException {
    Libc.call("mkfifo", path, made(mode));
  }

  /** The ends to read from and to write to, each closed with its object or when nothing refers to it. */
  static FileDescriptor[] pipe2(int flags) throws ErrnoException {
    int known = OsConstants.O_CLOEXEC | OsConstants.O_NONBLOCK | OsConstants.O_DIRECT;
    if ((flags & ~known) != 0) throw new ErrnoException("pipe2", OsConstants.EINVAL);
    try (Arena arena = Arena.ofConfined()) {
      MemorySegment ends = arena.allocate(ValueLayout.JAVA_INT, 2);
      if (HostOs.MAC) Libc.call("pipe", ends);
      else Libc.call("pipe2", ends, Libc.openFlags(flags));
      FileDescriptor[] out = new FileDescriptor[2];
      for (int i = 0; i < 2; i++) {
        int n = ends.getAtIndex(ValueLayout.JAVA_INT, i);
        out[i] = Descriptors.owning(n);
        if (HostOs.MAC && (flags & OsConstants.O_CLOEXEC) != 0) Libc.call("fcntl", n, OsConstants.F_SETFD, 1 /* FD_CLOEXEC */);
        if (HostOs.MAC && (flags & OsConstants.O_NONBLOCK) != 0) Libc.call("fcntl", n, OsConstants.F_SETFL, Libc.openFlags(OsConstants.O_NONBLOCK));
      }
      return out;
    }
  }

  static FileDescriptor dup(FileDescriptor fd) throws ErrnoException {
    number("dup", fd);
    synchronized (fd) {  // not closed, and its number not another file's, meanwhile
      return Descriptors.owning(Libc.call("dup", number("dup", fd)));
    }
  }

  /**
   * The descriptor answered only names [to], which may be another's: a close ends it, collecting it does not. A number in
   * use is replaced only where the app was told of it, and EBUSY elsewhere: the process is the JVM's too, whose files
   * and sockets have the others.
   */
  static FileDescriptor dup2(FileDescriptor fd, int to) throws ErrnoException {
    number("dup2", fd);
    synchronized (fd) {
      int n = number("dup2", fd);
      // The process's output is not the app's to redirect (native/bionic_common.c bionic_keeps_output).
      if (to == 1 || to == 2) return Descriptors.naming(to);
      if (to == n || Descriptors.told(to)) return Descriptors.naming(Libc.call("dup2", n, to));
      int free;
      try {
        free = Libc.call("fcntl", n, OsConstants.F_DUPFD, to);  // the first free one from [to] on
      } catch (ErrnoException e) {
        throw new ErrnoException("dup2", e.errno == OsConstants.EINVAL ? OsConstants.EBADF : e.errno);  // no such number
      }
      if (free != to) {
        Libc.call("close", free);
        throw new ErrnoException("dup2", OsConstants.EBUSY);
      }
      return Descriptors.naming(Descriptors.tell(to));
    }
  }

  /** The commands with a number or nothing. A Mac has the first five, and F_DUPFD_CLOEXEC by another number. */
  static int fcntl(FileDescriptor fd, int command, int arg) throws ErrnoException {
    number("fcntl", fd);
    synchronized (fd) {
      int n = number("fcntl", fd);
      if (command == 1034 /* F_GET_SEALS */) {
        int seals = ShadowSimSharedMemory.seals(fd);
        if (seals >= 0) return seals;
      }
      if (command == OsConstants.F_GETFL) return Libc.androidOpenFlags(Libc.call("fcntl", n, command, 0));
      if (command == OsConstants.F_SETFL) return Libc.call("fcntl", n, command, Libc.openFlags(arg));
      if (command == OsConstants.F_DUPFD) return Descriptors.tell(Libc.call("fcntl", n, command, arg));
      if (command == OsConstants.F_DUPFD_CLOEXEC) return Descriptors.tell(Libc.call("fcntl", n, HostOs.MAC ? 67 : command, arg));
      if (HostOs.MAC && (command < 0 || command > OsConstants.F_SETFL)) throw new ErrnoException("fcntl", OsConstants.EINVAL);
      return Libc.call("fcntl", n, command, arg);
    }
  }

  /** The mode something is made with: the owner's bits are the app's to say, the rest are the host's umask's. */
  private static int made(int mode) {
    return mode & 0700 | 0066;
  }

  static void mkdir(String path, int mode) throws ErrnoException {
    Path p = path("mkdir", path);
    try {
      Files.createDirectory(p);
    } catch (IOException e) {
      throw Errnos.of("mkdir", e);
    }
    if ((mode & 0700) != 0700) LocalSockets.ShadowSimLinux.applyMode(path, mode);
  }

  static void rename(String from, String to) throws ErrnoException {
    Path a = path("rename", from), b = path("rename", to);
    try {
      Files.move(a, b, StandardCopyOption.ATOMIC_MOVE);  // rename(2)
    } catch (IOException e) {
      throw Errnos.of("rename", e);
    }
  }

  static void link(String from, String to) throws ErrnoException {
    Path a = path("link", from), b = path("link", to);
    try {
      Files.createLink(b, a);
    } catch (IOException e) {
      throw Errnos.of("link", e);
    }
  }

  static void symlink(String target, String link) throws ErrnoException {
    Path a = path("symlink", target), b = path("symlink", link);
    try {
      Files.createSymbolicLink(b, a);
    } catch (IOException e) {
      throw Errnos.of("symlink", e);
    }
  }

  /** remove, of a file or an empty folder, and unlink, which takes no folder. */
  static void remove(String call, String path) throws ErrnoException {
    Path p = path(call, path);
    if (call.equals("unlink") && Files.isDirectory(p, LinkOption.NOFOLLOW_LINKS)) throw new ErrnoException(call, OsConstants.EISDIR);
    try {
      Files.delete(p);
    } catch (IOException e) {
      throw Errnos.of(call, e);
    }
  }

  static String realpath(String path) throws ErrnoException {
    try {
      return path("realpath", path).toRealPath().toString();
    } catch (IOException e) {
      throw Errnos.of("realpath", e);
    }
  }

  // ---------------------------------------------------------------- open files

  private static int number(String call, FileDescriptor fd) throws ErrnoException {
    int n = fd == null ? -1 : Descriptors.number(fd);
    if (n < 0) throw new ErrnoException(call, OsConstants.EBADF);
    return n;
  }

  private static FileChannel reads(String call, FileDescriptor fd) throws ErrnoException {
    number(call, fd);
    return Descriptors.reads(fd);
  }

  private static FileChannel writes(String call, FileDescriptor fd) throws ErrnoException {
    number(call, fd);
    return Descriptors.writes(fd);
  }

  static void ftruncate(FileDescriptor fd, long length) throws ErrnoException {
    Libc.call("ftruncate", number("ftruncate", fd), length);
  }

  /**
   * The file is made long enough. On Linux by its fallocate; a Mac's blocks are not set aside, so a full disk shows at the
   * write. Not by ftruncate, which cuts off what another thread has written past the new end since the size was read: a
   * Mac's file grows by a 0 at its new last byte, as native code's does (native/bionic_sys.c set_aside). One thread at a
   * time, or that 0 could land on what was written once another's call was done (native code's calls have a lock of their own).
   */
  static synchronized void posix_fallocate(FileDescriptor fd, long offset, long length) throws ErrnoException {
    String call = "posix_fallocate";
    StructStat s = fstat(fd);
    if ((Libc.call("fcntl", number(call, fd), OsConstants.F_GETFL, 0) & OsConstants.O_ACCMODE) == OsConstants.O_RDONLY) {
      throw new ErrnoException(call, OsConstants.EBADF);
    }
    if (OsConstants.S_ISFIFO(s.st_mode)) throw new ErrnoException(call, OsConstants.ESPIPE);
    if (!OsConstants.S_ISREG(s.st_mode)) throw new ErrnoException(call, OsConstants.ENODEV);
    if (offset < 0 || length <= 0) throw new ErrnoException(call, OsConstants.EINVAL);
    if (offset + length < 0) throw new ErrnoException(call, OsConstants.EFBIG);
    int n = number(call, fd);
    if (HostOs.MAC) {
      if (offset + length <= fstat(fd).st_size) return;
      try (Arena arena = Arena.ofConfined()) {
        Libc.callLong("pwrite", n, arena.allocate(1), 1L, offset + length - 1);
      } catch (ErrnoException e) {
        throw new ErrnoException(call, e.errno, e);
      }
      return;
    }
    try {
      Libc.call("fallocate", n, 0, offset, length);
    } catch (ErrnoException e) {
      if (e.errno != OsConstants.EOPNOTSUPP) throw new ErrnoException(call, e.errno, e);
      if (offset + length > fstat(fd).st_size) ftruncate(fd, offset + length);  // a file system without it
    }
  }

  static int readv(FileDescriptor fd, Object[] buffers, int[] offsets, int[] counts) throws ErrnoException {
    FileChannel ch = reads("readv", fd);
    ByteBuffer[] to = slices(buffers, offsets, counts);
    try {
      return (int) Math.max(0, moved("readv", ch.read(to), to));
    } catch (IOException e) {
      throw Errnos.of("readv", e);
    }
  }

  static int writev(FileDescriptor fd, Object[] buffers, int[] offsets, int[] counts) throws ErrnoException {
    FileChannel ch = writes("writev", fd);
    ByteBuffer[] from = slices(buffers, offsets, counts);
    try {
      return (int) moved("writev", ch.write(from), from);
    } catch (IOException e) {
      throw Errnos.of("writev", e);
    }
  }

  /** [n], unless nothing moved where something could: the descriptor does not block. */
  private static long moved(String call, long n, ByteBuffer[] buffers) throws ErrnoException {
    if (n == 0) {
      for (ByteBuffer b : buffers) if (b.hasRemaining()) throw new ErrnoException(call, OsConstants.EAGAIN);
    }
    return n;
  }

  /** Each a byte[] or a ByteBuffer, whose position stays. */
  private static ByteBuffer[] slices(Object[] buffers, int[] offsets, int[] counts) {
    ByteBuffer[] out = new ByteBuffer[buffers.length];
    for (int i = 0; i < out.length; i++) {
      out[i] = buffers[i] instanceof byte[] bytes ? ByteBuffer.wrap(bytes, offsets[i], counts[i])
          : ((ByteBuffer) buffers[i]).duplicate().clear().slice(offsets[i], counts[i]);
    }
    return out;
  }

  static long sendfile(FileDescriptor out, FileDescriptor in, Int64Ref offset, long count) throws ErrnoException {
    return copy("sendfile", in, offset, out, null, Math.min(count, 0x7ffff000), 1 << 16, false);
  }

  /** What is in the pipe now, or as much as one surely holds: more would wait for a reader, who may be the caller. */
  static long splice(FileDescriptor in, Int64Ref inOffset, FileDescriptor out, Int64Ref outOffset, long count) throws ErrnoException {
    boolean pipe = OsConstants.S_ISFIFO(fstat(in).st_mode);
    if (!pipe && !OsConstants.S_ISFIFO(fstat(out).st_mode)) throw new ErrnoException("splice", OsConstants.EINVAL);
    return copy("splice", in, inOffset, out, outOffset, count, 1 << 14, true);
  }

  /** Up to [count] bytes, or what one read of [size] gives; from and to an offset, which moves on, or the file's own. 0 at the end. */
  private static long copy(String call, FileDescriptor from, Int64Ref fromOffset, FileDescriptor to, Int64Ref toOffset,
      long count, int size, boolean once) throws ErrnoException {
    FileChannel in = reads(call, from), out = writes(call, to);
    if (count < 0) throw new ErrnoException(call, OsConstants.EINVAL);
    boolean seeks = OsConstants.S_ISREG(fstat(from).st_mode);
    boolean roomFirst = !seeks && (fcntl(to, OsConstants.F_GETFL, 0) & OsConstants.O_NONBLOCK) != 0;  // what is read cannot be put back
    ByteBuffer b = ByteBuffer.allocate((int) Math.min(count, roomFirst ? 512 /* a Mac's PIPE_BUF */ : size));
    long done = 0;
    try {
      while (done < count) {
        if (roomFirst && !hasRoom(to)) throw new IOException("Resource temporarily unavailable");
        b.clear().limit((int) Math.min(b.capacity(), count - done));
        int n = fromOffset == null ? in.read(b) : in.read(b, fromOffset.value);
        if (n < 0) break;
        if (n == 0) throw new IOException("Resource temporarily unavailable");
        b.flip();
        try {
          while (b.hasRemaining()) {
            int w = toOffset == null ? out.write(b) : out.write(b, toOffset.value);
            if (toOffset != null) toOffset.value += w;
            if (w > 0) continue;
            if (seeks) throw new IOException("Resource temporarily unavailable");  // [to] does not block
            java.util.concurrent.locks.LockSupport.parkNanos(1_000_000);  // another writer took the room
          }
        } finally {
          int left = b.remaining();
          if (fromOffset != null) fromOffset.value += n - left;
          else if (left > 0 && seeks) in.position(in.position() - left);
          done += n - left;
        }
        if (once) break;
      }
    } catch (IOException e) {
      if (done == 0) throw Errnos.of(call, e);
    }
    return done;
  }

  /** Whether a pipe takes PIPE_BUF bytes now. */
  private static boolean hasRoom(FileDescriptor fd) throws ErrnoException {
    try (Arena arena = Arena.ofConfined()) {
      MemorySegment poll = arena.allocate(8, 4);  // struct pollfd: fd, events, revents
      poll.set(ValueLayout.JAVA_INT, 0, number("poll", fd));
      poll.set(ValueLayout.JAVA_SHORT, 4, (short) OsConstants.POLLOUT);
      Object one = HostOs.MAC ? (Object) 1 : (Object) 1L;  // nfds_t
      return Libc.call("poll", poll, one, 0) > 0;
    }
  }

  // ---------------------------------------------------------------- the process's ids

  /** setuid and the like: the app's own id, or -1 for one the call leaves. A device ends an app for most of them (SIGSYS, its seccomp filter). */
  static void setIds(String call, int... ids) throws ErrnoException {
    for (int id : ids) {
      if (id == -1 && (call.equals("setuid") || call.equals("setgid"))) throw new ErrnoException(call, OsConstants.EINVAL);
      if (id != -1 && id != android.os.Process.myUid()) throw new ErrnoException(call, OsConstants.EPERM);
    }
  }
}
