package dev.apksim;

import android.os.Process;
import android.os.UserHandle;
import android.system.ErrnoException;
import android.system.OsConstants;
import android.system.StructStat;
import java.io.FileDescriptor;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.nio.file.AccessDeniedException;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.NoSuchFileException;
import java.nio.file.NotDirectoryException;
import java.nio.file.Path;
import java.nio.file.attribute.PosixFilePermission;
import java.nio.file.attribute.UserDefinedFileAttributeView;
import java.util.List;
import java.util.Set;

/**
 * Who owns a file and its extended attributes, as android.system.Os answers an app (LocalSockets.ShadowSimLinux; issue
 * 1058). Robolectric has none of it: chown to anybody was done without a word, setxattr kept nothing and getxattr was null.
 *
 * <p>The files are the app's on a device, so chown to its own ids (or -1, which leaves one) changes nothing and succeeds,
 * and to any other is EPERM: the host's owner is never changed, and is not asked. The attributes an app may set are the
 * "user." ones of files and folders. They are kept by that name on the host's file, so they go with it, last as long,
 * and native code sees them too (native/bionic_sys.c has the same rules; on Linux the kernel's are these). apksim's own
 * ({@link #APKSIMS}) are not there for the app.
 */
final class FileAttributes {
  private FileAttributes() {}

  /** For chown, lchown and fchown on a file that is there. */
  static void requireOwnIds(String call, int uid, int gid) throws ErrnoException {
    if ((uid != -1 && uid != Process.myUid()) || (gid != -1 && !ownGroup(gid))) throw new ErrnoException(call, OsConstants.EPERM);
  }

  static void chown(String call, String path, int uid, int gid, LinkOption... links) throws ErrnoException {
    if (!Files.exists(Path.of(path), links)) throw new ErrnoException(call, missing(Path.of(path)));
    requireOwnIds(call, uid, gid);
  }

  /** The app's own group and those its process is started with (ProcessList): its shared files', its cache's (ContextImpl), its user's. */
  private static boolean ownGroup(int gid) {
    int uid = Process.myUid();
    return gid == uid || gid == UserHandle.getCacheAppGid(uid) || gid == UserHandle.getSharedAppGid(uid)
        || gid == UserHandle.getUserGid(UserHandle.getUserId(uid));
  }

  /** The top folders of a device's root file system, where files are root's. */
  private static final Set<String> SYSTEM =
      Set.of("system", "system_ext", "vendor", "product", "odm", "apex", "proc", "sys", "dev", "etc", "bin");

  /** Robolectric's answer for a file, whose owner is always 0, with the app's ids where {@link #requireOwnIds} takes them. */
  static StructStat owned(StructStat s, String path) {
    if (path == null) return s;
    Path p = Path.of(path).normalize();
    return !systems(p) && Files.exists(p, LinkOption.NOFOLLOW_LINKS) ? owned(s) : s;
  }

  /** The same for an open descriptor: what has no path (a pipe, a socket, a deleted file) is the app's, which made it. */
  static StructStat owned(StructStat s, FileDescriptor fd) {
    try {
      if (systems(Path.of(RemoteFds.pathOf(fd)))) return s;
    } catch (IOException | ReflectiveOperationException e) {
      // no path
    }
    return owned(s);
  }

  private static boolean systems(Path p) {
    if (!p.isAbsolute()) return false;
    if (p.startsWith("/private/etc")) return true;  // a Mac's /etc, as a descriptor names it
    if (p.startsWith("/proc") && p.getNameCount() > 1 && p.getName(1).toString().matches("self|\\d+")) return false;  // the process's own
    return p.getNameCount() == 0 || SYSTEM.contains(p.getName(0).toString());
  }

  private static StructStat owned(StructStat s) {
    int uid = Process.myUid();
    return new StructStat(s.st_dev, s.st_ino, s.st_mode, s.st_nlink, uid, uid, s.st_rdev, s.st_size, s.st_atim, s.st_mtim,
        s.st_ctim, s.st_blksize, s.st_blocks);
  }

  /** What the names of apksim's own attributes begin with, after "user.". */
  static final String APKSIMS = "apksim.";

  static final int CREATE = 1, REPLACE = 2;  // Linux's XATTR_*
  private static final int VALUE_MAX = 65536, NAME_MAX = 255;
  private static final String USER = "user.";

  static byte[] get(String path, String name) throws ErrnoException {
    UserDefinedFileAttributeView view = allowed("getxattr", path, name, false);
    String own = name.substring(USER.length());
    synchronized (FileAttributes.class) {
      try {
        if (!view.list().contains(own)) throw new ErrnoException("getxattr", OsConstants.ENODATA);
        ByteBuffer value = ByteBuffer.allocate(view.size(own));
        if (value.capacity() > 0) view.read(own, value);
        return value.array();
      } catch (IOException e) {
        throw failed("getxattr", e, OsConstants.EOPNOTSUPP);
      }
    }
  }

  static void set(String path, String name, byte[] value, int flags) throws ErrnoException {
    if ((flags & ~(CREATE | REPLACE)) != 0) throw new ErrnoException("setxattr", OsConstants.EINVAL);
    if (value.length > VALUE_MAX) throw new ErrnoException("setxattr", OsConstants.E2BIG);
    UserDefinedFileAttributeView view = allowed("setxattr", path, name, true);
    String own = name.substring(USER.length());
    synchronized (FileAttributes.class) {  // the check and the write are one call on a device
      boolean there = names("setxattr", view).contains(own);
      if (there && (flags & CREATE) != 0) throw new ErrnoException("setxattr", OsConstants.EEXIST);
      if (!there && (flags & REPLACE) != 0) throw new ErrnoException("setxattr", OsConstants.ENODATA);
      try {
        view.write(own, ByteBuffer.wrap(value));
      } catch (IOException e) {
        throw failed("setxattr", e, OsConstants.ENOSPC);
      }
    }
  }

  static void remove(String path, String name) throws ErrnoException {
    UserDefinedFileAttributeView view = allowed("removexattr", path, name, true);
    String own = name.substring(USER.length());
    synchronized (FileAttributes.class) {
      if (!names("removexattr", view).contains(own)) throw new ErrnoException("removexattr", OsConstants.ENODATA);
      try {
        view.delete(own);
      } catch (IOException e) {
        throw failed("removexattr", e, OsConstants.EIO);
      }
    }
  }

  static String[] list(String path) throws ErrnoException {
    Path p = Path.of(path);
    if (!Files.exists(p)) throw new ErrnoException("listxattr", missing(p));
    if (!Files.isRegularFile(p) && !Files.isDirectory(p)) return new String[0];
    return names("listxattr", view("listxattr", p)).stream().filter(n -> !n.startsWith(APKSIMS)).map(n -> USER + n).toArray(String[]::new);
  }

  /** The file's attributes, for an attribute the app may have there: the kernel's checks before it asks the file system. */
  private static UserDefinedFileAttributeView allowed(String call, String path, String name, boolean write) throws ErrnoException {
    int length = name.getBytes(StandardCharsets.UTF_8).length;
    if (length == 0 || length > NAME_MAX) throw new ErrnoException(call, OsConstants.ERANGE);
    Path p = Path.of(path);
    if (!Files.exists(p)) throw new ErrnoException(call, missing(p));
    int refused = 0;
    if (name.startsWith("security.")) {
      refused = !write ? OsConstants.ENODATA : name.equals("security.selinux") ? OsConstants.EACCES : OsConstants.EPERM;
    } else if (name.startsWith("trusted.")) {
      refused = write ? OsConstants.EPERM : OsConstants.ENODATA;
    } else if (!name.startsWith(USER)) {
      refused = OsConstants.EOPNOTSUPP;
    } else if (!Files.isRegularFile(p) && !Files.isDirectory(p)) {
      refused = write ? OsConstants.EPERM : OsConstants.ENODATA;  // and a pipe is not opened, which would wait for its writer
    } else if (name.startsWith(APKSIMS, USER.length())) {
      refused = call.equals("setxattr") ? OsConstants.EPERM : OsConstants.ENODATA;
    } else if (length == USER.length()) {
      refused = OsConstants.EINVAL;
    } else if (!permits(p, write)) {
      refused = OsConstants.EACCES;
    }
    if (refused != 0) throw new ErrnoException(call, refused);
    return view(call, p);
  }

  private static UserDefinedFileAttributeView view(String call, Path p) throws ErrnoException {
    UserDefinedFileAttributeView view = Files.getFileAttributeView(p, UserDefinedFileAttributeView.class);
    if (view == null) throw new ErrnoException(call, OsConstants.EOPNOTSUPP);
    return view;
  }

  /** The owner's bit too: the Linux image's process may be root, which the kernel lets do anything. */
  private static boolean permits(Path p, boolean write) {
    try {
      return (write ? Files.isWritable(p) : Files.isReadable(p))
          && Files.getPosixFilePermissions(p).contains(write ? PosixFilePermission.OWNER_WRITE : PosixFilePermission.OWNER_READ);
    } catch (IOException e) {
      return false;
    }
  }

  private static List<String> names(String call, UserDefinedFileAttributeView view) throws ErrnoException {
    try {
      return view.list();
    } catch (IOException e) {
      throw failed(call, e, OsConstants.EOPNOTSUPP);  // the host's file system has none
    }
  }

  private static int missing(Path p) {
    for (Path up = p.getParent(); up != null; up = up.getParent()) {
      if (Files.exists(up)) return Files.isDirectory(up) ? OsConstants.ENOENT : OsConstants.ENOTDIR;
    }
    return OsConstants.ENOENT;
  }

  /** The JDK tells these apart by class and the rest by a message. */
  private static ErrnoException failed(String call, IOException e, int otherwise) {
    int errno = e instanceof NoSuchFileException ? OsConstants.ENOENT
        : e instanceof AccessDeniedException ? OsConstants.EACCES
        : e instanceof NotDirectoryException ? OsConstants.ENOTDIR : otherwise;
    return new ErrnoException(call, errno, e);
  }
}
