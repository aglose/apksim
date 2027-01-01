package dev.apksim.art;

import java.nio.ByteBuffer;

/**
 * The Mac's ELF loader, for running an app's ARM64 libraries as they are instead of interpreting them (HostArm). Each VM
 * has its own copy of the library, which belongs to a class loader of its own: HostBridge is defined there, and this
 * interface is what the two sides share. Addresses are the process's.
 */
public interface ArmHost {
  /** What native code calls. */
  interface Calls {
    void enter(int index, long frame);
    long resolve(String name, int ask);
    void died(Throwable error);
    void ended();
    int tid();
    String name(int tid, String set);
  }

  /** ArmRuntime's trap numbers, as artbridge.c's stubs have them. */
  int JAVA_VM = 256, SYSCALL = 264, IMPORTS = 512, LIMIT = 4608;
  /** Where a stub leaves the caller's registers. */
  int VECTORS = 64, FRAME_POINTER = 192, LINK = 200, NUMBER = 208, ERRNO = 216, STACK = 224;

  void start(String library, String folder, boolean moveSharedData, Calls calls);
  /** Why this library cannot run natively, or null. */
  String refuses(String path);
  /** Record the guest location before any library constructors run. */
  void splitLibrary(String path);
  /** Run code with x0 to x7 and v0 to v7 from {@code registers}, and {@code words} of stack arguments. */
  long call(long function, long registers, long stack, int words);
  /** A function that loads a library: (path, error text, its size), giving the module or 0. */
  long loader();
  long stub(int index);
  /** In a module and what it needs, or in every library if {@code module} is 0. */
  /** In a library, in all of them (0), or what an import of that name is given (-1). */
  long symbol(long module, String name);
  String where(long address);
  String maps();
  long malloc(long size, long alignment);
  void free(long address);
  long size(long address);
  long map(long hint, long size, boolean fixed);
  boolean protect(long base, long size, int protection);
  boolean unmap(long base, long size);
  /** Whether munmap and msync of this address come to the engine. */
  boolean shared(long base, long size);
  long address(ByteBuffer direct);
  ByteBuffer buffer(long address, long size);
}
