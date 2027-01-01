package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.EOFException;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.List;
import java.util.Map;

/** A Parcel owns one descriptor per entry. Neither the sender's nor a reader's copy belongs to it. */
public final class ParcelDescriptorTest {
  private static Obj file(Vm vm) {
    return Descriptors.open(vm, vm.storage.file(vm.storage.tempDir() + "/descriptor"), 0x38000000);
  }

  private static void checkOpen(Vm vm, Obj file) {
    int fd = (int) vm.call(file, "getFd", "()I");
    if (Descriptors.of(vm).get(fd) != file.data) throw new AssertionError("lost descriptor " + fd);
  }

  private static void checkClosed(Obj file) {
    if (!((Descriptors.Fd) file.data).closed) throw new AssertionError("parcel retained a descriptor");
  }

  private static void cannotMarshall(Vm vm, Obj peer, String kind) {
    try {
      vm.call(peer, "marshall", "()[B");
      throw new AssertionError("marshalled " + kind);
    } catch (Vm.Thrown e) {
      String message = "Tried to marshall a Parcel that contained " + kind + ".";
      if (!(e.value instanceof RuntimeException error) || !message.equals(error.getMessage()))
        throw new AssertionError("expected " + message + ", got " + e.value);
    }
  }

  /** Raw descriptors have protected slots even alongside the engine's compact typed descriptors. */
  private static void raw(Vm sender, Vm receiver, Obj original) throws Exception {
    Object fd = sender.call(original, "getFileDescriptor", "()" + Descriptors.JAVA);
    try (Parcels sent = new Parcels(); Parcels received = new Parcels()) {
      Obj peer = Parcels.peer(sender, sent);
      sender.call(peer, "writeFileDescriptor", "(" + Descriptors.JAVA + ")V", fd);
      cannotMarshall(sender, peer, "file descriptors");
      Parcels.write(sender, Descriptors.PFD, original, sent, 0);
      sent.writeInt(42);
      sent.setPosition(0);
      try {
        sender.call(peer, "writeFileDescriptor", "(" + Descriptors.JAVA + ")V", fd);
        throw new AssertionError("replaced a raw descriptor");
      } catch (Vm.Thrown e) {
        if (!(e.value instanceof SecurityException)) throw e;
      }
      // Neither the failed write above nor this rejected self-copy may retain a duplicate.
      try {
        sender.call(peer, "appendFrom", "(" + Parcels.TYPE + "II)V", peer, 0, sent.rawSize());
        throw new AssertionError("overwrote a protected range ending in an ordinary marker");
      } catch (Vm.Thrown e) {
        if (!(e.value instanceof SecurityException)) throw e;
      }
      receiver.processes.binders.decode(sender.processes.binders.encode(sent), received);
      Obj copy = Parcels.peer(receiver, received);
      if (received.readBinder(receiver) != null || received.position() != 24) throw new AssertionError("descriptor as binder");
      received.setPosition(0);
      Obj raw = (Obj) receiver.call(copy, "readFileDescriptor", "()" + Descriptors.PFD);
      Obj typed = (Obj) received.readPlatform(receiver, Descriptors.PFD);
      if (received.readInt() != 42) throw new AssertionError("misaligned transfer");
      receiver.call(copy, "setDataSize", "(I)V", 23);
      if (!received.sideObjects().isEmpty()) throw new AssertionError("partial descriptor retained");
      for (Obj reader : List.of(raw, typed)) {
        checkOpen(receiver, reader);
        Descriptors.release(receiver, reader);
      }
    }
  }

  private static void truncate(Vm vm, Obj original) {
    Parcels p = new Parcels();
    Obj peer = Parcels.peer(vm, p);
    Parcels.write(vm, Descriptors.PFD, original, p, 0);
    Parcels.write(vm, Descriptors.PFD, original, p, 0);
    cannotMarshall(vm, peer, "file descriptors");
    Obj first = ((Parcels.Held) p.sideObjects().get(0)).descriptor();
    Obj second = ((Parcels.Held) p.sideObjects().get(4)).descriptor();
    vm.call(peer, "setDataSize", "(I)V", 4);
    checkClosed(second);
    checkOpen(vm, first);
    p.setPosition(0);
    Obj read = (Obj) p.readPlatform(vm, Descriptors.PFD);
    vm.call(peer, "setDataSize", "(I)V", 0);
    checkClosed(first);
    vm.call(peer, "recycle", "()V");
    checkOpen(vm, read);
    vm.call(read, "close", "()V");
    checkOpen(vm, original);
  }

  private static void reuse(Vm vm, Obj original) throws Exception {
    Parcels p = new Parcels();
    Obj peer = Parcels.peer(vm, p);
    Parcels.write(vm, Descriptors.PFD, original, p, 0);
    Obj first = ((Parcels.Held) p.sideObjects().get(0)).descriptor();
    p.setPosition(0);
    vm.call(peer, "appendFrom", "(" + Parcels.TYPE + "II)V", peer, 0, 4);
    checkClosed(first);
    Obj second = ((Parcels.Held) p.sideObjects().get(0)).descriptor();
    checkOpen(vm, second);
    p.setPosition(0);
    p.writeInt(0);
    checkClosed(second);
    Parcels.write(vm, Descriptors.PFD, original, p, 0);
    Obj third = ((Parcels.Held) p.sideObjects().get(4)).descriptor();
    Parcels.write(vm, Descriptors.ASSET, Descriptors.asset(original, 0, -1), p, 0);
    byte[] bytes = vm.processes.binders.encode(p);
    vm.call(peer, "unmarshall", "([BII)V", new byte[0], 0, 0);
    checkClosed(third);
    // A failed decode must also close the first descriptor and the asset's partially read descriptor.
    try {
      vm.processes.binders.decode(Arrays.copyOf(bytes, bytes.length - 1), p);
      throw new AssertionError("accepted truncated asset");
    } catch (EOFException expected) {}
    vm.call(peer, "recycle", "()V");
    checkOpen(vm, original);
  }

  private static final int O_RDONLY = 0, O_WRONLY = 1, O_RDWR = 2, F_GETFL = 3;

  /** The two hubs have separate file trees. Binder must reopen the receiver's file at the sender's offset. */
  private static void streamDuplicate(Vm client, Vm server, String type, int access) throws Exception {
    String path = "/sdcard/stream";
    try (var out = client.storage.create(path)) { out.write(11); }
    try (var out = server.storage.create(path)) { out.write(new byte[]{21, 22, 23}); }
    Obj stream = client.allocate(type);
    if (access == O_RDWR) client.call(stream, "<init>", "(Ljava/lang/String;Ljava/lang/String;)V", path, "rw");
    else client.call(stream, "<init>", "(Ljava/lang/String;)V", path);
    Object handle = client.call(stream, "getFD", "()" + Descriptors.JAVA);
    Obj copy = (Obj) client.callStatic(Descriptors.PFD, "dup", "(" + Descriptors.JAVA + ")" + Descriptors.PFD, handle);
    // Move the position after dup, then close the original before sending the copy.
    if (access == O_WRONLY) client.call(stream, "write", "(I)V", 12);
    else if ((int) client.call(stream, "read", "()I") != 11) throw new AssertionError("sender read");
    client.call(stream, "close", "()V");
    Obj received;
    try (Parcels sent = new Parcels(); Parcels reply = new Parcels()) {
      Parcels.write(client, Descriptors.PFD, copy, sent, 1);
      server.processes.binders.decode(client.processes.binders.encode(sent), reply);
      received = (Obj) reply.readPlatform(server, Descriptors.PFD);
    }
    try {
      Object fd = server.call(received, "getFileDescriptor", "()" + Descriptors.JAVA);
      int flags = (int) server.callStatic(GuestOs.OS, "fcntlInt", "(" + Descriptors.JAVA + "II)I", fd, F_GETFL, 0);
      if (flags != access) throw new AssertionError(type + " received flags " + flags);
      if (access != O_RDWR) {
        boolean write = access == O_RDONLY;
        try {
          Obj denied = Descriptors.stream(server, received, write);
          if (write) server.call(denied, "write", "(I)V", 42);
          else server.call(denied, "read", "()I");
          throw new AssertionError(type + " allowed the wrong access");
        } catch (Vm.Thrown t) {
          if (!(t.value instanceof java.io.IOException)) throw t;
        }
      }
      if (access != O_WRONLY && (int) server.call(Descriptors.stream(server, received, false), "read", "()I") != 22)
        throw new AssertionError("receiver read at wrong position");
      if (access != O_RDONLY) {
        server.call(Descriptors.stream(server, received, true), "write", "(I)V", 42);
        try (var in = server.storage.open(path)) {
          byte[] expected = access == O_WRONLY ? new byte[]{21, 42, 23} : new byte[]{21, 22, 42};
          if (!Arrays.equals(in.readAllBytes(), expected)) throw new AssertionError("receiver write at wrong position");
        }
      }
    } finally {
      Descriptors.release(server, received);
    }
  }

  /** An append descriptor can have position zero before its first write. Another writer may extend the
   * file after delivery, so a one-time seek to EOF on receipt would still overwrite data. */
  private static void appendDuplicate(Vm client, Vm server) throws Exception {
    String path = "/sdcard/append";
    try (var out = client.storage.create(path)) { out.write(11); }
    try (var out = server.storage.create(path)) { out.write(new byte[]{21, 22, 23}); }
    Obj stream = client.allocate("Ljava/io/FileOutputStream;");
    client.call(stream, "<init>", "(Ljava/lang/String;Z)V", path, 1);
    Object handle = client.call(stream, "getFD", "()" + Descriptors.JAVA);
    Obj copy = (Obj) client.callStatic(Descriptors.PFD, "dup", "(" + Descriptors.JAVA + ")" + Descriptors.PFD, handle);
    client.call(stream, "close", "()V");
    Obj received;
    try (Parcels sent = new Parcels(); Parcels reply = new Parcels()) {
      Parcels.write(client, Descriptors.PFD, copy, sent, 1);
      server.processes.binders.decode(client.processes.binders.encode(sent), reply);
      received = (Obj) reply.readPlatform(server, Descriptors.PFD);
    }
    Obj other = Descriptors.open(server, server.storage.file(path), Descriptors.parse("wa"));
    try {
      Obj out = Descriptors.stream(server, received, true);
      server.call(out, "write", "(I)V", 42);
      server.call(Descriptors.stream(server, other, true), "write", "(I)V", 43);
      server.call(out, "write", "(I)V", 44);
      try (var in = server.storage.open(path)) {
        byte[] got = in.readAllBytes();
        if (!Arrays.equals(got, new byte[]{21, 22, 23, 42, 43, 44}))
          throw new AssertionError("append overwrote data: " + Arrays.toString(got));
      }
      Object fd = server.call(received, "getFileDescriptor", "()" + Descriptors.JAVA);
      int flags = (int) server.callStatic(GuestOs.OS, "fcntlInt", "(" + Descriptors.JAVA + "II)I", fd, F_GETFL, 0);
      if (flags != (O_WRONLY | 02000)) throw new AssertionError("received append flags " + flags);
    } finally {
      Descriptors.release(server, other);
      Descriptors.release(server, received);
    }
  }

  private static void calls(Vm client, Vm server, Obj original) throws Exception {
    Obj provider = server.allocate(Binders.BINDER);
    provider.data = new Dynamic.Target() {
      @Override public boolean matches(String key) { return key.startsWith("transact("); }
      @Override public Object call(Vm vm, String key, Object[] words) {
        Parcels data = Parcels.of(words[2]), reply = Parcels.of(words[3]);
        // Echo the bundle without taking a reader's copy of its contents.
        data.readInt(); data.readInt(); data.readInt(); data.readString(); // interface token
        data.readString();
        String method = data.readString();
        data.readString();
        if ("fail".equals(method)) reply.writeExceptionObj(vm, new IllegalStateException("expected"));
        else reply.writeInt(0);
        int start = data.position();
        vm.call(words[3], "appendFrom", "(" + Parcels.TYPE + "II)V", words[2], start, data.rawSize() - start);
        return 1;
      }
    };
    ArtBinders remote = server.processes.binders;
    Obj stub = client.processes.binders.get(remote.endpoint(), remote.export(provider));
    Obj bundle = Extras.metadata(Map.of("file", original));
    // More calls than the guest's open descriptor limit, with both request and reply carrying a file.
    for (int i = 0; i < 1025; i++) {
      Obj result = (Obj) client.processes.invokeRemoteProvider(stub, "call", new Object[]{"test", "echo", null, bundle});
      Obj returned = (Obj) Extras.values(result).get("file");
      checkOpen(client, returned);
      client.call(returned, "close", "()V");
    }
    try {
      client.processes.invokeRemoteProvider(stub, "call", new Object[]{"test", "fail", null, bundle});
      throw new AssertionError("missing remote exception");
    } catch (Vm.Thrown t) {
      if (!(t.value instanceof IllegalStateException)) throw t;
    }
    // The two request descriptors also stay open while the echoed reply is being read.
    Obj pair = Extras.metadata(Map.of("one", original, "two", original));
    expectLimit(client, original, 1018, () -> client.processes.invokeRemoteProvider(stub, "call",
        new Object[]{"test", "echo", null, pair}));
    checkOpen(client, original);
  }

  private static void expectLimit(Vm vm, Obj original, int count, Runnable deliver) {
    Obj[] busy = new Obj[count];
    try {
      for (int i = 0; i < busy.length; i++) busy[i] = Descriptors.duplicate(vm, original);
      try {
        deliver.run();
        throw new AssertionError("delivered despite descriptor limit");
      } catch (Vm.Thrown t) {
        if (!(t.value instanceof java.io.FileNotFoundException e) || !e.getMessage().contains("EMFILE")) throw t;
      }
    } finally {
      for (Obj file : busy) if (file != null) Descriptors.release(vm, file);
    }
  }

  private static void checkEmpty(Vm vm) {
    for (int fd = 3; fd < FdNumbers.LIMIT; fd++)
      if (Descriptors.of(vm).get(fd) != null) throw new AssertionError("leaked descriptor " + fd);
  }

  private static void workReplies(Vm vm, Obj original) {
    Obj item = Beans.make(vm, Jobs.ITEM, "delivery", 1, "deliveries", 1);
    Intents intent = new Intents();
    intent.extras().values.put("file", original);
    item.data = Intents.peer(intent);
    for (int i = 0; i < 1025; ++i) {
      Parcels reply = new Parcels();
      new Jobs.Dequeued(item, false).write(vm, reply);
      reply.setPosition(0);
      Obj delivered = Jobs.Dequeued.takeReply(vm, reply).item();
      Intents copy = (Intents) ((Obj) delivered.data).data;
      Obj file = (Obj) copy.extras().values.get("file");
      checkOpen(vm, file);
      vm.call(file, "close", "()V");
    }
    // One free slot after writing the reply. Only the first reader duplicate fits.
    intent.extras().values.put("another", original);
    try (Parcels reply = new Parcels()) {
      new Jobs.Dequeued(item, false).write(vm, reply);
      reply.setPosition(0);
      expectLimit(vm, original, 1020, () -> Jobs.Dequeued.takeReply(vm, reply));
    }
    checkOpen(vm, original);
  }

  private static void pendingReply(Vm vm, Obj original) throws Exception {
    Intents intent = new Intents();
    intent.extras().values.put("one", original);
    intent.extras().values.put("two", original);
    Intents first = new Intents();
    first.extras().values.put("first", original);
    for (Obj[] intents : List.of(new Obj[]{Intents.peer(intent)}, new Obj[]{Intents.peer(first), Intents.peer(intent)})) {
      Obj pending = PendingIntents.of(vm).fromRemote("activity", 1, intents, 0);
      try (Parcels p = new Parcels()) {
        p.writeBinder(pending);
        cannotMarshall(vm, Parcels.peer(vm, p), "Binder objects");
        byte[] bytes = vm.processes.binders.encode(p);
        // A completed first intent owns one reader duplicate until the whole token succeeds.
        expectLimit(vm, original, 1021 - intents.length, () -> {
          try {
            vm.processes.binders.decode(bytes, p);
          } catch (java.io.IOException e) {
            throw new AssertionError(e);
          }
        });
      }
    }
    checkOpen(vm, original);
  }

  private static void pipeLimit(Vm vm, Obj original) {
    expectLimit(vm, original, 1022, () -> vm.callStatic(Descriptors.PFD, "createPipe", "()[" + Descriptors.PFD));
    Descriptors.End[] ends = Descriptors.pipe();
    try (Descriptors.Source source = (Descriptors.Source) ends[0]) {
      Obj writer = Descriptors.wrapEnd(vm, ends[1]);
      try {
        expectLimit(vm, original, 1022, () -> Descriptors.duplicate(vm, writer));
      } finally {
        Descriptors.release(vm, writer);
      }
      if (!source.ended()) throw new AssertionError("failed duplicate kept a pipe writer open");
    }
  }

  private static int fcntl(Vm vm, Object fd, int command, int flags) {
    return (int) vm.callStatic(GuestOs.OS, "fcntlInt", "(" + Descriptors.JAVA + "II)I", fd, command, flags);
  }

  private static int transfer(Vm vm, Object fd, String operation, int bytes) {
    try {
      return (int) vm.callStatic(GuestOs.OS, operation, "(" + Descriptors.JAVA + "[BII)I", fd, new byte[bytes], 0, bytes);
    } catch (Vm.Thrown t) {
      String type = "Landroid/system/ErrnoException;";
      if (!vm.isInstance(t.value, type)) throw t;
      return -(int) vm.get(dev.apksim.dex.DexFile.fieldRef(type, "I", "errno"), t.value);
    }
  }

  private static void nonblockingPipe(Vm vm) {
    final int get = 3, set = 4, nonblock = 04000, again = -11;
    Obj[] ends = Descriptors.pipeObjects(vm);
    Object reader = vm.call(ends[0], "getFileDescriptor", "()" + Descriptors.JAVA);
    Object writer = vm.call(ends[1], "getFileDescriptor", "()" + Descriptors.JAVA);
    Object dup = vm.callStatic(GuestOs.OS, "dup", "(" + Descriptors.JAVA + ")" + Descriptors.JAVA, reader);
    try {
      if (fcntl(vm, dup, set, nonblock) != 0 || fcntl(vm, reader, get, 0) != nonblock || fcntl(vm, writer, get, 0) != 1)
        throw new AssertionError("only duplicates of the same end share flags");
      if (transfer(vm, reader, "read", 0) != 0 || transfer(vm, reader, "read", 1) != again)
        throw new AssertionError("empty pipe with an open writer");
      fcntl(vm, writer, set, nonblock);
      if (transfer(vm, writer, "write", 1) != 1
          || (int) vm.callStatic(GuestOs.OS, "readv", "(" + Descriptors.JAVA + "[Ljava/lang/Object;[I[I)I",
              reader, new Object[]{new byte[1], new byte[1]}, new int[2], new int[]{1, 1}) != 1)
        throw new AssertionError("EAGAIN hid a completed vector element");
      if (transfer(vm, writer, "write", 70000) != 65536 || transfer(vm, writer, "write", 1) != again)
        throw new AssertionError("full pipe");
      if (transfer(vm, reader, "read", 1) != 1 || transfer(vm, writer, "write", 2) != again)
        throw new AssertionError("short writes must be atomic");
      try {
        vm.callStatic(GuestOs.OS, "writev", "(" + Descriptors.JAVA + "[Ljava/lang/Object;[I[I)I",
            writer, new Object[]{new byte[1], java.nio.ByteBuffer.allocate(1)}, new int[2], new int[]{1, 1});
        throw new AssertionError("short writev must be atomic");
      } catch (Vm.Thrown t) {
        String type = "Landroid/system/ErrnoException;";
        if (!vm.isInstance(t.value, type)
            || (int) vm.get(dev.apksim.dex.DexFile.fieldRef(type, "I", "errno"), t.value) != -again) throw t;
      }
      // sendfile can use the last free byte for a large write. The input advances by that byte alone.
      Obj file = file(vm);
      try {
        Object input = vm.call(file, "getFileDescriptor", "()" + Descriptors.JAVA);
        String seek = "(" + Descriptors.JAVA + "JI)J";
        if (transfer(vm, input, "write", 5000) != 5000) throw new AssertionError("seed file");
        vm.callStatic(GuestOs.OS, "lseek", seek, input, 0L, 0);
        if ((long) vm.callStatic(GuestOs.OS, "sendfile", "(" + Descriptors.JAVA + Descriptors.JAVA
            + "Landroid/system/Int64Ref;J)J", writer, input, null, 5000L) != 1
            || (long) vm.callStatic(GuestOs.OS, "lseek", seek, input, 0L, 1) != 1)
          throw new AssertionError("partial sendfile lost input");
      } finally { Descriptors.release(vm, file); }
      Descriptors.release(vm, ends[1]);
      if (transfer(vm, dup, "read", 65536) + transfer(vm, reader, "read", 65536) != 65536
          || transfer(vm, reader, "read", 1) != 0)
        throw new AssertionError("EOF follows buffered data");
      fcntl(vm, reader, set, 0);
      if (fcntl(vm, dup, get, 0) != 0) throw new AssertionError("nonblocking flag not cleared");
    } finally {
      vm.callStatic(GuestOs.OS, "close", "(" + Descriptors.JAVA + ")V", dup);
      for (Obj end : ends) Descriptors.release(vm, end);
    }
  }

  public static void main(String[] args) throws Exception {
    Vm client = new Vm(List.of(), "check.client"), server = new Vm(List.of(), "check.client");
    nonblockingPipe(client);
    // A local parcel owns its copy just like one transferred to another process.
    Obj localFile = file(client);
    truncate(client, localFile);
    Descriptors.release(client, localFile);
    checkEmpty(client);
    try (ArtProcesses local = ArtProcesses.createHub(client, Path.of("unused"), List.of());
         ArtProcesses remote = ArtProcesses.createHub(server, Path.of("unused"), List.of())) {
      client.processes = local;
      server.processes = remote;
      streamDuplicate(client, server, "Ljava/io/FileInputStream;", O_RDONLY);
      streamDuplicate(client, server, "Ljava/io/FileOutputStream;", O_WRONLY);
      streamDuplicate(client, server, "Ljava/io/RandomAccessFile;", O_RDWR);
      appendDuplicate(client, server);
      Obj original = file(client);
      server.call(file(server), "close", "()V");
      raw(client, server, original);
      calls(client, server, original);
      truncate(client, original);
      reuse(client, original);
      workReplies(client, original);
      pipeLimit(client, original);
      pendingReply(client, original);
      client.call(original, "close", "()V");
      checkEmpty(client);
      checkEmpty(server);
    }
    System.out.println("ParcelDescriptorTest passed");
  }
}
