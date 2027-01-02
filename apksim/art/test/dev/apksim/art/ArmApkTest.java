package dev.apksim.art;

import java.nio.file.Path;
import java.util.*;
import java.util.concurrent.*;

/** Numerical checks on unmodified release APKs. See scripts/art-arm64-apks.py for hashes. */
public final class ArmApkTest {
  private static void check(boolean ok, String detail) {
    if (!ok) throw new AssertionError(detail);
  }

  private static void paths(Vm vm, int rounds) {
    vm.natives.load("androidx.graphics.path");
    Object converter = vm.allocate("Landroidx/graphics/path/ConicConverter;");
    for (int i = 0; i < rounds; i++) {
      // A conic with unit weight is precisely one ordinary quadratic.
      float[] points = {i, -4, i + 1, 2, i + 3, i, 0, 0}, out = new float[66];
      Object n = vm.call(converter, "internalConicToQuadratics", "([FI[FFF)I",
          points, 0, out, Float.floatToRawIntBits(1f), Float.floatToRawIntBits(.25f));
      check(n.equals(1) && Arrays.equals(points, 0, 6, out, 0, 6), "conic " + i);
    }
  }

  private static void pixels(Vm vm, int rounds) {
    vm.natives.load("NativeImageProcessor");
    Object processor = vm.allocate("Lcom/zomato/photofilters/imageprocessors/NativeImageProcessor;");
    Random random = new Random(0);
    for (int i = 0; i < rounds; i++) {
      int[] input = random.ints(1 + i % 128).toArray();
      int delta = random.nextInt(511) - 255;
      float factor = random.nextFloat() * 3;
      for (boolean contrast : new boolean[]{false, true}) {
        int[] expected = new int[input.length];
        for (int k = 0; k < input.length; k++) {
          expected[k] = input[k] & 0xff000000;
          for (int s = 0; s < 24; s += 8) {
            int channel = input[k] >>> s & 255;
            int value = contrast ? (int) (float) (Math.fma(channel / 255.0 - .5, factor, .5) * 255)
                                 : channel + delta;
            expected[k] |= Math.min(255, Math.max(0, value)) << s;
          }
        }
        int[] actual = (int[]) (contrast
            ? vm.call(processor, "doContrast", "([IFII)[I", input.clone(), Float.floatToRawIntBits(factor), input.length, 1)
            : vm.call(processor, "doBrightness", "([IIII)[I", input.clone(), delta, input.length, 1));
        check(Arrays.equals(actual, expected), "pixel filter " + i + " contrast=" + contrast);
      }
    }
  }

  private static void brotli(ArmRuntime rt, int rounds) {
    ArmMemory mem = rt.mem;
    long decoder = rt.elf.symbol(rt.elf.load("brotlidec"), "BrotliDecoderDecompress");
    byte[] sequence = new byte[1600];
    for (int i = 0; i < sequence.length; i++) sequence[i] = (byte) (i % 16);
    Map<String, byte[]> cases = Map.of(
        "1b0a000024406a90456af29c2e", "hello world".getBytes(java.nio.charset.StandardCharsets.US_ASCII),
        "1bff170024406a90c7eaf09c4efb0000", "hello ".repeat(1024).getBytes(java.nio.charset.StandardCharsets.US_ASCII),
        "1b3f0600c403e078f962580d1fa09ceef9ab07", sequence,
        "1b9f0f002440aa90c7cae96c963a0000", "testing ".repeat(500).getBytes(java.nio.charset.StandardCharsets.US_ASCII));
    long src = mem.allocate(32), size = mem.allocate(8), dst = mem.allocate(8192);
    for (var test : cases.entrySet()) {
      byte[] data = HexFormat.of().parseHex(test.getKey());
      mem.put(src, data);
      for (int i = 0; i < rounds; i++) {
        mem.write(size, 8, 8192);
        long result = rt.function(decoder, data.length, src, size, dst);
        check(result == 1 && mem.read(size, 8) == test.getValue().length &&
            Arrays.equals(mem.get(dst, test.getValue().length), test.getValue()), "Brotli " + test.getKey());
      }
    }
    mem.free(src);
    mem.free(size);
    mem.free(dst);
  }

  private static void dart(ArmRuntime rt, int rounds) {
    // The plugin's own DEX initializer installs the guest class loader in libdartjni.
    Vm vm = rt.vm;
    vm.natives.load("dartjni");
    vm.findClass("com.github.dart_lang.jni.JniPlugin", true);
    ArmCpu caller = new ArmCpu(rt.mem);
    ArmJni.Refs refs = rt.jni.new Refs();
    int mark = refs.push();
    Object value = vm.classObject("Lcom/github/dart_lang/jni/JniPlugin;");
    caller.x[1] = refs.local(value);
    long global = rt.jni.call(21, caller, refs); // NewGlobalRef
    refs.pop(mark);
    try {
      for (int i = 0; i < rounds; i++) {
        Object result = vm.callStatic("Lcom/github/dart_lang/jni/JniUtils;", "fromReferenceAddress",
            "(J)Ljava/lang/Object;", global);
        check(result == value, "Dart JNI reference identity");
      }
    } finally {
      caller.x[1] = global;
      rt.jni.call(22, caller, refs); // DeleteGlobalRef
    }
  }

  private static void counter(ArmRuntime rt, int rounds) throws Exception {
    // The release has stripped the DEX bindings. Invoke its real JNI exports directly.
    rt.load("datastore_shared_counter");
    String owner = "Landroidx/datastore/core/NativeSharedCounter;";
    Object receiver = new Vm.Obj(owner);
    long address = rt.mem.allocate(4);
    ExecutorService pool = Executors.newFixedThreadPool(4);
    try {
      List<Future<BitSet>> results = new ArrayList<>();
      for (int i = 0; i < 4; i++) results.add(pool.submit(() -> {
        BitSet seen = new BitSet();
        try {
          for (int j = 0; j < rounds; j++) {
            int value = (int) rt.invoke(owner, "nativeIncrementAndGetCounterValue(J)I", 0,
                new Object[]{receiver, address, null});
            check(value > 0 && value <= 4 * rounds, "invalid counter");
            seen.set(value);
          }
        } finally { rt.detach(); }
        return seen;
      }));
      BitSet all = new BitSet();
      for (var result : results) all.or(result.get(30, TimeUnit.SECONDS));
      int end = (int) rt.invoke(owner, "nativeGetCounterValue(J)I", 0, new Object[]{receiver, address, null});
      check(end == 4 * rounds && all.cardinality() == end, "lost update");
    } finally { pool.shutdownNow(); }
    rt.mem.free(address);
  }

  static void compose(Vm vm) {
    vm.natives.load("depjavaparent");
    check(vm.callStatic("Ldev/apksim/composeapp/DepJavaFixture;", "grandValue", "()I").equals(30), "dependency");
    vm.natives.load("datastore_shared_counter");
    Object counter = vm.allocate("Landroidx/datastore/core/NativeSharedCounter;");
    Object file = vm.storage.file(vm.storage.tempDir() + "/counter");
    Object pfd = vm.callStatic("Landroid/os/ParcelFileDescriptor;", "open",
        "(Ljava/io/File;I)Landroid/os/ParcelFileDescriptor;", file, 0x38000000);
    int fd = (int) vm.call(pfd, "getFd", "()I");
    check(vm.call(counter, "nativeTruncateFile", "(I)I", fd).equals(0), "truncate");
    long addr = (long) vm.call(counter, "nativeCreateSharedCounter", "(I)J", fd);
    check(vm.call(counter, "nativeIncrementAndGetCounterValue", "(J)I", addr).equals(1), "increment");
    long second = (long) vm.call(counter, "nativeCreateSharedCounter", "(I)J", fd);
    check(vm.call(counter, "nativeGetCounterValue", "(J)I", second).equals(1), "shared mapping");
    vm.call(pfd, "close", "()V");
  }

  public static void main(String[] args) throws Exception {
    String name = args[0];
    Path path = Path.of(args[1]);
    int rounds = Integer.parseInt(args[2]);
    Apk apk = Apk.read(path);
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    NativeWay.enable(vm, path);
    ArmRuntime rt = vm.natives.armRuntime();
    if (name.equals("compose")) compose(vm);
    else {
      int warm = 0;
      for (int count : new int[]{1, rounds}) {
        switch (name) {
          case "Gallery" -> {
            paths(vm, count);
            pixels(vm, count);
            brotli(rt, Math.max(1, count / 10));
          }
          case "Clock" -> paths(vm, count);
          case "localsend" -> {
            dart(rt, count);
            counter(rt, count);
          }
          default -> throw new IllegalArgumentException(name);
        }
        if (warm != 0) check(warm == rt.mem.used(), "retained ARM memory " + warm + " -> " + rt.mem.used());
        warm = rt.mem.used();
      }
    }
    System.out.println(name + " passed rounds=" + rounds + rt.stats() + " " + Stats.read(vm.framework.frames(), vm.loaded(), vm.instructions()));
    rt.detach();
  }
}
