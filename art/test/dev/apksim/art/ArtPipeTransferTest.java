package dev.apksim.art;

import dev.apksim.BinderLink;
import dev.apksim.art.Vm.Obj;
import java.io.IOException;
import java.nio.file.Path;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

/** A pipe must reach EOF when both guests have closed it, including a transfer nobody claimed. */
public final class ArtPipeTransferTest {
  private static final int MESSAGE = 1, REPLY = 2, TOO_LARGE = 3, BLOCK = 4;
  private final Vm client = new Vm(List.of(), "check.client"), server = new Vm(List.of(), "check.client");
  private final CountDownLatch blocked = new CountDownLatch(1), resume = new CountDownLatch(1);
  private Obj replyEnd;

  private static void await(CountDownLatch latch) {
    try {
      if (!latch.await(10, TimeUnit.SECONDS)) throw new AssertionError("Binder timed out");
    } catch (InterruptedException e) { throw new AssertionError(e); }
  }

  private Obj service() {
    Obj target = server.allocate(Binders.BINDER);
    target.data = new Dynamic.Target() {
      @Override public boolean matches(String key) { return key.startsWith("transact("); }
      @Override public Object call(Vm vm, String key, Object[] words) {
        int code = (int) words[1];
        if (code == MESSAGE) {
          vm.call(words[2], "enforceInterface", "(Ljava/lang/String;)V", "android.os.IMessenger");
          if (Parcels.of(words[2]).readInt() != 1) throw new AssertionError("missing Messenger payload");
          Obj message = (Obj) Parcels.of(words[2]).readPlatform(vm, Loopers.MESSAGE);
          Obj writer = (Obj) Extras.values((Obj) message.fields.get("data")).get("writer");
          try { write(writer); } finally { Descriptors.release(vm, writer); }
        } else if (code == BLOCK) {
          blocked.countDown();
          await(resume);
        } else {
          Parcels reply = Parcels.of(words[3]);
          Parcels.write(vm, Descriptors.PFD, replyEnd, reply, 0);
          if (code == TOO_LARGE) reply.setPosition(BinderLink.MAX_FRAME);
        }
        return 1;
      }
    };
    return target;
  }

  private static void write(Obj writer) {
    try { ((Descriptors.Sink) ((Descriptors.Fd) writer.data).input).write(42); }
    catch (IOException e) { throw new AssertionError(e); }
  }

  private interface Delivery { void send(Obj writer); }

  private static void pipe(Vm vm, String name, boolean expectByte, Delivery delivery) throws Exception {
    Descriptors.End[] ends = Descriptors.pipe();
    try (Descriptors.Source source = (Descriptors.Source) ends[0]) {
      Obj writer = Descriptors.wrapEnd(vm, ends[1]);
      try { delivery.send(writer); }
      finally { Descriptors.release(vm, writer); }
      long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(5);
      while (!source.ended()) {
        if (source.available() > 0) {
          if (!expectByte || source.read() != 42) throw new AssertionError(name + " unexpected bytes");
          expectByte = false;
        }
        if (System.nanoTime() > deadline) throw new AssertionError(name + " retained a writer");
        Thread.sleep(1);
      }
      if (expectByte) throw new AssertionError(name + " lost the transferred writer");
    }
  }

  private static void fails(Runnable call) {
    try { call.run(); }
    catch (Vm.Thrown expected) { return; }
    throw new AssertionError("transaction succeeded");
  }

  private void run() throws Exception {
    try (ArtProcesses local = ArtProcesses.createHub(client, Path.of("unused"), List.of());
         ArtProcesses remote = ArtProcesses.createHub(server, Path.of("unused"), List.of())) {
      client.processes = local;
      server.processes = remote;
      String endpoint = remote.binders.endpoint();
      Obj binder = local.binders.get(endpoint, remote.binders.export(service()));
      ArtBinders.Proxy proxy = (ArtBinders.Proxy) binder.data;
      ArtBinders.Proxy missing = (ArtBinders.Proxy) local.binders.get(endpoint, Integer.MAX_VALUE).data;

      pipe(client, "notification size check", false, writer -> {
        try (Parcels post = new Parcels()) {
          Parcels.write(client, Descriptors.PFD, writer, post, 0);
          if (!local.fitsNotificationFrame(post)) throw new AssertionError("small notification pipe rejected");
        }
      });
      try (Parcels post = new Parcels()) {
        Intents intent = new Intents();
        intent.extras().values.put("payload", new byte[64 << 20]);
        post.writeBinder(PendingIntents.of(client).fromRemote("activity", 1, new Obj[]{Intents.peer(intent)}, 0));
        if (local.fitsNotificationFrame(post)) throw new AssertionError("oversized nested intent accepted");
      }
      pipe(client, "Messenger", true, writer -> {
        Obj messenger = client.allocate(Binders.MESSENGER);
        messenger.data = binder;
        Obj message = Beans.make(client, Loopers.MESSAGE, "data", Extras.metadata(Map.of("writer", writer)));
        client.call(messenger, "send", "(" + Loopers.MESSAGE + ")V", message);
      });
      pipe(client, "large request", false, writer -> {
        try (Parcels data = new Parcels()) {
          Parcels.write(client, Descriptors.PFD, writer, data, 0);
          data.setPosition(BinderLink.MAX_FRAME);
          fails(() -> proxy.transact(MESSAGE, data, null, 0));
        }
      });
      pipe(client, "encoding failure", false, writer -> {
        try (Parcels data = new Parcels()) {
          Parcels.write(client, Descriptors.PFD, writer, data, 0);
          Parcels.write(client, Descriptors.PFD, writer, data, 0);
          ((Parcels.Held) data.sideObjects().lastEntry().getValue()).release();
          fails(() -> proxy.transact(MESSAGE, data, null, 0));
        }
      });
      pipe(client, "missing handle", false, writer -> {
        try (Parcels data = new Parcels()) {
          Parcels.write(client, Descriptors.PFD, writer, data, 0);
          fails(() -> missing.transact(MESSAGE, data, null, 0));
          missing.transact(MESSAGE, data, null, BinderLink.ONEWAY);
        }
      });
      pipe(server, "large reply", false, writer -> {
        replyEnd = writer;
        fails(() -> proxy.transact(TOO_LARGE, new Parcels(), null, 0));
      });
      pipe(server, "discarded reply", false, writer -> {
        replyEnd = writer;
        proxy.transact(REPLY, new Parcels(), null, 0);
      });
      pipe(server, "reply", true, writer -> {
        replyEnd = writer;
        try (Parcels reply = new Parcels()) {
          proxy.transact(REPLY, new Parcels(), reply, 0);
          Obj copy = (Obj) reply.readPlatform(client, Descriptors.PFD);
          try { write(copy); } finally { Descriptors.release(client, copy); }
        }
      });
      // Binder must keep pumping an empty nonblocking reader until a later write.
      Obj[] ends = Descriptors.pipeObjects(server);
      try (Parcels reply = new Parcels()) {
        replyEnd = ends[0];
        var original = (Descriptors.Source) ((Descriptors.Fd) replyEnd.data).input;
        original.nonblocking(true);
        proxy.transact(REPLY, new Parcels(), reply, 0);
        Obj copy = (Obj) reply.readPlatform(client, Descriptors.PFD);
        try {
          if (!original.nonblocking()) throw new AssertionError("relay changed guest flags");
          Descriptors.release(server, ends[0]);
          write(ends[1]);
          Descriptors.release(server, ends[1]);
          var source = (Descriptors.Source) ((Descriptors.Fd) copy.data).input;
          long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(5);
          while (source.available() == 0 && !source.ended() && System.nanoTime() < deadline) Thread.sleep(1);
          if (source.available() != 1 || source.read() != 42) throw new AssertionError("lost delayed write");
        } finally { Descriptors.release(client, copy); }
      } finally { for (Obj end : ends) Descriptors.release(server, end); }
      // Leave one one-way transfer in the queue, then drop the connection before it can be decoded.
      proxy.transact(BLOCK, new Parcels(), null, BinderLink.ONEWAY);
      await(blocked);
      try {
        pipe(client, "peer disconnect", false, writer -> {
          try (Parcels data = new Parcels()) {
            Parcels.write(client, Descriptors.PFD, writer, data, 0);
            proxy.transact(MESSAGE, data, null, BinderLink.ONEWAY);
            remote.binders.close();
          }
        });
      } finally { resume.countDown(); }
    }
  }

  /** A disconnected peer's one-way queue can outlive the connection. It must not outlive its test. */
  private void finishGuest(boolean stubborn) throws Exception {
    CountDownLatch interrupted = new CountDownLatch(1), exited = new CountDownLatch(1);
    try (ArtProcesses local = ArtProcesses.createHub(client, Path.of("unused"), List.of());
         ArtProcesses remote = ArtProcesses.createHub(server, Path.of("unused"), List.of())) {
      client.processes = local;
      server.processes = remote;
      Obj target = server.allocate(Binders.BINDER);
      target.data = new Dynamic.Target() {
        @Override public boolean matches(String key) { return key.startsWith("transact("); }
        @Override public Object call(Vm vm, String key, Object[] words) {
          blocked.countDown();
          try {
            while (true) {
              try { resume.await(); break; }
              catch (InterruptedException e) {
                interrupted.countDown();
                if (!stubborn) break;
              }
            }
            return 1;
          } finally { exited.countDown(); }
        }
      };
      Obj binder = local.binders.get(remote.binders.endpoint(), remote.binders.export(target));
      ArtBinders.Proxy proxy = (ArtBinders.Proxy) binder.data;
      CountDownLatch dying = new CountDownLatch(1), stopped = new CountDownLatch(1);
      if (!stubborn) proxy.linkHostDeath(() -> {
        dying.countDown();
        try { resume.await(); }
        catch (InterruptedException e) { stopped.countDown(); }
      });
      proxy.transact(BLOCK, new Parcels(), null, BinderLink.ONEWAY);
      await(blocked);
      try {
        if (stubborn) remote.binders.close(); // the one-way executor is no longer in the live connections
        try {
          remote.finishGuest();
          if (stubborn) throw new AssertionError("worker reused with a live callback");
        } catch (IOException e) {
          if (!stubborn || !e.getMessage().contains("callback")) throw e;
        }
        if (interrupted.getCount() != 0) throw new AssertionError("no shutdown interrupt");
        if (!stubborn) {
          if (exited.getCount() != 0) throw new AssertionError("callback still running");
          await(dying);
          local.finishGuest();
          if (stopped.getCount() != 0) throw new AssertionError("death callback still running");
        }
      } finally {
        resume.countDown();
        await(exited);
      }
    }
  }

  public static void main(String[] args) throws Exception {
    new ArtPipeTransferTest().run();
    new ArtPipeTransferTest().finishGuest(false);
    new ArtPipeTransferTest().finishGuest(true);
    System.out.println("ArtPipeTransferTest passed");
  }
}
