package dev.apksim;

import android.system.ErrnoException;
import android.system.OsConstants;
import java.io.IOException;
import java.nio.file.AccessDeniedException;
import java.nio.file.AtomicMoveNotSupportedException;
import java.nio.file.DirectoryNotEmptyException;
import java.nio.file.FileAlreadyExistsException;
import java.nio.file.FileSystemException;
import java.nio.file.NoSuchFileException;
import java.nio.file.NotLinkException;

/** Error numbers as an app knows them, which are Linux's (OsConstants): of the JDK's exceptions, and in words. */
final class Errnos {
  private Errnos() {}

  /** What the host's C library calls the errors the JDK has no class for; a Mac's and glibc's words are the same for these. */
  private static final Object[][] WORDS = {
      {"Not a directory", OsConstants.ENOTDIR}, {"Is a directory", OsConstants.EISDIR}, {"Directory not empty", OsConstants.ENOTEMPTY},
      {"File name too long", OsConstants.ENAMETOOLONG}, {"Too many levels of symbolic links", OsConstants.ELOOP},
      {"Bad file descriptor", OsConstants.EBADF}, {"Invalid argument", OsConstants.EINVAL}, {"Illegal seek", OsConstants.ESPIPE},
      {"Broken pipe", OsConstants.EPIPE}, {"File too large", OsConstants.EFBIG}, {"No space left on device", OsConstants.ENOSPC},
      {"Operation not permitted", OsConstants.EPERM}, {"Read-only file system", OsConstants.EROFS},
      {"Cross-device link", OsConstants.EXDEV}, {"Too many open files", OsConstants.EMFILE},
      {"Resource temporarily unavailable", OsConstants.EAGAIN}};

  /** The JDK tells some errors by class and the rest by the C library's words. No pattern switch, which would be linked during a launch. */
  static ErrnoException of(String call, IOException e) {
    int errno = e instanceof NoSuchFileException ? OsConstants.ENOENT
        : e instanceof FileAlreadyExistsException ? OsConstants.EEXIST
        : e instanceof AccessDeniedException ? OsConstants.EACCES
        : e instanceof DirectoryNotEmptyException ? OsConstants.ENOTEMPTY
        : e instanceof AtomicMoveNotSupportedException ? OsConstants.EXDEV
        : e instanceof NotLinkException ? OsConstants.EINVAL
        : inWords(e instanceof FileSystemException f ? f.getReason() : e.getMessage());
    return new ErrnoException(call, errno, e);
  }

  private static int inWords(String words) {
    if (words != null) {
      for (Object[] w : WORDS) if (words.startsWith((String) w[0])) return (Integer) w[1];
    }
    return OsConstants.EIO;
  }

  /** Os.strerror, which is also the end of every ErrnoException's message. */
  static String text(int errno) {
    String t = errno >= 0 && errno < Texts.OF.length ? Texts.OF[errno] : "";
    return t.isEmpty() ? "Unknown error " + errno : t;
  }

  /** bionic's (libc/private/bionic_errdefs.h), a line for each number from 0; the host's have other numbers and words. */
  private static final class Texts {
    static final String[] OF = """
      Success
      Operation not permitted
      No such file or directory
      No such process
      Interrupted system call
      I/O error
      No such device or address
      Argument list too long
      Exec format error
      Bad file descriptor
      No child processes
      Try again
      Out of memory
      Permission denied
      Bad address
      Block device required
      Device or resource busy
      File exists
      Cross-device link
      No such device
      Not a directory
      Is a directory
      Invalid argument
      File table overflow
      Too many open files
      Inappropriate ioctl for device
      Text file busy
      File too large
      No space left on device
      Illegal seek
      Read-only file system
      Too many links
      Broken pipe
      Math argument out of domain of func
      Math result not representable
      Resource deadlock would occur
      File name too long
      No record locks available
      Function not implemented
      Directory not empty
      Too many symbolic links encountered

      No message of desired type
      Identifier removed
      Channel number out of range
      Level 2 not synchronized
      Level 3 halted
      Level 3 reset
      Link number out of range
      Protocol driver not attached
      No CSI structure available
      Level 2 halted
      Invalid exchange
      Invalid request descriptor
      Exchange full
      No anode
      Invalid request code
      Invalid slot

      Bad font file format
      Device not a stream
      No data available
      Timer expired
      Out of streams resources
      Machine is not on the network
      Package not installed
      Object is remote
      Link has been severed
      Advertise error
      Srmount error
      Communication error on send
      Protocol error
      Multihop attempted
      RFS specific error
      Not a data message
      Value too large for defined data type
      Name not unique on network
      File descriptor in bad state
      Remote address changed
      Can not access a needed shared library
      Accessing a corrupted shared library
      .lib section in a.out corrupted
      Attempting to link in too many shared libraries
      Cannot exec a shared library directly
      Illegal byte sequence
      Interrupted system call should be restarted
      Streams pipe error
      Too many users
      Socket operation on non-socket
      Destination address required
      Message too long
      Protocol wrong type for socket
      Protocol not available
      Protocol not supported
      Socket type not supported
      Operation not supported on transport endpoint
      Protocol family not supported
      Address family not supported by protocol
      Address already in use
      Cannot assign requested address
      Network is down
      Network is unreachable
      Network dropped connection because of reset
      Software caused connection abort
      Connection reset by peer
      No buffer space available
      Transport endpoint is already connected
      Transport endpoint is not connected
      Cannot send after transport endpoint shutdown
      Too many references: cannot splice
      Connection timed out
      Connection refused
      Host is down
      No route to host
      Operation already in progress
      Operation now in progress
      Stale NFS file handle
      Structure needs cleaning
      Not a XENIX named type file
      No XENIX semaphores available
      Is a named type file
      Remote I/O error
      Quota exceeded
      No medium found
      Wrong medium type
      Operation Canceled
      Required key not available
      Key has expired
      Key has been revoked
      Key was rejected by service
      Owner died
      State not recoverable
      Operation not possible due to RF-kill
      Memory page has hardware error""".split("\n", -1);
  }
}
