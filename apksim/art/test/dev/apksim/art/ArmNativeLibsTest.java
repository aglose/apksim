package dev.apksim.art;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.List;
import java.util.zip.CRC32;
import java.util.zip.Deflater;
import java.util.zip.GZIPInputStream;
import java.util.zip.GZIPOutputStream;

/** libz, libjnigraphics, hardware buffers, and libEGL and libGLES without a GPU, as native code calls them. */
final class ArmNativeLibsTest {
  private final Vm vm;
  private final ArmRuntime rt;
  private final ArmRuntime.State state;
  private final ArmCpu cpu;
  private final ArmMemory mem;

  static void run(Path apk) throws Exception {
    Vm vm = new Vm(List.of(), "test.libs");
    try (var threads = vm.threads) {
      if (vm.storage.present("/system/lib64/libz.so")) throw new AssertionError("system library before native mode");
      NativeWay.enable(vm, apk);
      ArmNativeLibsTest test = new ArmNativeLibsTest(vm);
      test.systemLibraries();
      test.missingImports();
      test.zlib();
      test.bitmaps();
      test.buffers();
      test.monotonic();
      test.gl();
      threads.checkFailure();
    }
  }

  private ArmNativeLibsTest(Vm vm) throws Exception {
    this.vm = vm;
    rt = vm.natives.armRuntime();
    mem = rt.mem;
    state = rt.new State();
    rt.attach(state);
    cpu = new ArmCpu(mem);
    cpu.tls = state.tls;
  }

  private long call(String name, long... args) {
    System.arraycopy(args, 0, cpu.x, 0, args.length);
    return rt.libc.call(name, cpu, state);
  }

  private static void check(long expected, long value) {
    if (expected != value) throw new AssertionError("expected " + expected + ", got " + value);
  }

  private long copy(byte[] bytes) {
    long at = mem.allocate(bytes.length + 1);
    mem.put(at, bytes);
    return at;
  }

  private void systemLibraries() throws Exception {
    String dir = "/system/lib64";
    if (!Arrays.asList(vm.storage.children("/system")).contains("lib64")) throw new AssertionError("lib64");
    String[] names = vm.storage.children(dir);
    if (!java.util.Set.of(names).equals(ArmElf.systemLibraries())) throw new AssertionError(Arrays.toString(names));
    for (String name : names) {
      String path = dir + "/" + name;
      byte[] bytes = vm.storage.read(path);
      var b = java.nio.ByteBuffer.wrap(bytes).order(java.nio.ByteOrder.LITTLE_ENDIAN);
      check(0x464c457f, b.getInt(0));
      check(183, b.getShort(18)); // AArch64
      int second = Math.toIntExact(b.getLong(32)) + b.getShort(54);
      check(2, b.getInt(second)); // PT_DYNAMIC
      int dynamic = Math.toIntExact(b.getLong(second + 8));
      check(5, b.getLong(dynamic)); // DT_STRTAB
      check(14, b.getLong(dynamic + 32)); // DT_SONAME
      int offset = Math.toIntExact(b.getLong(dynamic + 8) + b.getLong(dynamic + 40));
      String soname = new String(bytes, offset, name.length(), java.nio.charset.StandardCharsets.US_ASCII);
      if (!name.equals(soname) || bytes[offset + name.length()] != 0) throw new AssertionError(soname);
      if (vm.storage.remove(path) || vm.storage.mayWrite(path)) throw new AssertionError(path);
    }
    if (vm.storage.present(dir + "/unknown.so")) throw new AssertionError("unknown library");
    try (var out = vm.storage.new Cursor(dir + "/libc.so", true, false, false)) {
      throw new AssertionError("opened a system library for writing");
    } catch (java.io.FileNotFoundException expected) {
      if (!expected.getMessage().contains("EACCES")) throw expected;
    }
  }

  private void missingImports() {
    if (rt.host != null) return; // Only the interpreter calls these import traps.
    for (String name : List.of("AMEDIAFORMAT_KEY_WIDTH", "SL_IID_ENGINE", "XA_IID_PLAY")) {
      long cell = rt.resolve(name);
      check(0, mem.read(cell, 8));
      check(cell, rt.resolve(name));
      check(0, rt.system(name));
    }
    for (String name : List.of("AMediaFormat_new", "AMediaExtractor_new")) {
      check(0, rt.function(rt.resolve(name)));
      check(38, mem.read(state.tls + 96, 4)); // ENOSYS
      check(0, rt.system(name));
    }
  }

  /** Run a stream over the input, both sides in steps. Returns the output, and the input bytes used in used[0]. */
  private byte[] stream(String step, long z, byte[] in, int give, int room, long[] used) {
    long from = copy(in), to = mem.allocate(room);
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    int given = 0;
    mem.write(z, 8, from);
    mem.write(z + 8, 4, 0);
    for (int turns = 0; ; turns++) {
      if (turns > 1 << 20) throw new AssertionError("no end");
      if (mem.read(z + 8, 4) == 0) {
        int n = Math.min(give, in.length - given);
        given += n;
        mem.write(z + 8, 4, n);
      }
      mem.write(z + 24, 8, to);
      mem.write(z + 32, 4, room);
      int code = (int) call(step, z, given == in.length && step.equals("deflate") ? 4 : 0);
      out.write(mem.get(to, room - (int) mem.read(z + 32, 4)), 0, room - (int) mem.read(z + 32, 4));
      if (code == 1) break;
      check(0, code);
    }
    used[0] = mem.read(z + 16, 8);
    check(out.size(), mem.read(z + 40, 8));
    return out.toByteArray();
  }

  private void zlib() throws Exception {
    byte[] data = new byte[200_000];
    for (int i = 0; i < data.length; i++) data[i] = (byte) (i % 251 * (i / 1000));
    CRC32 crc = new CRC32();
    crc.update(data);
    long at = copy(data), half = call("crc32", 0, at, 70_001);
    check(0, call("crc32", 0, 0, 0));
    check(crc.getValue(), call("crc32", half, at + 70_001, data.length - 70_001));
    check(0x11e60398, call("adler32", 1, copy("Wikipedia".getBytes()), 9));
    check(0x77073096, mem.read(call("get_crc_table") + 4, 4));

    ByteArrayOutputStream gz = new ByteArrayOutputStream();
    try (GZIPOutputStream out = new GZIPOutputStream(gz)) { out.write(data); }
    byte[] tail = Arrays.copyOf(gz.toByteArray(), gz.size() + 5); // bytes after the end stay unread
    long[] used = new long[1];
    long z = mem.allocate(112), version = copy("1.2.11\0".getBytes());
    for (int bits : new int[] {31, 47}) {
      mem.fill(z, 112, 0);
      check(0, call("inflateInit2_", z, bits, version, 112));
      for (int again = 0; again < 2; again++) {
        if (!Arrays.equals(data, stream("inflate", z, tail, 777, 5000, used))) throw new AssertionError("gzip " + bits);
        check(gz.size(), used[0]);
        check(0, call("inflateReset", z));
      }
      check(0, call("inflateEnd", z));
      check(-2, (int) call("inflate", z, 0));
    }
    for (int bits : new int[] {15, -15, 31}) {
      mem.fill(z, 112, 0);
      check(0, call("deflateInit2_", z, 6, 8, bits, 8, 0, version, 112));
      byte[] packed = stream("deflate", z, data, 30_000, 1000, used);
      check(data.length, used[0]);
      check(0, call("deflateEnd", z));
      if (bits == 31 && !Arrays.equals(data, new GZIPInputStream(new ByteArrayInputStream(packed)).readAllBytes())) throw new AssertionError("gzip");
      mem.fill(z, 112, 0);
      check(0, call("inflateInit2_", z, bits, version, 112));
      if (!Arrays.equals(data, stream("inflate", z, packed, packed.length, 65536, used))) throw new AssertionError("inflate " + bits);
      check(0, call("inflateEnd", z));
    }
    // A sync flush gives out everything so far, on a byte boundary.
    mem.fill(z, 112, 0);
    check(0, call("deflateInit2_", z, 6, 8, -15, 8, 0, version, 112));
    long to = mem.allocate(300_000);
    mem.write(z, 8, at);
    mem.write(z + 8, 4, 1000);
    mem.write(z + 24, 8, to);
    mem.write(z + 32, 4, 300_000);
    check(0, call("deflate", z, 2));
    check(0, mem.read(z + 8, 4));
    check(0xffff0000L, mem.read(mem.read(z + 24, 8) - 4, 4));
    call("deflateEnd", z);

    long size = mem.allocate(8);
    mem.write(size, 8, 300_000);
    check(0, call("compress", to, size, at, data.length));
    byte[] packed = mem.get(to, (int) mem.read(size, 8));
    Deflater same = new Deflater();
    same.setInput(data);
    same.finish();
    byte[] expected = new byte[300_000];
    check(same.deflate(expected), packed.length);
    long back = mem.allocate(data.length);
    mem.write(size, 8, data.length - 1);
    check(-5, call("uncompress", back, size, to, packed.length));
    mem.write(size, 8, data.length);
    check(0, call("uncompress", back, size, to, packed.length));
    check(0, mem.compare(at, back, data.length));
    packed[10] ^= 0x55;
    check(-3, call("uncompress", back, size, copy(packed), packed.length));
  }

  private void bitmaps() {
    Bitmaps.Pixels image = new Bitmaps.Pixels(3, 2);
    int[] pixels = Bitmaps.pixels(image);
    pixels[4] = 0x80402010;
    long ref = state.refs.local(Bitmaps.peer(vm, image)), out = mem.allocate(24);
    check(0, call("AndroidBitmap_getInfo", state.env, ref, out));
    check(3L | 2L << 32, mem.read(out, 8));
    check(12L | 1L << 32, mem.read(out + 8, 8));
    check(0, call("AndroidBitmap_lockPixels", state.env, ref, out));
    long at = mem.read(out, 8);
    check(0x80102040L, mem.read(at + 16, 4)); // red first in memory
    check(0, call("AndroidBitmap_lockPixels", state.env, ref, out));
    check(at, mem.read(out, 8));
    mem.write(at, 4, 0xff0000ffL);
    check(0, call("AndroidBitmap_unlockPixels", state.env, ref));
    check(0xffff0000, pixels[0]);
    check(0, call("AndroidBitmap_unlockPixels", state.env, ref));
    check(-1, call("AndroidBitmap_unlockPixels", state.env, ref));
    image.config = "RGB_565";
    pixels[0] = 0xffff8000;
    call("AndroidBitmap_lockPixels", state.env, ref, out);
    check(0xfc00, mem.read(mem.read(out, 8), 2));
    call("AndroidBitmap_unlockPixels", state.env, ref);
    check(0xffff8200, pixels[0]);
    image.config = "RGBA_F16";
    image.space = Tones.space(vm, 3);
    image.putHalf(1, 0x3c00b40038004100L);
    check(406913024, call("AndroidBitmap_getDataSpace", state.env, ref));
    check(0, call("AndroidBitmap_lockPixels", state.env, ref, out));
    at = mem.read(out, 8);
    check(0x3c00b40038004100L, mem.read(at + 8, 8));
    mem.write(at, 8, 0x3c0000003c004000L);
    check(0, call("AndroidBitmap_unlockPixels", state.env, ref));
    check(0x3c0000003c004000L, image.halves()[0]);
    check(0xffffff00, pixels[0]);
    check(-1, call("AndroidBitmap_getInfo", state.env, state.refs.local("text"), out));
  }

  private void buffers() {
    long about = mem.allocate(40), out = mem.allocate(8);
    mem.fill(about, 40, 0);
    mem.write(about, 4, 5);
    mem.write(about + 4, 4, 4);
    mem.write(about + 8, 4, 1);
    mem.write(about + 12, 4, 1);
    mem.write(about + 16, 8, 0x33);
    check(0, call("AHardwareBuffer_allocate", about, out));
    long buffer = mem.read(out, 8);
    mem.fill(about, 40, 0);
    call("AHardwareBuffer_describe", buffer, about);
    check(5L | 4L << 32, mem.read(about, 8));
    check(5, mem.read(about + 24, 4));
    check(0, call("AHardwareBuffer_lock", buffer, 0x33, -1, 0, out));
    mem.write(mem.read(out, 8) + 5 * 4 * 4 - 4, 4, 1);
    check(0, call("AHardwareBuffer_unlock", buffer, 0));
    long ref = call("AHardwareBuffer_toHardwareBuffer", state.env, buffer);
    call("AHardwareBuffer_release", buffer);
    // The wrapper retains the native allocation. Converting back only borrows its reference.
    check(buffer, call("AHardwareBuffer_fromHardwareBuffer", state.env, ref));
    check(0, call("AHardwareBuffer_getId", buffer, out));
    Object java = state.refs.ref(ref);
    check(mem.read(out, 8), (long) vm.call(java, "getId", "()J"));
    vm.call(java, "close", "()V");
    vm.call(java, "close", "()V");
    check(0, call("AHardwareBuffer_fromHardwareBuffer", state.env, ref));
    check(-22, call("AHardwareBuffer_getId", buffer, out));

    // A guest CPU write is visible in the immutable hardware bitmap, even after closing the buffer.
    Object made = vm.callStatic(HardwareBuffers.TYPE, "create", "(IIIIJ)" + HardwareBuffers.TYPE, 2, 1, 1, 1, 0x130L);
    long handle = call("AHardwareBuffer_fromHardwareBuffer", state.env, state.refs.local(made));
    check(0, call("AHardwareBuffer_lock", handle, 0x30, -1, 0, out));
    mem.write(mem.read(out, 8) + 4, 4, 0xff563412L);
    check(0, call("AHardwareBuffer_unlock", handle, 0));
    Object copy = vm.callStatic(Bitmaps.TYPE, "wrapHardwareBuffer",
        "(" + HardwareBuffers.TYPE + "Landroid/graphics/ColorSpace;)" + Bitmaps.TYPE, made, null);
    vm.call(made, "close", "()V");
    check(0xff123456, Bitmaps.pixels(Bitmaps.image(copy))[1]);
    check(-22, call("AHardwareBuffer_getId", handle, out));

    // PRIVATE has no public planes. Each wrapper keeps the same frame alive after reader closure.
    String readerType = "Landroid/media/ImageReader;";
    Object reader = vm.callStatic(readerType, "newInstance", "(IIIIJ)" + readerType, 2, 1, 34, 1, 0x300L);
    Vm.Obj surface = (Vm.Obj) vm.call(reader, "getSurface", "()Landroid/view/Surface;");
    ((GuestSurface) surface.data).post(new int[]{0xff123456, 0xffabcdef}, 2, 1, 2);
    Object image = vm.call(reader, "acquireNextImage", "()Landroid/media/Image;");
    check(0, ((Object[]) vm.call(image, "getPlanes", "()[Landroid/media/Image$Plane;")).length);
    Object first = vm.call(image, "getHardwareBuffer", "()" + HardwareBuffers.TYPE);
    Object second = vm.call(image, "getHardwareBuffer", "()" + HardwareBuffers.TYPE);
    vm.call(reader, "close", "()V");
    vm.call(image, "close", "()V");
    handle = call("AHardwareBuffer_fromHardwareBuffer", state.env, state.refs.local(first));
    check(handle, call("AHardwareBuffer_fromHardwareBuffer", state.env, state.refs.local(second)));
    vm.call(first, "close", "()V");
    check(-22, call("AHardwareBuffer_lock", handle, 3, -1, 0, out));
    check(0xffabcdef, rt.libc.bitmaps.frame(handle).pixels()[1]);
    vm.call(second, "close", "()V");
    check(-22, call("AHardwareBuffer_getId", handle, out));
    mem.write(about + 8, 4, 2);
    check(-22, call("AHardwareBuffer_allocate", about, out));
  }

  /** Java and translated frame consumers compare timestamps to the same monotonic clock. */
  private void monotonic() {
    long ptr = mem.allocate(16);
    long before = (long) vm.callStatic("Ljava/lang/System;", "nanoTime", "()J");
    check(0, call("clock_gettime", 1, ptr));
    long nativeTime = mem.read(ptr, 8) * 1_000_000_000L + mem.read(ptr + 8, 8);
    long uptime = (long) vm.callStatic("Landroid/os/SystemClock;", "elapsedRealtimeNanos", "()J");
    if (nativeTime < before || uptime < nativeTime || uptime > System.nanoTime())
      throw new AssertionError("monotonic clock mismatch");
    long[] frame = {0};
    Vm.Obj callback = new Vm.Obj("Landroid/view/Choreographer$FrameCallback;");
    callback.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("doFrame(J)V"); }
      public Object call(Vm vm, String key, Object[] words) { frame[0] = (long) words[1]; return null; }
    };
    Object choreographer = vm.callStatic(FrameCallbacks.CHOREOGRAPHER, "getInstance", "()" + FrameCallbacks.CHOREOGRAPHER);
    vm.call(choreographer, "postFrameCallback", "(" + callback.type + ")V", callback);
    while (frame[0] == 0) {
      long now = System.nanoTime();
      if (now - uptime > 5_000_000_000L) throw new AssertionError("no frame callback");
      if (!vm.framework.loopers.dispatchNanos(now, false))
        java.util.concurrent.locks.LockSupport.parkNanos(Math.min(10_000_000L, vm.framework.loopers.delayNanos(now)));
    }
    if (frame[0] < uptime || frame[0] > ArmLooper.clock(1)) throw new AssertionError("frame time outside monotonic interval");
    mem.free(ptr);
  }

  private void sharedGlState(SoftwareEgl egl, long dpy, long surf, long ctx, long shared) {
    long scratch = mem.allocate(20);
    String[] extensions = ((String) egl.gl("glGetString", new Object[]{0x1f03})).split(" ");
    call("glGetIntegerv", 0x821d, scratch);
    check(extensions.length, mem.read(scratch, 4));
    for (int i = 0; i < extensions.length; i++) {
      String extension = mem.string(call("glGetStringi", 0x1f03, i), 128);
      if (!extension.startsWith("GL_") || !extension.equals(extensions[i])) throw new AssertionError(extension);
    }
    check(0, call("glGetStringi", 0x1f03, extensions.length));
    check(0x501, (int) egl.gl("glGetError", new Object[0]));
    check(0, call("glGetError"));
    check(0, rt.system("glUnknownExtensionEXT"));
    check(rt.system("glGetStringi"), call("eglGetProcAddress", copy("glGetStringi\0".getBytes())));

    // Query the original floats from C, before the clear gets rounded to eight bits.
    int quarter = Float.floatToRawIntBits(.25f), one = Float.floatToRawIntBits(1f);
    egl.gl("glClearColor", new Object[]{quarter, 0, one, quarter});
    call("glGetFloatv", 0xc22, scratch);
    check(quarter, mem.read(scratch, 4));
    check(one, mem.read(scratch + 8, 4));
    check(quarter, mem.read(scratch + 12, 4));
    call("glDepthMask", 0xabcd00);
    mem.write(scratch, 4, 0x76543211);
    call("glGetBooleanv", 0xb72, scratch);
    check(0x76543200, mem.read(scratch, 4)); // GLboolean occupies exactly one byte.
    boolean[] mask = {true, true};
    egl.gl("glGetBooleanv", new Object[]{0xb72, mask, 1});
    if (!mask[0] || mask[1]) throw new AssertionError("wrong depth mask");
    egl.gl("glDepthMask", new Object[]{1});

    call("glGenBuffers", 1, scratch);
    call("glBindBuffer", 0x8892, mem.read(scratch, 4));
    call("glBufferData", 0x8892, 16, 0, 0x88e8);
    int used = mem.used();
    long ptr = call("glMapBufferRange", 0x8892, 4, 8, 2);
    if (ptr == 0) throw new AssertionError("unmapped buffer");
    mem.write(ptr + 3, 1, 37);
    check(0, call("glMapBufferRange", 0x8892, 0, 1, 1));
    check(0x502, call("glGetError"));
    long fence = call("glFenceSync", 0x9117, 0);
    check(1, call("eglMakeCurrent", dpy, surf, surf, shared));
    call("glBindBuffer", 0x8892, mem.read(scratch, 4));
    check(1, (int) egl.gl("glUnmapBuffer", new Object[]{0x8892}));
    check(used, mem.used());
    java.nio.ByteBuffer data = (java.nio.ByteBuffer) egl.gl("glMapBufferRange", new Object[]{0x8892, 6, 2, 3});
    check(2, data.capacity());
    check(37, data.get(1));
    data.put(0, (byte) 91);
    check(1, call("glUnmapBuffer", 0x8892));
    check(0, call("glMapBufferRange", 0x8892, 0x100000000L, 1, 1));
    check(0x501, call("glGetError"));
    check(91, mem.read(call("glMapBufferRange", 0x8892, 6, 1, 1), 1));
    call("glDeleteBuffers", 1, scratch); // deleting a mapped buffer releases the guest mapping
    check(used, mem.used());
    mem.free(scratch);

    check(1, (int) egl.gl("glIsSync", new Object[]{fence}));
    check(0x911a, call("glClientWaitSync", fence, 1, 5_000_000_000L));
    egl.gl("glDeleteSync", new Object[]{fence});
    check(1, call("eglMakeCurrent", dpy, surf, surf, ctx));
    check(0, call("glIsSync", fence));
    check(0x911d, call("glClientWaitSync", fence, 0, 0));
    check(0x501, call("glGetError"));
  }

  private void image(long dpy) {
    long desc = mem.allocate(40), out = mem.allocate(8);
    mem.fill(desc, 40, 0);
    for (int i = 0; i < 4; i++) mem.write(desc + 4L * i, 4, 1);
    mem.write(desc + 16, 8, 0x130);
    check(0, call("AHardwareBuffer_allocate", desc, out));
    long buffer = mem.read(out, 8);
    check(0, call("AHardwareBuffer_lock", buffer, 0x30, -1, 0, out));
    mem.write(mem.read(out, 8), 4, 0xff332211L);
    check(0, call("AHardwareBuffer_unlock", buffer, 0));
    long client = call("eglGetNativeClientBufferANDROID", buffer);
    long image = call("eglCreateImageKHR", dpy, 0, 0x3140, client, 0);
    if (image == 0) throw new AssertionError("no EGL image");
    call("AHardwareBuffer_release", buffer); // the image now owns the last reference
    call("glGenTextures", 1, out);
    call("glBindTexture", 0xde1, mem.read(out, 4));
    call("glEGLImageTargetTexture2DOES", 0xde1, image);
    check(0, call("glGetError"));
    check(1, call("eglDestroyImageKHR", dpy, image));
    check(0, call("eglDestroyImageKHR", dpy, image));
    check(0x300c, call("eglGetError"));
    call("glEGLImageTargetTexture2DOES", 0xde1, image);
    check(0x501, call("glGetError"));
    // An invalid rebind cannot erase the texture, even after both original handles were released.
    call("glGenFramebuffers", 1, out + 4);
    call("glBindFramebuffer", 0x8d40, mem.read(out + 4, 4));
    call("glFramebufferTexture2D", 0x8d40, 0x8ce0, 0xde1, mem.read(out, 4), 0);
    call("glReadPixels", 0, 0, 1, 1, 0x1908, 0x1401, desc);
    check(0xff332211L, mem.read(desc, 4));
    call("glDeleteFramebuffers", 1, out + 4);
    call("glDeleteTextures", 1, out);
    check(0, call("glGetError"));
  }

  private void gl() {
    // Error paths without a valid display or context.
    check(0, call("eglInitialize", 0, 0, 0));
    check(0x3008, call("eglGetError"));
    check(0x3000, call("eglGetError"));
    check(0, call("glCreateShader", 0x8b31));
    long attribute = mem.allocate(24);
    mem.fill(attribute, 24, 0x55);
    call("glGetActiveAttrib", 1, 0, 8, attribute, attribute + 4, attribute + 8, attribute + 12);
    // No current context. Neither the three outputs nor the name or its guard may change.
    for (int offset = 0; offset < 24; offset += 4) check(0x55555555, mem.read(attribute + offset, 4));
    check(0, call("glGetError"));
    long draw = call("eglGetProcAddress", copy("glDrawArrays\0".getBytes()));
    if (draw == 0 || draw != rt.system("glDrawArrays")) throw new AssertionError("glDrawArrays at " + draw);
    check(0, call("eglGetProcAddress", copy("noSuchFunction\0".getBytes())));
    check(0, rt.system("noSuchFunction"));
    check(0, call("eglGetProcAddress", copy("glUnknownExtensionEXT\0".getBytes())));

    // Full native EGL + OpenGL ES 3.0 pbuffer pipeline.
    long dpy = call("eglGetDisplay", 0);
    if (dpy == 0) throw new AssertionError("native eglGetDisplay returned EGL_NO_DISPLAY");
    long maj = mem.allocate(4), min = mem.allocate(4);
    check(1, call("eglInitialize", dpy, maj, min));
    check(1, mem.read(maj, 4));
    check(4, mem.read(min, 4));
    long cfgAttrs = mem.allocate(24);
    mem.write(cfgAttrs, 4, 0x3040); mem.write(cfgAttrs + 4, 4, 0x40); // EGL_RENDERABLE_TYPE = ES3
    mem.write(cfgAttrs + 8, 4, 0x3033); mem.write(cfgAttrs + 12, 4, 1); // PBUFFER
    mem.write(cfgAttrs + 16, 4, 0x3038); // EGL_NONE
    long cfgs = mem.allocate(8), numCfg = mem.allocate(4);
    check(1, call("eglChooseConfig", dpy, cfgAttrs, 0, 0, numCfg));
    check(1, mem.read(numCfg, 4)); // Only the backing RGBA config is enumerated in native EGL.
    check(1, call("eglGetConfigs", dpy, 0, 0, numCfg));
    check(1, mem.read(numCfg, 4));
    check(1, call("eglChooseConfig", dpy, cfgAttrs, cfgs, 1, numCfg));
    check(1, mem.read(numCfg, 4));
    check(1, call("eglGetConfigs", dpy, cfgs, 0, numCfg));
    check(0, mem.read(numCfg, 4));
    check(1, call("eglGetConfigs", dpy, cfgs, Integer.MAX_VALUE, numCfg));
    check(1, mem.read(numCfg, 4)); // Caller capacity is not an allocation request.
    long cfg = mem.read(cfgs, 8);
    if (cfg == 0) throw new AssertionError("missing native EGLConfig");
    long ctxAttrs = mem.allocate(12);
    mem.write(ctxAttrs, 4, 0x3098); mem.write(ctxAttrs + 4, 4, 3); mem.write(ctxAttrs + 8, 4, 0x3038);
    long ctx = call("eglCreateContext", dpy, cfg, 0, ctxAttrs);
    if (ctx == 0) throw new AssertionError("native eglCreateContext failed");
    long surfAttrs = mem.allocate(20);
    mem.write(surfAttrs, 4, 0x3057); mem.write(surfAttrs + 4, 4, 4);
    mem.write(surfAttrs + 8, 4, 0x3056); mem.write(surfAttrs + 12, 4, 4);
    mem.write(surfAttrs + 16, 4, 0x3038);
    long surf = call("eglCreatePbufferSurface", dpy, cfg, surfAttrs);
    if (surf == 0) throw new AssertionError("native eglCreatePbufferSurface failed");
    check(1, call("eglMakeCurrent", dpy, surf, surf, ctx));
    check(ctx, call("eglGetCurrentContext"));
    SoftwareEgl egl = vm.framework.graphics.egl;
    Vm.Obj current = (Vm.Obj) egl.call(vm, "eglGetCurrentContext", "Landroid/opengl/EGLContext;", new Object[0]);
    check(ctx, (long) vm.call(current, "getNativeHandle", "()J"));
    Vm.Obj shared = (Vm.Obj) egl.call(vm, "eglCreateContext", current.type,
        new Object[]{egl.fromNative(dpy), egl.fromNative(cfg), current, new int[]{0x3098, 3, 0x3038}, 0});
    long exported = (long) vm.call(shared, "getNativeHandle", "()J");
    sharedGlState(egl, dpy, surf, ctx, exported);
    check(1, call("eglDestroyContext", dpy, exported));
    if (egl.fromNative(exported) != null) throw new AssertionError("destroyed Java context still exported");
    check(surf, call("eglGetCurrentSurface", 0x3059));
    String ver = mem.string(call("glGetString", 0x1f02), 64);
    if (!ver.startsWith("OpenGL ES 3.0")) throw new AssertionError("unexpected native GL_VERSION: " + ver);

    // Clear with floats in v[0..3] and read back RGBA bytes into guest memory.
    cpu.v[0] = Float.floatToRawIntBits(1f);
    cpu.v[1] = 0;
    cpu.v[2] = Float.floatToRawIntBits(0.5f);
    cpu.v[3] = Float.floatToRawIntBits(1f);
    call("glClearColor");
    call("glClear", 0x4000);
    long rgba = mem.allocate(16);
    call("glReadPixels", 0, 0, 1, 1, 0x1908, 0x1401, rgba);
    check(0xff, mem.read(rgba, 1));
    check(0x00, mem.read(rgba + 1, 1));
    check(0x80, mem.read(rgba + 2, 1));
    check(0xff, mem.read(rgba + 3, 1));

    mem.write(rgba + 4, 4, 0x11223344);
    call("glPixelStorei", 0xd05, 8);
    call("glReadPixels", 0, 0, 1, 2, 0x1908, 0x1401, rgba);
    check(0x11223344, mem.read(rgba + 4, 4)); // GL_PACK_ALIGNMENT leaves padding alone.
    check(0xff, mem.read(rgba + 8, 1));

    long fb = mem.allocate(8);
    call("glGenFramebuffers", 1, fb);
    call("glBindFramebuffer", 0x8ca8, mem.read(fb, 4));
    mem.write(rgba, 4, 0x12345678);
    call("glReadPixels", 0, 0, 1, 1, 0x1908, 0x1401, rgba);
    check(0x506, call("glGetError"));
    check(0x12345678, mem.read(rgba, 4));
    call("glGenRenderbuffers", 1, fb + 4);
    call("glBindRenderbuffer", 0x8d41, mem.read(fb + 4, 4));
    call("glRenderbufferStorageMultisample", 0x8d41, 4, 0x8058, 4, 4);
    call("glFramebufferRenderbuffer", 0x8ca8, 0x8ce0, 0x8d41, mem.read(fb + 4, 4));
    call("glReadPixels", 0, 0, 1, 1, 0x1908, 0x1401, rgba);
    check(0x12345678, mem.read(rgba, 4));
    call("glDeleteFramebuffers", 1, fb);
    call("glDeleteRenderbuffers", 1, fb + 4);
    call("glReadPixels", 0, 0, 1, 1, 0x1908, 0x1401, rgba);
    check(0xff, mem.read(rgba, 1)); // A pending error must not suppress a successful read.
    check(0x502, call("glGetError"));

    call("glReadPixels", 0, 0, Integer.MAX_VALUE, 2, 0x1908, 0x1401, rgba);
    check(0x501, call("glGetError"));
    call("glGenBuffers", Integer.MAX_VALUE, rgba);
    check(0x501, call("glGetError"));

    // Compile ES 3.0 shaders from guest C strings, upload VBO, draw triangle, verify pixel.
    long vsSrc = copy("#version 300 es\nlayout(location=0) in vec2 p;\nvoid main(){gl_Position=vec4(p,0.0,1.0);}\0".getBytes());
    long fsSrc = copy("#version 300 es\nprecision mediump float;\nout vec4 c;\nvoid main(){c=vec4(0.0,1.0,0.0,1.0);}\0".getBytes());
    long ptrArr = mem.allocate(8);
    long vs = call("glCreateShader", 0x8b31);
    mem.write(ptrArr, 8, vsSrc);
    call("glShaderSource", vs, 1, ptrArr, 0);
    call("glCompileShader", vs);
    long fs = call("glCreateShader", 0x8b30);
    mem.write(ptrArr, 8, fsSrc);
    call("glShaderSource", fs, 1, ptrArr, 0);
    call("glCompileShader", fs);
    long prog = call("glCreateProgram");
    call("glAttachShader", prog, vs);
    call("glAttachShader", prog, fs);
    call("glLinkProgram", prog);
    call("glGetActiveAttrib", prog, 0, 2, attribute, attribute + 4, attribute + 8, attribute + 12);
    check(1, mem.read(attribute, 4));
    check(1, mem.read(attribute + 4, 4));
    check(0x8b50, mem.read(attribute + 8, 4)); // GL_FLOAT_VEC2
    check('p', mem.read(attribute + 12, 2)); // includes the terminator
    check(0x55, mem.read(attribute + 14, 1));
    call("glGetActiveAttrib", prog, 0, 1, attribute, attribute + 4, attribute + 8, attribute + 16);
    check(0, mem.read(attribute, 4));
    check(0, mem.read(attribute + 16, 1));
    check(0x55, mem.read(attribute + 17, 1));
    check(0, call("glGetError"));
    call("glGetActiveAttrib", prog, 1, 2, attribute, attribute + 4, attribute + 8, attribute + 12);
    check(0x501, call("glGetError"));
    call("glUseProgram", prog);
    long vboId = mem.allocate(4);
    call("glGenBuffers", 1, vboId);
    long vbo = mem.read(vboId, 4);
    call("glBindBuffer", 0x8892, vbo);
    long verts = mem.allocate(24);
    float[] tri = {-1f, -1f, 3f, -1f, -1f, 3f};
    for (int i = 0; i < tri.length; i++) mem.write(verts + 4L * i, 4, Float.floatToRawIntBits(tri[i]));
    call("glBufferData", 0x8892, 24, verts, 0x88e4);
    call("glEnableVertexAttribArray", 0);
    call("glVertexAttribPointer", 0, 2, 0x1406, 0, 0, 0);
    call("glDrawArrays", 4, 0, 3);
    call("glReadPixels", 1, 1, 1, 1, 0x1908, 0x1401, rgba);
    check(0x00, mem.read(rgba, 1));
    check(0xff, mem.read(rgba + 1, 1));
    check(0x00, mem.read(rgba + 2, 1));
    check(0xff, mem.read(rgba + 3, 1));
    check(0, call("glGetError"));

    image(dpy);

    // Native window surface via ANativeWindow_fromSurface -> eglCreateWindowSurface -> eglSwapBuffers.
    int[] posted = new int[1];
    GuestSurface gs = new GuestSurface(vm, 2, 2, img -> posted[0] = img.getRGB(0, 0), false);
    long surfaceRef = state.refs.local(gs.surface);
    long nativeWin = call("ANativeWindow_fromSurface", state.env, surfaceRef);
    if (nativeWin == 0) throw new AssertionError("ANativeWindow_fromSurface failed");
    long winSurf = call("eglCreateWindowSurface", dpy, cfg, nativeWin, 0);
    if (winSurf == 0) throw new AssertionError("native eglCreateWindowSurface failed");
    check(1, call("eglMakeCurrent", dpy, winSurf, winSurf, ctx));
    cpu.v[0] = 0; cpu.v[1] = 0; cpu.v[2] = Float.floatToRawIntBits(1f); cpu.v[3] = Float.floatToRawIntBits(1f);
    call("glClearColor");
    call("glClear", 0x4000);
    check(1, call("eglSwapBuffers", dpy, winSurf));
    check(0xff0000ffL, posted[0] & 0xffffffffL);

    check(1, call("eglMakeCurrent", dpy, 0, 0, 0));
    check(1, call("eglDestroySurface", dpy, winSurf));
    fixedWindow(dpy, cfg, ctx);
    check(1, call("eglDestroySurface", dpy, surf));
    check(1, call("eglDestroyContext", dpy, ctx));
    check(1, call("eglTerminate", dpy));
    if (egl.fromNative(cfg) != null) throw new AssertionError("terminated EGL config still exported");
    check(1, call("eglReleaseThread"));
    call("ANativeWindow_release", nativeWin);
  }

  /** A fixed-size native EGL buffer must reach the whole activity, even on the last swap
   * before the producer switches back to the default size. */
  private void fixedWindow(long dpy, long cfg, long ctx) {
    GuestSurface surface = GuestSurface.activity(vm);
    surface.follow(4, 2);
    long window = call("ANativeWindow_fromSurface", state.env, state.refs.local(surface.surface));
    check(0, call("ANativeWindow_setBuffersGeometry", window, 2, 1, 1));
    long target = call("eglCreateWindowSurface", dpy, cfg, window, 0);
    check(1, call("eglMakeCurrent", dpy, target, target, ctx));
    check(1, call("eglSwapInterval", dpy, 0));
    long size = mem.allocate(4);
    check(1, call("eglQuerySurface", dpy, target, 0x3057, size));
    check(2, mem.read(size, 4));
    int one = Float.floatToRawIntBits(1f);
    cpu.v[0] = one; cpu.v[1] = 0; cpu.v[2] = 0; cpu.v[3] = one;
    call("glClearColor");
    call("glClear", 0x4000);
    call("glEnable", 0xc11);
    call("glScissor", 1, 0, 1, 1);
    cpu.v[0] = 0; cpu.v[1] = one;
    call("glClearColor");
    call("glClear", 0x4000);
    call("glDisable", 0xc11);
    check(1, call("eglSwapBuffers", dpy, target));
    checkFrame(surface, 0xffff0000, 0xff00ff00);

    // The next allocation follows the consumer again. The buffer being posted is still 2x1.
    check(0, call("ANativeWindow_setBuffersGeometry", window, 0, 0, 0));
    call("glClear", 0x4000);
    check(1, call("eglSwapBuffers", dpy, target));
    checkFrame(surface, 0xff00ff00, 0xff00ff00);
    check(1, call("eglQuerySurface", dpy, target, 0x3057, size));
    check(4, mem.read(size, 4));
    // A stale default-size frame is still dropped when the consumer has resized.
    surface.follow(8, 4);
    check(1, call("eglSwapBuffers", dpy, target));
    if (surface.painted()) throw new AssertionError("stale EGL frame presented");
    call("glClear", 0x4000);
    check(1, call("eglSwapBuffers", dpy, target));
    checkFrame(surface, 0xff00ff00, 0xff00ff00);
    check(1, call("eglMakeCurrent", dpy, 0, 0, 0));
    check(1, call("eglDestroySurface", dpy, target));
    call("ANativeWindow_release", window);
    mem.free(size);
  }

  private static void checkFrame(GuestSurface surface, int left, int right) {
    if (!surface.painted()) throw new AssertionError("successful fixed-size EGL swap dropped its frame");
    var image = GuestCanvas.buffer(4, 2);
    var g = image.createGraphics();
    try { surface.draw(g, 4, 2); } finally { g.dispose(); }
    for (int y = 0; y < 2; y++)
      for (int x = 0; x < 4; x++) check(x < 2 ? left : right, image.getRGB(x, y));
  }
}
