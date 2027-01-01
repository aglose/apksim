package dev.apksim.art;

import java.nio.file.Path;
import java.util.List;

/** Guest JNI table tests independent of a host JNI installation or compiler. */
public final class ArmJniTest {
  private static void check(boolean ok) {
    if (!ok) throw new AssertionError();
  }

  private static void invalid(Runnable call) {
    try { call.run(); } catch (IllegalArgumentException | ArmRuntime.Crash expected) { return; }
    throw new AssertionError("JNI accepted a stale reference or invalid local frame");
  }

  private static long field(ArmRuntime rt, ArmJni.Refs refs, ArmCpu cpu, long type, boolean stat, String name, String signature) throws Exception {
    byte[] text = (name + "\0" + signature + "\0").getBytes(java.nio.charset.StandardCharsets.UTF_8);
    long at = rt.mem.allocate(text.length);
    rt.mem.put(at, text);
    cpu.x[1] = type;
    cpu.x[2] = at;
    cpu.x[3] = at + name.length() + 1;
    long id = rt.jni.call(stat ? 144 : 94, cpu, refs);
    rt.mem.free(at);
    return id;
  }

  /** Native code reads fields of platform classes (android.os.Build.BRAND) as it does an app's own. */
  private static void platformFields(ArmRuntime rt, ArmJni.Refs refs, ArmCpu cpu) throws Exception {
    int outer = refs.push();
    long build = refs.local(rt.vm.classObject("Landroid/os/Build;"));
    cpu.x[2] = field(rt, refs, cpu, build, true, "BRAND", "Ljava/lang/String;");
    cpu.x[1] = build;
    check(refs.ref(rt.jni.call(145, cpu, refs)) instanceof String s && !s.isEmpty());
    Vm.Obj point = rt.vm.construct("Landroid/graphics/Point;", "(II)V", 3, 4);
    cpu.x[2] = field(rt, refs, cpu, refs.local(rt.vm.classObject(point.type)), false, "y", "I");
    cpu.x[1] = refs.local(point);
    check(rt.jni.call(100, cpu, refs) == 4);
    cpu.x[3] = 9;
    rt.jni.call(109, cpu, refs);
    check(rt.jni.call(100, cpu, refs) == 9);
    long path = refs.local(rt.vm.classObject("Landroid/graphics/Path;"));
    check(field(rt, refs, cpu, path, false, "mNativePath", "J") != 0 && refs.pending == null); // the ID alone
    check(field(rt, refs, cpu, path, false, "mNoSuchField", "J") == 0 && refs.pending != null);
    refs.pending = null;
    refs.pop(outer);
  }

  /** A string made with a constructor is the app's object until native code reads it. A wrong reference ends the call. */
  private static void strings(ArmRuntime rt, ArmJni.Refs refs, ArmCpu cpu) throws Exception {
    int outer = refs.push();
    long bytes = rt.mem.allocate(8);
    cpu.x[1] = bytes;
    cpu.x[2] = 1;
    rt.mem.write(bytes, 2, 0xd83d);
    check("\ud83d".equals(refs.ref(rt.jni.call(163, cpu, refs)))); // a UTF-16 unit on its own
    rt.mem.put(bytes, new byte[]{'a', (byte) 0xf0, (byte) 0x9f, 0});
    check("a?".equals(refs.ref(rt.jni.call(167, cpu, refs)))); // incomplete character
    rt.mem.put(bytes, new byte[]{(byte) 0xed, (byte) 0xa0, (byte) 0xbd, (byte) 0xed, (byte) 0xba, (byte) 0x80, 0});
    cpu.x[1] = rt.jni.call(167, cpu, refs); // modified UTF-8 in, standard UTF-8 out
    check(rt.jni.call(168, cpu, refs) == 4);
    cpu.x[2] = 0;
    cpu.x[3] = 2;
    cpu.x[4] = bytes;
    rt.mem.fill(bytes, 8, 0x55);
    rt.jni.call(221, cpu, refs);
    check(rt.mem.read(bytes, 8) == 0x55555500809a9ff0L);
    rt.mem.free(bytes);
    Vm.Obj made = rt.vm.allocate("Ljava/lang/String;");
    rt.vm.call(made, "<init>", "([C)V", (Object) "own".toCharArray());
    check("own".equals(refs.ref(refs.local(made))));
    refs.pop(outer);
    ArmRuntime.State state = rt.new State();
    rt.attach(state);
    int inner = state.refs.push();
    ArmCpu own = new ArmCpu(rt.mem);
    own.x[1] = state.refs.local(new Object());
    try {
      rt.answer(own, state, ArmRuntime.JNI + 164 * 4);
      throw new AssertionError("the length of an object that is no string");
    } catch (UnsupportedOperationException expected) { check(expected.getMessage().contains("JNI function 164")); }
    state.refs.pop(inner);
  }

  /** What a platform method throws waits for ExceptionCheck, as an app method's does. */
  private static void platformThrows(ArmRuntime rt) throws Exception {
    ArmRuntime.State state = rt.new State();
    rt.attach(state);
    int outer = state.refs.push();
    ArmCpu own = new ArmCpu(rt.mem);
    long intent = state.refs.local(rt.vm.classObject("Landroid/content/Intent;")), none = rt.mem.allocate(8);
    byte[] text = "<init>\0(Landroid/content/Intent;)V\0".getBytes(java.nio.charset.StandardCharsets.UTF_8);
    long at = rt.mem.allocate(text.length);
    rt.mem.put(at, text);
    own.x[1] = intent;
    own.x[2] = at;
    own.x[3] = at + 7;
    rt.answer(own, state, ArmRuntime.JNI + 33 * 4);
    own.x[1] = intent;
    own.x[2] = own.x[0];
    own.x[3] = none;
    rt.mem.write(none, 8, 0);
    rt.answer(own, state, ArmRuntime.JNI + 30 * 4);
    check(own.x[0] == 0 && state.refs.pending != null && state.refs.pending.value instanceof NullPointerException);
    rt.mem.free(none);
    rt.mem.free(at);
    state.refs.pop(outer);
  }

  public static void main(String[] args) throws Exception {
    if (NativeWay.NATIVE)
      throw new IllegalArgumentException("ArmJniTest uses interpreter-only executable fixtures. Use HostArmTest for native ARM64.");
    Path apk = Path.of("testapks/arm64-fixture/arm64-fixture.apk");
    Vm vm = new Vm(List.of(), "test.jni");
    vm.natives.enable(apk, GuestNatives.Mode.INTERPRET);
    ArmRuntime rt = vm.natives.armRuntime();
    ArmCpu cpu = new ArmCpu(rt.mem);
    ArmJni.Refs refs = rt.jni.new Refs();
    int before = rt.mem.used();
    int outer = refs.push();
    invalid(() -> rt.jni.call(20, cpu, refs));
    java.nio.ByteBuffer message = java.nio.ByteBuffer.allocateDirect(8);
    message.put((byte) 57);
    cpu.x[1] = refs.local(message);
    long mapped = rt.jni.call(230, cpu, refs);
    check(rt.jni.call(230, cpu, refs) == mapped && rt.jni.call(231, cpu, refs) == 8);
    check(rt.mem.read(mapped, 1) == 57);
    rt.mem.write(mapped, 1, 42);
    refs.pop(outer);
    check(message.position() == 1 && message.get(0) == 42);
    check(rt.mem.used() == before);
    outer = refs.push();
    long owned = cpu.x[1] = rt.mem.allocate(16);
    rt.mem.write(owned, 1, 34);
    cpu.x[2] = 16;
    cpu.x[1] = rt.jni.call(229, cpu, refs);
    java.nio.ByteBuffer received = (java.nio.ByteBuffer) refs.ref(cpu.x[1]);
    check(received.isDirect() && received.get(0) == 34);
    check(rt.jni.call(230, cpu, refs) == owned && rt.jni.call(231, cpu, refs) == 16);
    received.put(4, (byte) 85);
    refs.pop(outer);
    check(rt.mem.read(owned + 4, 1) == 85);
    rt.mem.free(owned);
    cpu.x[2] = 0;
    outer = refs.push();
    String value = "a\0\u00e9\u6c34\ud83d\ude80";
    long string = refs.local(value);
    cpu.x[1] = string;
    check(rt.jni.call(168, cpu, refs) == 12); // ART uses four bytes for a pair, two for NUL.
    long buffer = rt.jni.call(169, cpu, refs);
    cpu.x[1] = buffer;
    long decoded = rt.jni.call(167, cpu, refs);
    check(refs.ref(decoded).equals(value));
    cpu.x[1] = string;
    cpu.x[2] = buffer;
    rt.jni.call(170, cpu, refs);
    check(rt.mem.used() == before);

    cpu.x[1] = 4;
    rt.jni.call(19, cpu, refs);
    long inner = refs.local(value);
    cpu.x[1] = inner;
    long kept = rt.jni.call(20, cpu, refs);
    invalid(() -> refs.ref(inner));
    check(refs.ref(kept) == value);
    cpu.x[1] = kept;
    long global = rt.jni.call(21, cpu, refs);
    refs.pop(outer);
    invalid(() -> refs.ref(kept));
    check(refs.ref(global) == value);
    cpu.x[1] = global;
    long weak = rt.jni.call(226, cpu, refs);
    cpu.x[1] = weak;
    check(rt.jni.call(232, cpu, refs) == 3);
    check(refs.ref(weak) == value);
    rt.jni.call(227, cpu, refs);
    invalid(() -> refs.ref(weak));
    cpu.x[1] = global;
    rt.jni.call(22, cpu, refs);
    invalid(() -> refs.ref(global));

    platformFields(rt, refs, cpu);
    // Even a failed call must release temporary storage and allow orderly VM teardown.
    try {
      rt.function(ArmRuntime.JNI + 20 * 4);
      throw new AssertionError("missing frame");
    } catch (IllegalArgumentException | ArmRuntime.Crash expected) {
      check(expected.getMessage().contains("PopLocalFrame"));
    }
    check(rt.function(ArmRuntime.JNI + 4 * 4) == 0x10006);
    long handle = rt.state().threadId;
    check(rt.peerOf(handle) == vm.threads.current());
    vm.threads.close();
    check(rt.peerOf(handle) == null);
    check(rt.mem.used() == before);
    ArmLibcTest.run(apk);
    strings(rt, refs, cpu);
    platformThrows(rt);
    ArmCRuntimeTest.run(apk);
    ArmDnsTest.run(apk);
    ArmNativeLibsTest.run(apk);
    ArmSignalsTest.run(apk);
    ArmPiRequeueTest.run(apk);
    System.out.println("ARM64 JNI checks passed");
  }
}
