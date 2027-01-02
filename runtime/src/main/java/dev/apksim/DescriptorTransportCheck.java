package dev.apksim;

import android.os.IBinder;
import android.os.IInterface;
import android.os.Parcel;
import android.os.ParcelFileDescriptor;
import android.os.RemoteException;
import android.os.ResultReceiver;
import android.os.ShellCallback;
import dev.apksim.BinderLink.Caller;
import java.io.FileDescriptor;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.lang.foreign.Arena;
import java.lang.foreign.FunctionDescriptor;
import java.lang.foreign.Linker;
import java.lang.foreign.MemorySegment;
import java.lang.foreign.SymbolLookup;
import java.lang.foreign.ValueLayout;
import java.lang.invoke.MethodHandle;
import java.lang.reflect.Field;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.Map;
import java.util.concurrent.BlockingQueue;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.interceptors.AndroidInterceptors;
import org.robolectric.internal.bytecode.Interceptors;
import org.robolectric.internal.bytecode.InvokeDynamicSupport;
import org.robolectric.internal.bytecode.RobolectricInternals;
import org.robolectric.internal.bytecode.ShadowInvalidator;
import org.robolectric.internal.bytecode.ShadowMap;
import org.robolectric.internal.bytecode.ShadowWrangler;
import org.robolectric.sandbox.ShadowMatcher;
import org.robolectric.shadows.ShadowBinder;
import org.robolectric.shadows.ShadowLinux;
import org.robolectric.shadows.ShadowOsConstants;
import org.robolectric.shadows.ShadowParcelFileDescriptor;
import org.robolectric.shadows.ShadowPosix;
import org.robolectric.shadows.ShadowProcess;
import org.robolectric.util.TempDirectory;

/**
 * Self-contained core check for {@link DescriptorTransport} with {@link RemoteBinders},
 * {@link RemoteFds}, {@link BinderLink}, and {@link ShadowSimParcel}: exercises a bare-FD request,
 * a bare-FD reply, a 2-pass pre-validation refusal (confirming zero sends on a mixed Parcel), a
 * no-channel outgoing call and direct {@code encode()} check (verifying neither consults a {@code -1}
 * channel), a single descriptor duplicated at two offsets via {@code Parcel.appendFrom}, an
 * {@link Error} thrown during reply encoding (confirming the caller receives {@link RemoteException}
 * instead of hanging), and legacy deleted-file behavior when no transport is registered.
 */
final class DescriptorTransportCheck {
  private static final int F_GETFL = 3, F_SETFL = 4;
  private static final int O_NONBLOCK = HostOs.MAC ? 0x0004 : 0x0800;
  private static final MethodHandle FCNTL_NOARG, FCNTL_INT, READ;

  static {
    Linker linker = Linker.nativeLinker();
    SymbolLookup libc = linker.defaultLookup();
    FCNTL_NOARG = linker.downcallHandle(
        libc.find("fcntl").orElseThrow(),
        FunctionDescriptor.of(ValueLayout.JAVA_INT, ValueLayout.JAVA_INT, ValueLayout.JAVA_INT),
        Linker.Option.firstVariadicArg(2));
    FCNTL_INT = linker.downcallHandle(
        libc.find("fcntl").orElseThrow(),
        FunctionDescriptor.of(
            ValueLayout.JAVA_INT, ValueLayout.JAVA_INT, ValueLayout.JAVA_INT, ValueLayout.JAVA_INT),
        Linker.Option.firstVariadicArg(2));
    READ = linker.downcallHandle(
        libc.find("read").orElseThrow(),
        FunctionDescriptor.of(ValueLayout.JAVA_LONG, ValueLayout.JAVA_INT, ValueLayout.ADDRESS, ValueLayout.JAVA_LONG));
  }

  private DescriptorTransportCheck() {}

  private record WireFd(int tag, int fd) {}

  /** In-process fake transport routing outgoing (peerPort == serverPort) <-> accepted (peerPort == -1). */
  private static final class FakeTransport implements DescriptorTransport {
    final int serverPort;
    final AtomicBoolean outgoingEnabled = new AtomicBoolean(true);
    final AtomicBoolean acceptedEnabled = new AtomicBoolean(true);
    final AtomicBoolean failReplyWithError = new AtomicBoolean(false);
    final AtomicInteger nextTag = new AtomicInteger(100);
    final AtomicInteger hasChannelCalls = new AtomicInteger();
    final AtomicInteger sends = new AtomicInteger();
    final BlockingQueue<WireFd> toServer = new LinkedBlockingQueue<>();
    final BlockingQueue<WireFd> toClient = new LinkedBlockingQueue<>();

    FakeTransport(int serverPort) {
      this.serverPort = serverPort;
    }

    @Override
    public boolean hasChannel(int peerPort, Caller peer) {
      hasChannelCalls.incrementAndGet();
      if (peerPort < 0) return acceptedEnabled.get();
      return outgoingEnabled.get() && peerPort == serverPort;
    }

    @Override
    public int send(int peerPort, Caller peer, int fd) throws IOException {
      if (peerPort < 0 && failReplyWithError.getAndSet(false)) {
        throw new AssertionError("synthetic reply encode error");
      }
      if (!hasChannel(peerPort, peer)) throw new IOException("channel disabled");
      int dupFd = Descriptors.dup(Descriptors.naming(fd));
      int tag = nextTag.incrementAndGet();
      sends.incrementAndGet();
      (peerPort >= 0 ? toServer : toClient).add(new WireFd(tag, dupFd));
      return tag;
    }

    @Override
    public int receive(int peerPort, Caller peer, int tag) throws IOException {
      BlockingQueue<WireFd> q = peerPort < 0 ? toServer : toClient;
      WireFd item;
      try {
        item = q.poll(5, TimeUnit.SECONDS);
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
        throw new IOException("interrupted", e);
      }
      if (item == null) throw new IOException("timed out waiting for tag " + tag);
      if (item.tag != tag) {
        Descriptors.close(Descriptors.owning(item.fd));
        throw new IOException("tag mismatch: expected " + tag + " got " + item.tag);
      }
      return item.fd;
    }
  }

  private static void initShadows() throws Exception {
    Interceptors interceptors = new Interceptors(AndroidInterceptors.all());
    ShadowMap map = new ShadowMap.Builder()
        .addShadowClasses(
            ShadowSimParcel.class,
            ShadowBinder.class,
            ShadowProcess.class,
            ShadowLinux.class,
            ShadowPosix.class,
            ShadowOsConstants.class,
            RemoteFds.ShadowSharedParcelFileDescriptor.class,
            Descriptors.ShadowSimIoBridge.class,
            Descriptors.ShadowSimBlockGuardOs.class,
            Descriptors.ShadowSimIoUtils.class,
            LocalSockets.ShadowSimOs.class,
            LocalSockets.ShadowSimLinux.class)
        .build();
    RuntimeEnvironment.setTempDirectory(new TempDirectory("descriptor-transport-check"));
    ShadowWrangler wrangler = new ShadowWrangler(map, ShadowMatcher.MATCH_ALL, interceptors, List.of());
    Field ch = RobolectricInternals.class.getDeclaredField("classHandler");
    ch.setAccessible(true);
    ch.set(null, wrangler);
    Field si = RobolectricInternals.class.getDeclaredField("shadowInvalidator");
    si.setAccessible(true);
    si.set(null, new ShadowInvalidator());
    Field ic = InvokeDynamicSupport.class.getDeclaredField("INTERCEPTORS");
    ic.setAccessible(true);
    ic.set(null, interceptors);
    Field cl = RobolectricInternals.class.getDeclaredField("classLoader");
    cl.setAccessible(true);
    cl.set(null, DescriptorTransportCheck.class.getClassLoader());
  }

  @SuppressWarnings("unchecked")
  private static Map<Integer, RandomAccessFile> transitMap() throws Exception {
    Field f = ShadowParcelFileDescriptor.class.getDeclaredField("filesInTransitById");
    f.setAccessible(true);
    return (Map<Integer, RandomAccessFile>) f.get(null);
  }

  private static void assertAtEof(ParcelFileDescriptor readEnd) {
    int rawFd = readEnd.getFd();
    try (Arena arena = Arena.ofConfined()) {
      int fl = (int) FCNTL_NOARG.invokeExact(rawFd, F_GETFL);
      if (fl < 0 || (int) FCNTL_INT.invokeExact(rawFd, F_SETFL, fl | O_NONBLOCK) != 0) {
        throw new AssertionError("fcntl(O_NONBLOCK) failed");
      }
      MemorySegment buf = arena.allocate(16);
      long n = (long) READ.invokeExact(rawFd, buf, 16L);
      if (n != 0) throw new AssertionError("expected EOF (write end closed), got " + n);
    } catch (AssertionError e) {
      throw e;
    } catch (Throwable t) {
      throw new AssertionError(t);
    }
  }

  private static void sendRequestPipe(IBinder proxy, String text) throws Exception {
    ParcelFileDescriptor[] pipe = ParcelFileDescriptor.createPipe();
    Parcel data = Parcel.obtain();
    Parcel reply = Parcel.obtain();
    try {
      data.writeString(text);
      pipe[1].writeToParcel(data, 0);
      pipe[1].close();
      if (!proxy.transact(1, data, reply, 0)) throw new AssertionError("code 1 returned false");
      if (!"ack".equals(reply.readString())) throw new AssertionError("bad reply for code 1");
      try (FileInputStream fis = new FileInputStream(pipe[0].getFileDescriptor())) {
        String got = new String(fis.readAllBytes(), StandardCharsets.UTF_8);
        if (!("srv:" + text).equals(got)) throw new AssertionError("bad request pipe data: " + got);
      }
    } finally {
      pipe[0].close();
      data.recycle();
      reply.recycle();
    }
  }

  public static void main(String[] args) throws Exception {
    initShadows();
    IBinder service = new IBinder() {
      @Override public String getInterfaceDescriptor() { return "dev.apksim.IFakeTransport"; }
      @Override public boolean pingBinder() { return true; }
      @Override public boolean isBinderAlive() { return true; }
      @Override public IInterface queryLocalInterface(String descriptor) { return null; }
      @Override public void dump(FileDescriptor fd, String[] args) {}
      @Override public void dumpAsync(FileDescriptor fd, String[] args) {}
      @Override public void shellCommand(FileDescriptor in, FileDescriptor out, FileDescriptor err,
          String[] args, ShellCallback cb, ResultReceiver rr) {}
      @Override public void linkToDeath(DeathRecipient recipient, int flags) {}
      @Override public boolean unlinkToDeath(DeathRecipient recipient, int flags) { return false; }
      @Override
      public boolean transact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
        try {
          switch (code) {
            case 1 -> {
              String msg = data.readString();
              try (ParcelFileDescriptor pfd = ParcelFileDescriptor.CREATOR.createFromParcel(data);
                  FileOutputStream fos = new FileOutputStream(pfd.getFileDescriptor())) {
                fos.write(("srv:" + msg).getBytes(StandardCharsets.UTF_8));
              }
              if (reply != null) reply.writeString("ack");
              return true;
            }
            case 2 -> {
              String msg = data.readString();
              ParcelFileDescriptor[] pipe = ParcelFileDescriptor.createPipe();
              try (ParcelFileDescriptor r = pipe[0]; ParcelFileDescriptor w = pipe[1]) {
                try (FileOutputStream fos = new FileOutputStream(w.getFileDescriptor())) {
                  fos.write(("rep:" + msg).getBytes(StandardCharsets.UTF_8));
                }
                r.writeToParcel(reply, 0);
              }
              return true;
            }
            case 3 -> {
              try (ParcelFileDescriptor pfd = ParcelFileDescriptor.CREATOR.createFromParcel(data)) {
                if (reply != null) reply.writeInt(pfd.getFd());
              }
              return true;
            }
            case 4 -> {
              try (ParcelFileDescriptor pfd1 = ParcelFileDescriptor.CREATOR.createFromParcel(data);
                  ParcelFileDescriptor pfd2 = ParcelFileDescriptor.CREATOR.createFromParcel(data);
                  FileOutputStream fos1 = new FileOutputStream(pfd1.getFileDescriptor());
                  FileOutputStream fos2 = new FileOutputStream(pfd2.getFileDescriptor())) {
                fos1.write("one:".getBytes(StandardCharsets.UTF_8));
                fos2.write("two".getBytes(StandardCharsets.UTF_8));
              }
              if (reply != null) reply.writeString("both");
              return true;
            }
            default -> {
              return false;
            }
          }
        } catch (IOException e) {
          throw new RemoteException(e.toString());
        }
      }
    };

    int handle = RemoteBinders.export(service);
    String ep = RemoteBinders.endpoint();
    int colon = ep.indexOf(':');
    int port = Integer.parseInt(ep.substring(0, colon));
    long key = Long.parseUnsignedLong(ep.substring(colon + 1), 16);
    IBinder proxy = new RemoteBinders.Proxy(port, key, handle);

    FakeTransport fake = new FakeTransport(port);
    RemoteBinders.setDescriptorTransport(fake);
    try {
      // 1. Request carrying a bare pipe FD
      sendRequestPipe(proxy, "req1");
      if (fake.sends.get() != 1) throw new AssertionError("expected 1 send, got " + fake.sends.get());

      // 2. Reply carrying a bare pipe FD (accepted -> outgoing)
      Parcel d2 = Parcel.obtain();
      Parcel r2 = Parcel.obtain();
      try {
        d2.writeString("rep1");
        if (!proxy.transact(2, d2, r2, 0)) throw new AssertionError("code 2 returned false");
        try (ParcelFileDescriptor repPipe = ParcelFileDescriptor.CREATOR.createFromParcel(r2);
            FileInputStream fis = new FileInputStream(repPipe.getFileDescriptor())) {
          String got = new String(fis.readAllBytes(), StandardCharsets.UTF_8);
          if (!"rep:rep1".equals(got)) throw new AssertionError("bad reply pipe data: " + got);
        }
      } finally {
        d2.recycle();
        r2.recycle();
      }
      if (fake.sends.get() != 2) throw new AssertionError("expected 2 sends, got " + fake.sends.get());

      // 3. Mixed-Parcel refusal (valid pipe followed by unreadable entry): must send 0 descriptors
      // and leave the connection open and in sync.
      ParcelFileDescriptor[] pValid = ParcelFileDescriptor.createPipe();
      ParcelFileDescriptor[] pBad = ParcelFileDescriptor.createPipe();
      Parcel d3 = Parcel.obtain();
      Parcel r3 = Parcel.obtain();
      try {
        pValid[1].writeToParcel(d3, 0);
        pValid[1].close();
        pBad[1].writeToParcel(d3, 0);
        pBad[1].close();
        Field unreadable = RemoteFds.class.getDeclaredField("UNREADABLE");
        unreadable.setAccessible(true);
        Field fileField = ParcelBuffer.Sent.class.getDeclaredField("file");
        fileField.setAccessible(true);
        int lastKey = ShadowSimParcel.buffer(d3).files().lastKey();
        fileField.set(ShadowSimParcel.buffer(d3).files().get(lastKey), unreadable.get(null));
        try {
          proxy.transact(1, d3, r3, 0);
          throw new AssertionError("expected IllegalArgumentException for mixed Parcel");
        } catch (IllegalArgumentException expected) {
        }
        if (fake.sends.get() != 2 || !fake.toServer.isEmpty()) {
          throw new AssertionError("refused mixed Parcel sent a descriptor");
        }
        assertAtEof(pValid[0]);
        assertAtEof(pBad[0]);
      } finally {
        pValid[0].close();
        pBad[0].close();
        d3.recycle();
        r3.recycle();
      }
      // Connection must still be healthy and in sync.
      sendRequestPipe(proxy, "after-refusal");
      if (fake.sends.get() != 3) throw new AssertionError("expected 3 sends, got " + fake.sends.get());

      // 4. Outgoing peer has no channel while accepted (-1) still does: call() falls back to
      // encode(), which must NOT consult DescriptorTransport (neither hasChannel(-1, null) nor send).
      fake.outgoingEnabled.set(false);
      ParcelFileDescriptor[] pOff = ParcelFileDescriptor.createPipe();
      Parcel d4 = Parcel.obtain();
      Parcel r4 = Parcel.obtain();
      try {
        pOff[1].writeToParcel(d4, 0);
        pOff[1].close();
        try {
          proxy.transact(1, d4, r4, 0);
          throw new AssertionError("expected IllegalArgumentException when outgoing channel is absent");
        } catch (IllegalArgumentException expected) {
        }
        if (fake.sends.get() != 3 || !fake.toServer.isEmpty() || !fake.toClient.isEmpty()) {
          throw new AssertionError("call() without outgoing channel used the -1 transport channel");
        }
        assertAtEof(pOff[0]);
      } finally {
        pOff[0].close();
        d4.recycle();
        r4.recycle();
      }
      // Direct RemoteBinders.encode() must not consult hasChannel at all.
      ParcelFileDescriptor[] pEnc = ParcelFileDescriptor.createPipe();
      Parcel dEnc = Parcel.obtain();
      try {
        pEnc[1].writeToParcel(dEnc, 0);
        pEnc[1].close();
        int beforeHasChannel = fake.hasChannelCalls.get();
        try {
          RemoteBinders.encode(dEnc);
          throw new AssertionError("expected IllegalArgumentException from RemoteBinders.encode()");
        } catch (IllegalArgumentException expected) {
        }
        if (fake.hasChannelCalls.get() != beforeHasChannel || fake.sends.get() != 3) {
          throw new AssertionError("RemoteBinders.encode() consulted DescriptorTransport");
        }
        assertAtEof(pEnc[0]);
      } finally {
        pEnc[0].close();
        dEnc.recycle();
      }
      fake.outgoingEnabled.set(true);
      sendRequestPipe(proxy, "after-no-outgoing");
      if (fake.sends.get() != 4) throw new AssertionError("expected 4 sends, got " + fake.sends.get());

      // 5. Same descriptor at two offsets in one Parcel via Parcel.appendFrom: both entries share
      // one ParcelBuffer.Sent and transit id, so both sends must see the descriptor still open.
      ParcelFileDescriptor[] pDup = ParcelFileDescriptor.createPipe();
      Parcel src = Parcel.obtain();
      Parcel dst = Parcel.obtain();
      Parcel r5 = Parcel.obtain();
      try {
        pDup[1].writeToParcel(src, 0);
        pDup[1].close();
        dst.appendFrom(src, 0, src.dataSize());
        dst.appendFrom(src, 0, src.dataSize());
        src.recycle();
        src = null;
        if (!proxy.transact(4, dst, r5, 0)) throw new AssertionError("code 4 returned false");
        if (!"both".equals(r5.readString())) throw new AssertionError("bad reply for code 4");
        try (FileInputStream fis = new FileInputStream(pDup[0].getFileDescriptor())) {
          String got = new String(fis.readAllBytes(), StandardCharsets.UTF_8);
          if (!"one:two".equals(got)) throw new AssertionError("bad appendFrom pipe data: " + got);
        }
      } finally {
        pDup[0].close();
        if (src != null) src.recycle();
        dst.recycle();
        r5.recycle();
      }
      if (fake.sends.get() != 6) throw new AssertionError("expected 6 sends, got " + fake.sends.get());

      // 6. An Error thrown while encoding a reply (before any descriptor is sent) must return an
      // EXCEPTION reply to the caller rather than leaving it waiting forever.
      fake.failReplyWithError.set(true);
      Parcel d6 = Parcel.obtain();
      Parcel r6 = Parcel.obtain();
      try {
        d6.writeString("boom");
        CompletableFuture<Throwable> callErr = CompletableFuture.supplyAsync(() -> {
          try {
            proxy.transact(2, d6, r6, 0);
            return null;
          } catch (Throwable t) {
            return t;
          }
        });
        Throwable thrown;
        try {
          thrown = callErr.get(5, TimeUnit.SECONDS);
        } catch (ExecutionException e) {
          throw new AssertionError(e);
        }
        if (!(thrown instanceof RemoteException)) {
          throw new AssertionError("expected RemoteException on reply-encode Error, got " + thrown);
        }
        if (fake.sends.get() != 6 || !fake.toClient.isEmpty()) {
          throw new AssertionError("failed reply encode should not have sent a descriptor");
        }
      } finally {
        d6.recycle();
        r6.recycle();
      }
      // Connection must stay healthy after a pre-send reply encoding Error.
      sendRequestPipe(proxy, "after-reply-error");
      if (fake.sends.get() != 7) throw new AssertionError("expected 7 sends, got " + fake.sends.get());

      // 7. No transport registered: deleted file keeps legacy behavior (no sender IAE; one-way returns
      // true on sender, two-way fails with RemoteException when receiver tries to reopen).
      RemoteBinders.setDescriptorTransport(null);
      Path gone = Files.createTempFile("dt-gone-", ".dat");
      try (ParcelFileDescriptor pfd = ParcelFileDescriptor.open(gone.toFile(), ParcelFileDescriptor.MODE_READ_WRITE)) {
        Files.delete(gone);
        Parcel dOneWay = Parcel.obtain();
        try {
          pfd.writeToParcel(dOneWay, 0);
          if (!proxy.transact(3, dOneWay, null, IBinder.FLAG_ONEWAY)) {
            throw new AssertionError("one-way deleted file should not throw in sender");
          }
        } finally {
          dOneWay.recycle();
        }
        Parcel dTwoWay = Parcel.obtain();
        Parcel rTwoWay = Parcel.obtain();
        try {
          pfd.writeToParcel(dTwoWay, 0);
          try {
            proxy.transact(3, dTwoWay, rTwoWay, 0);
            throw new AssertionError("expected RemoteException for deleted file without transport");
          } catch (RemoteException expected) {
          }
        } finally {
          dTwoWay.recycle();
          rTwoWay.recycle();
        }
      }

      if (!transitMap().isEmpty()) {
        throw new AssertionError("leaked transit entries: " + transitMap().size());
      }
    } finally {
      RemoteBinders.setDescriptorTransport(null);
    }
    System.out.println("DescriptorTransportCheck: ok");
  }
}
