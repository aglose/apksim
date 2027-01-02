package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.IOException;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.List;
import java.util.Map;

/** Native F_SETFL must reach duplicates, the process performing a write and Binder's file encoder. */
public final class DescriptorStatusTest {
  private static final int F_GETFL = 3, F_SETFL = 4, O_APPEND = 02000;
  private static final String PATH = "/sdcard/flags";
  private final ArmRuntime rt;
  private final ArmRuntime.State state;
  private final ArmCpu cpu;

  private DescriptorStatusTest(Vm vm) throws Exception {
    NativeWay.enable(vm, Path.of("testapks/arm64-fixture/arm64-fixture.apk"));
    rt = vm.natives.armRuntime();
    state = rt.new State();
    rt.attach(state);
    cpu = new ArmCpu(rt.mem);
    cpu.tls = state.tls;
  }

  private long call(String name, long... args) {
    System.arraycopy(args, 0, cpu.x, 0, args.length);
    return rt.libc.call(name, cpu, state);
  }

  // Exercise the real file RPC between two VMs without installing the child launcher's JVM exit callback.
  private static ArtProcesses child(Vm vm, ArtProcesses hub) throws Exception {
    var node = ArtProcesses.class.getDeclaredMethod("node");
    node.setAccessible(true);
    var told = new ArtProcesses.Told("test.flags:child", hub.uid(), hub.binders.endpoint(),
        hub.binders.export((Obj) node.invoke(hub)), "0", List.of(), "ask", "", 1, Map.of(), "online", "en-US", 1, 1);
    var ctor = ArtProcesses.class.getDeclaredConstructor(Vm.class, ArtProcesses.Told.class, Path.class, List.class);
    ctor.setAccessible(true);
    ArtProcesses child = ctor.newInstance(vm, told, Path.of("unused"), List.of());
    var target = ArtProcesses.class.getDeclaredField("hubBinder");
    target.setAccessible(true);
    target.set(child, child.binders.get(told.endpoint(), told.handle()));
    return child;
  }

  private static void expect(Vm vm, byte... expected) throws IOException {
    try (var in = vm.storage.open(PATH)) {
      byte[] got = in.readAllBytes();
      if (!Arrays.equals(got, expected)) throw new AssertionError("unexpected file contents " + Arrays.toString(got));
    }
  }

  private void change(Obj file, boolean append) {
    int fd = (int) rt.vm.call(file, "getFd", "()I");
    if (call("fcntl", fd, F_SETFL, append ? O_APPEND : 0) != 0
        || ((call("fcntl", fd, F_GETFL, 0) & O_APPEND) != 0) != append) throw new AssertionError("fcntl");
  }

  private void write(Vm owner, boolean append, boolean binder) throws Exception {
    Vm vm = rt.vm;
    try (var out = owner.storage.create(PATH)) { out.write(new byte[]{1, 2}); }
    Obj file = Descriptors.open(vm, vm.storage.file(PATH), Descriptors.parse(append ? "rw" : "wa"));
    try (Parcels sent = new Parcels(); Parcels received = new Parcels()) {
      int fd = (int) vm.call(file, "getFd", "()I");
      if (call("lseek", fd, 0, 0) != 0) throw new AssertionError("seek");
      if (binder) Parcels.write(vm, Descriptors.PFD, file, sent, 0);
      change(file, append);
      if (binder) {
        owner.processes.binders.decode(vm.processes.binders.encode(sent), received);
        Obj copy = (Obj) received.readPlatform(owner, Descriptors.PFD);
        try {
          Object handle = owner.call(copy, "getFileDescriptor", "()" + Descriptors.JAVA);
          String seek = "(" + Descriptors.JAVA + "JI)J";
          long position = append ? 100 : 0;
          owner.callStatic(GuestOs.OS, "lseek", seek, handle, position, 0);
          owner.callStatic(GuestOs.OS, "pwrite", "(" + Descriptors.JAVA + "[BIIJ)I", handle, new byte[]{3}, 0, 1, 0L);
          expect(owner, append ? new byte[]{1, 2, 3} : new byte[]{3, 2});
          if ((long) owner.callStatic(GuestOs.OS, "lseek", seek, handle, 0L, 1) != position)
            throw new AssertionError("pwrite changed the sequential position");
          owner.call(Descriptors.stream(owner, copy, true), "write", "(I)V", 4);
          expect(owner, append ? new byte[]{1, 2, 3, 4} : new byte[]{4, 2});
          return;
        } finally { Descriptors.release(owner, copy); }
      } else {
        // A positioned request deliberately supplies zero. The file owner chooses EOF under its lock.
        Object handle = vm.call(file, "getFileDescriptor", "()" + Descriptors.JAVA);
        vm.callStatic(GuestOs.OS, "pwrite", "(" + Descriptors.JAVA + "[BIIJ)I", handle, new byte[]{3}, 0, 1, 0L);
      }
      expect(owner, append ? new byte[]{1, 2, 3} : new byte[]{3, 2});
    } finally { Descriptors.release(vm, file); }
  }

  private void streamDuplicates(Vm owner) throws IOException {
    Vm vm = rt.vm;
    try (var out = owner.storage.create(PATH)) { out.write(new byte[]{1, 2}); }
    Obj stream = vm.allocate("Ljava/io/RandomAccessFile;");
    vm.call(stream, "<init>", "(Ljava/lang/String;Ljava/lang/String;)V", PATH, "rw");
    Object handle = vm.call(stream, "getFD", "()" + Descriptors.JAVA);
    String dup = "(" + Descriptors.JAVA + ")" + Descriptors.PFD;
    Obj first = (Obj) vm.callStatic(Descriptors.PFD, "dup", dup, handle);
    Obj second = (Obj) vm.callStatic(Descriptors.PFD, "dup", dup, handle);
    try {
      change(first, true);
      int fd = (int) vm.call(second, "getFd", "()I");
      if (call("fcntl", fd, F_GETFL, 0) != (2 | O_APPEND)) throw new AssertionError("dup lost append");
      vm.call(stream, "write", "(I)V", 4);
      change(second, false);
      vm.call(stream, "seek", "(J)V", 0L);
      vm.call(Descriptors.stream(vm, first, true), "write", "(I)V", 5);
      expect(owner, new byte[]{5, 2, 4});
    } finally {
      Descriptors.release(vm, first);
      Descriptors.release(vm, second);
      vm.call(stream, "close", "()V");
    }
  }

  /** A place past an int's range reaches the process that keeps the file unchanged. */
  private void farPlace(Vm owner) throws IOException {
    Vm vm = rt.vm;
    try (var out = owner.storage.create(PATH)) { out.write(new byte[]{1, 2}); }
    Obj file = vm.allocate("Ljava/io/RandomAccessFile;");
    vm.call(file, "<init>", "(Ljava/lang/String;Ljava/lang/String;)V", PATH, "rw");
    long far = (1L << 32) + 1; // cut to an int, this would be the second byte
    try {
      vm.call(file, "seek", "(J)V", far);
      if ((int) vm.call(file, "read", "()I") != -1) throw new AssertionError("read past the end");
      try {
        vm.call(file, "write", "(I)V", 9);
        throw new AssertionError("wrote past the quota");
      } catch (Vm.Thrown e) {
        if (!(e.value instanceof IOException io) || !io.getMessage().contains("ENOSPC")) throw e;
      }
      Object handle = vm.call(file, "getFD", "()" + Descriptors.JAVA);
      for (long at : new long[]{GuestFiles.LIMIT, far, Long.MAX_VALUE}) {
        try {
          vm.callStatic(GuestOs.OS, "pwrite", "(" + Descriptors.JAVA + "[BIIJ)I", handle, new byte[]{3}, 0, 1, at);
          throw new AssertionError("pwrite past the quota");
        } catch (Vm.Thrown e) {
          if (!e.getMessage().contains("pwrite failed: ENOSPC")) throw e;
        }
      }
      if ((long) vm.call(file, "getFilePointer", "()J") != far) throw new AssertionError("moved");
    } finally { vm.call(file, "close", "()V"); }
    expect(owner, new byte[]{1, 2});
  }

  private void socket() throws IOException {
    Vm vm = rt.vm;
    int fd = (int) call("socket", 1, 1, 0);
    Obj socket = (Obj) vm.callStatic(Descriptors.PFD, "adoptFd", "(I)" + Descriptors.PFD, fd);
    try {
      try (Parcels sent = new Parcels()) {
        Parcels.write(vm, Descriptors.PFD, socket, sent, 0);
        try {
          vm.processes.binders.encode(sent);
          throw new AssertionError("transferred a socket as a file");
        } catch (IOException expected) {
          if (!expected.getMessage().contains("socket")) throw expected;
        }
      }
      if (call("fcntl", fd, F_GETFL, 0) < 0) throw new AssertionError("lost the sender's socket");
    } finally { Descriptors.release(vm, socket); }
  }

  public static void main(String[] args) throws Exception {
    Vm owner = new Vm(List.of(), "test.flags"), vm = new Vm(List.of(), "test.flags");
    try (var parentThreads = owner.threads; var childThreads = vm.threads;
         ArtProcesses hub = ArtProcesses.createHub(owner, Path.of("unused"), List.of());
         ArtProcesses peer = child(vm, hub)) {
      owner.processes = hub;
      vm.processes = peer;
      var test = new DescriptorStatusTest(vm);
      test.write(owner, false, false);
      test.write(owner, true, false);
      test.write(owner, false, true);
      test.write(owner, true, true);
      test.streamDuplicates(owner);
      test.farPlace(owner);
      test.socket();
    }
    System.out.println("DescriptorStatusTest passed");
  }
}
