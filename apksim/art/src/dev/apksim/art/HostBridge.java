package dev.apksim.art;

import java.nio.ByteBuffer;

/** native/artbridge.c. Defined in a class loader for each VM (HostArm), so it uses public types only. */
public final class HostBridge implements ArmHost {
  private static Calls calls;

  @Override public void start(String library, String folder, boolean moveSharedData, Calls to) {
    calls = to;
    System.load(library); // the caller's loader owns it
    start0(folder, moveSharedData);
  }

  private static void enter(int index, long frame) { calls.enter(index, frame); }
  private static long resolve(String name, int ask) { return calls.resolve(name, ask); }
  private static void died(Throwable error) { calls.died(error); }
  private static void ended() { calls.ended(); }
  private static int tid() { return calls.tid(); }
  private static String name(int tid, String set) { return calls.name(tid, set); }

  @Override public native void splitLibrary(String path);
  @Override public String refuses(String path) { return refuses0(path); }
  @Override public long call(long function, long registers, long stack, int words) { return call0(function, registers, stack, words); }
  @Override public long loader() { return loader0(); }
  @Override public long stub(int index) { return stub0(index); }
  @Override public long symbol(long module, String name) { return symbol0(module, name); }
  @Override public String where(long address) { return where0(address); }
  @Override public String maps() { return maps0(); }
  @Override public long malloc(long size, long alignment) { return malloc0(size, alignment); }
  @Override public void free(long address) { free0(address); }
  @Override public long size(long address) { return size0(address); }
  @Override public long map(long hint, long size, boolean fixed) { return map0(hint, size, fixed); }
  @Override public boolean protect(long base, long size, int protection) { return protect0(base, size, protection); }
  @Override public boolean unmap(long base, long size) { return unmap0(base, size); }
  @Override public boolean shared(long base, long size) { return shared0(base, size); }
  @Override public long address(ByteBuffer direct) { return address0(direct); }
  @Override public ByteBuffer buffer(long address, long size) { return buffer0(address, size); }

  private static native void start0(String folder, boolean moveSharedData);
  private static native String refuses0(String path);
  private static native long call0(long function, long registers, long stack, int words);
  private static native long loader0();
  private static native long stub0(int index);
  private static native long symbol0(long module, String name);
  private static native String where0(long address);
  private static native String maps0();
  private static native long malloc0(long size, long alignment);
  private static native void free0(long address);
  private static native long size0(long address);
  private static native long map0(long hint, long size, boolean fixed);
  private static native boolean protect0(long base, long size, int protection);
  private static native boolean unmap0(long base, long size);
  private static native boolean shared0(long base, long size);
  private static native long address0(ByteBuffer direct);
  private static native ByteBuffer buffer0(long address, long size);
}
