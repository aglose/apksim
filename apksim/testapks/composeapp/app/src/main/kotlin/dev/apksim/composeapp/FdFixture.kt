package dev.apksim.composeapp

/**
 * The native library testapks/fd-fixture builds (libfdfixture.so): raw file descriptors in native code, which is what
 * ParcelFileDescriptor.detachFd and adoptFd hand over. DescriptorOwnershipTest runs it. A negative result is -errno.
 */
object FdFixture {
  init {
    System.loadLibrary("fdfixture")
  }

  /** The file, opened for reading and writing by native code. */
  external fun open(path: String): Int

  /** A TCP socket, not connected. */
  external fun socket(): Int

  /** The inode [fd] has open, -EBADF when it is closed. A closed number may be another file's the next moment. */
  external fun inode(fd: Int): Long

  /** Up to [max] bytes at the descriptor's offset, or null when read(2) fails. */
  external fun read(fd: Int, max: Int): ByteArray?

  external fun write(fd: Int, bytes: ByteArray): Int

  external fun close(fd: Int): Int
}
