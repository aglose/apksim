package dev.apksim;

import android.os.DeadObjectException;
import android.os.IBinder;
import android.os.IInterface;
import android.os.Parcel;
import android.os.ParcelFileDescriptor;
import android.os.RemoteException;
import android.os.ResultReceiver;
import android.os.SharedMemory;
import android.os.ShellCallback;
import android.system.ErrnoException;
import android.system.Os;
import android.system.OsConstants;
import java.io.BufferedReader;
import java.io.FileDescriptor;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStreamReader;
import java.io.RandomAccessFile;
import java.lang.foreign.Arena;
import java.lang.foreign.FunctionDescriptor;
import java.lang.foreign.Linker;
import java.lang.foreign.MemorySegment;
import java.lang.foreign.SymbolLookup;
import java.lang.foreign.ValueLayout;
import java.lang.invoke.MethodHandle;
import java.lang.reflect.Field;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;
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

public final class RemoteBindersCheck {
  private static final int F_GETFD = 1;
  private static final int F_GETFL = 3;
  private static final int F_SETFL = 4;
  private static final int O_NONBLOCK = HostOs.MAC ? 0x0004 : 0x0800;

  private static final MethodHandle FCNTL_NOARG;
  private static final MethodHandle FCNTL_INT;
  private static final MethodHandle READ;

  static {
    Linker linker = Linker.nativeLinker();
    SymbolLookup libc = linker.defaultLookup();
    FCNTL_NOARG =
        linker.downcallHandle(
            libc.find("fcntl").orElseThrow(),
            FunctionDescriptor.of(
                ValueLayout.JAVA_INT, ValueLayout.JAVA_INT, ValueLayout.JAVA_INT),
            Linker.Option.firstVariadicArg(2));
    FCNTL_INT =
        linker.downcallHandle(
            libc.find("fcntl").orElseThrow(),
            FunctionDescriptor.of(
                ValueLayout.JAVA_INT,
                ValueLayout.JAVA_INT,
                ValueLayout.JAVA_INT,
                ValueLayout.JAVA_INT),
            Linker.Option.firstVariadicArg(2));
    READ =
        linker.downcallHandle(
            libc.find("read").orElseThrow(),
            FunctionDescriptor.of(
                ValueLayout.JAVA_LONG,
                ValueLayout.JAVA_INT,
                ValueLayout.ADDRESS,
                ValueLayout.JAVA_LONG));
  }

  private RemoteBindersCheck() {}

  private static void initShadows() throws Exception {
    Interceptors interceptors = new Interceptors(AndroidInterceptors.all());
    ShadowMap map =
        new ShadowMap.Builder()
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
                LocalSockets.ShadowSimLinux.class,
                ShadowSimSharedMemory.class)
            .build();
    RuntimeEnvironment.setTempDirectory(new TempDirectory("remotebinders-check"));
    ShadowWrangler wrangler =
        new ShadowWrangler(map, ShadowMatcher.MATCH_ALL, interceptors, List.of());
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
    cl.set(null, RemoteBindersCheck.class.getClassLoader());
  }

  private static int countOpenFds() {
    int count = 0;
    for (int fd = 0; fd < 1024; fd++) {
      try {
        if ((int) FCNTL_NOARG.invokeExact(fd, F_GETFD) >= 0) {
          count++;
        }
      } catch (Throwable t) {
        throw new AssertionError(t);
      }
    }
    return count;
  }

  private static void assertPfdAtEof(ParcelFileDescriptor readPfd) {
    int rawFd = readPfd.getFd();
    try (Arena arena = Arena.ofConfined()) {
      int fl = (int) FCNTL_NOARG.invokeExact(rawFd, F_GETFL);
      if (fl < 0 || (int) FCNTL_INT.invokeExact(rawFd, F_SETFL, fl | O_NONBLOCK) != 0) {
        throw new AssertionError("fcntl(O_NONBLOCK) failed");
      }
      MemorySegment buf = arena.allocate(16);
      long n = (long) READ.invokeExact(rawFd, buf, 16L);
      if (n < 0) {
        throw new AssertionError("pipe write-end is still open (FD leaked)");
      }
      if (n != 0) {
        throw new AssertionError("expected EOF, got " + n + " bytes");
      }
    } catch (AssertionError e) {
      throw e;
    } catch (Throwable t) {
      throw new AssertionError(t);
    }
  }

  @SuppressWarnings("unchecked")
  private static Map<Integer, RandomAccessFile> transitMap() throws Exception {
    Field f = ShadowParcelFileDescriptor.class.getDeclaredField("filesInTransitById");
    f.setAccessible(true);
    return (Map<Integer, RandomAccessFile>) f.get(null);
  }

  private static void primeRuntime() throws Exception {
    Rights.ensureLoaded();
    Rights.register();
    initShadows();
    transitMap();
    Parcel p = Parcel.obtain();
    p.writeInt(1);
    p.recycle();
    ParcelFileDescriptor[] warm = ParcelFileDescriptor.createPipe();
    warm[0].close();
    warm[1].close();
    SharedMemory warmMem = SharedMemory.create("warm", 64);
    try (ParcelFileDescriptor warmDup = warmMem.getFdDup()) {
      Os.fcntlInt(warmDup.getFileDescriptor(), 1034, 0);
    }
    warmMem.close();
    ShadowSimSharedMemory.reset();
    RemoteBinders.endpoint();
  }

  private static void runServer() throws Exception {
    primeRuntime();
    IBinder service =
        new IBinder() {
          @Override
          public String getInterfaceDescriptor() {
            return "dev.apksim.ITestRemote";
          }

          @Override
          public boolean pingBinder() {
            return true;
          }

          @Override
          public boolean isBinderAlive() {
            return true;
          }

          @Override
          public IInterface queryLocalInterface(String descriptor) {
            return null;
          }

          @Override
          public void dump(FileDescriptor fd, String[] args) {}

          @Override
          public void dumpAsync(FileDescriptor fd, String[] args) {}

          @Override
          public void shellCommand(
              FileDescriptor in,
              FileDescriptor out,
              FileDescriptor err,
              String[] args,
              ShellCallback callback,
              ResultReceiver resultReceiver) {}

          @Override
          public void linkToDeath(DeathRecipient recipient, int flags) {}

          @Override
          public boolean unlinkToDeath(DeathRecipient recipient, int flags) {
            return false;
          }

          @Override
          public boolean transact(int code, Parcel data, Parcel reply, int flags)
              throws RemoteException {
            if (code == INTERFACE_TRANSACTION) {
              reply.writeString(getInterfaceDescriptor());
              return true;
            }
            try {
              switch (code) {
                case 1 -> {
                  // Bare-FD pipe write-end passed over Rights (T_FD = 41)
                  String msg = data.readString();
                  try (ParcelFileDescriptor out =
                          ParcelFileDescriptor.CREATOR.createFromParcel(data);
                      FileOutputStream fos = new FileOutputStream(out.getFileDescriptor())) {
                    fos.write(("server:" + msg).getBytes(StandardCharsets.UTF_8));
                  }
                  reply.writeString("ack-1");
                  return true;
                }
                case 2 -> {
                  // Unlinked-while-open regular file passed over Rights (T_FD = 41)
                  try (ParcelFileDescriptor shared =
                          ParcelFileDescriptor.CREATOR.createFromParcel(data);
                      RandomAccessFile raf = Descriptors.dupAsFile(shared.getFileDescriptor())) {
                    long len = raf.length();
                    raf.seek(0);
                    byte[] head = new byte[(int) len];
                    raf.readFully(head);
                    String seen = new String(head, StandardCharsets.UTF_8);
                    raf.seek(len);
                    raf.write("server-shared".getBytes(StandardCharsets.UTF_8));
                    reply.writeString(seen);
                  }
                  return true;
                }
                case 3 -> {
                  // Regular on-disk file reopened by path & offset (T_FILE)
                  try (ParcelFileDescriptor disk =
                          ParcelFileDescriptor.CREATOR.createFromParcel(data);
                      FileInputStream fis = new FileInputStream(disk.getFileDescriptor())) {
                    byte[] rest = fis.readAllBytes();
                    reply.writeString(new String(rest, StandardCharsets.UTF_8));
                  }
                  return true;
                }
                case 4 -> {
                  // Concurrent multi-FD transaction with deliberate out-of-order completion jitter
                  int id = data.readInt();
                  String token = data.readString();
                  ParcelFileDescriptor pfdA = ParcelFileDescriptor.CREATOR.createFromParcel(data);
                  ParcelFileDescriptor pfdB = ParcelFileDescriptor.CREATOR.createFromParcel(data);
                  try (pfdA;
                      pfdB) {
                    Thread.sleep((id % 4) * 4L);
                    try (FileOutputStream outA = new FileOutputStream(pfdA.getFileDescriptor());
                        FileOutputStream outB = new FileOutputStream(pfdB.getFileDescriptor())) {
                      outA.write(("A-" + token).getBytes(StandardCharsets.UTF_8));
                      outB.write(("B-" + token).getBytes(StandardCharsets.UTF_8));
                    }
                  }
                  reply.writeInt(id);
                  return true;
                }
                case 5 -> {
                  // Writable + read-only SharedMemory passed over Rights (SCM_RIGHTS, T_FD = 41)
                  try (ParcelFileDescriptor rwPfd =
                          ParcelFileDescriptor.CREATOR.createFromParcel(data);
                      ParcelFileDescriptor roPfd =
                          ParcelFileDescriptor.CREATOR.createFromParcel(data)) {
                    int rwSeals = Os.fcntlInt(rwPfd.getFileDescriptor(), 1034, 0);
                    int roSeals = Os.fcntlInt(roPfd.getFileDescriptor(), 1034, 0);
                    try (SharedMemory rw = SharedMemory.fromFileDescriptor(rwPfd);
                        SharedMemory ro = SharedMemory.fromFileDescriptor(roPfd)) {
                      ByteBuffer rwBuf = rw.mapReadWrite();
                      byte seenRw = rwBuf.get(0);
                      rwBuf.put(1, (byte) 91);
                      SharedMemory.unmap(rwBuf);
                      int writeRefused = 0;
                      try {
                        SharedMemory.unmap(ro.mapReadWrite());
                      } catch (ErrnoException expected) {
                        writeRefused = expected.errno;
                      }
                      ByteBuffer roBuf = ro.mapReadOnly();
                      byte seenRo = roBuf.get(0);
                      SharedMemory.unmap(roBuf);
                      reply.writeInt(rwSeals);
                      reply.writeInt(roSeals);
                      reply.writeInt(seenRw & 0xff);
                      reply.writeInt(seenRo & 0xff);
                      reply.writeInt(writeRefused);
                    }
                  }
                  return true;
                }
                case 6 -> {
                  // Bare-FD pipe returned in a reply over Rights (accepted connection -> outgoing caller)
                  String tag = data.readString();
                  ParcelFileDescriptor[] pipe = ParcelFileDescriptor.createPipe();
                  try (ParcelFileDescriptor readEnd = pipe[0];
                      ParcelFileDescriptor writeEnd = pipe[1]) {
                    try (FileOutputStream fos = new FileOutputStream(writeEnd.getFileDescriptor())) {
                      fos.write(("reply:" + tag).getBytes(StandardCharsets.UTF_8));
                    }
                    readEnd.writeToParcel(reply, 0);
                  }
                  return true;
                }
                default -> {
                  return false;
                }
              }
            } catch (Exception e) {
              throw new RemoteException(e.toString());
            }
          }
        };

    int handle = RemoteBinders.export(service);
    // Warm up binder accept thread before measuring FD baseline
    System.out.println(RemoteBinders.endpoint() + " " + handle);
    System.out.flush();

    // Wait until client closes stdin to signal completion
    BufferedReader in = new BufferedReader(new InputStreamReader(System.in, StandardCharsets.UTF_8));
    in.readLine();
    if (!transitMap().isEmpty()) {
      throw new AssertionError("server leaked transit entries: " + transitMap().size());
    }
  }

  private static void sendSinglePipeCall(IBinder proxy, String text) throws Exception {
    ParcelFileDescriptor[] pipe = ParcelFileDescriptor.createPipe();
    Parcel data = Parcel.obtain();
    Parcel reply = Parcel.obtain();
    try {
      data.writeString(text);
      pipe[1].writeToParcel(data, 0);
      pipe[1].close();
      if (!proxy.transact(1, data, reply, 0)) {
        throw new AssertionError("code 1 returned false");
      }
      if (!"ack-1".equals(reply.readString())) {
        throw new AssertionError("unexpected reply for code 1");
      }
      String received;
      try (FileInputStream fis = new FileInputStream(pipe[0].getFileDescriptor())) {
        received = new String(fis.readAllBytes(), StandardCharsets.UTF_8);
      }
      pipe[0].close();
      if (!("server:" + text).equals(received)) {
        throw new AssertionError("unexpected pipe payload: " + received);
      }
    } finally {
      data.recycle();
      reply.recycle();
    }
  }

  private static void runClient() throws Exception {
    primeRuntime();
    int pipe0 = Integer.getInteger("apksim.experimental.androidWebView.pipe0", -1);
    if (pipe0 < 0) {
      throw new AssertionError("missing apksim.experimental.androidWebView.pipe0");
    }
    BufferedReader in = new BufferedReader(new InputStreamReader(System.in, StandardCharsets.UTF_8));
    String line = in.readLine();
    if (line == null) {
      throw new AssertionError("missing server endpoint");
    }
    Bridge.Endpoint ep = Bridge.parseEndpoint(line);
    Rights.channels.put(ep.port, pipe0);
    IBinder proxy = RemoteBinders.get(ep.address, ep.handle);

    // Warm up the TCP connection first so baselineFds includes the single Conn socket
    sendSinglePipeCall(proxy, "warmup");
    int baselineFds = countOpenFds();

    // 1. Bare-FD pipe transfer (T_FD = 41)
    sendSinglePipeCall(proxy, "hello-pipe");

    // 2. Unlinked-while-open regular file transfer over Rights (T_FD = 41)
    Path unlinkedPath = Files.createTempFile("rb-unlinked-", ".dat");
    try (ParcelFileDescriptor pfd =
        ParcelFileDescriptor.open(unlinkedPath.toFile(), ParcelFileDescriptor.MODE_READ_WRITE)) {
      try (RandomAccessFile writer = Descriptors.dupAsFile(pfd.getFileDescriptor())) {
        writer.write("client-init:".getBytes(StandardCharsets.UTF_8));
      }
      Files.delete(unlinkedPath);
      Parcel data = Parcel.obtain();
      Parcel reply = Parcel.obtain();
      try {
        pfd.writeToParcel(data, 0);
        if (!proxy.transact(2, data, reply, 0)) {
          throw new AssertionError("code 2 returned false");
        }
        if (!"client-init:".equals(reply.readString())) {
          throw new AssertionError("server saw wrong unlinked prefix");
        }
      } finally {
        data.recycle();
        reply.recycle();
      }
      try (RandomAccessFile reader = Descriptors.dupAsFile(pfd.getFileDescriptor())) {
        reader.seek(0);
        byte[] all = new byte[(int) reader.length()];
        reader.readFully(all);
        String combined = new String(all, StandardCharsets.UTF_8);
        if (!"client-init:server-shared".equals(combined)) {
          throw new AssertionError("unexpected unlinked shared content: " + combined);
        }
      }
    }

    // 3. Regular on-disk file reopened by path & offset (T_FILE), even without Rights channel
    Rights.channels.remove(ep.port);
    Path onDisk = Files.createTempFile("rb-disk-", ".txt");
    try {
      Files.writeString(onDisk, "01234payload-after-offset", StandardCharsets.UTF_8);
      try (ParcelFileDescriptor diskPfd =
          ParcelFileDescriptor.open(onDisk.toFile(), ParcelFileDescriptor.MODE_READ_ONLY)) {
        // Advance file pointer by 5 bytes before writeToParcel
        try (FileInputStream fis = new FileInputStream(diskPfd.getFileDescriptor())) {
          if (fis.readNBytes(5).length != 5) {
            throw new AssertionError("short local pre-read");
          }
          Parcel data = Parcel.obtain();
          Parcel reply = Parcel.obtain();
          try {
            diskPfd.writeToParcel(data, 0);
            if (!proxy.transact(3, data, reply, 0)) {
              throw new AssertionError("code 3 returned false");
            }
            String tail = reply.readString();
            if (!"payload-after-offset".equals(tail)) {
              throw new AssertionError("unexpected offset tail: " + tail);
            }
          } finally {
            data.recycle();
            reply.recycle();
          }
        }
      }
    } finally {
      Files.deleteIfExists(onDisk);
    }

    // 4. Negative check: bare FD and unlinked file fail closed when Rights channel is absent,
    // without breaking the existing RemoteBinders TCP connection.
    ParcelFileDescriptor[] negPipe = ParcelFileDescriptor.createPipe();
    Parcel negData = Parcel.obtain();
    Parcel negReply = Parcel.obtain();
    try {
      negPipe[1].writeToParcel(negData, 0);
      negPipe[1].close();
      try {
        proxy.transact(1, negData, negReply, 0);
        throw new AssertionError("expected failure without Rights channel");
      } catch (IllegalArgumentException expected) {
      }
      assertPfdAtEof(negPipe[0]);
    } finally {
      negPipe[0].close();
      negData.recycle();
      negReply.recycle();
    }

    // Restore Rights channel and verify connection still works
    Rights.channels.put(ep.port, pipe0);

    // 4b. Mixed Parcel refusal (valid pipe followed by closed PFD) must reject before sending
    // any SCM_RIGHTS datagram, leaving subsequent FD calls in sync and the connection open.
    ParcelFileDescriptor[] mixedPipe = ParcelFileDescriptor.createPipe();
    ParcelFileDescriptor[] closedPair = ParcelFileDescriptor.createPipe();
    Parcel mixedData = Parcel.obtain();
    Parcel mixedReply = Parcel.obtain();
    try {
      mixedPipe[1].writeToParcel(mixedData, 0);
      mixedPipe[1].close();
      // Mark a second entry as closed/unreadable without invoking writeToParcel on a closed PFD.
      closedPair[1].writeToParcel(mixedData, 0);
      closedPair[1].close();
      Field refField = ParcelBuffer.Sent.class.getDeclaredField("file");
      refField.setAccessible(true);
      Field unreadableField = RemoteFds.class.getDeclaredField("UNREADABLE");
      unreadableField.setAccessible(true);
      Object unreadable = unreadableField.get(null);
      int secondKey = ShadowSimParcel.buffer(mixedData).files().lastKey();
      refField.set(ShadowSimParcel.buffer(mixedData).files().get(secondKey), unreadable);
      try {
        proxy.transact(1, mixedData, mixedReply, 0);
        throw new AssertionError("expected refusal for mixed Parcel with unreadable second FD");
      } catch (IllegalArgumentException expected) {
      }
      assertPfdAtEof(mixedPipe[0]);
      assertPfdAtEof(closedPair[0]);
    } finally {
      mixedPipe[0].close();
      closedPair[0].close();
      mixedData.recycle();
      mixedReply.recycle();
    }
    sendSinglePipeCall(proxy, "after-mixed-refusal");

    // 4c. Reply carrying a bare-FD pipe from server (accepted connection) to client (outgoing)
    Parcel reqReplyFd = Parcel.obtain();
    Parcel ansReplyFd = Parcel.obtain();
    try {
      reqReplyFd.writeString("bidi");
      if (!proxy.transact(6, reqReplyFd, ansReplyFd, 0)) {
        throw new AssertionError("code 6 returned false");
      }
      try (ParcelFileDescriptor replyPipe = ParcelFileDescriptor.CREATOR.createFromParcel(ansReplyFd);
          FileInputStream fis = new FileInputStream(replyPipe.getFileDescriptor())) {
        String got = new String(fis.readAllBytes(), StandardCharsets.UTF_8);
        if (!"reply:bidi".equals(got)) {
          throw new AssertionError("unexpected reply pipe payload: " + got);
        }
      }
    } finally {
      reqReplyFd.recycle();
      ansReplyFd.recycle();
    }

    // 5. Unknown handle (NO_HANDLE) carrying a raw pipe FD drains Rights and closes transit FD
    // without poisoning subsequent FD calls.
    IBinder missing = RemoteBinders.get(ep.address, 99999);
    ParcelFileDescriptor[] noHandlePipe = ParcelFileDescriptor.createPipe();
    Parcel nhData = Parcel.obtain();
    Parcel nhReply = Parcel.obtain();
    try {
      noHandlePipe[1].writeToParcel(nhData, 0);
      noHandlePipe[1].close();
      try {
        missing.transact(1, nhData, nhReply, 0);
        throw new AssertionError("expected DeadObjectException for missing handle");
      } catch (DeadObjectException expected) {
      }
      assertPfdAtEof(noHandlePipe[0]);
    } finally {
      noHandlePipe[0].close();
      nhData.recycle();
      nhReply.recycle();
    }
    sendSinglePipeCall(proxy, "after-no-handle");

    // 6. Multi-threaded concurrent multi-FD transactions (8 workers x 3 rounds x 2 FDs = 48 FDs)
    int workers = 8;
    int rounds = 3;
    ExecutorService exec = Executors.newFixedThreadPool(workers);
    try {
      List<Future<?>> futures = new ArrayList<>();
      for (int w = 0; w < workers; w++) {
        final int workerId = w;
        futures.add(
            exec.submit(
                () -> {
                  for (int r = 0; r < rounds; r++) {
                    int callId = workerId * 100 + r;
                    String token = "w" + workerId + "r" + r;
                    ParcelFileDescriptor[] pA = ParcelFileDescriptor.createPipe();
                    ParcelFileDescriptor[] pB = ParcelFileDescriptor.createPipe();
                    Parcel d = Parcel.obtain();
                    Parcel rep = Parcel.obtain();
                    try {
                      d.writeInt(callId);
                      d.writeString(token);
                      pA[1].writeToParcel(d, 0);
                      pB[1].writeToParcel(d, 0);
                      pA[1].close();
                      pB[1].close();
                      if (!proxy.transact(4, d, rep, 0) || rep.readInt() != callId) {
                        throw new AssertionError("concurrent call failed for " + token);
                      }
                      String gotA;
                      String gotB;
                      try (FileInputStream inA = new FileInputStream(pA[0].getFileDescriptor());
                          FileInputStream inB = new FileInputStream(pB[0].getFileDescriptor())) {
                        gotA = new String(inA.readAllBytes(), StandardCharsets.UTF_8);
                        gotB = new String(inB.readAllBytes(), StandardCharsets.UTF_8);
                      }
                      if (!("A-" + token).equals(gotA) || !("B-" + token).equals(gotB)) {
                        throw new AssertionError(
                            "concurrent FD mismatch for " + token + ": " + gotA + " / " + gotB);
                      }
                    } finally {
                      pA[0].close();
                      pB[0].close();
                      d.recycle();
                      rep.recycle();
                    }
                  }
                  return null;
                }));
      }
      for (Future<?> f : futures) {
        f.get(15, TimeUnit.SECONDS);
      }
    } finally {
      exec.shutdownNow();
    }

    // 7. Cross-process SharedMemory (writable + read-only sealed) over SCM_RIGHTS
    try (SharedMemory rw = SharedMemory.create("rw-ipc", 4096);
        SharedMemory ro = SharedMemory.create("ro-ipc", 4096)) {
      ByteBuffer rwMap = rw.mapReadWrite();
      rwMap.put(0, (byte) 37);
      ByteBuffer roMap = ro.mapReadWrite();
      roMap.put(0, (byte) 73);
      if (!ro.setProtect(OsConstants.PROT_READ)) {
        throw new AssertionError("ro.setProtect(PROT_READ) failed");
      }
      Parcel d = Parcel.obtain();
      Parcel rep = Parcel.obtain();
      try (ParcelFileDescriptor rwDup = rw.getFdDup();
          ParcelFileDescriptor roDup = ro.getFdDup()) {
        rwDup.writeToParcel(d, 0);
        roDup.writeToParcel(d, 0);
      }
      try {
        if (!proxy.transact(5, d, rep, 0)) {
          throw new AssertionError("code 5 returned false");
        }
        int rwSeals = rep.readInt();
        int roSeals = rep.readInt();
        int seenRw = rep.readInt();
        int seenRo = rep.readInt();
        int writeRefused = rep.readInt();
        if (rwSeals != 0x06 || roSeals != 0x16) {
          throw new AssertionError(
              "unexpected cross-process seals: rw=" + rwSeals + " ro=" + roSeals);
        }
        if (seenRw != 37 || rwMap.get(1) != (byte) 91 || seenRo != 73) {
          throw new AssertionError(
              "unexpected cross-process shared memory bytes: "
                  + seenRw
                  + "/"
                  + rwMap.get(1)
                  + "/"
                  + seenRo);
        }
        if (writeRefused != OsConstants.EPERM) {
          throw new AssertionError(
              "expected EPERM on read-only SharedMemory in peer, got " + writeRefused);
        }
      } finally {
        SharedMemory.unmap(rwMap);
        SharedMemory.unmap(roMap);
        d.recycle();
        rep.recycle();
      }
    }
    ShadowSimSharedMemory.reset();

    if (!transitMap().isEmpty()) {
      throw new AssertionError("client leaked transit entries: " + transitMap().size());
    }
    int finalFds = countOpenFds();
    if (finalFds != baselineFds) {
      throw new AssertionError(
          "client leaked FDs: baseline=" + baselineFds + " final=" + finalFds);
    }
  }

  public static void main(String[] args) throws Exception {
    if (args.length == 1 && "--server".equals(args[0])) {
      runServer();
      return;
    }
    if (args.length == 1 && "--client".equals(args[0])) {
      runClient();
      return;
    }
    if (args.length != 1) {
      throw new IllegalArgumentException(
          "Usage: RemoteBindersCheck <absolute-path-to-librights.dylib>");
    }
    String dylibPath = Path.of(args[0]).toAbsolutePath().toString();
    String javaBin = Path.of(System.getProperty("java.home"), "bin", "java").toString();
    String cp = System.getProperty("java.class.path");
    String py =
        """
        import socket, subprocess, sys
        java_bin, cp, dylib = sys.argv[1], sys.argv[2], sys.argv[3]
        s_client, s_server = socket.socketpair(socket.AF_UNIX, socket.SOCK_DGRAM)
        for s in (s_client, s_server):
            s.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 65536)
        base = [
            java_bin,
            "--add-opens=java.base/java.lang=ALL-UNNAMED",
            "--add-opens=java.base/java.lang.reflect=ALL-UNNAMED",
            "--add-opens=java.base/java.io=ALL-UNNAMED",
            "--add-opens=java.base/java.net=ALL-UNNAMED",
            "--add-opens=java.base/java.nio=ALL-UNNAMED",
            "--add-opens=java.base/sun.nio.ch=ALL-UNNAMED",
            "--add-exports=java.base/jdk.internal.access=ALL-UNNAMED",
            "--enable-native-access=ALL-UNNAMED",
            "-Drobolectric.enabledSdks=37",
            f"-Dapksim.experimental.androidWebView.rights={dylib}",
            "-cp",
            cp,
        ]
        server = subprocess.Popen(
            [*base, f"-Dapksim.experimental.androidWebView.pipe={s_server.fileno()}", "dev.apksim.RemoteBindersCheck", "--server"],
            pass_fds=(s_server.fileno(),),
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            text=True,
        )
        endpoint_line = server.stdout.readline()
        if not endpoint_line:
            server.kill()
            raise SystemExit("server failed to print endpoint")
        client = subprocess.Popen(
            [*base, f"-Dapksim.experimental.androidWebView.pipe0={s_client.fileno()}", "dev.apksim.RemoteBindersCheck", "--client"],
            pass_fds=(s_client.fileno(),),
            stdin=subprocess.PIPE,
            text=True,
        )
        s_client.close()
        s_server.close()
        client.stdin.write(endpoint_line)
        client.stdin.close()
        rc_client = client.wait(timeout=20)
        server.stdin.write("done\\n")
        server.stdin.close()
        rc_server = server.wait(timeout=10)
        if rc_client != 0 or rc_server != 0:
            raise SystemExit(f"RemoteBindersCheck failed: client={rc_client} server={rc_server}")
        """;
    Process proc =
        new ProcessBuilder("python3", "-c", py, javaBin, cp, dylibPath).inheritIO().start();
    if (!proc.waitFor(30, TimeUnit.SECONDS)) {
      proc.destroyForcibly();
      throw new AssertionError("RemoteBindersCheck timed out");
    }
    if (proc.exitValue() != 0) {
      throw new AssertionError("RemoteBindersCheck exited with " + proc.exitValue());
    }
  }
}
